import XCTest
import Synchronization
@testable import AirSIMCloudV2

@MainActor final class RouteBindingTests: XCTestCase {
    private func line(_ id: String, slot: Int) -> LineDTO {
        .init(lineId: id, slotIndex: slot, displayLabel: id, carrierLabel: "", displayNumber: "",
              callCapable: true, smsCapable: true)
    }
    private func gateway(lines: [String] = ["sim-1", "sim-2"], online: Bool = true) -> GatewayDTO {
        .init(gatewayId: "gateway-a", kind: "android", online: online, capabilities: ["call", "sms"],
              lines: lines.map { line($0, slot: $0 == "sim-1" ? 0 : 1) })
    }
    private func auth(_ token: String) -> SessionCredentials {
        let now = Date().timeIntervalSince1970 * 1000
        return .init(accessToken: token, session: .init(sessionId: "session-"+token, accountId: "fixture-account",
            principalId: "fixture-owner", deviceId: "fixture-iphone", absoluteExpiresAt: now+3_600_000),
            localSessionId: UUID().uuidString, verifiedAt: now)
    }
    private func setup(_ scenario: RoutingScenario) throws -> (String, CloudStore, CloudSessionCoordinator) {
        let run = UUID().uuidString
        SessionStubProtocol.install(run) { scenario.reply($0) }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {})
        try coordinator.restore(auth("old"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionStubProtocol.self]
        config.httpAdditionalHeaders = ["x-airsim-unit-test": run]
        return (run, CloudStore(loadSession: false, sessionCoordinator: coordinator, configuration: config), coordinator)
    }
    func testSnapshotDoesNotReplaceRemovedExplicitCallOrSMSSelectionWithAnotherSIM() async throws {
        let scenario = RoutingScenario(lines: ["sim-2"]), (run, store, _) = try setup(scenario)
        defer { SessionStubProtocol.remove(run) }
        let old = gateway()
        store.gateways = [old]
        store.selectedCallLine = .init(gateway: old, line: old.lines[0])
        store.selectedSMSLine = store.selectedCallLine
        let refreshed = await store.refresh()
        XCTAssertTrue(refreshed)
        XCTAssertEqual(store.callLines.map(\.line.id), ["sim-2"])
        XCTAssertNil(store.selectedCallLine); XCTAssertNil(store.selectedSMSLine)
        let refreshedAgain = await store.refresh()
        XCTAssertTrue(refreshedAgain)
        XCTAssertNil(store.selectedCallLine); XCTAssertNil(store.selectedSMSLine)
        let choice = try XCTUnwrap(store.callLines.first)
        store.selectedCallLine = choice; store.selectedSMSLine = choice
        let afterExplicitChoice = await store.refresh()
        XCTAssertTrue(afterExplicitChoice)
        XCTAssertEqual(store.selectedCallLine?.line.id, "sim-2")
        XCTAssertEqual(store.selectedSMSLine?.line.id, "sim-2")
        XCTAssertTrue(scenario.commands.isEmpty)
    }
    func testInitialSelectionCanUseOneAvailableSIMWhenUserHasNotChosenAnother() async throws {
        let scenario = RoutingScenario(lines: ["sim-2"]), (run, store, _) = try setup(scenario)
        defer { SessionStubProtocol.remove(run) }
        let refreshed = await store.refresh()
        XCTAssertTrue(refreshed)
        XCTAssertEqual(store.selectedCallLine?.line.id, "sim-2")
        XCTAssertEqual(store.selectedSMSLine?.line.id, "sim-2")
        XCTAssertTrue(scenario.commands.isEmpty)
    }
    func testSMSConfirmationKeepsItsOwnTextNumberAndSIMAfterSelectionChanges() async throws {
        let scenario = RoutingScenario(), (run, store, _) = try setup(scenario)
        defer { SessionStubProtocol.remove(run) }
        let original = gateway(); store.gateways = [original]
        let draft = try XCTUnwrap(store.prepareSMS(peer: "10086", text: "fixture original message",
            route: .init(gateway: original, line: original.lines[0])))
        store.selectedSMSLine = .init(gateway: original, line: original.lines[1])
        let sent = await store.sendSMS(draft)
        XCTAssertTrue(sent)
        let request = try XCTUnwrap(scenario.commands.first)
        XCTAssertEqual(scenario.commands.count, 1)
        XCTAssertEqual(request.gateway, "gateway-a"); XCTAssertEqual(request.line, "sim-1")
        XCTAssertEqual(request.peer, "10086"); XCTAssertEqual(request.text, "fixture original message")
        XCTAssertEqual(request.operation, draft.id.uuidString.lowercased())
        XCTAssertEqual(request.auth, "Bearer old")
    }
    func testSMSConfirmationCannotMoveToAReplacementLogin() async throws {
        let scenario = RoutingScenario(), (run, store, coordinator) = try setup(scenario)
        defer { SessionStubProtocol.remove(run) }
        let original = gateway(); store.gateways = [original]
        let draft = try XCTUnwrap(store.prepareSMS(peer: "10086", text: "fixture message",
            route: .init(gateway: original, line: original.lines[0])))
        try coordinator.acceptLogin(auth("new"))
        let sent = await store.sendSMS(draft)
        XCTAssertFalse(sent); XCTAssertTrue(scenario.commands.isEmpty)
    }
    func testUnavailableConfirmedSMSLineNeverFallsBackOrSubmits() async throws {
        for missing in [true, false] {
            let scenario = RoutingScenario(), (run, store, _) = try setup(scenario)
            defer { SessionStubProtocol.remove(run) }
            let original = gateway(); store.gateways = [original]
            let draft = try XCTUnwrap(store.prepareSMS(peer: "10086", text: "fixture message",
                route: .init(gateway: original, line: original.lines[0])))
            let changed = gateway(lines: missing ? ["sim-2"] : ["sim-1", "sim-2"], online: missing)
            store.gateways = [changed]
            store.selectedSMSLine = .init(gateway: changed, line: changed.lines.last!)
            let sent = await store.sendSMS(draft)
            XCTAssertFalse(sent); XCTAssertTrue(scenario.commands.isEmpty)
        }
    }
}

private final class RoutingScenario: @unchecked Sendable {
    struct Command: Sendable { let gateway, line, peer, text, operation, auth: String }
    private let recorded = Mutex<[Command]>([])
    private let lines: [String]
    init(lines: [String] = ["sim-1", "sim-2"]) { self.lines = lines }
    var commands: [Command] { recorded.withLock { $0 } }
    func reply(_ request: URLRequest) -> SessionStubProtocol.Reply {
        let object: [String: Any]
        if request.httpMethod == "POST" {
            let body = (try? JSONSerialization.jsonObject(with: SessionStubProtocol.body(request))) as? [String: Any] ?? [:]
            let payload = body["payload"] as? [String: Any] ?? [:], operation = body["command_id"] as? String ?? ""
            recorded.withLock { $0.append(.init(gateway: body["gateway_id"] as? String ?? "", line: body["requested_line_id"] as? String ?? "",
                peer: payload["peer"] as? String ?? "", text: payload["text"] as? String ?? "", operation: operation,
                auth: request.value(forHTTPHeaderField: "Authorization") ?? "")) }
            object = ["command_id": operation, "state": "completed"]
        } else if request.url!.path.hasSuffix("gateways") {
            object = ["gateways": [["gateway_id": "gateway-a", "kind": "android", "online": true, "capabilities": ["call", "sms"],
                "lines": lines.map { ["line_id": $0, "slot_index": $0 == "sim-1" ? 0 : 1, "display_label": $0,
                    "carrier_label": "", "display_number": "", "call_capable": true, "sms_capable": true] as [String: Any] }]]]
        } else if request.url!.path.hasSuffix("recent") { object = ["calls": []] }
        else { object = ["messages": []] }
        return .init(status: 200, body: try! JSONSerialization.data(withJSONObject: object))
    }
}
