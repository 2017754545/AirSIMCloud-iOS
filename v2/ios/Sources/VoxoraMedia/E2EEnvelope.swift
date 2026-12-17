import Foundation
import CryptoKit

public enum E2EError: Error, Equatable {
    case invalidContext, untrustedPeer, expired, invalidEnvelope
}

public struct E2EScope: Equatable, Codable, Sendable {
    public let accountID, principalID, deviceID, gatewayID: String
    public init(accountID: String, principalID: String, deviceID: String, gatewayID: String) throws {
        guard [accountID, principalID, deviceID, gatewayID].allSatisfy(Self.validID) else { throw E2EError.invalidContext }
        self.accountID = accountID; self.principalID = principalID
        self.deviceID = deviceID; self.gatewayID = gatewayID
    }
    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128 && !value.unicodeScalars.contains {
            $0.value < 32 || (127...159).contains($0.value)
        }
    }
    public static func == (left: Self, right: Self) -> Bool {
        // Swift String equality folds canonically equivalent Unicode. Routing
        // identifiers and database tenant keys require exact UTF-8 bytes.
        zip([left.accountID,left.principalID,left.deviceID,left.gatewayID],
            [right.accountID,right.principalID,right.deviceID,right.gatewayID])
            .allSatisfy { pair in pair.0.utf8.elementsEqual(pair.1.utf8) }
    }
}

public enum E2EPurpose: String, Codable, Sendable {
    case mediaKey = "media-key", sms = "sms", voicemailKey = "voicemail-key"
    var maximumLifetime: Int64 { self == .sms ? 7 * 86400_000 : 3600_000 }
    var maximumBytes: Int { self == .sms ? 32768 : 32 }
}
public enum E2ERole: String, Codable, Sendable {
    case client, gateway
    var opposite: Self { self == .client ? .gateway : .client }
}

/// The scope is taken from the active local login, never from an envelope supplied
/// by the relay. Every routing field is authenticated by the HPKE key schedule.
public struct E2EContext: Codable, Sendable {
    public let scope: E2EScope
    public let purpose: E2EPurpose
    public let senderRole: E2ERole
    public let lineID, operationID, instanceID: String
    public let senderKeyID, recipientKeyID: String
    public let generation, expiresAt: Int64
    public init(scope: E2EScope, purpose: E2EPurpose, senderRole: E2ERole,
                lineID: String, operationID: String, instanceID: String, generation: Int64,
                senderKeyID: String, recipientKeyID: String, expiresAt: Int64) throws {
        func fingerprint(_ value: String) -> Bool {
            value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard [lineID, operationID, instanceID].allSatisfy(E2EScope.validID), generation > 0,
              generation <= 9_007_199_254_740_991, expiresAt > 0, expiresAt <= 9_007_199_254_740_991,
              fingerprint(senderKeyID), fingerprint(recipientKeyID), senderKeyID != recipientKeyID else { throw E2EError.invalidContext }
        self.scope = scope; self.purpose = purpose; self.senderRole = senderRole
        self.lineID = lineID; self.operationID = operationID; self.instanceID = instanceID
        self.generation = generation; self.expiresAt = expiresAt
        self.senderKeyID = senderKeyID; self.recipientKeyID = recipientKeyID
    }
    func validate(now: Int64) throws {
        // Decoding must enforce the same constraints as the public initializer.
        _ = try E2EScope(accountID:scope.accountID,principalID:scope.principalID,deviceID:scope.deviceID,gatewayID:scope.gatewayID)
        _ = try E2EContext(scope:scope,purpose:purpose,senderRole:senderRole,lineID:lineID,operationID:operationID,
            instanceID:instanceID,generation:generation,senderKeyID:senderKeyID,recipientKeyID:recipientKeyID,expiresAt:expiresAt)
        guard now > 0, expiresAt > now, expiresAt - now <= purpose.maximumLifetime else { throw E2EError.expired }
    }
    /// UTF-8 fields, each with an unsigned 16-bit big-endian byte length.
    /// Numeric fields are canonical decimal integers. No JSON/Unicode escaping.
    public var authenticatedData: Data {
        let fields = ["voxora.e2ee.v1", purpose.rawValue, scope.accountID, scope.principalID,
            scope.deviceID, scope.gatewayID, senderRole.rawValue, lineID, operationID,
            instanceID, String(generation), senderKeyID, recipientKeyID, String(expiresAt)]
        var result = Data()
        for field in fields {
            let bytes = Data(field.utf8)
            result.append(UInt8(bytes.count >> 8)); result.append(UInt8(bytes.count & 255)); result.append(bytes)
        }
        return result
    }
}

/// Construct only from a locally pinned, physically verified pairing record.
/// Receiving a public key and its fingerprint from the same server is not trust.
public struct PinnedE2EPeer: Sendable {
    public let scope: E2EScope
    public let role: E2ERole
    public let keyID: String
    let publicKey: P256.KeyAgreement.PublicKey
    public init(scope: E2EScope, role: E2ERole, publicKey: Data, independentlyVerifiedFingerprint: String) throws {
        guard publicKey.count == 65, publicKey.first == 4 else { throw E2EError.untrustedPeer }
        let parsed = try P256.KeyAgreement.PublicKey(x963Representation: publicKey)
        let fingerprint = E2EEnvelope.keyID(parsed)
        guard fingerprint == independentlyVerifiedFingerprint else { throw E2EError.untrustedPeer }
        self.scope = scope; self.role = role; self.publicKey = parsed; keyID = fingerprint
    }
}

/// A single-message RFC 9180 authenticated HPKE envelope. The relay receives no
/// private key, HPKE context secret or plaintext media root key.
/// Integration must separately enforce persistent replay admission and revocation.
public struct E2ESealedEnvelope: Codable, Sendable {
    public let version: Int
    public let encapsulatedKey, ciphertext: Data
    public init(version: Int = 1, encapsulatedKey: Data, ciphertext: Data) {
        self.version = version; self.encapsulatedKey = encapsulatedKey; self.ciphertext = ciphertext
    }
}

public enum E2EEnvelope {
    public static func keyID(_ key: P256.KeyAgreement.PublicKey) -> String {
        SHA256.hash(data: key.x963Representation).map { String(format: "%02x", $0) }.joined()
    }
    @available(iOS 17, macOS 14, *)
    public static func seal(_ plaintext: Data, context: E2EContext, sender: P256.KeyAgreement.PrivateKey,
                            recipient: PinnedE2EPeer, now: Int64) throws -> E2ESealedEnvelope {
        try context.validate(now: now)
        guard recipient.scope == context.scope, recipient.role == context.senderRole.opposite,
              recipient.keyID == context.recipientKeyID, keyID(sender.publicKey) == context.senderKeyID else { throw E2EError.untrustedPeer }
        guard !plaintext.isEmpty, plaintext.count <= context.purpose.maximumBytes,
              context.purpose == .sms || plaintext.count == 32 else { throw E2EError.invalidEnvelope }
        let binding = context.authenticatedData
        var hpke = try HPKE.Sender(recipientKey: recipient.publicKey, ciphersuite: .P256_SHA256_AES_GCM_256,
            info: binding, authenticatedBy: sender)
        return E2ESealedEnvelope(encapsulatedKey: hpke.encapsulatedKey, ciphertext: try hpke.seal(plaintext, authenticating: binding))
    }
    @available(iOS 17, macOS 14, *)
    public static func open(_ envelope: E2ESealedEnvelope, expectedContext: E2EContext,
                            recipient: P256.KeyAgreement.PrivateKey, sender: PinnedE2EPeer, now: Int64) throws -> Data {
        try expectedContext.validate(now: now)
        guard sender.scope == expectedContext.scope, sender.role == expectedContext.senderRole,
              sender.keyID == expectedContext.senderKeyID, keyID(recipient.publicKey) == expectedContext.recipientKeyID else { throw E2EError.untrustedPeer }
        guard envelope.version == 1, envelope.encapsulatedKey.count == 65, envelope.encapsulatedKey.first == 4,
              envelope.ciphertext.count > 16, envelope.ciphertext.count <= expectedContext.purpose.maximumBytes + 16 else { throw E2EError.invalidEnvelope }
        let binding = expectedContext.authenticatedData
        var hpke = try HPKE.Recipient(privateKey: recipient, ciphersuite: .P256_SHA256_AES_GCM_256,
            info: binding, encapsulatedKey: envelope.encapsulatedKey, authenticatedBy: sender.publicKey)
        let plaintext = try hpke.open(envelope.ciphertext, authenticating: binding)
        guard expectedContext.purpose == .sms || plaintext.count == 32 else { throw E2EError.invalidEnvelope }
        return plaintext
    }
}
