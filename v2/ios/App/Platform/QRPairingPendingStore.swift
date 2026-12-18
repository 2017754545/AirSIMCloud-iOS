import Foundation
import CryptoKit
import Security
import VoxoraMedia

struct QRPairingPending: Codable, Sendable {
    enum Phase: String, Codable, Hashable, Sendable { case prepared, capsuleUploaded, clientPersisted }
    let scope: E2EScope
    let offer: QRPairingOffer
    let localPrivateKey: Data
    let createdAt: Int64
    var capsule: Data?
    var phase: Phase

    func matches(_ owner: SessionOwner) -> Bool {
        owner == SessionOwner(accountId: scope.accountID, principalId: scope.principalID, deviceId: scope.deviceID)
    }
    func validate(owner: SessionOwner) throws {
        guard matches(owner), createdAt > 0, createdAt <= 9_007_199_254_740_991,
              localPrivateKey.count == 32, scope.gatewayID.utf8.elementsEqual(offer.publicOffer.gatewayId.utf8)
        else { throw E2EError.untrustedPeer }
        // Expired authenticated journals may be read only for recovery. All
        // cryptographic exchange methods recheck the real current time.
        try offer.validate(now: createdAt)
        let key = try P256.KeyAgreement.PrivateKey(rawRepresentation: localPrivateKey)
        if let capsule {
            guard capsule.count <= 16384 else { throw E2EError.invalidEnvelope }
            let value = try JSONDecoder().decode(QRPairingCapsule.self, from: capsule)
            guard value.scope == scope, value.clientPublicKey == key.publicKey.x963Representation,
                  value.nonce.count == 12, (17...8208).contains(value.ciphertext.count) else { throw E2EError.untrustedPeer }
            _ = try QRPairing.aad(offer: offer, scope: scope, clientPublicKey: value.clientPublicKey)
        } else if phase != .prepared { throw E2EError.invalidContext }
    }
}

/// Not in the App Group: temporary QR secrets must not be shared with widgets
/// or the notification extension, synchronized, backed up or written to files.
@MainActor enum QRPairingPendingStore {
    private static let service = "com.voxora.ios.qr-pending.v1"
    static let maximumPending = 64
    private static func ownerService(_ owner: SessionOwner) throws -> String {
        _ = try E2EKeyVault.scope(owner: owner, gateway: "qr-owner")
        return service + "." + QRPairing.fingerprint(try QRPairing.fields([owner.accountId, owner.principalId, owner.deviceId]))
    }
    private static func query(owner: SessionOwner, gateway: String) throws -> [String: Any] {
        let scope = try E2EKeyVault.scope(owner: owner, gateway: gateway)
        let bytes = try QRPairing.fields([scope.accountID, scope.principalID, scope.deviceID, scope.gatewayID])
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: try ownerService(owner),
            kSecAttrSynchronizable as String: false, kSecAttrAccount as String: QRPairing.fingerprint(bytes)]
    }
    static func load(owner: SessionOwner, gateway: String) throws -> QRPairingPending? {
        var query = try query(owner: owner, gateway: gateway)
        query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data, bytes.count <= 65536 else { throw SessionVault.VaultError.unavailable }
        let pending = try JSONDecoder().decode(QRPairingPending.self, from: bytes)
        try pending.validate(owner: owner)
        guard pending.scope.gatewayID.utf8.elementsEqual(gateway.utf8) else { throw E2EError.untrustedPeer }
        return pending
    }
    static func save(_ pending: QRPairingPending, owner: SessionOwner) throws {
        try pending.validate(owner: owner)
        if let current = try load(owner: owner, gateway: pending.scope.gatewayID) {
            if current.offer.publicOffer.offerId == pending.offer.publicOffer.offerId {
                guard try current.offer.sameBootstrap(as: pending.offer), current.scope == pending.scope,
                      try P256.KeyAgreement.PrivateKey(rawRepresentation: current.localPrivateKey).publicKey.x963Representation
                        == P256.KeyAgreement.PrivateKey(rawRepresentation: pending.localPrivateKey).publicKey.x963Representation,
                      current.capsule == nil || current.capsule == pending.capsule else { throw E2EError.untrustedPeer }
                let ranks: [QRPairingPending.Phase: Int] = [.prepared: 0, .capsuleUploaded: 1, .clientPersisted: 2]
                guard ranks[pending.phase, default: -1] >= ranks[current.phase, default: 3] else { throw E2EError.untrustedPeer }
            } else {
                // A second window cannot replace an in-progress physical scan.
                guard current.offer.publicOffer.expiresAt <= pending.createdAt else { throw E2EError.untrustedPeer }
            }
        } else {
            // Bound abandoned physical scans without deleting a live exchange
            // or the completion-receipt recovery grace period. Endpoint trust
            // already persisted in E2EKeyVault is never removed here.
            let entries = try self.pending(for: owner)
            var retained = entries.count
            if retained >= maximumPending {
                for old in entries where old.offer.publicOffer.expiresAt + 300_000 <= pending.createdAt {
                    try clear(owner: owner, gateway: old.scope.gatewayID, offerID: old.offer.publicOffer.offerId)
                    retained -= 1
                }
            }
            guard retained < maximumPending else { throw E2EError.invalidContext }
        }
        let bytes = try JSONEncoder().encode(pending)
        guard bytes.count <= 65536 else { throw E2EError.invalidEnvelope }
        let query = try query(owner: owner, gateway: pending.scope.gatewayID)
        let values: [String: Any] = [kSecValueData as String: bytes,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw SessionVault.VaultError.unavailable }
        } else if status != errSecSuccess { throw SessionVault.VaultError.unavailable }
    }
    static func requireCurrent(_ pending: QRPairingPending, owner: SessionOwner) throws {
        guard let saved = try load(owner: owner, gateway: pending.scope.gatewayID),
              saved.offer.publicOffer.offerId == pending.offer.publicOffer.offerId,
              try saved.offer.sameBootstrap(as: pending.offer), saved.scope == pending.scope,
              saved.capsule == pending.capsule else { throw E2EError.untrustedPeer }
    }
    static func pending(for owner: SessionOwner) throws -> [QRPairingPending] {
        let lookup: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: try ownerService(owner), kSecAttrSynchronizable as String: false,
            kSecReturnData as String: true, kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?; let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let values = result as? [[String: Any]], values.count <= maximumPending else { throw SessionVault.VaultError.unavailable }
        return try values.compactMap { value in
            guard let bytes = value[kSecValueData as String] as? Data, bytes.count <= 65536 else { throw SessionVault.VaultError.unavailable }
            let pending = try JSONDecoder().decode(QRPairingPending.self, from: bytes)
            guard pending.matches(owner) else { throw E2EError.untrustedPeer }
            try pending.validate(owner: owner)
            let expected = try query(owner: owner, gateway: pending.scope.gatewayID)
            guard let actual = value[kSecAttrAccount as String] as? String,
                  let wanted = expected[kSecAttrAccount as String] as? String, actual == wanted
            else { throw E2EError.untrustedPeer }
            return pending
        }.sorted { $0.createdAt > $1.createdAt }
    }
    static func clear(owner: SessionOwner, gateway: String, offerID: String) throws {
        guard let current = try load(owner: owner, gateway: gateway) else { return }
        guard current.offer.publicOffer.offerId.utf8.elementsEqual(offerID.utf8) else { throw E2EError.untrustedPeer }
        let status = SecItemDelete(try query(owner: owner, gateway: gateway) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SessionVault.VaultError.unavailable }
    }
    static func eraseForDeletedAccount(_ owner: SessionOwner) throws {
        let lookup: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: try ownerService(owner), kSecAttrSynchronizable as String: false,
            kSecReturnData as String: true, kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
        var result: CFTypeRef?; let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound { return }
        guard status == errSecSuccess, let values = result as? [[String: Any]] else { throw SessionVault.VaultError.unavailable }
        for item in values {
            guard let bytes = item[kSecValueData as String] as? Data, bytes.count <= 65536,
                  let pending = try? JSONDecoder().decode(QRPairingPending.self, from: bytes), pending.matches(owner) else { continue }
            try clear(owner: owner, gateway: pending.scope.gatewayID, offerID: pending.offer.publicOffer.offerId)
        }
    }
}
