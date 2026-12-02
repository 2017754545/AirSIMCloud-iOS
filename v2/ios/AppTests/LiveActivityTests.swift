import XCTest
@testable import AirSIMCloudV2

@MainActor final class LiveActivityTests: XCTestCase {
    private func call() -> CallDTO {
        CallDTO(gatewayId: "gateway-a", callId: "call-a", generation: 3, actualLineId: "sim-2", state: "active",
            peer: "13800000000", startedAt: 1000, activeAt: Date().addingTimeInterval(-60).timeIntervalSince1970 * 1000,
            endedAt: nil, terminalReason: nil)
    }
    private func snapshot(owner: UUID = UUID(), call: CallDTO? = nil, show: Bool = false) throws -> CloudActivitySnapshot {
        try XCTUnwrap(CloudActivityPresentation.snapshot(call: call ?? self.call(), owner: owner, name: "张伟",
            route: "Android 网关 · SIM 2", theme: "forest", verifiedAt: Date(), showCaller: show))
    }
    func testDefaultLockScreenContentHidesCallerAndHasNoAccessCredentials() throws {
        let value = try snapshot()
        XCTAssertEqual(value.state.displayName, "AirSIM 通话")
        let encoded = try JSONEncoder().encode(value.attributes) + JSONEncoder().encode(value.state)
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(text.contains("13800000000")); XCTAssertFalse(text.contains("张伟"))
        XCTAssertFalse(text.contains("access_token")); XCTAssertFalse(text.contains("refresh_token"))
        XCTAssertEqual(try snapshot(show: true).state.displayName, "张伟")
    }
    func testDeepLinkIdentityIncludesOwnerGatewayCallGenerationAndSIM() throws {
        let owner = UUID(), value = try snapshot(owner: owner), token = value.attributes.call.linkToken(owner: owner)
        XCTAssertEqual(token.count, 64)
        XCTAssertEqual(CloudDeepLink(url: value.attributes.url), .call(token))
        var input = call()
        input.gatewayId = "gateway-b"
        XCTAssertNotEqual(try snapshot(owner: owner, call: input).attributes.url, value.attributes.url)
        input = call(); input.callId = "another-call"
        XCTAssertNotEqual(try snapshot(owner: owner, call: input).attributes.url, value.attributes.url)
        input = call(); input.generation += 1
        XCTAssertNotEqual(try snapshot(owner: owner, call: input).attributes.url, value.attributes.url)
        input = call(); input.actualLineId = "sim-1"
        XCTAssertNotEqual(try snapshot(owner: owner, call: input).attributes.url, value.attributes.url)
        XCTAssertNotEqual(try snapshot().attributes.url, value.attributes.url)
        XCTAssertFalse(value.attributes.url.absoluteString.contains("gateway-a"))
        XCTAssertFalse(value.attributes.url.absoluteString.contains(owner.uuidString))
    }
    func testWidgetLinksCannotSupplyNumbersOrCallCommands() {
        XCTAssertEqual(CloudDeepLink(url: URL(string: "airsim-v2://dial")!), .dial)
        for raw in ["https://example.com/dial", "airsim-v2://dial?peer=10086", "airsim-v2://dial/10086",
                    "airsim-v2://call/10086", "airsim-v2://dial#hangup", "airsim-v2://user@dial", "airsim-v2://dial:42"] {
            XCTAssertNil(CloudDeepLink(url: URL(string: raw)!))
        }
        let store = CloudStore(loadSession: false)
        store.tab = 3; store.dialedNumber = "10086"
        store.open(.dial)
        XCTAssertEqual(store.tab, 1); XCTAssertEqual(store.dialedNumber, "10086")
        XCTAssertTrue(store.calls.isEmpty); XCTAssertNil(store.presentedCall)
        store.tab = 3; store.open(.call(String(repeating: "a", count: 64)))
        XCTAssertEqual(store.tab, 3)
    }
    func testOnlyActiveFreshConnectedCallShowsTimer() throws {
        let now = Date(), value = try snapshot()
        XCTAssertTrue(value.state.showsTimer(stale: false, now: now))
        XCTAssertFalse(value.state.showsTimer(stale: true, now: now))
        for phase in ["incoming", "dialing", "connecting", "held", "ending"] {
            var input = call(); input.state = phase
            XCTAssertFalse(try snapshot(call: input).state.showsTimer(stale: false, now: now))
        }
        var input = call(); input.activeAt = Date().addingTimeInterval(100).timeIntervalSince1970 * 1000
        XCTAssertFalse(try snapshot(call: input).state.showsTimer(stale: false, now: now))
        input.state = "ended"
        XCTAssertNil(CloudActivityPresentation.snapshot(call: input, owner: UUID(), name: "", route: "", theme: "system", verifiedAt: now, showCaller: false))
    }
    func testActivityRestorationEndsOtherOwnersBeforeRequestAndLogoutEndsAll() async throws {
        let backend = FakeLiveActivityBackend(), old = try snapshot(), next = try snapshot()
        backend.items = [.init(id: "old", attributes: old.attributes)]
        let controller = CloudLiveActivityController(backend: backend)
        controller.submit(next, foreground: true)
        await controller.settled()
        XCTAssertEqual(backend.events, ["end:old", "request"])
        XCTAssertEqual(backend.items.map(\.attributes), [next.attributes])
        controller.submit(nil, foreground: false)
        await controller.settled()
        XCTAssertTrue(backend.items.isEmpty)
    }
    func testBackgroundDoesNotStartActivityButCanUpdateExistingAndDisableEndsIt() async throws {
        let backend = FakeLiveActivityBackend(), value = try snapshot()
        let controller = CloudLiveActivityController(backend: backend)
        controller.submit(value, foreground: false)
        await controller.settled()
        XCTAssertTrue(backend.events.isEmpty)
        controller.submit(value, foreground: true)
        await controller.settled()
        controller.submit(value, foreground: false)
        await controller.settled()
        XCTAssertEqual(backend.events, ["request", "update:new"])
        backend.enabled = false
        controller.submit(value, foreground: false)
        await controller.settled()
        XCTAssertTrue(backend.items.isEmpty)
        XCTAssertFalse(controller.systemEnabled)
    }
    func testLateUpdateCannotEndReplacementActivity() async throws {
        let backend = FakeLiveActivityBackend(), old = try snapshot(), new = try snapshot()
        let controller = CloudLiveActivityController(backend: backend)
        controller.submit(old, foreground: true); await controller.settled()
        backend.block = true
        controller.submit(old, foreground: false)
        for _ in 0..<100 { if backend.resume != nil { break }; await Task.yield() }
        XCTAssertNotNil(backend.resume)
        controller.submit(nil, foreground: false)
        controller.submit(new, foreground: true)
        backend.resume?.resume(); backend.resume = nil; backend.block = false
        await controller.settled()
        XCTAssertEqual(backend.items.map(\.attributes), [new.attributes])
        XCTAssertEqual(backend.events, ["request", "update:new", "end:new", "request"])
    }
}

@MainActor private final class FakeLiveActivityBackend: CloudLiveActivityBackend {
    var enabled = true
    var items: [CloudActivityRecord] = []
    var records: [CloudActivityRecord] { items }
    var events: [String] = []
    var block = false
    var resume: CheckedContinuation<Void, Never>?
    func request(_ snapshot: CloudActivitySnapshot) throws {
        events.append("request"); items.append(.init(id: "new", attributes: snapshot.attributes))
    }
    func update(_ id: String, snapshot: CloudActivitySnapshot) async {
        events.append("update:"+id)
        if block { await withCheckedContinuation { resume = $0 } }
    }
    func end(_ id: String) async { events.append("end:"+id); items.removeAll { $0.id == id } }
}
