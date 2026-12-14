import XCTest
import Synchronization
@testable import AirSIMCloudV2

@MainActor final class RouteBindingTests: XCTestCase {
    func testSMSSearchFindsOlderContentBeforeDeduplicatingConversation() {
        let store = CloudStore(loadSession: false)
        let old = SMSDTO(gatewayId: "gateway-a", deliveryId: "old", actualLineId: "sim-1",
            direction: "incoming", peer: "13800000000", body: "Meeting CODE 4826", occurredAt: 1000)
        let latest = SMSDTO(gatewayId: "gateway-a", deliveryId: "latest", actualLineId: "sim-1",
            direction: "incoming", peer: "13800000000", body: "See you tomorrow", occurredAt: 2000)
        store.messages = [old, latest]
        XCTAssertEqual(store.latestMessages.map(\.id), [latest.id])
        XCTAssertEqual(store.searchMessages(" meeting code ").map(\.id), [old.id])
        XCTAssertEqual(store.searchMessages("\n  ").map(\.id), [latest.id])
        XCTAssertTrue(store.searchMessages("missing").isEmpty)
    }
    func testSMSSearchKeepsGatewayAndSIMThreadsSeparateAndMatchesContactName() {
        let store = CloudStore(loadSession: false)
        store.contacts = [LocalContact(id: "contact", name: "Alice", numbers: ["13800000000"])]
        func message(_ id: String, gateway: String = "gateway-a", line: String = "sim-1", body: String = "Token", at: Double) -> SMSDTO {
            SMSDTO(gatewayId: gateway, deliveryId: id, actualLineId: line,
                direction: "incoming", peer: "13800000000", body: body, occurredAt: at)
        }
        let old = message("old", at: 1)
        let latest = message("latest", body: "Unrelated", at: 2)
        let otherSIM = message("other-sim", line: "sim-2", at: 3)
        let otherGateway = message("other-gateway", gateway: "gateway-b", at: 4)
        store.messages = [old, latest, otherSIM, otherGateway]
        XCTAssertEqual(store.searchMessages("token").map(\.id), [otherGateway.id, otherSIM.id, old.id])
        XCTAssertEqual(store.searchMessages("ALICE").map(\.id), [otherGateway.id, otherSIM.id, latest.id])
        XCTAssertEqual(Set(store.searchMessages("token").map(\.threadId)).count, 3)
    }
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
    private func setup(_ scenario: RoutingScenario, defaults: UserDefaults? = nil) throws -> (String, CloudStore, CloudSessionCoordinator) {
        let run = UUID().uuidString
        SessionStubProtocol.install(run) { scenario.reply($0) }
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {})
        try coordinator.restore(auth("old"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SessionStubProtocol.self]
        config.httpAdditionalHeaders = ["x-airsim-unit-test": run]
        return (run, CloudStore(loadSession: false, sessionCoordinator: coordinator, configuration: config, lineDefaults: defaults), coordinator)
    }
    func testCallAndSMSPreferencesSurviveNewStoreAndRemovedSIMDoesNotSelectAnother() async throws {
        let suite = "voxora-route-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (firstRun, first, _) = try setup(RoutingScenario(), defaults: defaults)
        defer { SessionStubProtocol.remove(firstRun) }
        let firstOK = await first.refresh(); XCTAssertTrue(firstOK)
        first.chooseCallLine(first.callLines[1]); first.selectedSMSLine = first.smsLines[0]
        let (secondRun, second, _) = try setup(RoutingScenario(), defaults: defaults)
        defer { SessionStubProtocol.remove(secondRun) }
        let secondOK = await second.refresh(); XCTAssertTrue(secondOK)
        XCTAssertEqual(second.selectedCallLine?.line.id, "sim-2")
        XCTAssertEqual(second.selectedSMSLine?.line.id, "sim-1")
        let (removedRun, removed, _) = try setup(RoutingScenario(lines: ["sim-1"]), defaults: defaults)
        defer { SessionStubProtocol.remove(removedRun) }
        let removedOK = await removed.refresh(); XCTAssertTrue(removedOK); XCTAssertNil(removed.selectedCallLine)
        second.chooseCallLine(nil)
        let (thirdRun, third, _) = try setup(RoutingScenario(), defaults: defaults)
        defer { SessionStubProtocol.remove(thirdRun) }
        let thirdOK = await third.refresh(); XCTAssertTrue(thirdOK); XCTAssertNil(third.selectedCallLine)
        XCTAssertEqual(third.selectedSMSLine?.line.id, "sim-1")
    }
    func testSystemDialUsesDefaultImmediatelyAndWithoutDefaultWaitsOnlyForLineChoice() async throws {
        let (run, store, _) = try setup(RoutingScenario())
        defer { SessionStubProtocol.remove(run) }
        store.previewMode = true
        let gateway = gateway(); store.gateways = [gateway]
        store.chooseCallLine(.init(gateway: gateway, line: gateway.lines[1]))
        XCTAssertTrue(store.receiveSystemDial("+86 138 0000 0000"))
        await store.processExternalDial(refreshFirst: false)
        XCTAssertEqual(store.pendingDial?.peer, "+8613800000000")
        XCTAssertEqual(store.pendingDial?.route.line.id, "sim-2")
        store.cancelPendingDial(); store.chooseCallLine(nil)
        XCTAssertTrue(store.receiveSystemDial("13900000000"))
        await store.processExternalDial(refreshFirst: false)
        XCTAssertNil(store.pendingDial); XCTAssertTrue(store.choosingExternalLine)
        await store.completeExternalDial(route: store.callLines[0])
        XCTAssertEqual(store.pendingDial?.peer, "13900000000")
        XCTAssertEqual(store.pendingDial?.route.line.id, "sim-1")
        XCTAssertNil(store.externalDial)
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
    func testInitialCallSelectionRequiresChoiceEvenWithOneAvailableSIM() async throws {
        let scenario = RoutingScenario(lines: ["sim-2"]), (run, store, _) = try setup(scenario)
        defer { SessionStubProtocol.remove(run) }
        let refreshed = await store.refresh()
        XCTAssertTrue(refreshed)
        XCTAssertNil(store.selectedCallLine)
        XCTAssertEqual(store.selectedSMSLine?.line.id, "sim-2")
        XCTAssertTrue(scenario.commands.isEmpty)
    }
    func testAskEveryTimeClearsThePreferredCallLineAcrossRefresh() async throws {
        let scenario = RoutingScenario(lines: ["sim-2"]), (run, store, _) = try setup(scenario)
        defer { SessionStubProtocol.remove(run) }
        var refreshed = await store.refresh(); XCTAssertTrue(refreshed)
        store.chooseCallLine(try XCTUnwrap(store.callLines.first))
        refreshed = await store.refresh(); XCTAssertTrue(refreshed)
        XCTAssertEqual(store.selectedCallLine?.line.id, "sim-2")
        store.chooseCallLine(nil)
        refreshed = await store.refresh(); XCTAssertTrue(refreshed)
        XCTAssertNil(store.selectedCallLine); XCTAssertTrue(scenario.commands.isEmpty)
    }
    func testDTMFUsesExactActiveCallAndRejectsStaleOrInvalidRequests() async throws {
        let scenario = RoutingScenario(), (run, store, _) = try setup(scenario)
        defer { SessionStubProtocol.remove(run) }
        let active = CallDTO(gatewayId: "gateway-a", callId: "dtmf-call", generation: 3, actualLineId: "sim-2", state: "active", peer: "10086", startedAt: 1)
        store.calls = [active]
        var stale = active; stale.generation = 2
        var accepted = await store.controlCall(stale, kind: "dtmf", digit: "1")
        XCTAssertFalse(accepted)
        accepted = await store.controlCall(active, kind: "dtmf", digit: "+")
        XCTAssertFalse(accepted)
        accepted = await store.controlCall(active, kind: "dtmf", digit: "12")
        XCTAssertFalse(accepted)
        var ended = active; ended.state = "ended"; store.calls = [ended]
        accepted = await store.controlCall(active, kind: "dtmf", digit: "1")
        XCTAssertFalse(accepted); XCTAssertTrue(scenario.commands.isEmpty)
        store.calls = [active]
        accepted = await store.controlCall(active, kind: "dtmf", digit: "#")
        XCTAssertTrue(accepted); XCTAssertEqual(scenario.commands.count, 1)
        let command = try XCTUnwrap(scenario.commands.first)
        XCTAssertEqual(command.kind, "dtmf"); XCTAssertEqual(command.digit, "#")
        XCTAssertEqual(command.callID, "dtmf-call"); XCTAssertEqual(command.generation, 3)
        XCTAssertEqual(command.callLine, "sim-2"); XCTAssertEqual(command.gateway, "gateway-a")
    }
    func testSMSConfirmationKeepsItsOwnTextNumberAndSIMAfterSelectionChanges() async throws {
        let scenario = RoutingScenario(), (run, store, _) = try setup(scenario)
        // This fixture checks immutable route/draft binding. Cryptographic
        // framing and pinned-key rejection have their own coverage below.
        store.encodeSMS={text,_,_,_,_,_ in text}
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
    func testSMSSendWithoutTrustedDeviceKeyDoesNotSubmitCommand() async throws {
        guard E2ESMSCodec.required else {return}
        let scenario=RoutingScenario(),(run,store,_)=try setup(scenario)
        defer {SessionStubProtocol.remove(run)}
        let original=gateway();store.gateways=[original]
        let draft=try XCTUnwrap(store.prepareSMS(peer:"10086",text:"unpaired fixture",route:.init(gateway:original,line:original.lines[0])))
        let sent=await store.sendSMS(draft)
        XCTAssertFalse(sent);XCTAssertTrue(scenario.commands.isEmpty);XCTAssertNotNil(store.errorMessage)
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
    struct Command: Sendable { let gateway, line, peer, text, operation, auth, kind, digit, callID, callLine: String; let generation: Int }
    private let recorded = Mutex<[Command]>([])
    private let lines: [String]
    init(lines: [String] = ["sim-1", "sim-2"]) { self.lines = lines }
    var commands: [Command] { recorded.withLock { $0 } }
    func reply(_ request: URLRequest) -> SessionStubProtocol.Reply {
        let object: [String: Any]
        if request.httpMethod == "POST" {
            let body = (try? JSONSerialization.jsonObject(with: SessionStubProtocol.body(request))) as? [String: Any] ?? [:]
            let payload = body["payload"] as? [String: Any] ?? [:], operation = body["command_id"] as? String ?? ""
            let call = body["call"] as? [String: Any] ?? [:]
            recorded.withLock { $0.append(.init(gateway: body["gateway_id"] as? String ?? "", line: body["requested_line_id"] as? String ?? "",
                peer: payload["peer"] as? String ?? "", text: payload["text"] as? String ?? "", operation: operation,
                auth: request.value(forHTTPHeaderField: "Authorization") ?? "",
                kind: body["kind"] as? String ?? "", digit: payload["digit"] as? String ?? "",
                callID: call["call_id"] as? String ?? "", callLine: call["actual_line_id"] as? String ?? "", generation: call["generation"] as? Int ?? 0)) }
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
