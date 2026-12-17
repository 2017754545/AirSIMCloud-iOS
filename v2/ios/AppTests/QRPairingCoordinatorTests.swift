import XCTest
import CryptoKit
import Synchronization
import VoxoraMedia
@testable import VoxoraCloudV2

private final class QRTestRelay: @unchecked Sendable {
    struct State { var capsule: QRPairingCapsule?; var digest: String?; var clientMAC: String?; var calls = 0 }
    let state=Mutex(State())
    let owner: SessionOwner
    let gateway="qr-fixture-"+UUID().uuidString
    let privateKey=P256.KeyAgreement.PrivateKey().rawRepresentation
    let expires=Int64(Date().timeIntervalSince1970*1000)+300000
    let offerID=QRPairing.url(Data(UUID().uuidString.utf8).prefix(16))
    let secret=Data(repeating:42,count:32)
    var mismatch=false
    init(owner: SessionOwner){self.owner=owner}
    func encoded(existingAccount: String? = nil) throws -> String {
        let publicKey=try P256.KeyAgreement.PrivateKey(rawRepresentation:privateKey).publicKey.x963Representation
        return try QRPairingOffer.prefix+QRPairing.url(QRPairing.fields(["voxora.qr.offer.v1",offerID,gateway,publicKey.base64EncodedString(),
            QRPairing.url(secret),String(repeating:"7",count:64),String(expires),"1","Fixture Android",
            existingAccount ?? "",existingAccount == nil ? "" : owner.deviceId,existingAccount == nil ? "" : "key",existingAccount == nil ? "" : QRPairing.url(Data(repeating:0,count:32))]))
    }
    func respond(_ request: URLRequest) -> SessionStubProtocol.Reply {
        state.withLock{$0.calls += 1}
        do {
            let offer=try QRPairingOffer(encoded:encoded(),now:expires-300000)
            let path=request.url?.path ?? ""
            let rawBody=SessionStubProtocol.body(request)
            let body=rawBody.isEmpty ? [:] : try JSONSerialization.jsonObject(with:rawBody) as? [String:Any] ?? [:]
            var reply:[String:Any]=["offer_id":offerID,"gateway_id":gateway,"expires_at":expires]
            if path.hasSuffix("/qr/prepare") {
                reply["state"]="prepared"
                var origin=try XCTUnwrap(URLComponents(url:CloudAPI.baseURL,resolvingAgainstBaseURL:false));origin.path=""
                reply["configuration"]=["base_url":try XCTUnwrap(origin.url?.absoluteString),
                    "account_id":mismatch ? "different-tenant" : owner.accountId,"principal_id":owner.principalId,"device_id":owner.deviceId,
                    "gateway_id":gateway,"key_id":"fixture-http-key","signing_key":QRPairing.url(Data(repeating:9,count:32))]
            } else if path.hasSuffix("/qr/capsule") {
                let raw=try QRPairing.decodeURL(try XCTUnwrap(body["capsule"] as? String))
                let capsule=try JSONDecoder().decode(QRPairingCapsule.self,from:raw)
                _ = try QRPairing.open(capsule,offer:offer,gatewayPrivateKey:privateKey,now:expires-300000)
                state.withLock{$0.capsule=capsule;$0.digest=QRPairing.fingerprint(raw)}
                reply["state"]="staged"
            } else if path.hasSuffix("/qr/advance") {
                let saved=state.withLock{$0};let capsule=try XCTUnwrap(saved.capsule)
                let stage=try XCTUnwrap(body["stage"] as? String),mac=try QRPairing.decodeURL(try XCTUnwrap(body["mac"] as? String),size:32)
                XCTAssertEqual(body["capsule_digest"] as? String,saved.digest)
                try QRPairing.verifyConfirmation(mac,stage:stage == "complete" ? "gateway-ready" : "client-persisted",capsule:capsule,offer:offer,localPrivateKey:privateKey,localRole:.gateway)
                if stage == "client-persisted" {state.withLock{$0.clientMAC=QRPairing.url(mac)};reply["state"]="ready"}
                else {reply["state"]="completed"}
            } else {
                return .init(status:200,body:Data(#"{"gateways":[],"calls":[],"messages":[],"events":[]}"#.utf8))
            }
            let saved=state.withLock{$0}
            if let capsule=saved.capsule {
                reply["capsule_digest"]=saved.digest
                reply["staged_mac"]=try QRPairing.url(QRPairing.confirmation("gateway-staged",capsule:capsule,offer:offer,localPrivateKey:privateKey,localRole:.gateway))
                if let client=saved.clientMAC {
                    reply["client_mac"]=client
                    reply["ready_mac"]=try QRPairing.url(QRPairing.confirmation("gateway-ready",capsule:capsule,offer:offer,localPrivateKey:privateKey,localRole:.gateway))
                }
            }
            return .init(status:200,body:try JSONSerialization.data(withJSONObject:reply))
        }catch {XCTFail("Offline QR relay fixture failed: \(type(of:error))");return .init(status:500,body:Data("{}".utf8))}
    }
}

@MainActor final class QRPairingCoordinatorTests: XCTestCase {
    private func fixture() throws -> (CloudStore,QRTestRelay,String) {
        let run=UUID().uuidString,owner=SessionOwner(accountId:"qr-test-"+run,principalId:"member",deviceId:"iphone")
        let relay=QRTestRelay(owner:owner)
        SessionStubProtocol.install(run){relay.respond($0)}
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[SessionStubProtocol.self];config.httpAdditionalHeaders=["x-voxora-unit-test":run]
        let session=CloudSessionCoordinator(persist:{_ in},erase:{})
        let store=CloudStore(loadSession:false,sessionCoordinator:session,configuration:config)
        try session.acceptLogin(.init(accessToken:"fixture-token",session:.init(sessionId:"s",accountId:owner.accountId,principalId:owner.principalId,deviceId:owner.deviceId,absoluteExpiresAt:Date().timeIntervalSince1970*1000+3600000),localSessionId:"fixture-login"))
        return (store,relay,run)
    }
    private func wait(_ coordinator: QRPairingCoordinator) async throws {
        for _ in 0..<300 {if !coordinator.busy{return};try await Task.sleep(for:.milliseconds(10))}
        XCTFail("Offline QR workflow did not finish")
    }
    private func cleanup(_ relay: QRTestRelay,_ run: String) throws {
        SessionStubProtocol.remove(run);try QRPairingPendingStore.eraseForDeletedAccount(relay.owner);try E2EKeyVault.eraseForDeletedAccount(relay.owner)
    }
    func testAuthenticatedTwoEndpointWorkflowSavesOwnKeyAndClearsPendingWithoutAccountRelogin() async throws {
        let (store,relay,run)=try fixture();defer{try? cleanup(relay,run)}
        let identity=store.credentials?.identity,coordinator=QRPairingCoordinator()
        coordinator.start(scanned:try relay.encoded(),store:store);try await wait(coordinator)
        XCTAssertEqual(coordinator.stage,.completed);XCTAssertNil(coordinator.errorMessage);XCTAssertEqual(store.credentials?.identity,identity)
        let record=try XCTUnwrap(E2EKeyVault.load(owner:relay.owner,gateway:relay.gateway))
        XCTAssertEqual(record.scope.accountID,relay.owner.accountId);XCTAssertEqual(record.epoch,1)
        XCTAssertEqual(record.peerKeyID,QRPairing.fingerprint(try P256.KeyAgreement.PrivateKey(rawRepresentation:relay.privateKey).publicKey.x963Representation))
        XCTAssertNil(try QRPairingPendingStore.load(owner:relay.owner,gateway:relay.gateway))
    }
    func testDifferentTenantInPhysicalQRIsRejectedBeforeAnyNetworkOrKeyWrite() async throws {
        let (store,relay,run)=try fixture();defer{try? cleanup(relay,run)}
        let coordinator=QRPairingCoordinator();coordinator.start(scanned:try relay.encoded(existingAccount:"different-tenant"),store:store);try await wait(coordinator)
        XCTAssertEqual(coordinator.stage,.failed);XCTAssertEqual(relay.state.withLock{$0.calls},0)
        XCTAssertNil(try E2EKeyVault.load(owner:relay.owner,gateway:relay.gateway));XCTAssertNil(try QRPairingPendingStore.load(owner:relay.owner,gateway:relay.gateway))
    }
    func testDifferentTenantFromRelayCannotInstallTrustAndStopCancelsQueuedScan() async throws {
        let (store,relay,run)=try fixture();defer{try? cleanup(relay,run)};relay.mismatch=true
        let coordinator=QRPairingCoordinator();coordinator.start(scanned:try relay.encoded(),store:store);try await wait(coordinator)
        XCTAssertEqual(coordinator.stage,.failed);XCTAssertNil(try E2EKeyVault.load(owner:relay.owner,gateway:relay.gateway))
        XCTAssertFalse(coordinator.errorMessage?.contains("voxora.bg5ipl.top") ?? true)
        let calls=relay.state.withLock{$0.calls}
        coordinator.start(scanned:try relay.encoded(),store:store);coordinator.stop();await Task.yield()
        XCTAssertEqual(coordinator.stage,.idle);XCTAssertEqual(relay.state.withLock{$0.calls},calls)
    }
    func testPendingKeychainRejectsLiveReplacementKeyChangesRollbackAndAnotherTenant() throws {
        let (_,relay,run)=try fixture();defer{try? cleanup(relay,run)}
        let offer=try QRPairingOffer(encoded:relay.encoded(),now:relay.expires-300000)
        let scope=try E2EScope(accountID:relay.owner.accountId,principalID:relay.owner.principalId,deviceID:relay.owner.deviceId,gatewayID:relay.gateway)
        let local=P256.KeyAgreement.PrivateKey().rawRepresentation
        var pending=QRPairingPending(scope:scope,offer:offer,localPrivateKey:local,createdAt:relay.expires-300000,capsule:nil,phase:.prepared)
        try QRPairingPendingStore.save(pending,owner:relay.owner)
        let changed=QRPairingPending(scope:scope,offer:offer,localPrivateKey:P256.KeyAgreement.PrivateKey().rawRepresentation,createdAt:pending.createdAt,capsule:nil,phase:.prepared)
        XCTAssertThrowsError(try QRPairingPendingStore.save(changed,owner:relay.owner))
        let another=SessionOwner(accountId:"other-tenant",principalId:relay.owner.principalId,deviceId:relay.owner.deviceId)
        XCTAssertNil(try QRPairingPendingStore.load(owner:another,gateway:relay.gateway))
        XCTAssertThrowsError(try QRPairingPendingStore.save(pending,owner:another))
        let capsule=try QRPairing.seal(Data("fixture".utf8),offer:offer,scope:scope,clientPrivateKey:local,now:pending.createdAt)
        pending.capsule=try JSONEncoder().encode(capsule);pending.phase = .capsuleUploaded
        try QRPairingPendingStore.save(pending,owner:relay.owner)
        pending.phase = .prepared
        XCTAssertThrowsError(try QRPairingPendingStore.save(pending,owner:relay.owner))
        XCTAssertThrowsError(try QRPairingPendingStore.clear(owner:relay.owner,gateway:relay.gateway,offerID:"different-offer"))
        XCTAssertEqual(try QRPairingPendingStore.load(owner:relay.owner,gateway:relay.gateway)?.phase,.capsuleUploaded)
    }
    private func pendingFixture(owner: SessionOwner, gateway: String, expires: Int64, local: Data, peer: Data) throws -> QRPairingPending {
        let publicKey = try P256.KeyAgreement.PrivateKey(rawRepresentation: peer).publicKey.x963Representation
        let encoded = try QRPairingOffer.prefix + QRPairing.url(QRPairing.fields([
            "voxora.qr.offer.v1", QRPairing.url(Data(UUID().uuidString.utf8).prefix(16)), gateway,
            publicKey.base64EncodedString(), QRPairing.url(Data(repeating: 42, count: 32)), String(repeating: "7", count: 64),
            String(expires), "1", "Fixture Android", "", "", "", ""]))
        let createdAt = expires - 300_000
        let offer = try QRPairingOffer(encoded: encoded, now: createdAt)
        return QRPairingPending(scope: try E2EScope(accountID: owner.accountId, principalID: owner.principalId,
            deviceID: owner.deviceId, gatewayID: gateway), offer: offer, localPrivateKey: local,
            createdAt: createdAt, capsule: nil, phase: .prepared)
    }
    func testPendingCapacityRejectsExtraLiveScanButPermitsRetryAndAnotherTenant() throws {
        let (_, relay, run) = try fixture(); defer { try? cleanup(relay, run) }
        let local = P256.KeyAgreement.PrivateKey().rawRepresentation, now = relay.expires - 300_000
        var first: QRPairingPending?
        for index in 0..<QRPairingPendingStore.maximumPending {
            let pending = try pendingFixture(owner: relay.owner, gateway: "capacity-\(index)", expires: now + 300_000, local: local, peer: relay.privateKey)
            try QRPairingPendingStore.save(pending, owner: relay.owner)
            if first == nil { first = pending }
        }
        let extra = try pendingFixture(owner: relay.owner, gateway: "extra", expires: now + 300_000, local: local, peer: relay.privateKey)
        XCTAssertThrowsError(try QRPairingPendingStore.save(extra, owner: relay.owner))
        try QRPairingPendingStore.save(XCTUnwrap(first), owner: relay.owner)
        XCTAssertEqual(try QRPairingPendingStore.pending(for: relay.owner).count, QRPairingPendingStore.maximumPending)
        let other = SessionOwner(accountId: "qr-other-" + UUID().uuidString, principalId: "member", deviceId: "iphone")
        defer { try? QRPairingPendingStore.eraseForDeletedAccount(other) }
        let independent = try pendingFixture(owner: other, gateway: "extra", expires: now + 300_000, local: local, peer: relay.privateKey)
        try QRPairingPendingStore.save(independent, owner: other)
        XCTAssertEqual(try QRPairingPendingStore.pending(for: other).count, 1)
    }
    func testPendingCapacityPrunesOnlyExpiredScansAfterReceiptGrace() throws {
        let (_, relay, run) = try fixture(); defer { try? cleanup(relay, run) }
        let local = P256.KeyAgreement.PrivateKey().rawRepresentation, now = relay.expires - 300_000
        for index in 0..<QRPairingPendingStore.maximumPending {
            let expires = index == 0 ? now + 300_000 : index == 1 ? now - 1_000 : now - 600_000
            let pending = try pendingFixture(owner: relay.owner, gateway: "expiry-\(index)", expires: expires, local: local, peer: relay.privateKey)
            try QRPairingPendingStore.save(pending, owner: relay.owner)
        }
        let extra = try pendingFixture(owner: relay.owner, gateway: "extra", expires: now + 300_000, local: local, peer: relay.privateKey)
        try QRPairingPendingStore.save(extra, owner: relay.owner)
        XCTAssertEqual(try QRPairingPendingStore.pending(for: relay.owner).count, 3)
        XCTAssertNotNil(try QRPairingPendingStore.load(owner: relay.owner, gateway: "expiry-0"))
        XCTAssertNotNil(try QRPairingPendingStore.load(owner: relay.owner, gateway: "expiry-1"))
        XCTAssertNil(try QRPairingPendingStore.load(owner: relay.owner, gateway: "expiry-2"))
    }
}
