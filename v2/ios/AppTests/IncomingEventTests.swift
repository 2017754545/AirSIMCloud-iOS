import XCTest
import Synchronization
@testable import AirSIMCloudV2

private final class IncomingRequests: Sendable {
    private let storage = Mutex<[String]>([])
    func append(_ path: String) { storage.withLock { $0.append(path) } }
    var paths: [String] { storage.withLock { $0 } }
}

@MainActor final class IncomingEventTests: XCTestCase {
    private struct Scenario: Sendable {
        let event: Data
        let calls: Data
        var eventStatus = 200
    }
    private func call(_ id: String = "call-a", gateway: String = "g", generation: Int = 2,
                      line: String = "sim-2", state: String = "incoming") -> [String: Any] {
        ["gateway_id": gateway, "call_id": id, "generation": generation, "actual_line_id": line,
         "state": state, "peer": "13800000000", "started_at": 1000]
    }
    private func scenario(calls: [[String: Any]]? = nil, eventID: String = "evt-1",
                          eventType: String = "call.incoming", status: Int = 200) throws -> Scenario {
        Scenario(event: try JSONSerialization.data(withJSONObject: ["event": [
            "event_id": eventID, "gateway_id": "g", "event": eventType, "sequence": 7,
            "payload": ["call_id": "call-a", "generation": 2, "actual_line_id": "sim-2"]]]),
            calls: try JSONSerialization.data(withJSONObject: ["calls": calls ?? [call()]]), eventStatus: status)
    }
    private func makeStore(_ run: String, scenario: Scenario, requests: IncomingRequests) throws -> CloudStore {
        SessionStubProtocol.install(run) { request in
            let path = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.percentEncodedPath
            requests.append(path)
            switch path {
            case "/v2/events/evt-1", "/v2/events/evt%2Fone":
                return .init(status: scenario.eventStatus, body: scenario.event)
            case "/v2/calls/recent": return .init(status: 200, body: scenario.calls)
            case "/v2/gateways": return .init(status: 200, body: Data(#"{"gateways":[]}"#.utf8))
            case "/v2/sms/messages": return .init(status: 200, body: Data(#"{"messages":[]}"#.utf8))
            case "/v2/events": return .init(status: 200, body: Data(#"{"events":[],"next_after":0}"#.utf8))
            default: return .init(status: 500, body: Data(#"{"error":"unexpected-test-request"}"#.utf8))
            }
        }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {})
        let now = Date().timeIntervalSince1970 * 1000
        try coordinator.restore(SessionCredentials(accessToken: "fixture", session: .init(sessionId: "s", accountId: "a",
            principalId: "p", deviceId: "d", absoluteExpiresAt: now + 3_600_000), localSessionId: "login", verifiedAt: now))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionStubProtocol.self]
        configuration.httpAdditionalHeaders = ["x-airsim-unit-test": run]
        return CloudStore(loadSession: false, sessionCoordinator: coordinator, configuration: configuration)
    }
    func testPreviouslyAcknowledgedIncomingEventResolvesWithoutDrainingBacklog() async throws {
        let run = UUID().uuidString, requests = IncomingRequests()
        defer { SessionStubProtocol.remove(run) }
        let store = try makeStore(run, scenario: scenario(), requests: requests)
        let result = await store.synchronizeEvents(eventId: "evt-1")
        let resolved = try XCTUnwrap(result)
        XCTAssertEqual(resolved.gatewayId, "g"); XCTAssertEqual(resolved.callId, "call-a")
        XCTAssertEqual(resolved.generation, 2); XCTAssertEqual(resolved.actualLineId, "sim-2")
        XCTAssertFalse(requests.paths.contains("/v2/events") || requests.paths.contains { $0.hasSuffix("/ack") },
            "The call must bind before a potentially large pending-event backlog is drained")
    }
    func testIncomingHintNeverSelectsAnotherGatewayGenerationLineOrEndedCall() async throws {
        for wrong in [call(gateway: "other"), call(generation: 3), call(line: "sim-1"), call(state: "ended")] {
            let run = UUID().uuidString, requests = IncomingRequests()
            defer { SessionStubProtocol.remove(run) }
            let store = try makeStore(run, scenario: scenario(calls: [wrong]), requests: requests)
            let result = await store.synchronizeEvents(eventId: "evt-1")
            XCTAssertNil(result, "A push hint cannot authorize a different or ended call")
        }
    }
    func testWrongEventTypesEchoesAndExpiredEventsCannotBecomeCalls() async throws {
        for fixture in [try scenario(eventID: "other"), try scenario(eventType: "sms.received"), try scenario(status: 404)] {
            let run = UUID().uuidString, requests = IncomingRequests()
            defer { SessionStubProtocol.remove(run) }
            let store = try makeStore(run, scenario: fixture, requests: requests)
            let result = await store.synchronizeEvents(eventId: "evt-1")
            XCTAssertNil(result)
            if fixture.eventStatus == 404 { XCTAssertNil(store.errorMessage) }
        }
    }
    func testIncomingEventIdentifierIsEscapedAsOnePathSegment() async throws {
        let run = UUID().uuidString, requests = IncomingRequests()
        defer { SessionStubProtocol.remove(run) }
        let store = try makeStore(run, scenario: scenario(eventID: "evt/one"), requests: requests)
        let result = await store.synchronizeEvents(eventId: "evt/one")
        XCTAssertNotNil(result)
        XCTAssertTrue(requests.paths.contains("/v2/events/evt%2Fone"))
    }
    func testAnotherIncomingCallCannotReplaceThePresentedCallDuringRefresh() async throws {
        let run = UUID().uuidString, requests = IncomingRequests()
        defer { SessionStubProtocol.remove(run) }
        let store = try makeStore(run, scenario: scenario(calls: [call("new-incoming"), call(state: "active")]), requests: requests)
        store.presentedCall = CallDTO(gatewayId: "g", callId: "call-a", generation: 2, actualLineId: "sim-2",
            state: "active", peer: "13800000000", startedAt: 1000)
        let refreshed = await store.refresh()
        XCTAssertTrue(refreshed); XCTAssertEqual(store.presentedCall?.callId, "call-a")
        XCTAssertEqual(store.presentedCall?.state, "active")
    }
    func testRefreshPrefersAnActiveCallOnLaunchAndMovesOnAfterThePresentedCallEnds() async throws {
        for state in ["active", "ended"] {
            let run = UUID().uuidString, requests = IncomingRequests()
            defer { SessionStubProtocol.remove(run) }
            let store = try makeStore(run, scenario: scenario(calls: [call("new-incoming"), call(state: state)]), requests: requests)
            if state == "ended" {
                store.presentedCall = CallDTO(gatewayId: "g", callId: "call-a", generation: 2, actualLineId: "sim-2",
                    state: "active", peer: "13800000000", startedAt: 1000)
            }
            let refreshed = await store.refresh()
            XCTAssertTrue(refreshed)
            XCTAssertEqual(store.presentedCall?.callId, state == "active" ? "call-a" : "new-incoming")
        }
    }
}
