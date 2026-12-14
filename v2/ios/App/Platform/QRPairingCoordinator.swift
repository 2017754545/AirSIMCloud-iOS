import Foundation
import Observation
import CryptoKit
import AirSIMMedia

struct QRGatewayAuthority: Codable, Sendable {
    let baseUrl, accountId, principalId, deviceId, gatewayId, keyId, signingKey: String
    func validate(owner: SessionOwner, gateway: String) throws {
        guard let url = URLComponents(string: baseUrl), url.scheme == "https", url.host == CloudAPI.baseURL.host,
              (url.port ?? 443) == (CloudAPI.baseURL.port ?? 443), url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, url.path.isEmpty,
              owner == SessionOwner(accountId: accountId, principalId: principalId, deviceId: deviceId),
              gatewayId.utf8.elementsEqual(gateway.utf8), !keyId.isEmpty, keyId.utf8.count <= 128,
              !keyId.unicodeScalars.contains(where: { $0.value < 32 || (127...159).contains($0.value) })
        else { throw E2EError.untrustedPeer }
        _ = try QRPairing.decodeURL(signingKey, size: 32)
    }
}
private struct QRBootstrapPayload: Codable, Sendable {
    let version: Int
    let scope: E2EScope
    let clientPublicKey: Data
    let configuration: QRGatewayAuthority
}
struct QRPairingReply: Decodable, Sendable {
    enum State: String, Decodable, Sendable { case prepared, capsule, staged, clientPersisted = "client_persisted", ready, completed, cancelled }
    let offerId, gatewayId: String
    let state: State
    let expiresAt: Int64
    let capsuleDigest, stagedMac, clientMac, readyMac: String?
    let configuration: QRGatewayAuthority?
}
private struct QRPrepareBody: Encodable, Sendable { let offer: QRPublicOffer }

@Observable @MainActor final class QRPairingCoordinator {
    enum Stage: Equatable { case idle, preparing, waitingGateway, saving, completing, completed, failed }
    private(set) var stage = Stage.idle
    private(set) var errorMessage: String?
    private var task: Task<Void, Never>?
    private var lease = UUID()
    var busy: Bool { [.preparing, .waitingGateway, .saving, .completing].contains(stage) }
    var stageText: String {
        switch stage {
        case .idle: "扫描安卓网关的配对二维码"
        case .preparing: "正在验证网关"
        case .waitingGateway: "正在安全配置，请保持安卓配对页面打开"
        case .saving: "正在保存安全配置"
        case .completing: "正在确认设备已就绪"
        case .completed: "网关已添加，加密配置已完成"
        case .failed: "配对未完成"
        }
    }
    func stop() { lease = UUID(); task?.cancel(); task = nil; if busy { stage = .idle } }
    func resetForScan() { stop(); stage = .idle; errorMessage = nil }
    #if DEBUG
    func useScreenshotState(_ name: String, store: CloudStore) {
        guard store.previewMode else { return }; stop(); errorMessage = nil
        switch name {
        case "waiting": stage = .waitingGateway
        case "saving": stage = .saving
        case "completed": stage = .completed
        case "error": stage = .failed; errorMessage = "配对未完成，请刷新安卓二维码后重新扫描。"
        default: stage = .idle
        }
    }
    #endif
    private func check(_ store: CloudStore, auth: SessionCredentials, lease: UUID) throws {
        guard !Task.isCancelled, self.lease == lease, let current = store.credentials,
              current.identity.utf8.elementsEqual(auth.identity.utf8), current.owner == auth.owner
        else { throw CloudSessionError.sessionChanged }
    }
    func start(scanned: String, store: CloudStore) {
        guard !busy, !store.previewMode, let auth = store.credentials else { return }
        stop(); let lease = self.lease; stage = .preparing; errorMessage = nil
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let offer = try QRPairingOffer(encoded: scanned, now: self.now)
                let scope = try E2EKeyVault.scope(owner: auth.owner, gateway: offer.publicOffer.gatewayId)
                // Bind before touching the network or replacing any saved state.
                if let existing = offer.publicOffer.existing {
                    guard existing.accountId.utf8.elementsEqual(scope.accountID.utf8),
                          existing.deviceId.utf8.elementsEqual(scope.deviceID.utf8) else { throw E2EError.untrustedPeer }
                }
                try self.check(store, auth: auth, lease: lease)
                var pending: QRPairingPending
                if let saved = try QRPairingPendingStore.load(owner: auth.owner, gateway: scope.gatewayID),
                   saved.offer.publicOffer.offerId == offer.publicOffer.offerId {
                    guard try saved.offer.sameBootstrap(as: offer) else { throw E2EError.untrustedPeer }
                    pending = saved
                } else {
                    let gatewayKey = try self.gatewayPublic(offer)
                    let previous = try E2EKeyVault.load(owner: auth.owner, gateway: scope.gatewayID)
                    let local: Data
                    if let previous {
                        guard offer.publicOffer.epoch >= previous.epoch else { throw E2EError.untrustedPeer }
                        if offer.publicOffer.epoch == previous.epoch {
                            guard previous.peerKeyID == QRPairing.fingerprint(gatewayKey) else { throw E2EError.untrustedPeer }
                            local = previous.privateKey
                        } else { local = P256.KeyAgreement.PrivateKey().rawRepresentation }
                    } else { local = P256.KeyAgreement.PrivateKey().rawRepresentation }
                    pending = .init(scope: scope, offer: offer, localPrivateKey: local, createdAt: self.now,
                        capsule: nil, phase: .prepared)
                    try QRPairingPendingStore.save(pending, owner: auth.owner)
                }
                try await self.run(pending, store: store, auth: auth, lease: lease)
            } catch { self.failed(error, store: store, auth: auth, lease: lease) }
        }
    }
    func resume(gateway: String, store: CloudStore) {
        guard !busy, !store.previewMode, let auth = store.credentials else { return }
        stop(); let lease = self.lease; stage = .preparing; errorMessage = nil
        task = Task { [weak self] in
            guard let self else { return }
            do {
                guard let pending = try QRPairingPendingStore.load(owner: auth.owner, gateway: gateway) else { throw E2EError.invalidContext }
                try await self.run(pending, store: store, auth: auth, lease: lease)
            } catch { self.failed(error, store: store, auth: auth, lease: lease) }
        }
    }
    private var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
    private func gatewayPublic(_ offer: QRPairingOffer) throws -> Data {
        guard let bytes = Data(base64Encoded: offer.publicOffer.gatewayPublicKey), bytes.count == 65 else { throw E2EError.invalidEnvelope }
        _ = try P256.KeyAgreement.PublicKey(x963Representation: bytes); return bytes
    }
    private func verify(_ reply: QRPairingReply, pending: QRPairingPending, digest: String? = nil) throws {
        guard reply.offerId == pending.offer.publicOffer.offerId,
              reply.gatewayId.utf8.elementsEqual(pending.scope.gatewayID.utf8),
              reply.expiresAt == pending.offer.publicOffer.expiresAt, reply.state != .cancelled
        else { throw E2EError.untrustedPeer }
        if let digest { guard reply.capsuleDigest == digest else { throw E2EError.untrustedPeer } }
    }
    private func persistTrust(_ pending: QRPairingPending, owner: SessionOwner) throws {
        let local = try P256.KeyAgreement.PrivateKey(rawRepresentation: pending.localPrivateKey)
        let peer = try gatewayPublic(pending.offer)
        let record = try E2ETrustRecord(scope: pending.scope, localRole: .client,
            privateKey: pending.localPrivateKey, peerPublicKey: peer,
            localKeyID: QRPairing.fingerprint(local.publicKey.x963Representation), peerKeyID: QRPairing.fingerprint(peer), epoch: pending.offer.publicOffer.epoch)
        try E2EKeyVault.save(record, owner: owner, gateways: [pending.scope.gatewayID])
    }
    private func run(_ original: QRPairingPending, store: CloudStore, auth: SessionCredentials, lease: UUID) async throws {
        var pending = original; try pending.validate(owner: auth.owner)
        try check(store, auth: auth, lease: lease)
        try QRPairingPendingStore.requireCurrent(pending, owner: auth.owner)
        if pending.capsule == nil {
            try pending.offer.validate(now: now)
            let prepared = try await store.api.post(QRPairingReply.self, path: "gateways/qr/prepare", body: QRPrepareBody(offer: pending.offer.publicOffer), auth: auth)
            try check(store, auth: auth, lease: lease); try verify(prepared, pending: pending)
            guard let configuration = prepared.configuration else { throw CloudError.invalidResponse }
            try configuration.validate(owner: auth.owner, gateway: pending.scope.gatewayID)
            let publicKey = try P256.KeyAgreement.PrivateKey(rawRepresentation: pending.localPrivateKey).publicKey.x963Representation
            let plaintext = try JSONEncoder().encode(QRBootstrapPayload(version: 1, scope: pending.scope,
                clientPublicKey: publicKey, configuration: configuration))
            let capsule = try QRPairing.seal(plaintext, offer: pending.offer, scope: pending.scope, clientPrivateKey: pending.localPrivateKey, now: now)
            pending.capsule = try JSONEncoder().encode(capsule)
            try QRPairingPendingStore.save(pending, owner: auth.owner)
        }
        guard let encoded = pending.capsule else { throw E2EError.invalidEnvelope }
        let capsule = try JSONDecoder().decode(QRPairingCapsule.self, from: encoded)
        let digest = QRPairing.fingerprint(encoded), offerId = pending.offer.publicOffer.offerId
        var reply: QRPairingReply
        if now < pending.offer.publicOffer.expiresAt {
            reply = try await store.api.post(QRPairingReply.self, path: "gateways/qr/capsule", body: ["offer_id": offerId, "capsule": QRPairing.url(encoded)], auth: auth)
            try check(store, auth: auth, lease: lease); try verify(reply, pending: pending, digest: digest)
            pending.phase = pending.phase == .clientPersisted ? .clientPersisted : .capsuleUploaded
            try QRPairingPendingStore.save(pending, owner: auth.owner)
        } else {
            reply = try await store.api.post(QRPairingReply.self, path: "gateways/qr/status", body: ["offer_id": offerId], auth: auth)
            try check(store, auth: auth, lease: lease); try verify(reply, pending: pending, digest: digest)
            guard reply.state == .completed else { throw E2EError.expired }
        }
        while true {
            try check(store, auth: auth, lease: lease); try verify(reply, pending: pending, digest: digest)
            try QRPairingPendingStore.requireCurrent(pending, owner: auth.owner)
            guard now < pending.offer.publicOffer.expiresAt || reply.state == .completed else { throw E2EError.expired }
            if [.staged, .clientPersisted, .ready, .completed].contains(reply.state) {
                guard let mac = reply.stagedMac else { throw E2EError.untrustedPeer }
                try QRPairing.verifyConfirmation(QRPairing.decodeURL(mac, size: 32), stage: "gateway-staged", capsule: capsule, offer: pending.offer,
                    localPrivateKey: pending.localPrivateKey, localRole: .client)
                if pending.phase != .clientPersisted {
                    stage = .saving; try persistTrust(pending, owner: auth.owner)
                    pending.phase = .clientPersisted; try QRPairingPendingStore.save(pending, owner: auth.owner)
                } else {
                    guard let current = try E2EKeyVault.load(owner: auth.owner, gateway: pending.scope.gatewayID),
                          current.localKeyID == QRPairing.fingerprint(capsule.clientPublicKey),
                          current.peerKeyID == QRPairing.fingerprint(try gatewayPublic(pending.offer)),
                          current.epoch == pending.offer.publicOffer.epoch else { throw E2EError.untrustedPeer }
                }
                if reply.state == .staged {
                    let mac = try QRPairing.confirmation("client-persisted", capsule: capsule, offer: pending.offer,
                        localPrivateKey: pending.localPrivateKey, localRole: .client)
                    reply = try await store.api.post(QRPairingReply.self, path: "gateways/qr/advance",
                        body: ["offer_id": offerId, "stage": "client-persisted", "mac": QRPairing.url(mac), "capsule_digest": digest], auth: auth)
                    try check(store, auth: auth, lease: lease)
                    guard [.clientPersisted, .ready, .completed].contains(reply.state) else { throw CloudError.invalidResponse }
                    continue
                }
                guard let clientMac = reply.clientMac else { throw E2EError.untrustedPeer }
                try QRPairing.verifyConfirmation(QRPairing.decodeURL(clientMac, size: 32), stage: "client-persisted", capsule: capsule, offer: pending.offer,
                    localPrivateKey: pending.localPrivateKey, localRole: .client)
                if [.ready, .completed].contains(reply.state) {
                    guard let ready = reply.readyMac else { throw E2EError.untrustedPeer }
                    try QRPairing.verifyConfirmation(QRPairing.decodeURL(ready, size: 32), stage: "gateway-ready", capsule: capsule, offer: pending.offer,
                        localPrivateKey: pending.localPrivateKey, localRole: .client)
                    if reply.state == .ready {
                        stage = .completing
                        reply = try await store.api.post(QRPairingReply.self, path: "gateways/qr/advance",
                            body: ["offer_id": offerId, "stage": "complete", "mac": ready, "capsule_digest": digest], auth: auth)
                        try check(store, auth: auth, lease: lease)
                        guard reply.state == .completed else { throw CloudError.invalidResponse }
                        continue
                    }
                    try QRPairingPendingStore.clear(owner: auth.owner, gateway: pending.scope.gatewayID, offerID: offerId)
                    stage = .completed; task = nil
                    _ = await store.refresh(); return
                }
            }
            guard now < pending.offer.publicOffer.expiresAt else { throw E2EError.expired }
            stage = .waitingGateway
            try await Task.sleep(for: .seconds(1.5))
            try check(store, auth: auth, lease: lease)
            reply = try await store.api.post(QRPairingReply.self, path: "gateways/qr/status", body: ["offer_id": offerId], auth: auth)
        }
    }
    private func failed(_ error: Error, store: CloudStore, auth: SessionCredentials, lease: UUID) {
        guard self.lease == lease, !Task.isCancelled, store.credentials?.owner == auth.owner,
              store.credentials?.identity.utf8.elementsEqual(auth.identity.utf8) == true else { return }
        stage = .failed; task = nil
        if let cloud = error as? CloudError {
            errorMessage = cloud.code == "gateway_busy" ? "请结束安卓当前通话后重新配对。" : cloud.userFacingDescription
        } else if error is E2EError {
            errorMessage = "配对验证未完成。请保持安卓配对页面打开；二维码过期时刷新后重新扫描。"
        } else { errorMessage = error.userFacingDescription }
    }
}
