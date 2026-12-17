import XCTest
import Synchronization
@testable import VoxoraCloudV2

private final class HeldProfileProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (HeldProfileProtocol) -> Void
    private static let handlers = Mutex<[String: Handler]>([:])
    private let terminal = Mutex(false)
    static func install(_ id: String, _ handler: @escaping Handler) { handlers.withLock { $0[id] = handler } }
    static func remove(_ id: String) { handlers.withLock { _ = $0.removeValue(forKey: id) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handlers.withLock({ $0[request.value(forHTTPHeaderField: "x-voxora-held-test") ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotLoadFromNetwork)); return
        }
        handler(self)
    }
    override func stopLoading() { terminal.withLock { $0 = true } }
    func reply(_ json: String, status: Int = 200) {
        guard terminal.withLock({ ended in if ended { return false }; ended = true; return true }), let url = request.url else { return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class HeldProfileRequests: @unchecked Sendable {
    // Every array access is synchronous and protected by this lock. The held
    // URLProtocol instances are independently Sendable and terminal-state locked.
    private let lock = NSLock()
    private var values: [HeldProfileProtocol] = []
    func accept(_ value: HeldProfileProtocol) { lock.withLock { values.append(value) } }
    func at(_ index: Int) -> HeldProfileProtocol { lock.withLock { values[index] } }
    private var count: Int { lock.withLock { values.count } }
    func waitFor(_ count: Int) async throws {
        for _ in 0..<200 {
            if self.count >= count { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Isolated request did not reach the controlled URLProtocol")
        throw URLError(.timedOut)
    }
}

@MainActor final class ProfileLoadingTests: XCTestCase {
    private func configuration(_ id: String, _ requests: HeldProfileRequests) -> URLSessionConfiguration {
        HeldProfileProtocol.install(id) { requests.accept($0) }
        let value = URLSessionConfiguration.ephemeral
        value.protocolClasses = [HeldProfileProtocol.self]
        value.httpAdditionalHeaders = ["x-voxora-held-test": id]
        return value
    }
    private func store(_ configuration: URLSessionConfiguration) throws -> CloudStore {
        let session = CloudSessionCoordinator(persist: { _ in }, erase: {})
        let value = CloudStore(loadSession: false, sessionCoordinator: session, configuration: configuration)
        try session.acceptLogin(.init(accessToken: "fixture", session: .init(sessionId: "s", accountId: "a", principalId: "p", deviceId: "d", absoluteExpiresAt: Date().timeIntervalSince1970 * 1000 + 3600000), localSessionId: "isolated-login"))
        return value
    }
    func testSlowOldAdministratorProfileCannotReplaceNewOrdinaryUserProfile() async throws {
        let id = UUID().uuidString, requests = HeldProfileRequests(); defer { HeldProfileProtocol.remove(id) }
        let store = try store(configuration(id, requests)), manager = AccountManager()
        let older = Task { await manager.loadProfile(store) }
        defer { older.cancel() }
        try await requests.waitFor(1)
        XCTAssertTrue(manager.loadingProfile)
        let newer = Task { await manager.loadProfile(store) }
        defer { newer.cancel() }
        try await requests.waitFor(2)
        requests.at(1).reply(#"{"account_id":"a","principal_id":"p","role":"operator","display_name":"Current user","session_id":"s","platform_administrator":false}"#)
        await newer.value
        XCTAssertFalse(manager.loadingProfile)
        XCTAssertTrue(manager.canManageGateways(store)); XCTAssertFalse(manager.canManageMembers(store))
        requests.at(0).reply(#"{"account_id":"a","principal_id":"p","role":"owner","display_name":"Stale administrator","session_id":"s","platform_administrator":true}"#)
        await older.value
        XCTAssertEqual(manager.profile?.role, .operator)
        XCTAssertFalse(manager.canManageMembers(store)); XCTAssertFalse(manager.loadingProfile)
    }
    func testProfileRetryClearsThePreviousErrorAndRestoresGatewayPermission() async throws {
        let id = UUID().uuidString, requests = HeldProfileRequests(); defer { HeldProfileProtocol.remove(id) }
        let store = try store(configuration(id, requests)), manager = AccountManager()
        let failed = Task { await manager.loadProfile(store) }
        defer { failed.cancel() }
        try await requests.waitFor(1); requests.at(0).reply(#"{"error":"unavailable"}"#, status: 503); await failed.value
        XCTAssertNotNil(manager.errorMessage); XCTAssertFalse(manager.loadingProfile)
        let retry = Task { await manager.loadProfile(store) }
        defer { retry.cancel() }
        try await requests.waitFor(2)
        XCTAssertNil(manager.errorMessage); XCTAssertTrue(manager.loadingProfile)
        requests.at(1).reply(#"{"account_id":"a","principal_id":"p","role":"operator","display_name":"User","session_id":"s","platform_administrator":false}"#)
        await retry.value
        XCTAssertNil(manager.errorMessage); XCTAssertFalse(manager.loadingProfile)
        XCTAssertTrue(manager.canManageGateways(store)); XCTAssertFalse(manager.canManageMembers(store))
    }
    func testPasswordEditingDoesNotDiscardPolicyAndSlowOldPolicyCannotRestoreEmailCode() async throws {
        let id = UUID().uuidString, requests = HeldProfileRequests(); defer { HeldProfileProtocol.remove(id) }
        let api = CloudAPI(configuration: configuration(id, requests)), verification = LoginVerification()
        let old = Task { await verification.load(api) }
        defer { old.cancel() }
        try await requests.waitFor(1)
        verification.invalidate() // The user types while the policy request is in flight.
        let current = Task { await verification.load(api) }
        defer { current.cancel() }
        try await requests.waitFor(2)
        verification.invalidate()
        requests.at(1).reply(#"{"verification":"password","native_login":{"passkey":true,"apple":true}}"#)
        await current.value
        XCTAssertEqual(verification.mode, .password); XCTAssertTrue(verification.canSubmit)
        requests.at(0).reply(#"{"verification":"email"}"#); await old.value
        XCTAssertEqual(verification.mode, .password); XCTAssertTrue(verification.nativeLogin.apple)
        XCTAssertNil(verification.errorMessage); XCTAssertNil(verification.challenge)
    }
}
