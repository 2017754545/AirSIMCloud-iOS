import XCTest
import CryptoKit
@testable import AirSIMMedia

final class E2EEnvelopeTests: XCTestCase {
    func testAndroidAuthenticatedEnvelopeInteroperability() throws {
        guard #available(macOS 14, *) else { throw XCTSkip("HPKE requires macOS 14") }
        let url = try XCTUnwrap(Bundle.module.url(forResource: "android-auth", withExtension: "json"))
        let fixture = try JSONDecoder().decode([String:String].self, from: Data(contentsOf:url))
        func bytes(_ name: String) throws -> Data {
            let text=try XCTUnwrap(fixture[name]);var data=Data();var index=text.startIndex
            while index<text.endIndex { let end=text.index(index,offsetBy:2);data.append(try XCTUnwrap(UInt8(text[index..<end],radix:16)));index=end }
            return data
        }
        let a=try P256.KeyAgreement.PrivateKey(rawRepresentation:bytes("a"))
        let b=try P256.KeyAgreement.PrivateKey(rawRepresentation:bytes("b"))
        XCTAssertEqual(a.publicKey.x963Representation,try bytes("ap"))
        XCTAssertEqual(b.publicKey.x963Representation,try bytes("bp"))
        let tenant=try scope(), expected=try context(a,b,scope:tenant)
        XCTAssertEqual(expected.authenticatedData,try bytes("aad"))
        let envelope=try E2ESealedEnvelope(encapsulatedKey:bytes("enc"),ciphertext:bytes("ct"))
        XCTAssertEqual(try E2EEnvelope.open(envelope,expectedContext:expected,recipient:b,
            sender:peer(a,role:.client,scope:tenant),now:now),Data(repeating:7,count:32))
    }
    func testTenantIdentifiersCompareExactUTF8Bytes() throws {
        XCTAssertNotEqual(try scope("\u{e9}"), try scope("e\u{301}"))
        XCTAssertNotEqual(try scope(principal:"\u{e9}"), try scope(principal:"e\u{301}"))
    }
    // Public test keys from the CFRG RFC 9180 vectors, never production keys.
    // https://github.com/cfrg/draft-irtf-cfrg-hpke/blob/master/test-vectors.json
    func testOfficialRFC9180AuthenticatedP256Vector() throws {
        guard #available(macOS 14, *) else { throw XCTSkip("HPKE requires macOS 14") }
        func hex(_ value: String) throws -> Data {
            var result = Data(); var cursor = value.startIndex
            while cursor < value.endIndex {
                let end = value.index(cursor, offsetBy: 2)
                result.append(try XCTUnwrap(UInt8(value[cursor..<end], radix: 16))); cursor = end
            }
            return result
        }
        let privateKey = try P256.KeyAgreement.PrivateKey(rawRepresentation: hex("d9f10996a02cd6c9dbda1d1f225f18f781ea3c893b8c2a6cb2e266e59f3cd9a9"))
        let sender = try P256.KeyAgreement.PublicKey(x963Representation: hex("04ece9b48cc98ee03ba742fe1218a3fbec960cc34b6e1defdcd3285276f39028e95b90f9526607565888766a1101f429dc3ec87364b5c8c613f0a081881950427f"))
        var recipient = try HPKE.Recipient(privateKey: privateKey, ciphersuite: .P256_SHA256_AES_GCM_256,
            info: hex("4f6465206f6e2061204772656369616e2055726e"),
            encapsulatedKey: hex("04a7aeac79fda402674ef247c12d6f5fdfd21498d896b67ff04ec181382d4516b7662be32b4a2ae817c2d57104ecb6fcaa527438939810612d1b3d0af36ffc66ce"), authenticatedBy: sender)
        XCTAssertEqual(try recipient.open(hex("59b9890aabf94c1d502c39d8d356989ab0880ed43e984255db7b32a8d7b0ad5beba799a4ec326a0ddca3dd5e5d"),
            authenticating: hex("436f756e742d30")), try hex("4265617574792069732074727574682c20747275746820626561757479"))
    }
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
        // CryptoKit may return a Data slice whose first index is not zero.
        var changed = sealed.ciphertext; changed[changed.startIndex] ^= 1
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
