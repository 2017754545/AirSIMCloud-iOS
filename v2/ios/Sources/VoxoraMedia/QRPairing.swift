import Foundation
import CryptoKit

public struct QRPublicOffer: Codable, Sendable {
    public struct Existing: Codable, Sendable {
        public let accountId, deviceId, keyId, proof: String
        enum CodingKeys: String, CodingKey {
            case accountId = "account_id", deviceId = "device_id", keyId = "key_id", proof
        }
    }
    public let v: Int
    public let offerId, gatewayId, gatewayPublicKey, pollHash, deviceName: String
    public let expiresAt, epoch: Int64
    public let existing: Existing?
    enum CodingKeys: String, CodingKey {
        case v, offerId = "offer_id", gatewayId = "gateway_id", gatewayPublicKey = "gateway_public_key"
        case pollHash = "poll_hash", deviceName = "device_name", expiresAt = "expires_at", epoch, existing
    }
}

/// The secret is received only from the physical QR and persisted only in the
/// endpoint's protected pending journal. publicOffer is safe for the relay.
public struct QRPairingOffer: Codable, Sendable, CustomStringConvertible {
    public static let prefix = "voxora-pair:v1:"
    public let publicOffer: QRPublicOffer
    private let secret: Data
    public var description: String { "Voxora QR offer (private bootstrap)" }
    public init(encoded: String, now: Int64) throws {
        guard encoded.hasPrefix(Self.prefix), encoded.utf8.count <= 5600 else { throw E2EError.invalidEnvelope }
        let bytes = try QRPairing.decodeURL(String(encoded.dropFirst(Self.prefix.count)))
        let fields = try QRPairing.readFields(bytes, count: 13)
        guard fields[0] == "voxora.qr.offer.v1" else { throw E2EError.invalidEnvelope }
        let existing: QRPublicOffer.Existing?
        if fields[9].isEmpty {
            guard fields[10...12].allSatisfy(\.isEmpty) else { throw E2EError.invalidContext }
            existing = nil
        } else {
            existing = .init(accountId: fields[9], deviceId: fields[10], keyId: fields[11], proof: fields[12])
        }
        publicOffer = .init(v: 1, offerId: fields[1], gatewayId: fields[2], gatewayPublicKey: fields[3],
            pollHash: fields[5], deviceName: fields[8], expiresAt: try QRPairing.integer(fields[6]),
            epoch: try QRPairing.integer(fields[7]), existing: existing)
        secret = try QRPairing.decodeURL(fields[4], size: 32)
        try validate(now: now)
    }
    public func validate(now: Int64) throws {
        let o = publicOffer
        guard o.v == 1, secret.count == 32, now > 0, o.expiresAt > now,
              o.expiresAt - now <= 300_000, o.expiresAt <= 9_007_199_254_740_991,
              o.epoch > 0, o.epoch <= 9_007_199_254_740_991,
              [o.gatewayId, o.deviceName].allSatisfy(E2EScope.validID), QRPairing.fingerprint(o.pollHash)
        else { throw E2EError.invalidContext }
        _ = try QRPairing.decodeURL(o.offerId, size: 16)
        _ = try P256.KeyAgreement.PublicKey(x963Representation: QRPairing.decodeBase64(o.gatewayPublicKey, size: 65))
        if let e = o.existing {
            guard [e.accountId, e.deviceId, e.keyId].allSatisfy(E2EScope.validID) else { throw E2EError.invalidContext }
            _ = try QRPairing.decodeURL(e.proof, size: 32)
        }
    }
    public func publicTranscript() throws -> Data {
        let o = publicOffer
        return try QRPairing.fields(["voxora.qr.offer.v1", o.offerId, o.gatewayId,
            QRPairing.fingerprint(try QRPairing.decodeBase64(o.gatewayPublicKey, size: 65)), o.pollHash,
            String(o.expiresAt), String(o.epoch), o.deviceName, o.existing?.accountId ?? "",
            o.existing?.deviceId ?? "", o.existing?.keyId ?? ""])
    }
    public func sameBootstrap(as other: Self) throws -> Bool {
        guard try publicTranscript() == other.publicTranscript(),
              publicOffer.existing?.proof == other.publicOffer.existing?.proof else { return false }
        let key = SymmetricKey(data: secret)
        let expected = HMAC<SHA256>.authenticationCode(for: secret, using: key)
        return HMAC<SHA256>.isValidAuthenticationCode(expected, authenticating: other.secret, using: key)
    }
    fileprivate func key(_ purpose: String, agreement: SharedSecret) throws -> SymmetricKey {
        var input = agreement.withUnsafeBytes { Data($0) }; input.append(secret)
        defer { input.resetBytes(in: 0..<input.count) }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: input),
            salt: Data(SHA256.hash(data: try publicTranscript())), info: Data(purpose.utf8), outputByteCount: 32)
    }
}

public struct QRPairingCapsule: Codable, Sendable {
    public let scope: E2EScope
    public let clientPublicKey, nonce, ciphertext: Data
    public init(scope: E2EScope, clientPublicKey: Data, nonce: Data, ciphertext: Data) {
        self.scope = scope; self.clientPublicKey = clientPublicKey; self.nonce = nonce; self.ciphertext = ciphertext
    }
}

public enum QRPairing {
    public static func fingerprint(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
    static func fingerprint(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
    public static func url(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func decodeURL(_ text: String, size: Int? = nil) throws -> Data {
        guard text.utf8.count <= 16384,
              text.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 })
        else { throw E2EError.invalidEnvelope }
        let base = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: base + String(repeating: "=", count: (4 - base.utf8.count % 4) % 4)),
              url(data) == text, size == nil || data.count == size else { throw E2EError.invalidEnvelope }
        return data
    }
    static func decodeBase64(_ text: String, size: Int) throws -> Data {
        guard text.utf8.count <= 16384, let data = Data(base64Encoded: text), data.count == size,
              data.base64EncodedString() == text else { throw E2EError.invalidEnvelope }
        return data
    }
    static func integer(_ text: String) throws -> Int64 {
        guard (1...16).contains(text.utf8.count), text.first != "0", text.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int64(text), value > 0, value <= 9_007_199_254_740_991 else { throw E2EError.invalidContext }
        return value
    }
    public static func fields(_ values: [String]) throws -> Data {
        var output = Data()
        for value in values {
            let data = Data(value.utf8)
            guard data.count <= 65535 else { throw E2EError.invalidEnvelope }
            output.append(UInt8(data.count >> 8)); output.append(UInt8(data.count & 255)); output.append(data)
        }
        return output
    }
    static func readFields(_ data: Data, count: Int) throws -> [String] {
        guard data.count <= 4096 else { throw E2EError.invalidEnvelope }
        let bytes = [UInt8](data); var index = 0; var result: [String] = []
        while index < bytes.count {
            guard result.count < count, index + 2 <= bytes.count else { throw E2EError.invalidEnvelope }
            let size = Int(bytes[index]) << 8 | Int(bytes[index + 1]); index += 2
            guard size <= bytes.count - index, let value = String(bytes: bytes[index..<(index + size)], encoding: .utf8)
            else { throw E2EError.invalidEnvelope }
            result.append(value); index += size
        }
        guard result.count == count else { throw E2EError.invalidEnvelope }
        return result
    }
    public static func aad(offer: QRPairingOffer, scope: E2EScope, clientPublicKey: Data) throws -> Data {
        let o = offer.publicOffer
        guard scope.gatewayID.utf8.elementsEqual(o.gatewayId.utf8) else { throw E2EError.untrustedPeer }
        if let e = o.existing {
            guard scope.accountID.utf8.elementsEqual(e.accountId.utf8), scope.deviceID.utf8.elementsEqual(e.deviceId.utf8)
            else { throw E2EError.untrustedPeer }
        }
        guard clientPublicKey.count == 65 else { throw E2EError.invalidContext }
        _ = try P256.KeyAgreement.PublicKey(x963Representation: clientPublicKey)
        guard fingerprint(clientPublicKey) != fingerprint(try decodeBase64(o.gatewayPublicKey, size: 65)) else { throw E2EError.untrustedPeer }
        return try offer.publicTranscript() + fields(["voxora.qr.capsule.v1", scope.accountID, scope.principalID,
            scope.deviceID, scope.gatewayID, fingerprint(clientPublicKey), "gateway"])
    }
    private static func key(offer: QRPairingOffer, clientPublicKey: Data, localPrivateKey: Data,
                            localRole: E2ERole, purpose: String) throws -> SymmetricKey {
        let local = try P256.KeyAgreement.PrivateKey(rawRepresentation: localPrivateKey)
        let gateway = try decodeBase64(offer.publicOffer.gatewayPublicKey, size: 65)
        let expected = localRole == .client ? clientPublicKey : gateway
        guard local.publicKey.x963Representation == expected else { throw E2EError.untrustedPeer }
        let peer = try P256.KeyAgreement.PublicKey(x963Representation: localRole == .client ? gateway : clientPublicKey)
        return try offer.key(purpose, agreement: local.sharedSecretFromKeyAgreement(with: peer))
    }
    public static func seal(_ plaintext: Data, offer: QRPairingOffer, scope: E2EScope,
                            clientPrivateKey: Data, nonce: Data? = nil, now: Int64) throws -> QRPairingCapsule {
        try offer.validate(now: now)
        guard (1...8192).contains(plaintext.count) else { throw E2EError.invalidEnvelope }
        let clientPublicKey = try P256.KeyAgreement.PrivateKey(rawRepresentation: clientPrivateKey).publicKey.x963Representation
        let iv = try nonce.map { try AES.GCM.Nonce(data: $0) } ?? AES.GCM.Nonce()
        let box = try AES.GCM.seal(plaintext, using: key(offer: offer, clientPublicKey: clientPublicKey,
            localPrivateKey: clientPrivateKey, localRole: .client, purpose: "voxora.qr.capsule.v1"), nonce: iv,
            authenticating: aad(offer: offer, scope: scope, clientPublicKey: clientPublicKey))
        return .init(scope: scope, clientPublicKey: clientPublicKey, nonce: Data(iv), ciphertext: box.ciphertext + box.tag)
    }
    public static func open(_ capsule: QRPairingCapsule, offer: QRPairingOffer, gatewayPrivateKey: Data, now: Int64) throws -> Data {
        try offer.validate(now: now)
        guard capsule.nonce.count == 12, (17...8208).contains(capsule.ciphertext.count) else { throw E2EError.invalidEnvelope }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: capsule.nonce),
            ciphertext: capsule.ciphertext.dropLast(16), tag: capsule.ciphertext.suffix(16))
        return try AES.GCM.open(box, using: key(offer: offer, clientPublicKey: capsule.clientPublicKey,
            localPrivateKey: gatewayPrivateKey, localRole: .gateway, purpose: "voxora.qr.capsule.v1"),
            authenticating: aad(offer: offer, scope: capsule.scope, clientPublicKey: capsule.clientPublicKey))
    }
    public static func confirmation(_ stage: String, capsule: QRPairingCapsule, offer: QRPairingOffer,
                                    localPrivateKey: Data, localRole: E2ERole) throws -> Data {
        guard ["gateway-staged", "client-persisted", "gateway-ready"].contains(stage), capsule.nonce.count == 12,
              (17...8208).contains(capsule.ciphertext.count) else { throw E2EError.invalidContext }
        let message = try fields(["voxora.qr.confirmation.v1", stage])
            + aad(offer: offer, scope: capsule.scope, clientPublicKey: capsule.clientPublicKey)
            + Data(SHA256.hash(data: capsule.nonce + capsule.ciphertext))
        let confirmationKey = try key(offer: offer, clientPublicKey: capsule.clientPublicKey,
            localPrivateKey: localPrivateKey, localRole: localRole, purpose: "voxora.qr.confirmation.v1")
        return Data(HMAC<SHA256>.authenticationCode(for: message, using: confirmationKey))
    }
    public static func verifyConfirmation(_ supplied: Data, stage: String, capsule: QRPairingCapsule, offer: QRPairingOffer,
                                          localPrivateKey: Data, localRole: E2ERole) throws {
        guard supplied.count == 32 else { throw E2EError.invalidEnvelope }
        let expected = try confirmation(stage, capsule: capsule, offer: offer, localPrivateKey: localPrivateKey, localRole: localRole)
        // Compare through an authenticated MAC operation, not Data/String equality.
        let compare = try key(offer: offer, clientPublicKey: capsule.clientPublicKey, localPrivateKey: localPrivateKey,
            localRole: localRole, purpose: "voxora.qr.confirmation.v1")
        let tag = HMAC<SHA256>.authenticationCode(for: expected, using: compare)
        guard HMAC<SHA256>.isValidAuthenticationCode(tag, authenticating: supplied, using: compare) else { throw E2EError.untrustedPeer }
    }
}
