import XCTest
import Synchronization
@testable import AirSIMCloudV2

@MainActor final class NotificationRoutingTests: XCTestCase {
    private func login(_ account: String = "a") -> SessionCredentials {
        let now = Date().timeIntervalSince1970 * 1000
        return .init(accessToken: "fixture", session: .init(sessionId: UUID().uuidString, accountId: account, principalId: "p", deviceId: "d", absoluteExpiresAt: now + 3_600_000), localSessionId: UUID().uuidString, verifiedAt: now)
    }
    private func target(account: String = "a", device: String = "d", event: String = "sms.received") -> NotificationTarget {
        NotificationTarget(userInfo: ["event_id":"evt/one", "gateway_id":"g", "event":event, "account_id":account, "device_id":device, "sequence":11])!
    }
    private func event(id: String = "evt/one", gateway: String = "g", sequence: Int = 11, type: String = "sms.received") -> [String: Any] {
        ["event_id":id,"gateway_id":gateway,"sequence":sequence,"event":type,
         "payload":["delivery_id":"old-sms","actual_line_id":"sim-2","peer":"13800000000","body":"验证码 4826","direction":"incoming","occurred_at":1000,"call_id":"ended-call","generation":2,"item_id":"memo"]]
    }
    private func call(_ id: String, state: String, generation: Int = 2) -> [String: Any] {
        ["gateway_id":"g","call_id":id,"generation":generation,"actual_line_id":"sim-2","state":state,"peer":"13800000000","started_at":1000]
    }
    private func makeStore(_ run: String, value: [String: Any]? = nil, status: Int = 200,
                       messages: [[String: Any]] = [], calls: [[String: Any]] = [], paths: NotificationPaths,
                       hold: DispatchSemaphore? = nil) throws -> CloudStore {
        let payload = try JSONSerialization.data(withJSONObject: ["event":value ?? event()])
        let sms = try JSONSerialization.data(withJSONObject: ["messages":messages])
        let history = try JSONSerialization.data(withJSONObject: ["calls":calls])
        SessionStubProtocol.install(run) { request in
            let path = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.percentEncodedPath
            paths.append(path)
            if path.hasPrefix("/v2/events/") { _ = hold?.wait(timeout: .now() + 5); return .init(status: status, body: payload) }
            if path.hasSuffix("/recent") { return .init(status: 200, body: history) }
            if path.hasSuffix("/messages") { return .init(status: 200, body: sms) }
            return .init(status: 200, body: Data(#"{"gateways":[]}"#.utf8))
        }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {})
        try coordinator.restore(login())
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionStubProtocol.self]
        configuration.httpAdditionalHeaders = ["x-airsim-unit-test":run]
        let store=CloudStore(loadSession:false,sessionCoordinator:coordinator,configuration:configuration)
        // Routing fixtures supply already decoded SMS; cryptographic admission
        // has independent authenticated-envelope and cross-tenant tests.
        store.decodeSMS={value,_ in value}
        return store
    }
    func testExactRetainedEventOpensOlderSMSInsteadOfNewestMessageOrDefaultTab() async throws {
        let run = UUID().uuidString, paths = NotificationPaths()
        defer { SessionStubProtocol.remove(run) }
        let latest: [String: Any] = ["gateway_id":"g","delivery_id":"newer-sms","actual_line_id":"sim-1","direction":"incoming","peer":"13900000000","body":"其他内容","occurred_at":2000]
        let store = try makeStore(run, messages: [latest], paths: paths)
        store.queueNotification(target()); await store.waitForNotificationRouting()
        XCTAssertEqual(store.tab, 2); XCTAssertEqual(store.openedMessage?.deliveryId, "old-sms")
        XCTAssertEqual(store.openedMessage?.actualLineId, "sim-2"); XCTAssertEqual(store.openedMessage?.body, "验证码 4826")
        XCTAssertEqual(store.messages.count, 2)
        XCTAssertTrue(paths.values.contains("/v2/events/evt%2Fone"))
        XCTAssertFalse(paths.values.contains("/v2/events") || paths.values.contains(where: { $0.hasSuffix("/ack") }))
    }
    func testOtherAccountOrDeviceNotificationCannotFetchOrNavigate() async throws {
        for value in [target(account: "other"), target(device: "other")] {
            let run = UUID().uuidString, paths = NotificationPaths()
            defer { SessionStubProtocol.remove(run) }
            let store = try makeStore(run, paths: paths)
            store.queueNotification(value); await store.waitForNotificationRouting()
            XCTAssertTrue(paths.values.isEmpty); XCTAssertNil(store.openedMessage); XCTAssertNotNil(store.errorMessage)
        }
    }
    func testNotificationOwnerDoesNotFoldUnicodeTenantSpellings() {
        let hint = target(account:"scope-\u{00e9}")
        XCTAssertFalse(hint.permits(SessionOwner(accountId:"scope-e\u{0301}",principalId:"p",deviceId:"d")))
    }
    func testWrongEventEchoGatewaySequenceAndExpiredEventNeverOpenUnrelatedContent() async throws {
        for (value, status) in [(event(id:"wrong"),200),(event(gateway:"other"),200),(event(sequence:12),200),(event(),404)] {
            let run = UUID().uuidString, paths = NotificationPaths()
            defer { SessionStubProtocol.remove(run) }
            let store = try makeStore(run, value: value, status: status, paths: paths)
            store.queueNotification(target()); await store.waitForNotificationRouting()
            XCTAssertNil(store.openedMessage); XCTAssertNotNil(store.errorMessage)
        }
    }
    func testColdStartQueuesNotificationUntilStoreExists() async throws {
        let run = UUID().uuidString, paths = NotificationPaths()
        defer { SessionStubProtocol.remove(run) }
        let runtime = CloudRuntime.makeForTesting()
        runtime.openNotification(target())
        let store = try makeStore(run, paths: paths)
        runtime.store = store
        await store.waitForNotificationRouting()
        XCTAssertEqual(store.openedMessage?.deliveryId, "old-sms")
        store.openedMessage = nil
        store.queueNotification(target())
        try store.sessionCoordinator.clear() // Automatic expiry; explicit logout uses clearLocalSession().
        XCTAssertNotNil(store.pendingNotification)
        try store.sessionCoordinator.acceptLogin(login())
        store.processPendingNotification(); await store.waitForNotificationRouting()
        XCTAssertEqual(store.openedMessage?.deliveryId, "old-sms")
    }
    func testCallDetailsOpenExactGenerationWithoutEndingAnExistingCall() async throws {
        let run = UUID().uuidString, paths = NotificationPaths()
        defer { SessionStubProtocol.remove(run) }
        let store = try makeStore(run, value: event(type:"call.ended"), calls:[call("active-call", state:"active"),call("ended-call", state:"ended")], paths:paths)
        store.queueNotification(target(event:"call.ended")); await store.waitForNotificationRouting()
        XCTAssertEqual(store.openedCall?.callId, "ended-call"); XCTAssertEqual(store.openedCall?.generation, 2)
        XCTAssertEqual(store.presentedCall?.callId, "active-call"); XCTAssertTrue(store.callScreenHidden)
    }
    func testVoicemailOpensExactGatewayMemoAndNeverAnotherMemo() async throws {
        let store = CloudStore(loadSession:false)
        store.previewMode = true
        store.sessionCoordinator.usePreview(login())
        // Finish the login's disk load before installing the in-memory routing fixture.
        await store.voicemail.waitForSync()
        let item = VoicemailItem(id: "memo", callId:"c", actualLineId:"sim-2", peer:"13800000000", sha256:String(repeating:"a",count:64), generation:2,createdAt:1000,duration:1,bytes:16044,partial:false)
        store.voicemail.messages = [.init(gatewayId:"other",item:item,receiptId:"r1",acknowledged:true),.init(gatewayId:"g",item:item,receiptId:"r2",acknowledged:true)]
        let data = try JSONSerialization.data(withJSONObject:event(type:"voicemail.received"))
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let resolved = try decoder.decode(CloudEventDTO.self,from:data)
        await store.openNotificationContent(resolved,identity:store.credentials!.identity)
        XCTAssertTrue(store.openVoicemailInbox); XCTAssertEqual(store.openedVoicemail?.gatewayId,"g"); XCTAssertEqual(store.openedVoicemail?.receiptId,"r2")
    }
    func testLoginReplacementCancelsPendingNotificationNavigation() async throws {
        let run = UUID().uuidString, paths = NotificationPaths(), hold = DispatchSemaphore(value:0)
        defer { hold.signal(); SessionStubProtocol.remove(run) }
        let store = try makeStore(run, paths:paths, hold:hold)
        store.queueNotification(target()); let task = store.notificationTask
        for _ in 0..<100 { if !paths.values.isEmpty { break }; try await Task.sleep(for:.milliseconds(10)) }
        try store.sessionCoordinator.acceptLogin(login("other"))
        hold.signal(); await task?.value
        XCTAssertNil(store.openedMessage); XCTAssertFalse(store.notificationOpening)
    }
}

private final class NotificationPaths: @unchecked Sendable {
    private let state = Mutex<[String]>([])
    func append(_ value: String) { state.withLock { $0.append(value) } }
    var values: [String] { state.withLock { $0 } }
}
