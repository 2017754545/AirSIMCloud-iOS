import XCTest
import Synchronization
@testable import AirSIMCloudV2

@MainActor final class SessionRefreshTests: XCTestCase {
    private let now = 1_800_000_000_000.0
    private func credential(_ token: String, identity: String? = "login-a", verified: Double? = nil,
                            device: String = "iphone-a", remember: Bool = true, expiring: Bool = false, expiry: Double? = nil,
                            account: String = "account-a", principal: String = "owner-a") -> SessionCredentials {
        SessionCredentials(accessToken: token, session: LoginSession(sessionId: "session-\(token)", accountId: account,
            principalId: principal, deviceId: device, absoluteExpiresAt: expiry ?? now + (expiring ? 30_000 : 12 * 60 * 60_000)),
            refreshToken: remember ? "refresh-\(token)" : nil,
            refreshExpiresAt: remember ? now + 30 * 24 * 60 * 60_000 : nil,
            refreshIdleExpiresAt: remember ? now + 7 * 24 * 60 * 60_000 : nil,
            localSessionId: identity, verifiedAt: verified)
    }
    func testConcurrentForegroundPushAndCallTasksShareOneRotation() async throws {
        var writes: [SessionCredentials] = [], requests = 0
        let coordinator = CloudSessionCoordinator(persist: { writes.append($0) }, erase: {}, clock: { self.now })
        let old = credential("old", verified: now - 31 * 60_000, expiring: true)
        try coordinator.restore(old)
        coordinator.renew = { auth in
            requests += 1
            XCTAssertEqual(auth.refreshToken, "refresh-old")
            XCTAssertTrue(writes.last?.refreshAttempted == true)
            XCTAssertNil(writes.last?.refreshToken)
            try await Task.sleep(for: .milliseconds(30))
            return self.credential("new", identity: nil)
        }
        let values = try await withThrowingTaskGroup(of: SessionCredentials.self) { group in
            for _ in 0..<20 { group.addTask { try await coordinator.authorize(old) } }
            var result: [SessionCredentials] = []
            for try await value in group { result.append(value) }
            return result
        }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(Set(values.map(\.accessToken)), ["new"])
        XCTAssertEqual(Set(values.map(\.identity)), [old.identity])
        XCTAssertEqual(writes.last?.refreshToken, "refresh-new")
        XCTAssertNil(writes.last?.refreshAttempted)
        // A call cleanup holding the old access object resolves to the new token.
        let resolved = try await coordinator.authorize(old)
        XCTAssertEqual(resolved.accessToken, "new")
    }
    func testRefreshCannotReplaceAnOwnerWithACanonicallyEquivalentIdentifier() async throws {
        for field in ["account", "principal", "device"] {
            let composed = "scope-\u{00e9}", decomposed = "scope-e\u{0301}"
            let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
            let old = credential("old", verified:now-120_000, device:field == "device" ? composed : "iphone-a",
                expiring:true, account:field == "account" ? composed : "account-a", principal:field == "principal" ? composed : "owner-a")
            try coordinator.restore(old)
            coordinator.renew = { _ in self.credential("new", device:field == "device" ? decomposed : "iphone-a",
                account:field == "account" ? decomposed : "account-a", principal:field == "principal" ? decomposed : "owner-a") }
            do { _ = try await coordinator.authorize(old); XCTFail("A different UTF-8 owner was accepted") } catch {}
            XCTAssertNil(coordinator.credentials)
        }
    }
    func testLostRefreshResponseIsNeverReplayedIncludingAfterRestart() async throws {
        var stored: SessionCredentials?, requests = 0
        let old = credential("old", verified: now - 31 * 60_000, expiring: true)
        let coordinator = CloudSessionCoordinator(persist: { stored = $0 }, erase: {}, clock: { self.now })
        try coordinator.restore(old)
        coordinator.renew = { _ in requests += 1; throw URLError(.timedOut) }
        do { _ = try await coordinator.authorize(old); XCTFail("Expected uncertain refresh") } catch {}
        XCTAssertNil(coordinator.credentials)
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(stored?.refreshAttempted == true)
        XCTAssertNil(stored?.refreshToken)
        do { _ = try await coordinator.authorize(old); XCTFail("Old login must stay invalid") } catch {}
        var erased = false
        let restarted = CloudSessionCoordinator(persist: { _ in }, erase: { erased = true }, clock: { self.now })
        try restarted.restore(stored)
        XCTAssertNil(restarted.credentials)
        XCTAssertTrue(erased)
        XCTAssertEqual(requests, 1)
    }
    func testNewLoginCannotBeOverwrittenByLateRefresh() async throws {
        let old = credential("old", verified: now - 31 * 60_000, expiring: true)
        var resume: CheckedContinuation<SessionCredentials, Never>?, discarded: [String] = []
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        try coordinator.restore(old)
        coordinator.renew = { _ in await withCheckedContinuation { resume = $0 } }
        coordinator.discard = { discarded.append($0.accessToken) }
        let pending = Task { try await coordinator.authorize(old) }
        while resume == nil { await Task.yield() }
        try coordinator.acceptLogin(credential("different-login"))
        let newIdentity = coordinator.credentials?.identity
        resume?.resume(returning: credential("late"))
        do { _ = try await pending.value; XCTFail("Late refresh must be rejected") } catch {}
        XCTAssertEqual(coordinator.credentials?.accessToken, "different-login")
        XCTAssertEqual(coordinator.credentials?.identity, newIdentity)
        XCTAssertNotEqual(newIdentity, old.identity)
        XCTAssertEqual(discarded, ["late"])
    }
    func testLogoutWhileRefreshingCannotResurrectCredentials() async throws {
        var resume: CheckedContinuation<SessionCredentials, Never>?
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        let old = credential("old", verified: now - 31 * 60_000, expiring: true)
        try coordinator.restore(old)
        coordinator.renew = { _ in await withCheckedContinuation { resume = $0 } }
        let pending = Task { try await coordinator.authorize(old) }
        while resume == nil { await Task.yield() }
        try coordinator.clear()
        resume?.resume(returning: credential("late"))
        do { _ = try await pending.value; XCTFail("Logout must win") } catch {}
        XCTAssertNil(coordinator.credentials)
    }
    func testLockedKeychainDoesNotSendOneShotToken() async throws {
        var requests = 0
        let coordinator = CloudSessionCoordinator(persist: { _ in throw SessionVault.VaultError.unavailable }, erase: {}, clock: { self.now })
        let old = credential("old", verified: now - 31 * 60_000, expiring: true)
        try coordinator.restore(old)
        coordinator.renew = { _ in requests += 1; return self.credential("new") }
        do { _ = try await coordinator.authorize(old); XCTFail("Expected locked Keychain") } catch {}
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(coordinator.credentials?.refreshToken, "refresh-old")
    }
    func testFailedAtomicReplacementCannotReuseOldToken() async throws {
        var stored: SessionCredentials?, discarded: [String] = []
        let coordinator = CloudSessionCoordinator(persist: { value in
            if value.accessToken == "new" { throw SessionVault.VaultError.unavailable }
            stored = value
        }, erase: {}, clock: { self.now })
        let old = credential("old", verified: now - 31 * 60_000, expiring: true)
        try coordinator.restore(old)
        coordinator.renew = { _ in self.credential("new", identity: nil) }
        coordinator.discard = { discarded.append($0.accessToken) }
        do { _ = try await coordinator.authorize(old); XCTFail("Expected failed replacement") } catch {}
        XCTAssertNil(coordinator.credentials)
        XCTAssertNil(stored?.refreshToken)
        XCTAssertTrue(stored?.refreshAttempted == true)
        XCTAssertEqual(discarded, ["new"])
    }
    func testRefreshRejectsAnotherDeviceAndExtendedGrantLifetime() async throws {
        let old = credential("old", verified: now - 31 * 60_000, expiring: true)
        for wrongDevice in [true, false] {
            let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
            try coordinator.restore(old)
            coordinator.renew = { _ in
                var next = self.credential("new", device: wrongDevice ? "iphone-other" : "iphone-a")
                if !wrongDevice { next.refreshExpiresAt = old.refreshExpiresAt! + 1_000 }
                return next
            }
            do { _ = try await coordinator.authorize(old); XCTFail("Invalid refresh binding") } catch {}
            XCTAssertNil(coordinator.credentials)
        }
    }
    func testInactivityDoesNotClearOrRotateAnUnexpiredLogin() async throws {
        for remembered in [false, true] {
            var requests = 0
            let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
            let old = credential("idle", verified: now - 11 * 60 * 60_000, remember: remembered)
            try coordinator.restore(old)
            coordinator.renew = { _ in requests += 1; throw URLError(.notConnectedToInternet) }
            let current = try await coordinator.authorize(old)
            XCTAssertEqual(current.accessToken, old.accessToken)
            XCTAssertEqual(coordinator.credentials?.identity, old.identity)
            XCTAssertEqual(requests, 0, "Inactivity must not trigger a network request or sign-out")
        }
    }
    func testNoRememberedGrantExpiresWithoutSilentLoginOrRetry() async throws {
        var requests = 0
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        let old = credential("old", verified: now - 31 * 60_000, remember: false, expiry: now - 1)
        try coordinator.restore(old)
        coordinator.renew = { _ in requests += 1; return self.credential("new") }
        do { _ = try await coordinator.authorize(old); XCTFail("MFA must be required") } catch {}
        XCTAssertNil(coordinator.credentials)
        XCTAssertEqual(requests, 0)
    }
    func testOldResponseCannotClearOrExtendRotatedOrReplacedLogin() async throws {
        var time = now
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { time })
        let old = credential("old", verified: now - 31 * 60_000, expiring: true)
        try coordinator.restore(old)
        coordinator.renew = { _ in self.credential("new") }
        let new = try await coordinator.authorize(old)
        time += 120_000
        coordinator.authenticated(old); coordinator.rejected(old)
        XCTAssertEqual(coordinator.credentials?.accessToken, "new")
        XCTAssertEqual(coordinator.credentials?.verifiedAt, now)
        coordinator.authenticated(new)
        XCTAssertEqual(coordinator.credentials?.verifiedAt, time)
        coordinator.rejected(new)
        XCTAssertNil(coordinator.credentials)
    }
    func testOldAndRememberedLoginWireContracts() throws {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let old = #"{"access_token":"access","session":{"session_id":"session","account_id":"account","principal_id":"owner","device_id":"iphone","absolute_expires_at":1800000000000}}"#
        XCTAssertNil(try decoder.decode(SessionCredentials.self, from: Data(old.utf8)).refreshToken)
        let remembered = old.dropLast() + #","refresh_token":"one-shot","refresh_expires_at":1802000000000,"refresh_idle_expires_at":1800500000000}"#
        let auth = try decoder.decode(SessionCredentials.self, from: Data(remembered.utf8))
        XCTAssertEqual(auth.refreshToken, "one-shot")
        XCTAssertEqual(auth.refreshIdleExpiresAt, 1800500000000)
        var request = LoginRequest(accountId: "account", principalId: "owner", password: "fixture-password", totp: "000000", device: LoginDevice(deviceId: "iphone", deviceLabel: "test"))
        XCTAssertFalse(request.rememberDevice)
        request.rememberDevice = true
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(request)) as? [String: Any])
        XCTAssertEqual(data["remember_device"] as? Bool, true)
    }
    func testHTTPSUsesRotatedHeadersAndNeverRetriesRejectedBusinessCommand() async throws {
        let run = UUID().uuidString
        let recorded = Mutex<[String]>([])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionStubProtocol.self]
        configuration.httpAdditionalHeaders = ["x-airsim-unit-test": run]
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {}, clock: { self.now })
        let old = credential("old", verified: now - 31 * 60_000, expiring: true)
        try coordinator.restore(old)
        let new = credential("new", identity: nil)
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let refreshBody = try encoder.encode(new)
        SessionStubProtocol.install(run) { request in
            let path = request.url?.path ?? ""
            recorded.withLock { $0.append(path + "|" + (request.value(forHTTPHeaderField: "Authorization") ?? "none")) }
            if path == "/v2/session/refresh" {
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                let json = try? JSONSerialization.jsonObject(with: SessionStubProtocol.body(request)) as? [String: String]
                XCTAssertEqual(json?["refresh_token"], "refresh-old")
                XCTAssertEqual(json?["account_id"], "account-a")
                XCTAssertEqual(Set(json?.keys.map { $0 } ?? []), ["account_id", "principal_id", "refresh_token"])
                return .init(status: 201, body: refreshBody)
            }
            if path == "/v2/commands" { return .init(status: 401, body: Data(#"{"error":"unauthorized"}"#.utf8)) }
            return .init(status: 200, body: Data("{}".utf8))
        }
        defer { SessionStubProtocol.remove(run) }
        let api = CloudAPI(coordinator: coordinator, configuration: configuration)
        coordinator.renew = { try await api.refreshSession($0) }
        async let first = api.get(CloudAcknowledgement.self, path: "gateways", auth: old)
        async let second = api.get(CloudAcknowledgement.self, path: "events", auth: old)
        _ = try await (first, second)
        let calls = recorded.withLock { $0 }
        XCTAssertEqual(calls.filter { $0 == "/v2/session/refresh|none" }.count, 1)
        XCTAssertTrue(calls.contains("/v2/gateways|Bearer new"))
        XCTAssertTrue(calls.contains("/v2/events|Bearer new"))
        do {
            _ = try await api.post(CloudAcknowledgement.self, path: "commands", body: ["kind": "synthetic-command"], auth: old)
            XCTFail("Rejected command should fail once")
        } catch {}
        XCTAssertNil(coordinator.credentials)
        XCTAssertEqual(recorded.withLock { $0.filter { $0.hasPrefix("/v2/commands|") }.count }, 1)
    }
}

final class SessionStubProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable { let status: Int; let body: Data }
    typealias Handler = @Sendable (URLRequest) -> Reply
    private static let handlers = Mutex<[String: Handler]>([:])
    static func install(_ id: String, handler: @escaping Handler) { handlers.withLock { $0[id] = handler } }
    static func remove(_ id: String) { handlers.withLock { _ = $0.removeValue(forKey: id) } }
    static func body(_ request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var result = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return result }
            result.append(contentsOf: buffer.prefix(count))
        }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let id = request.value(forHTTPHeaderField: "x-airsim-unit-test") ?? ""
        guard let handler = Self.handlers.withLock({ $0[id] }), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotLoadFromNetwork)); return
        }
        let reply = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
