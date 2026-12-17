import Foundation
import CryptoKit
import Observation
import Darwin
import VoxoraMedia

struct VoicemailPolicy: Codable, Sendable, Equatable {
    var enabled = false
    var ringSeconds = 30
}
struct VoicemailItem: Codable, Sendable, Identifiable, Hashable {
    let id, callId, actualLineId, peer, sha256: String
    let generation: Int
    let createdAt, duration: Double
    let bytes: Int
    let partial: Bool
    var valid: Bool {
        Self.uuid(id) && sha256.count == 64 && sha256.allSatisfy { "0123456789abcdef".contains($0) }
            && bytes > 44 && bytes <= 1_920_044 && bytes % 2 == 0
            && generation > 0 && !callId.isEmpty && callId.utf8.count <= 128 && !actualLineId.isEmpty && actualLineId.utf8.count <= 128 && !peer.isEmpty && peer.utf8.count <= 256
            && createdAt.isFinite && createdAt >= 946_684_800_000 && createdAt <= 4_102_444_800_000 && duration.isFinite && duration > 0 && duration <= 120
            && abs(duration - Double(bytes - 44) / 16_000) < 0.001
    }
    static func uuid(_ text: String) -> Bool {
        guard let uuid = UUID(uuidString: text), uuid.uuidString.lowercased() == text else { return false }
        let parts = text.split(separator: "-")
        return parts.count == 5 && parts[2].first == "4" && "89ab".contains(parts[3].first ?? " ")
    }
}
struct LocalVoicemail: Codable, Sendable, Identifiable, Hashable {
    var id: String { gatewayId + "/" + item.id }
    let gatewayId: String
    let item: VoicemailItem
    let receiptId: String
    var acknowledged: Bool
    var transferToken: String? = nil
    var transferExpiresAt: Double? = nil
}
struct VoicemailPage: Decodable, Sendable { let items: [VoicemailItem]; let next: String }
struct VoicemailChunk: Decodable, Sendable { let id, sha256, ciphertext: String; let offset, bytes: Int; var transferToken: String? = nil; var transferExpiresAt: Double? = nil }
struct VoicemailAck: Decodable, Sendable { let acknowledged: Bool }
struct VoicemailRequest<P: Encodable & Sendable>: Encodable, Sendable { let method: String; let params: P }
struct VoicemailListParams: Encodable, Sendable { var after = "" }
struct VoicemailEmpty: Encodable, Sendable {}
struct VoicemailTransferParams: Encodable, Sendable {
    let id, sha256: String
    let bytes: Int
    var offset: Int? = nil
    var key: String? = nil
    var noncePrefix: String? = nil
    var receiptId: String? = nil
    var transferToken: String? = nil
}
struct VoicemailTransfer: Sendable {
    let token: UUID
    let params: VoicemailTransferParams
}
enum VoicemailFailure: LocalizedError {
    case invalid, storage, changed
    var errorDescription: String? {
        switch self {
        case .invalid: "留言校验未通过，网关原件已保留"
        case .storage: "iPhone 无法保存留言，请检查可用空间；网关原件已保留"
        case .changed: "登录状态已变化，留言同步已停止"
        }
    }
}

// All file I/O and authentication of downloaded audio run away from the UI actor.
actor VoicemailFiles {
    private let root: URL
    private let requireE2EE:Bool
    private let removeFile: @Sendable (URL) throws -> Void
    private struct Download {
        let token: UUID, directory: URL, temporary: URL
        var memo: LocalVoicemail
        let handle: FileHandle, key: SymmetricKey, prefix: Data
        var offset = 0
    }
    private var download: Download?
    private var activeSpeech: Set<URL> = []
    init(root: URL? = nil, removeFile: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        requireE2EE=root==nil && Bundle.main.object(forInfoDictionaryKey:"VoxoraDistribution") as? String == "testflight"
        self.removeFile = removeFile
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Voicemail", isDirectory: true)
    }
    private func directory(_ owner: SessionOwner) throws -> URL {
        let scope = try JSONEncoder().encode([owner.accountId, owner.principalId, owner.deviceId])
        var url = root.appendingPathComponent(SHA256.hash(data: scope).map { String(format: "%02x", $0) }.joined(), isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication, .posixPermissions: 0o700])
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try url.setResourceValues(values)
        return url
    }
    private func stem(_ memo: LocalVoicemail) -> String {
        SHA256.hash(data: Data(memo.id.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    func eraseForDeletedAccount(_ owner: SessionOwner) throws {
        let folder = try directory(owner)
        let safe = root.resolvingSymlinksInPath().appendingPathComponent(folder.lastPathComponent, isDirectory: true)
        guard folder.resolvingSymlinksInPath().standardizedFileURL == safe.standardizedFileURL else { throw VoicemailFailure.changed }
        try FileManager.default.removeItem(at: folder)
    }
    private func validAudio(_ url: URL, item: VoicemailItem) throws -> Bool {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, values.fileSize == item.bytes else { return false }
        let data = try Data(contentsOf: url)
        guard data.count == item.bytes, data.prefix(4) == Data("RIFF".utf8), data[8..<16] == Data("WAVEfmt ".utf8),
              data[20..<24] == Data([1,0,1,0]), data[24..<28] == Data([0x40,0x1f,0,0]),
              data[34..<36] == Data([16,0]), data[36..<40] == Data("data".utf8) else { return false }
        let pcmLength = data[40..<44].enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << ($1.offset * 8) }
        return pcmLength == UInt32(item.bytes - 44) && SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == item.sha256
    }
    private func syncDirectory(_ url: URL) throws {
        let fd = url.path.withCString { Darwin.open($0, O_RDONLY | O_DIRECTORY) }
        guard fd >= 0 else { throw VoicemailFailure.storage }; defer { Darwin.close(fd) }
        guard fsync(fd) == 0 else { throw VoicemailFailure.storage }
    }
    private func atomic(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent("private-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication, .posixPermissions: 0o600]) else { throw VoicemailFailure.storage }
        let handle = try FileHandle(forWritingTo: temporary)
        do { try handle.write(contentsOf: data); try handle.synchronize(); try handle.close() }
        catch { try? handle.close(); throw error }
        guard temporary.path.withCString({ source in url.path.withCString { Darwin.rename(source, $0) } }) == 0 else { throw VoicemailFailure.storage }
        try syncDirectory(url.deletingLastPathComponent())
    }
    private func save(_ memo: LocalVoicemail, in directory: URL) throws {
        try atomic(JSONEncoder().encode(memo), to: directory.appendingPathComponent(stem(memo) + ".json"))
    }
    func load(_ owner: SessionOwner) throws -> [LocalVoicemail] {
        let directory = try directory(owner)
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        guard urls.count <= 5000 else { throw VoicemailFailure.storage }
        for url in urls where url.lastPathComponent.hasPrefix("speech-") && !activeSpeech.contains(url) {
            guard UUID(uuidString: String(url.lastPathComponent.dropFirst(7))) != nil else { continue }
            try FileManager.default.removeItem(at: url)
        }
        var result: [LocalVoicemail] = []
        for url in urls where url.pathExtension == "json" {
            guard ((try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 4097) <= 4096 else { throw VoicemailFailure.invalid }
            let memo = try JSONDecoder().decode(LocalVoicemail.self, from: Data(contentsOf: url))
            guard memo.item.valid, VoicemailItem.uuid(memo.receiptId), url.lastPathComponent == stem(memo) + ".json" else { throw VoicemailFailure.invalid }
            result.append(memo)
        }
        return result.sorted { $0.item.createdAt > $1.item.createdAt }
    }
    func existing(owner: SessionOwner, gateway: String, item: VoicemailItem) throws -> LocalVoicemail? {
        guard item.valid else { throw VoicemailFailure.invalid }
        let directory = try directory(owner)
        let candidate = LocalVoicemail(gatewayId: gateway, item: item, receiptId: UUID().uuidString.lowercased(), acknowledged: false)
        let metadata = directory.appendingPathComponent(stem(candidate) + ".json")
        let wav = directory.appendingPathComponent(stem(candidate) + ".wav")
        guard FileManager.default.fileExists(atPath: wav.path) else { return nil }
        guard try validAudio(wav, item: item) else { throw VoicemailFailure.invalid }
        if FileManager.default.fileExists(atPath: metadata.path) {
            let memo = try JSONDecoder().decode(LocalVoicemail.self, from: Data(contentsOf: metadata))
            guard memo.gatewayId == gateway, memo.item == item, VoicemailItem.uuid(memo.receiptId) else { throw VoicemailFailure.invalid }
            if memo.transferToken == nil { return nil }
            if !memo.acknowledged && (memo.transferExpiresAt ?? 0) <= Date().timeIntervalSince1970 * 1000 { return nil }
            // A previous attempt may have renamed the index but failed its directory sync.
            let handle = try FileHandle(forWritingTo: wav)
            do { try handle.synchronize(); try handle.close() } catch { try? handle.close(); throw error }
            try save(memo, in: directory)
            return memo
        }
        // A crash after the WAV rename and before index commit can be recovered safely.
        return nil // Keep recovered audio, but reacquire a complete-transfer receipt before ACK.
    }
    func begin(owner: SessionOwner, gateway: String, item: VoicemailItem) throws -> VoicemailTransfer {
        try Task.checkCancellation(); guard item.valid else { throw VoicemailFailure.invalid }
        cancel()
        let directory = try directory(owner), token = UUID()
        let temporary = directory.appendingPathComponent("download-\(token.uuidString).part")
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication, .posixPermissions: 0o600]) else { throw VoicemailFailure.storage }
        let handle:FileHandle
        do{handle=try FileHandle(forWritingTo:temporary)}catch{try? FileManager.default.removeItem(at:temporary);throw error}
        let key = SymmetricKey(size: .bits256), prefix = AES.GCM.Nonce().withUnsafeBytes { Data($0.prefix(8)) }
        let memo = LocalVoicemail(gatewayId: gateway, item: item, receiptId: UUID().uuidString.lowercased(), acknowledged: false)
        var keyData=key.withUnsafeBytes {Data($0)}
        defer{keyData.resetBytes(in:keyData.startIndex..<keyData.endIndex)}
        let wireKey:String
        do {
            if requireE2EE {
                guard let record=try E2EKeyVault.load(owner:owner,gateway:gateway) else {throw E2EError.untrustedPeer}
                let now=Int64(Date().timeIntervalSince1970*1000)
                wireKey=try E2EMessage.seal(keyData,record:record,purpose:.voicemailKey,line:item.actualLineId,operation:item.id,
                    instance:memo.receiptId,generation:Int64(item.generation),expires:now+3_540_000,now:now).encoded()
            } else {wireKey=keyData.base64URL}
        }catch {try? handle.close();try? FileManager.default.removeItem(at:temporary);throw error}
        download = Download(token: token, directory: directory, temporary: temporary, memo: memo,
            handle: handle, key: key, prefix: prefix)
        return VoicemailTransfer(token: token, params: VoicemailTransferParams(id: item.id, sha256: item.sha256, bytes: item.bytes,
            offset: 0, key: wireKey, noncePrefix: prefix.base64URL, receiptId: memo.receiptId))
    }
    func append(_ chunk: VoicemailChunk, token: UUID) throws {
        try Task.checkCancellation()
        guard var value = download, value.token == token else { throw VoicemailFailure.changed }
        let item = value.memo.item
        guard chunk.id == item.id, chunk.sha256 == item.sha256, chunk.bytes == item.bytes, chunk.offset == value.offset,
              let encrypted = Data(base64URL: chunk.ciphertext), encrypted.count == min(16384, item.bytes - value.offset) + 16 else { throw VoicemailFailure.invalid }
        var nonce = value.prefix
        var index = UInt32(value.offset / 16384).bigEndian
        withUnsafeBytes(of: &index) { nonce.append(contentsOf: $0) }
        let sealed = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: encrypted.dropLast(16), tag: encrypted.suffix(16))
        let aad = Data("\(item.id):\(item.sha256):\(value.offset):\(item.bytes)".utf8)
        let plain = try AES.GCM.open(sealed, using: value.key, authenticating: aad)
        if value.offset+plain.count == item.bytes {
            guard let supplied=chunk.transferToken,let decoded=Data(base64URL:supplied) else {throw VoicemailFailure.invalid}
            let token:String
            if decoded.count==60 {
                let sealed=try AES.GCM.SealedBox(combined:decoded)
                let aad=Data("voxora.vm.receipt.v1:\(item.id):\(item.sha256):\(item.bytes):\(value.memo.receiptId)".utf8)
                var proof=try AES.GCM.open(sealed,using:value.key,authenticating:aad)
                defer{proof.resetBytes(in:proof.startIndex..<proof.endIndex)}
                guard proof.count==32 else {throw VoicemailFailure.invalid};token=proof.base64URL
            } else {
                guard !requireE2EE,decoded.count==32 else {throw VoicemailFailure.invalid};token=supplied
            }
            guard let expiry = chunk.transferExpiresAt, expiry.isFinite, expiry > Date().timeIntervalSince1970 * 1000,
                  expiry <= Date().timeIntervalSince1970 * 1000 + 20 * 60_000 else { throw VoicemailFailure.invalid }
            value.memo.transferToken = token
            value.memo.transferExpiresAt = expiry
        }
        try value.handle.write(contentsOf:plain);value.offset += plain.count
        download = value
    }
    func finish(token: UUID) throws -> LocalVoicemail {
        try Task.checkCancellation()
        guard let value = download, value.token == token, value.offset == value.memo.item.bytes, value.memo.transferToken != nil else { throw VoicemailFailure.invalid }
        try value.handle.synchronize(); try value.handle.close()
        guard try validAudio(value.temporary, item: value.memo.item) else { throw VoicemailFailure.invalid }
        let final = value.directory.appendingPathComponent(stem(value.memo) + ".wav")
        guard value.temporary.path.withCString({ source in final.path.withCString { Darwin.rename(source, $0) } }) == 0 else { throw VoicemailFailure.storage }
        try syncDirectory(value.directory); try save(value.memo, in: value.directory); download = nil
        return value.memo
    }
    func acknowledged(_ memo: LocalVoicemail, owner: SessionOwner) throws {
        let directory = try directory(owner)
        guard try validAudio(directory.appendingPathComponent(stem(memo) + ".wav"), item: memo.item) else { throw VoicemailFailure.invalid }
        var copy = memo; copy.acknowledged = true; try save(copy, in: directory)
    }
    func audio(_ memo: LocalVoicemail, owner: SessionOwner) throws -> URL {
        let url = try directory(owner).appendingPathComponent(stem(memo) + ".wav")
        guard try validAudio(url, item: memo.item) else { throw VoicemailFailure.invalid }; return url
    }
    func transcript(_ memo: LocalVoicemail, owner: SessionOwner) throws -> VoicemailTranscript? {
        let directory = try directory(owner)
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent(stem(memo)+".json").path) else { return nil }
        let url = directory.appendingPathComponent(stem(memo)+".transcript")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true, let size = attributes.fileSize, size <= 66000 else { throw VoicemailFailure.invalid }
        let value = try JSONDecoder().decode(VoicemailTranscript.self,from: Data(contentsOf:url))
        guard value.valid, value.audioSHA256 == memo.item.sha256 else { throw VoicemailFailure.invalid }; return value
    }
    func saveTranscript(_ value: VoicemailTranscript, memo: LocalVoicemail, owner: SessionOwner) throws {
        try Task.checkCancellation()
        let directory = try directory(owner)
        guard value.valid, value.audioSHA256 == memo.item.sha256,
              FileManager.default.fileExists(atPath: directory.appendingPathComponent(stem(memo)+".json").path) else { throw VoicemailFailure.invalid }
        _ = try audio(memo,owner:owner)
        try atomic(JSONEncoder().encode(value),to:directory.appendingPathComponent(stem(memo)+".transcript"))
    }
    func speechChunks(_ memo: LocalVoicemail, owner: SessionOwner) throws -> [URL] {
        try Task.checkCancellation()
        let audio = try audio(memo,owner:owner), chunks = try VoicemailSpeechAudio.chunks(Data(contentsOf:audio))
        let directory = try directory(owner).appendingPathComponent("speech-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,
            attributes:[.protectionKey:FileProtectionType.completeUntilFirstUserAuthentication,.posixPermissions:0o700])
        activeSpeech.insert(directory)
        do {
            return try chunks.enumerated().map { index,data in
                try Task.checkCancellation()
                let url = directory.appendingPathComponent("\(index).wav"); try atomic(data,to:url); return url
            }
        } catch { activeSpeech.remove(directory); try? FileManager.default.removeItem(at:directory); throw error }
    }
    func removeSpeechChunks(_ url: URL, owner: SessionOwner) {
        guard let parent = try? directory(owner), url.deletingLastPathComponent().standardizedFileURL == parent.standardizedFileURL,
              url.lastPathComponent.hasPrefix("speech-"), UUID(uuidString:String(url.lastPathComponent.dropFirst(7))) != nil else { return }
        try? FileManager.default.removeItem(at:url)
        activeSpeech.remove(url)
    }
    func delete(_ memo: LocalVoicemail, owner: SessionOwner) throws {
        guard memo.acknowledged else { throw VoicemailFailure.storage }
        let directory = try directory(owner)
        // Keep the index until all private content is gone, so a failed deletion can be retried.
        // Missing files are expected after a partial deletion or a crash.
        for suffix in [".wav", ".transcript"] {
            let url = directory.appendingPathComponent(stem(memo) + suffix)
            do { try removeFile(url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile {}
        }
        try syncDirectory(directory)
        let index = directory.appendingPathComponent(stem(memo) + ".json")
        do { try removeFile(index) }
        catch let error as CocoaError where error.code == .fileNoSuchFile {}
        try syncDirectory(directory)
    }
    func cancel(token: UUID? = nil) {
        if let token, download?.token != token { return }
        if let value = download { try? value.handle.close(); try? FileManager.default.removeItem(at: value.temporary) }
        download = nil
    }
}

private extension Data {
    var base64URL: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    init?(base64URL text: String) {
        guard text.utf8.count <= 22000 else { return nil }
        let padded = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), data.base64URL == text else { return nil }; self = data
    }
}

@Observable @MainActor final class CloudVoicemail {
    var messages: [LocalVoicemail] = []
    var policies: [String: VoicemailPolicy] = [:]
    var gatewayErrors: [String: String] = [:]
    var syncing = false
    var status = "留言保存在此 iPhone"
    let files: VoicemailFiles
    @ObservationIgnored private let api: CloudAPI
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var identity: String?
    @ObservationIgnored private var owner: SessionOwner?
    @ObservationIgnored private var epoch = UUID()
    @ObservationIgnored private var lastSync: Date?
    @ObservationIgnored private var lastRoutes: [String] = []
    @ObservationIgnored private var queuedSync: (SessionCredentials,[GatewayDTO])?
    @ObservationIgnored private let now: () -> Date
    init(api: CloudAPI, files: VoicemailFiles = VoicemailFiles(), now: @escaping () -> Date = Date.init) { self.api = api; self.files = files; self.now=now }
    func reset() {
        epoch = UUID(); task?.cancel(); task = nil; identity = nil; owner = nil; messages = []; policies = [:]; gatewayErrors = [:]; syncing = false
        lastSync=nil;lastRoutes=[];queuedSync=nil
    }
    func eraseForDeletedAccount(_ auth: SessionCredentials) async throws {
        guard identity == nil || identity == auth.identity else { throw VoicemailFailure.changed }
        let previous = task
        reset()
        await previous?.value
        try await files.eraseForDeletedAccount(auth.owner)
    }
    func synchronize(auth: SessionCredentials, gateways: [GatewayDTO], force: Bool = false, newContent: Bool = false) {
        if identity != auth.identity { reset(); identity = auth.identity; owner = auth.owner }
        let routes=gateways.filter { $0.capabilities.contains("voicemail") }.map { "\($0.id):\($0.online)" }.sorted()
        guard task == nil else {
            if force || newContent || routes != lastRoutes { queuedSync=(auth,gateways) }
            return
        }
        guard force || newContent || routes != lastRoutes || lastSync.map({now().timeIntervalSince($0)>=30}) != false else { return }
        lastSync=now();lastRoutes=routes
        syncing = true
        let epoch = self.epoch
        task = Task { [weak self] in
            guard let self else { return }
            defer { if self.epoch == epoch {
                self.syncing = false; self.task = nil
                if let next=self.queuedSync { self.queuedSync=nil;self.synchronize(auth:next.0,gateways:next.1,force:true) }
            } }
            do {
                let local = try await self.files.load(auth.owner); try self.check(auth)
                if self.messages != local { self.messages=local }
                let available = Set(gateways.map(\.id))
                self.gatewayErrors = self.gatewayErrors.filter { available.contains($0.key) }
                self.policies = self.policies.filter { available.contains($0.key) }
                for gateway in gateways where gateway.capabilities.contains("voicemail") {
                    try self.check(auth)
                    guard gateway.online else { self.gatewayErrors[gateway.id] = "网关离线，待上线后继续同步"; continue }
                    do {
                        self.policies[gateway.id] = try await self.rpc(VoicemailPolicy.self, method: "settings.get", gateway: gateway.id, params: VoicemailEmpty(), auth: auth)
                        var cursor = "", seen = Set<String>(), count = 0
                        repeat {
                            let page = try await self.rpc(VoicemailPage.self, method: "list", gateway: gateway.id, params: VoicemailListParams(after: cursor), auth: auth)
                            guard page.items.count <= 20, page.next.isEmpty || VoicemailItem.uuid(page.next) && page.next > cursor else { throw VoicemailFailure.invalid }
                            for item in page.items {
                                try self.check(auth); guard item.valid, seen.insert(item.id).inserted, count < 100 else { throw VoicemailFailure.invalid }; count += 1
                                let memo: LocalVoicemail
                                if let existing = try await self.files.existing(owner: auth.owner, gateway: gateway.id, item: item) { memo = existing }
                                else {
                                    let plan = try await self.files.begin(owner: auth.owner, gateway: gateway.id, item: item)
                                    let transferStarted = Date()
                                    var shownPercent = -1
                                    TaskLiveActivity.set(.voicemail, stage: .active, startedAt: transferStarted, percent: 0)
                                    do {
                                        for offset in stride(from: 0, to: item.bytes, by: 16384) {
                                            try self.check(auth); var params = plan.params; params.offset = offset
                                            let chunk = try await self.rpc(VoicemailChunk.self, method: "read", gateway: gateway.id, params: params, auth: auth)
                                            try await self.files.append(chunk, token: plan.token)
                                            try self.check(auth)
                                            let percent = min(99, (offset + min(16384, item.bytes - offset)) * 100 / item.bytes)
                                            if percent / 10 != shownPercent / 10 {
                                                shownPercent = percent
                                                TaskLiveActivity.set(.voicemail, stage: .active, startedAt: transferStarted, percent: percent)
                                            }
                                        }
                                        memo = try await self.files.finish(token: plan.token)
                                        try self.check(auth)
                                        TaskLiveActivity.set(.voicemail, stage: .completed, startedAt: transferStarted, percent: 100)
                                    } catch {
                                        if self.identity == auth.identity { TaskLiveActivity.set(.voicemail, stage: .failed, startedAt: transferStarted) }
                                        await self.files.cancel(token: plan.token); throw error
                                    }
                                }
                                try await self.ack(memo, auth: auth)
                            }
                            cursor = page.next
                        } while !cursor.isEmpty
                        // An ACK response may be lost after the gateway has removed the file.
                        for memo in try await self.files.load(auth.owner) where memo.gatewayId == gateway.id && !memo.acknowledged { try await self.ack(memo, auth: auth) }
                        self.gatewayErrors.removeValue(forKey: gateway.id)
                    } catch {
                        try self.check(auth); self.gatewayErrors[gateway.id] = error.userFacingDescription
                    }
                }
                let refreshed = try await self.files.load(auth.owner); try self.check(auth); self.messages = refreshed
                SharedWidgetStore.save(auth: auth, gateways: gateways, voicemailCount: refreshed.count)
                self.status = gateways.contains { $0.capabilities.contains("voicemail") }
                    ? (self.gatewayErrors.isEmpty ? "已同步；网关仅在此 iPhone 保存并校验成功后删除原件" : "部分网关尚未同步，原件保留在网关")
                    : (gateways.isEmpty ? "本机留言可离线播放；联网后继续同步" : "当前网关尚未提供语音信箱，本机已有留言会保留")
            } catch {
                if self.identity == auth.identity { self.status = error.userFacingDescription }
            }
        }
    }
    func waitForSync() async {
        let waitingEpoch = epoch
        while !Task.isCancelled, epoch == waitingEpoch, let current = task { await current.value }
    }
    private func check(_ auth: SessionCredentials) throws {
        try Task.checkCancellation(); guard identity == auth.identity, owner == auth.owner else { throw VoicemailFailure.changed }
    }
    private func rpc<T: Decodable & Sendable, P: Encodable & Sendable>(_ type: T.Type, method: String, gateway: String, params: P, auth: SessionCredentials) async throws -> T {
        try check(auth)
        guard !gateway.isEmpty, gateway.count <= 128, gateway.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-.:".contains($0)) }) else { throw VoicemailFailure.invalid }
        let value = try await api.post(type, path: "voicemail/\(gateway)", body: VoicemailRequest(method: method, params: params), auth: auth)
        try check(auth); return value
    }
    private func ack(_ memo: LocalVoicemail, auth: SessionCredentials) async throws {
        try check(auth)
        guard memo.transferToken != nil else { throw VoicemailFailure.invalid }
        _ = try await files.audio(memo, owner: auth.owner)
        let reply = try await rpc(VoicemailAck.self, method: "ack", gateway: memo.gatewayId,
            params: VoicemailTransferParams(id: memo.item.id, sha256: memo.item.sha256, bytes: memo.item.bytes, receiptId: memo.receiptId, transferToken: memo.transferToken), auth: auth)
        guard reply.acknowledged else { throw VoicemailFailure.invalid }
        try check(auth); try await files.acknowledged(memo, owner: auth.owner)
    }
    func setPolicy(_ value: VoicemailPolicy, gateway: String, auth: SessionCredentials) async throws {
        guard [15,20,30,45,60].contains(value.ringSeconds) else { throw VoicemailFailure.invalid }
        policies[gateway] = try await rpc(VoicemailPolicy.self, method: "settings.set", gateway: gateway, params: value, auth: auth)
    }
    func delete(_ memo: LocalVoicemail, auth: SessionCredentials) async throws {
        try check(auth); try await files.delete(memo, owner: auth.owner); try check(auth)
        messages = try await files.load(auth.owner)
    }
}
