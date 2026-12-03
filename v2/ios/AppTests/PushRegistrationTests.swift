import XCTest
import Synchronization
@testable import AirSIMCloudV2

@MainActor final class PushRegistrationTests: XCTestCase {
    private func credential(_ token: String, account: String = "account-a", principal: String = "owner-a") -> SessionCredentials {
        let now = Date().timeIntervalSince1970 * 1000
        return SessionCredentials(accessToken: token, session: LoginSession(sessionId: "session-" + token,
            accountId: account, principalId: principal, deviceId: "iphone-a", absoluteExpiresAt: now + 3_600_000),
            localSessionId: "login-" + token, verifiedAt: now)
    }
    private func setup(_ run: String, gate: PushRegistrationGate) throws -> (CloudStore, CloudRuntime, CloudSessionCoordinator) {
        PushRegistrationProtocol.install(run) { gate.receive($0) }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {})
        try coordinator.restore(credential("old"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PushRegistrationProtocol.self]
        configuration.httpAdditionalHeaders = ["x-airsim-unit-test": run]
        let store = CloudStore(loadSession: false, sessionCoordinator: coordinator, configuration: configuration)
        let runtime = CloudRuntime.makeForTesting()
        runtime.store = store
        runtime.notificationToken = String(repeating: "a", count: 64)
        return (store, runtime, coordinator)
    }
    private func waitForFirst(_ gate: PushRegistrationGate) async -> Bool {
        for _ in 0..<500 {
            if !gate.records.isEmpty { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return !gate.records.isEmpty
    }
    func testNewTokensArrivingDuringAnOlderRegistrationAreNotLost() async throws {
        let run = UUID().uuidString, gate = PushRegistrationGate()
        let (store, runtime, _) = try setup(run, gate: gate)
        defer { gate.releaseFirst(); PushRegistrationProtocol.remove(run) }
        let initial = Task { await runtime.registerTokens() }
        let began = await waitForFirst(gate); XCTAssertTrue(began)
        runtime.notificationToken = String(repeating: "b", count: 64)
        runtime.voipToken = String(repeating: "c", count: 64)
        await runtime.registerTokens()
        gate.releaseFirst()
        await initial.value
        XCTAssertEqual(gate.records.map(\.token), [String(repeating: "a", count: 64),
            String(repeating: "b", count: 64), String(repeating: "c", count: 64)])
        XCTAssertEqual(gate.records.map(\.kind), ["background", "background", "voip"])
        XCTAssertTrue(gate.records.allSatisfy { $0.authorization == "Bearer old" })
        XCTAssertNotNil(store.credentials)
    }
    func testReplacementLoginRegistersLatestTokensWithItsOwnAccount() async throws {
        let run = UUID().uuidString, gate = PushRegistrationGate()
        let (store, runtime, coordinator) = try setup(run, gate: gate)
        defer { gate.releaseFirst(); PushRegistrationProtocol.remove(run) }
        let initial = Task { await runtime.registerTokens() }
        let began = await waitForFirst(gate); XCTAssertTrue(began)
        try coordinator.acceptLogin(credential("new", account: "account-b", principal: "owner-b"))
        runtime.notificationToken = String(repeating: "b", count: 64)
        runtime.voipToken = String(repeating: "c", count: 64)
        await runtime.registerTokens()
        gate.releaseFirst()
        await initial.value
        let current = Array(gate.records.dropFirst())
        XCTAssertEqual(current.count, 2)
        XCTAssertTrue(current.allSatisfy { $0.authorization == "Bearer new" && $0.account == "account-b" && $0.principal == "owner-b" })
        XCTAssertEqual(current.map(\.kind), ["background", "voip"])
        XCTAssertEqual(store.credentials?.session.accountId, "account-b")
    }
}

private final class PushRegistrationGate: @unchecked Sendable {
    struct Record: Sendable {
        let token, kind, authorization, account, principal: String
    }
    private struct State {
        var first: PushRegistrationProtocol?
        var didHold = false
        var records: [Record] = []
    }
    private let state = Mutex(State())
    var records: [Record] { state.withLock { $0.records } }
    func receive(_ value: PushRegistrationProtocol) {
        guard value.request.url?.path == "/v2/devices/push",
              let body = try? JSONSerialization.jsonObject(with: SessionStubProtocol.body(value.request)) as? [String: Any],
              let token = body["token"] as? String, let kind = body["token_kind"] as? String else {
            value.finish(status: 400); return
        }
        let record = Record(token: token, kind: kind,
            authorization: value.request.value(forHTTPHeaderField: "Authorization") ?? "",
            account: value.request.value(forHTTPHeaderField: "x-airsim-account-id") ?? "",
            principal: value.request.value(forHTTPHeaderField: "x-airsim-principal-id") ?? "")
        let held = state.withLock { s in
            s.records.append(record)
            if !s.didHold { s.didHold = true; s.first = value; return true }
            return false
        }
        if !held { value.finish() }
    }
    func releaseFirst() {
        let value = state.withLock { s in let value = s.first; s.first = nil; return value }
        value?.finish()
    }
}

private final class PushRegistrationProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (PushRegistrationProtocol) -> Void
    private static let handlers = Mutex<[String: Handler]>([:])
    private let terminal = Mutex(false)
    static func install(_ id: String, handler: @escaping Handler) { handlers.withLock { $0[id] = handler } }
    static func remove(_ id: String) { handlers.withLock { _ = $0.removeValue(forKey: id) } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handlers.withLock({ $0[request.value(forHTTPHeaderField: "x-airsim-unit-test") ?? ""] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotLoadFromNetwork)); return
        }
        handler(self)
    }
    override func stopLoading() { terminal.withLock { $0 = true } }
    func finish(status: Int = 200) {
        guard terminal.withLock({ ended in if ended { return false }; ended = true; return true }), let url = request.url else { return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"device_id":"iphone-a"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
