import XCTest
import CryptoKit
import Synchronization
@testable import AirSIMCloudV2

@MainActor final class VoicemailTests: XCTestCase {
    private let owner = SessionOwner(accountId: "account-test", principalId: "person-test", deviceId: "iphone-test")
    private func fixture(seconds: Int = 2) -> (VoicemailItem, Data) {
        func le(_ n: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) } }
        let pcm = Data((0..<(16000*seconds)).map { UInt8(truncatingIfNeeded: $0) })
        var wav = Data("RIFF".utf8); wav.append(contentsOf: le(UInt32(36 + pcm.count))); wav.append(Data("WAVEfmt ".utf8))
        wav.append(contentsOf: le(16)); wav.append(contentsOf: [1,0,1,0]); wav.append(contentsOf: le(8000))
        wav.append(contentsOf: le(16000)); wav.append(contentsOf: [2,0,16,0]); wav.append(Data("data".utf8))
        wav.append(contentsOf: le(UInt32(pcm.count))); wav.append(pcm)
        let item = VoicemailItem(id: UUID().uuidString.lowercased(), callId: "test-call", actualLineId: "test-line", peer: "10010",
            sha256: SHA256.hash(data: wav).map { String(format: "%02x", $0) }.joined(), generation: 1,
            createdAt: 1_800_000_000_000, duration: Double(seconds), bytes: wav.count, partial: false)
        return (item, wav)
    }
    private func folder() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    func testEncryptedReceiptIsAuthenticatedBeforeWritingTheFinalAudioChunk()async throws {
        let root=folder();defer{try? FileManager.default.removeItem(at:root)}
        let files=VoicemailFiles(root:root), (item,wav)=fixture(seconds:1)
        let plan=try await files.begin(owner:owner,gateway:"gateway-test",item:item)
        var value=try chunk(plan,item:item,wav:wav,offset:0)
        let proof=Data(repeating:31,count:32),key=SymmetricKey(data:decode(plan.params.key!))
        let aad=Data("voxora.vm.receipt.v1:\(item.id):\(item.sha256):\(item.bytes):\(plan.params.receiptId!)".utf8)
        let sealed=try AES.GCM.seal(proof,using:key,authenticating:aad)
        let valid=try XCTUnwrap(sealed.combined)
        func encode(_ data:Data)->String {data.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")}
        var changed=valid;changed[changed.startIndex+12] ^= 1;value.transferToken=encode(changed)
        do{try await files.append(value,token:plan.token);XCTFail("Altered receipt must be rejected")}catch{}
        value.transferToken=encode(valid)
        try await files.append(value,token:plan.token)
        let memo=try await files.finish(token:plan.token)
        XCTAssertEqual(memo.transferToken,encode(proof))
        let url=try await files.audio(memo,owner:owner)
        XCTAssertEqual(try Data(contentsOf:url),wav,"Rejected receipt must not leave a duplicate audio chunk")
    }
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
        return VoicemailChunk(id: item.id, sha256: item.sha256, ciphertext: base64, offset: offset, bytes: item.bytes,
            transferToken: offset + plain.count == item.bytes ? String(repeating: "A", count: 43) : nil,
            transferExpiresAt: offset + plain.count == item.bytes ? Date().timeIntervalSince1970 * 1000 + 900_000 : nil)
    }
    private func commit(_ files: VoicemailFiles, item: VoicemailItem, wav: Data) async throws -> LocalVoicemail {
        let plan = try await files.begin(owner: owner, gateway: "gateway-test", item: item)
        for offset in stride(from: 0, to: item.bytes, by: 16384) { try await files.append(chunk(plan, item: item, wav: wav, offset: offset), token: plan.token) }
        return try await files.finish(token: plan.token)
    }
    func testFailedContentDeletionKeepsIndexForRetryAndSuccessfulRetryIsIdempotent() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let blocked = Mutex(true)
        let files = VoicemailFiles(root: root, removeFile: { url in
            if url.pathExtension == "wav", blocked.withLock({ $0 }) { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at: url)
        })
        let (item, wav) = fixture(), memo = try await commit(files, item: item, wav: wav)
        try await files.acknowledged(memo, owner: owner)
        let saved = try await files.load(owner), acknowledged = try XCTUnwrap(saved.first)
        do { try await files.delete(acknowledged, owner: owner); XCTFail("Content failure must be reported") } catch {}
        let remaining = try await files.load(owner); XCTAssertEqual(remaining.count, 1)
        let audio = try await files.audio(acknowledged, owner: owner); XCTAssertTrue(FileManager.default.fileExists(atPath: audio.path))
        blocked.withLock { $0 = false }
        try await files.delete(acknowledged, owner: owner)
        try await files.delete(acknowledged, owner: owner)
        let empty = try await files.load(owner); XCTAssertTrue(empty.isEmpty)
    }
    func testDeletionCanResumeWhenAudioWasAlreadyRemoved() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, wav) = fixture(), memo = try await commit(files, item: item, wav: wav)
        try await files.acknowledged(memo, owner: owner)
        let saved = try await files.load(owner), acknowledged = try XCTUnwrap(saved.first)
        let audio = try await files.audio(acknowledged, owner: owner); try FileManager.default.removeItem(at: audio)
        try await files.delete(acknowledged, owner: owner)
        let empty = try await files.load(owner); XCTAssertTrue(empty.isEmpty)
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
    func testCompleteAudioWithoutFinalGatewayCapabilityCannotBecomeAnAckCandidate() async throws {
        let root = folder(); defer { try? FileManager.default.removeItem(at: root) }
        let files = VoicemailFiles(root: root), (item, wav) = fixture()
        let plan = try await files.begin(owner: owner, gateway: "gateway-test", item: item)
        for offset in stride(from: 0, to: item.bytes, by: 16384) {
            var value = try chunk(plan, item: item, wav: wav, offset: offset)
            if offset + 16384 >= item.bytes {
                value.transferToken = nil
                do { try await files.append(value, token: plan.token); XCTFail("Missing gateway proof accepted") } catch {}
            } else { try await files.append(value, token: plan.token) }
        }
        do { _ = try await files.finish(token: plan.token); XCTFail("Unproved transfer committed") } catch {}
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
    func testLongVoicemailSpeechChunksKeepEverySampleAndStayBelowOneMinute() throws {
        let (_,wav) = fixture(seconds:120), chunks = try VoicemailSpeechAudio.chunks(wav)
        XCTAssertEqual(chunks.count,3)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 45*16000+44 })
        var recovered = Data()
        for chunk in chunks {
            let size = chunk[40..<44].enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset*8) }
            XCTAssertEqual(size,chunk.count-44); recovered.append(chunk.dropFirst(44))
        }
        XCTAssertEqual(recovered,Data(wav.dropFirst(44)))
        XCTAssertThrowsError(try VoicemailSpeechAudio.chunks(Data([1,2,3])))
    }
    func testTranscriptIsBoundToAudioAndOwnerAndDeletedWithMessage() async throws {
        let root=folder();defer { try? FileManager.default.removeItem(at:root) }
        let files=VoicemailFiles(root:root),(item,wav)=fixture(),memo=try await commit(files,item:item,wav:wav)
        let value=VoicemailTranscript(audioSHA256:item.sha256,locale:"zh-CN",text:"请明天下午回电。",lowConfidence:false)
        try await files.saveTranscript(value,memo:memo,owner:owner)
        let cached=try await files.transcript(memo,owner:owner);XCTAssertEqual(cached,value)
        let other=SessionOwner(accountId:"other",principalId:owner.principalId,deviceId:owner.deviceId)
        let unavailable=try await files.transcript(memo,owner:other);XCTAssertNil(unavailable)
        let wrong=VoicemailTranscript(audioSHA256:String(repeating:"0",count:64),locale:"zh-CN",text:"wrong",lowConfidence:false)
        do { try await files.saveTranscript(wrong,memo:memo,owner:owner);XCTFail("Wrong audio accepted") } catch {}
        try await files.acknowledged(memo,owner:owner)
        var acknowledged=memo;acknowledged.acknowledged=true
        try await files.delete(acknowledged,owner:owner)
        let deleted=try await files.transcript(memo,owner:owner);XCTAssertNil(deleted)
        XCTAssertFalse(try FileManager.default.subpathsOfDirectory(atPath:root.path).contains { $0.hasSuffix(".transcript") })
        do { try await files.saveTranscript(value,memo:memo,owner:owner);XCTFail("Deleted message resurrected") } catch {}
    }
    func testSpeechCompletionCachesTextAndFailureRetainsPreviousTranscript() async throws {
        let root=folder();defer { try? FileManager.default.removeItem(at:root) }
        let files=VoicemailFiles(root:root),(item,wav)=fixture(),memo=try await commit(files,item:item,wav:wav)
        let speech=VoicemailTranscription { url,locale in
            XCTAssertTrue(FileManager.default.fileExists(atPath:url.path));XCTAssertEqual(locale,"zh-CN")
            return .init(text:"请回电话。",lowConfidence:false)
        }
        speech.start(memo,files:files,owner:owner);await speech.wait()
        XCTAssertFalse(speech.working);XCTAssertNil(speech.error);XCTAssertEqual(speech.transcript?.text,"请回电话。")
        let failed=VoicemailTranscription { _,_ in throw VoicemailSpeechFailure.unavailable }
        await failed.load(memo,files:files,owner:owner)
        failed.start(memo,files:files,owner:owner);await failed.wait()
        XCTAssertEqual(failed.transcript?.text,"请回电话。");XCTAssertNotNil(failed.error)
        XCTAssertFalse(try FileManager.default.subpathsOfDirectory(atPath:root.path).contains { $0.hasPrefix("speech-") || $0.contains("/speech-") })
        let restored=VoicemailTranscription();await restored.load(memo,files:files,owner:owner)
        XCTAssertEqual(restored.transcript?.text,"请回电话。");XCTAssertFalse(restored.working)
    }
    func testCancelledSpeechDoesNotSaveTextAndRemovesTemporaryAudio() async throws {
        let root=folder();defer { try? FileManager.default.removeItem(at:root) }
        let files=VoicemailFiles(root:root),(item,wav)=fixture(),memo=try await commit(files,item:item,wav:wav)
        let started=XCTestExpectation(description:"recognition started")
        let speech=VoicemailTranscription { _,_ in
            started.fulfill();try await Task.sleep(for:.seconds(60));return .init(text:"cancelled",lowConfidence:false)
        }
        speech.start(memo,files:files,owner:owner)
        await fulfillment(of:[started],timeout:5);speech.cancel();await speech.wait()
        let cached=try await files.transcript(memo,owner:owner);XCTAssertNil(cached)
        XCTAssertFalse(speech.working);XCTAssertNil(speech.error)
        XCTAssertFalse(try FileManager.default.subpathsOfDirectory(atPath:root.path).contains { $0.hasPrefix("speech-") || $0.contains("/speech-") })
    }
    func testLoadRemovesCrashedSpeechChunksAndKeepsCurrentRecognitionAudio() async throws {
        let root=folder();defer { try? FileManager.default.removeItem(at:root) }
        let files=VoicemailFiles(root:root),(item,wav)=fixture(),memo=try await commit(files,item:item,wav:wav)
        let active=try await files.speechChunks(memo,owner:owner)
        let directory=try XCTUnwrap(active.first).deletingLastPathComponent()
        let orphan=directory.deletingLastPathComponent().appendingPathComponent("speech-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:orphan,withIntermediateDirectories:false)
        try Data([1,2]).write(to:orphan.appendingPathComponent("0.wav"))
        let restored=try await files.load(owner)
        XCTAssertEqual(restored.count,1)
        XCTAssertFalse(FileManager.default.fileExists(atPath:orphan.path))
        for url in active { XCTAssertTrue(FileManager.default.fileExists(atPath:url.path)) }
        await files.removeSpeechChunks(directory,owner:owner)
        XCTAssertFalse(FileManager.default.fileExists(atPath:directory.path))
    }
}
