import XCTest
import CryptoKit
import Synchronization
@testable import AirSIMCloudV2

@MainActor final class VoicemailTests: XCTestCase {
    private let owner = SessionOwner(accountId: "account-test", principalId: "person-test", deviceId: "iphone-test")
    private func fixture() -> (VoicemailItem, Data) {
        func le(_ n: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) } }
        let pcm = Data((0..<32000).map { UInt8(truncatingIfNeeded: $0) })
        var wav = Data("RIFF".utf8); wav.append(contentsOf: le(UInt32(36 + pcm.count))); wav.append(Data("WAVEfmt ".utf8))
        wav.append(contentsOf: le(16)); wav.append(contentsOf: [1,0,1,0]); wav.append(contentsOf: le(8000))
        wav.append(contentsOf: le(16000)); wav.append(contentsOf: [2,0,16,0]); wav.append(Data("data".utf8))
        wav.append(contentsOf: le(UInt32(pcm.count))); wav.append(pcm)
        let item = VoicemailItem(id: UUID().uuidString.lowercased(), callId: "test-call", actualLineId: "test-line", peer: "10010",
            sha256: SHA256.hash(data: wav).map { String(format: "%02x", $0) }.joined(), generation: 1,
            createdAt: 1_800_000_000_000, duration: 2, bytes: wav.count, partial: false)
        return (item, wav)
    }
    private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    private func decode(_ value: String) -> Data {
        Data(base64Encoded: value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - value.count % 4) % 4))!
    }
    private func chunk(_ plan: VoicemailTransfer, item: VoicemailItem, wav: Data, offset: Int, wrongAAD: Bool = false) throws -> VoicemailChunk {
        let key = SymmetricKey(data: decode(plan.params.key!)); var nonce = decode(plan.params.noncePrefix!)
        var index = UInt32(offset / 16384).bigEndian; withUnsafeBytes(of: &index) { nonce.append(contentsOf: $0) }
        let aad = Data("\(item.id):\(item.sha256):\(wrongAAD ? offset + 1 : offset):\(item.bytes)".utf8)
        let plain = wav[offset..<min(wav.count, offset + 16384)]
        let box = try AES.GCM.seal(plain, using: key, nonce: AES.GCM.Nonce(data: nonce), authenticating: aad)
        var encrypted = box.ciphertext; encrypted.append(box.tag)
        let base64 = encrypted.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return VoicemailChunk(id: item.id, sha256: item.sha256, ciphertext: base64, offset: offset, bytes: item.bytes)
    }
    private func commit(_ files: VoicemailFiles, item: VoicemailItem, wav: Data) async throws -> LocalVoicemail {
        let plan = try await files.begin(owner: owner, gateway: "gateway-test", item: item)
        for offset in stride(from: 0, to: item.bytes, by: 16384) { try await files.append(chunk(plan, item: item, wav: wav, offset: offset), token: plan.token) }
        return try await files.finish(token: plan.token)
    }
    func testCompleteTransferCommitsWAVAndStableReceiptBeforeAcknowledgement() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, wav) = fixture()
        let memo = try await commit(files, item: item, wav: wav)
        XCTAssertFalse(memo.acknowledged); XCTAssertTrue(VoicemailItem.uuid(memo.receiptId))
        let url = try await files.audio(memo, owner: owner); XCTAssertEqual(try Data(contentsOf: url), wav)
        let reopened = VoicemailFiles(root: root)
        let recovered = try await reopened.existing(owner: owner, gateway: "gateway-test", item: item)
        XCTAssertEqual(recovered?.receiptId, memo.receiptId)
        try await reopened.acknowledged(memo, owner: owner)
        let index = try await reopened.load(owner); XCTAssertEqual(index.count, 1); XCTAssertTrue(index[0].acknowledged)
    }
    func testIncompleteTransferCannotProduceAcknowledgementReceipt() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, wav) = fixture()
        let plan = try await files.begin(owner: owner, gateway: "gateway-test", item: item)
        try await files.append(chunk(plan, item: item, wav: wav, offset: 0), token: plan.token)
        do { _ = try await files.finish(token: plan.token); XCTFail("Partial audio must never become an ACK candidate") } catch {}
        let saved = try await files.load(owner); XCTAssertTrue(saved.isEmpty); await files.cancel()
    }
    func testWrongAuthenticatedOffsetIsRejected() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, wav) = fixture()
        let plan = try await files.begin(owner: owner, gateway: "gateway-test", item: item)
        do { try await files.append(chunk(plan, item: item, wav: wav, offset: 0, wrongAAD: true), token: plan.token); XCTFail("Wrong AAD must fail") } catch {}
        let saved = try await files.load(owner); XCTAssertTrue(saved.isEmpty); await files.cancel()
    }
    func testReplayedChunkAndAnotherTransferTokenCannotAppend() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, wav) = fixture()
        let plan = try await files.begin(owner: owner, gateway: "gateway-test", item: item), first = try chunk(plan, item: item, wav: wav, offset: 0)
        try await files.append(first, token: plan.token)
        do { try await files.append(first, token: plan.token); XCTFail("Replay accepted") } catch {}
        do { try await files.append(chunk(plan, item: item, wav: wav, offset: 16384), token: UUID()); XCTFail("Other transfer accepted") } catch {}
        await files.cancel()
    }
    func testAccountAndPrincipalNamespacesRemainSeparate() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, wav) = fixture(); _ = try await commit(files, item: item, wav: wav)
        let another = SessionOwner(accountId: owner.accountId, principalId: "other-person", deviceId: owner.deviceId)
        let index = try await files.load(another); XCTAssertTrue(index.isEmpty)
        let other = try await files.existing(owner: another, gateway: "gateway-test", item: item); XCTAssertNil(other)
    }
    func testCorruptLocalCopyCannotAcknowledgeOrDeletePendingOriginal() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, wav) = fixture(); let memo = try await commit(files, item: item, wav: wav)
        do { try await files.delete(memo, owner: owner); XCTFail("Pending handoff deleted") } catch {}
        let url = try await files.audio(memo, owner: owner); var altered = wav; altered[44] ^= 1; try altered.write(to: url)
        do { try await files.acknowledged(memo, owner: owner); XCTFail("Corrupt audio acknowledged") } catch {}
        do { _ = try await files.existing(owner: owner, gateway: "gateway-test", item: item); XCTFail("Corrupt audio reused") } catch {}
    }
    func testCancelLeavesNoCommittedMessage() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, _) = fixture()
        _ = try await files.begin(owner: owner, gateway: "gateway-test", item: item); await files.cancel()
        let saved = try await files.load(owner); XCTAssertTrue(saved.isEmpty)
        XCTAssertFalse(try FileManager.default.subpathsOfDirectory(atPath: root.path).contains { $0.hasSuffix(".part") })
    }
    func testStorageFailureCannotCreateAReceipt() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }; try Data([1]).write(to: root)
        let files = VoicemailFiles(root: root), (item, _) = fixture()
        do { _ = try await files.begin(owner: owner, gateway: "gateway-test", item: item); XCTFail("Unwritable storage accepted") } catch {}
    }
    func testAlreadyDownloadedVoicemailRestoresWithoutGatewayOrNetwork() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, wav) = fixture(); let memo = try await commit(files, item: item, wav: wav)
        try await files.acknowledged(memo, owner: owner)
        let auth = SessionCredentials(accessToken: "offline-fixture", session: LoginSession(sessionId: "offline-session",
            accountId: owner.accountId, principalId: owner.principalId, deviceId: owner.deviceId, absoluteExpiresAt: 4_000_000_000_000))
        let inbox = CloudVoicemail(api: CloudAPI(), files: files)
        inbox.synchronize(auth: auth, gateways: []); await inbox.waitForSync()
        XCTAssertEqual(inbox.messages.count, 1); XCTAssertEqual(inbox.messages[0].receiptId, memo.receiptId)
        XCTAssertTrue(inbox.status.contains("离线播放")); XCTAssertFalse(inbox.syncing)
        inbox.reset(); XCTAssertTrue(inbox.messages.isEmpty)
        let retained = try await files.load(owner); XCTAssertEqual(retained.count, 1)
    }
    func testItemIdentityAndGatewayHandlingAreExplicit() {
        let (item, _) = fixture(); XCTAssertTrue(item.valid)
        XCTAssertFalse(VoicemailItem.uuid("../../outside")); XCTAssertFalse(VoicemailItem.uuid(item.id.uppercased()))
        var call = CallDTO(gatewayId: "gateway-test", callId: "test-call", generation: 1, actualLineId: "test-line", state: "incoming", peer: "10010", startedAt: 1, activeAt: nil, endedAt: nil, terminalReason: nil)
        XCTAssertFalse(call.isVoicemail); call.handling = "voicemail"; XCTAssertTrue(call.isVoicemail)
    }
    func testRepeatedBackgroundSnapshotsReuseInboxButManualRefreshAndNewMessagesBypassCooldown() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let run = UUID().uuidString; defer { SessionStubProtocol.remove(run) }
        let requests = Mutex(0)
        SessionStubProtocol.install(run) { request in
            requests.withLock { $0 += 1 }
            let json = try! JSONSerialization.jsonObject(with: SessionStubProtocol.body(request)) as! [String: Any]
            let reply = json["method"] as? String == "settings.get" ? #"{"enabled":false,"ring_seconds":30}"# : #"{"items":[],"next":""}"#
            return .init(status: 200, body: Data(reply.utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionStubProtocol.self]
        configuration.httpAdditionalHeaders = ["x-airsim-unit-test": run]
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let inbox = CloudVoicemail(api: CloudAPI(configuration: configuration), files: VoicemailFiles(root: root), now: { clock })
        let auth = SessionCredentials(accessToken: "fixture", session: LoginSession(sessionId: "session", accountId: owner.accountId,
            principalId: owner.principalId, deviceId: owner.deviceId, absoluteExpiresAt: 4_000_000_000_000))
        var gateway = GatewayDTO(gatewayId: "gateway-test", kind: "u30air", online: true, capabilities: ["voicemail"], lines: [])
        inbox.synchronize(auth: auth, gateways: [gateway]); await inbox.waitForSync()
        XCTAssertEqual(requests.withLock { $0 }, 2)
        for _ in 0..<5 { inbox.synchronize(auth: auth, gateways: [gateway]) }
        XCTAssertFalse(inbox.syncing); XCTAssertEqual(requests.withLock { $0 }, 2)
        inbox.synchronize(auth: auth, gateways: [gateway], force: true); await inbox.waitForSync()
        XCTAssertEqual(requests.withLock { $0 }, 4)
        inbox.synchronize(auth: auth, gateways: [gateway], newContent: true); await inbox.waitForSync()
        XCTAssertEqual(requests.withLock { $0 }, 6)
        clock.addTimeInterval(31)
        inbox.synchronize(auth: auth, gateways: [gateway]); await inbox.waitForSync()
        XCTAssertEqual(requests.withLock { $0 }, 8)
        gateway.online = false
        inbox.synchronize(auth: auth, gateways: [gateway]); await inbox.waitForSync()
        XCTAssertNotNil(inbox.gatewayErrors[gateway.id])
        gateway.online = true
        inbox.synchronize(auth: auth, gateways: [gateway]); await inbox.waitForSync()
        XCTAssertNil(inbox.gatewayErrors[gateway.id]); XCTAssertEqual(requests.withLock { $0 }, 10)
    }
    func testNewMessageDuringSyncQueuesOneFollowupAndWaitIncludesIt() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let run = UUID().uuidString; defer { SessionStubProtocol.remove(run) }
        let requests = Mutex(0)
        SessionStubProtocol.install(run) { request in
            requests.withLock { $0 += 1 }
            let json = try! JSONSerialization.jsonObject(with: SessionStubProtocol.body(request)) as! [String: Any]
            let reply = json["method"] as? String == "settings.get" ? #"{"enabled":false,"ring_seconds":30}"# : #"{"items":[],"next":""}"#
            return .init(status: 200, body: Data(reply.utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionStubProtocol.self]; configuration.httpAdditionalHeaders = ["x-airsim-unit-test": run]
        let inbox = CloudVoicemail(api: CloudAPI(configuration: configuration), files: VoicemailFiles(root: root))
        let auth = SessionCredentials(accessToken: "fixture", session: LoginSession(sessionId: "session", accountId: owner.accountId,
            principalId: owner.principalId, deviceId: owner.deviceId, absoluteExpiresAt: 4_000_000_000_000))
        let gateway = GatewayDTO(gatewayId: "gateway-test", kind: "u30air", online: true, capabilities: ["voicemail"], lines: [])
        inbox.synchronize(auth: auth, gateways: [gateway])
        inbox.synchronize(auth: auth, gateways: [gateway], newContent: true)
        inbox.synchronize(auth: auth, gateways: [gateway], newContent: true)
        await inbox.waitForSync()
        XCTAssertFalse(inbox.syncing); XCTAssertEqual(requests.withLock { $0 }, 4)
    }
}
