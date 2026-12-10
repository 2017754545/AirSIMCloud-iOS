import XCTest
import CryptoKit
@testable import AirSIMMedia

final class E2EEnvelopeTests: XCTestCase {
    private let now: Int64 = 1_000_000
    private func scope(_ account: String = "tenant-a", principal: String = "member-a") throws -> E2EScope {
        try E2EScope(accountID: account, principalID: principal, deviceID: "iphone", gatewayID: "gateway")
    }
    private func peer(_ key: P256.KeyAgreement.PrivateKey, role: E2ERole, scope: E2EScope) throws -> PinnedE2EPeer {
        try PinnedE2EPeer(scope: scope, role: role, publicKey: key.publicKey.x963Representation,
            independentlyVerifiedFingerprint: E2EEnvelope.keyID(key.publicKey))
    }
    private func context(_ sender: P256.KeyAgreement.PrivateKey, _ recipient: P256.KeyAgreement.PrivateKey,
                         scope: E2EScope, generation: Int64 = 1, operation: String = "call", purpose: E2EPurpose = .mediaKey) throws -> E2EContext {
        try E2EContext(scope: scope, purpose: purpose, senderRole: .client, lineID: "line-a",
            operationID: operation, instanceID: "session-a", generation: generation,
            senderKeyID: E2EEnvelope.keyID(sender.publicKey), recipientKeyID: E2EEnvelope.keyID(recipient.publicKey), expiresAt: now + 120_000)
    }
    func testAuthenticatedRoundTripAndRelayTampering() throws {
        guard #available(macOS 14, *) else { throw XCTSkip("HPKE requires macOS 14") }
        let a = P256.KeyAgreement.PrivateKey(), b = P256.KeyAgreement.PrivateKey(), tenant = try scope()
        let expected = try context(a, b, scope: tenant), plaintext = Data(repeating: 7, count: 32)
        let sealed = try E2EEnvelope.seal(plaintext, context: expected, sender: a, recipient: peer(b, role: .gateway, scope: tenant), now: now)
        let sender = try peer(a, role: .client, scope: tenant)
        XCTAssertEqual(try E2EEnvelope.open(sealed, expectedContext: expected, recipient: b, sender: sender, now: now), plaintext)
        XCTAssertNotEqual(sealed.ciphertext, plaintext)
        var changed = sealed.ciphertext; changed[0] ^= 1
        XCTAssertThrowsError(try E2EEnvelope.open(E2ESealedEnvelope(encapsulatedKey: sealed.encapsulatedKey, ciphertext: changed),
            expectedContext: expected, recipient: b, sender: sender, now: now))
        for altered in [try context(a,b,scope:tenant,generation:2), try context(a,b,scope:tenant,operation:"other-call"),
                        try context(a,b,scope:tenant,purpose:.sms)] {
            XCTAssertThrowsError(try E2EEnvelope.open(sealed, expectedContext: altered, recipient: b, sender: sender, now: now))
        }
    }
    func testCrossTenantAndMemberPinsCannotBeReused() throws {
        guard #available(macOS 14, *) else { throw XCTSkip("HPKE requires macOS 14") }
        let a = P256.KeyAgreement.PrivateKey(), b = P256.KeyAgreement.PrivateKey(), tenant = try scope()
        let expected = try context(a,b,scope:tenant)
        let sealed = try E2EEnvelope.seal(Data(repeating: 8,count:32), context: expected, sender: a,
            recipient: peer(b,role:.gateway,scope:tenant), now: now)
        for wrongScope in [try scope("tenant-b"), try scope(principal:"member-b")] {
            XCTAssertThrowsError(try E2EEnvelope.open(sealed, expectedContext: context(a,b,scope:wrongScope), recipient:b,
                sender:peer(a,role:.client,scope:tenant), now:now))
            XCTAssertThrowsError(try E2EEnvelope.open(sealed, expectedContext: context(a,b,scope:wrongScope), recipient:b,
                sender:peer(a,role:.client,scope:wrongScope), now:now))
        }
    }
    func testUnverifiedKeysExpirationAndOversizedPayloadFailClosed() throws {
        guard #available(macOS 14, *) else { throw XCTSkip("HPKE requires macOS 14") }
        let a = P256.KeyAgreement.PrivateKey(), b = P256.KeyAgreement.PrivateKey(), tenant = try scope()
        XCTAssertThrowsError(try PinnedE2EPeer(scope:tenant,role:.gateway,publicKey:b.publicKey.x963Representation,
            independentlyVerifiedFingerprint:String(repeating:"0",count:64)))
        let expected=try context(a,b,scope:tenant), recipient=try peer(b,role:.gateway,scope:tenant)
        XCTAssertThrowsError(try E2EEnvelope.seal(Data(repeating:1,count:32),context:expected,sender:a,recipient:recipient,now:now+120_000))
        XCTAssertThrowsError(try E2EEnvelope.seal(Data(repeating:1,count:33),context:expected,sender:a,recipient:recipient,now:now))
        XCTAssertThrowsError(try E2EEnvelope.seal(Data(repeating:1,count:32),context:expected,sender:b,recipient:recipient,now:now))
    }
}
