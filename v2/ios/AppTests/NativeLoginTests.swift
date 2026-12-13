import XCTest
@testable import AirSIMCloudV2

final class NativeLoginTests: XCTestCase {
    func testEnrollmentUsesCurrentAccountPasswordWithoutLoginDeviceOrSessionReplacement() throws {
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let request = NativeEnrollmentRequest(kind: .apple, username: "tester01", password: "disposable password")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(request)) as? [String: String])
        XCTAssertEqual(body, ["kind": "apple", "username": "tester01", "password": "disposable password"])
    }
    func testNativeProofPreservesWebAuthnKeysAndNeverIncludesPasswordOrOTP() throws {
        let login = try LoginRequest.make(account: nil, member: "tester01", device: nil, password: "never-send-this", totp: "123456", rememberDevice: true)
        let proof = NativeLoginProof(kind: .passkey, operation: String(repeating: "a", count: 32), credential: [
            "rawId": .string("abc"), "response": .object(["clientDataJSON": .string("json"), "userHandle": .string("opaque")])])
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(NativeLoginRequest(login: login, kind: .passkey, proof: proof))) as? [String: Any])
        XCTAssertNil(value["password"]); XCTAssertNil(value["totp"]); XCTAssertNil(value["email_code"])
        XCTAssertEqual(value["username"] as? String, "tester01")
        let credential = try XCTUnwrap(value["credential"] as? [String: Any])
        XCTAssertEqual(credential["rawId"] as? String, "abc")
        let response = try XCTUnwrap(credential["response"] as? [String: Any])
        XCTAssertEqual(response["clientDataJSON"] as? String, "json")
        XCTAssertNil(response["client_data_json"])
    }
    func testNativeOwnerRequiresExactTenantMemberAndDevice() {
        let owner = NativeLoginOwner(accountId: "tenant-a", principalId: "member", deviceId: "iphone")
        func session(_ a: String, _ p: String = "member", _ d: String = "iphone") -> LoginSession {
            .init(sessionId: "s", accountId: a, principalId: p, deviceId: d, absoluteExpiresAt: 100)
        }
        XCTAssertTrue(owner.permits(session("tenant-a")))
        XCTAssertFalse(owner.permits(session("tenant-b")))
        XCTAssertFalse(owner.permits(session("tenant-a", "other")))
        XCTAssertFalse(owner.permits(session("tenant-a", "member", "other")))
    }
    func testPasswordPolicyDecodesWithoutRequiringAnEmailChallenge() throws {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let policy = try decoder.decode(LoginVerificationPolicy.self, from: Data(#"{"verification":"password","native_login":{"passkey":true,"apple":true}}"#.utf8))
        XCTAssertEqual(policy.verification, .password)
        XCTAssertEqual(policy.nativeLogin?.passkey, true); XCTAssertEqual(policy.nativeLogin?.apple, true)
    }
    func testNativeChallengeRejectsUnexpectedRelyingPartyAndMalformedChallenge() {
        let challenge = NativeLoginChallenge(operation: String(repeating: "a", count: 32), challenge: "bad", rpId: "untrusted.invalid", userHandle: "bad", ticket: nil, nonce: nil,
            owner: .init(accountId: "a", principalId: "p", deviceId: "d"), options: nil)
        XCTAssertThrowsError(try challenge.validate())
    }
}
