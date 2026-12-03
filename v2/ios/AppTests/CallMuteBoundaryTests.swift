import XCTest
@testable import AirSIMCloudV2

@MainActor final class CallMuteBoundaryTests: XCTestCase {
    func testMutePersistsWithinOneCallButNeverLeaksIntoTheNextCall() {
        let audio = CloudAudioController(api: CloudAPI())
        let auth = SessionCredentials(accessToken: "fixture", session: .init(sessionId: "s", accountId: "a",
            principalId: "p", deviceId: "d", absoluteExpiresAt: Date().timeIntervalSince1970 * 1000 + 60_000), localSessionId: "login")
        let gateway = GatewayDTO(gatewayId: "g", kind: "android", online: true, capabilities: ["media"], lines: [])
        var call = CallDTO(gatewayId: "g", callId: "call", generation: 1, actualLineId: "sim-1", state: "dialing", peer: "", startedAt: 0)
        audio.update(call: call, auth: auth, gateway: gateway)
        audio.setMuted(true)
        call.state = "active"; audio.update(call: call, auth: auth, gateway: gateway)
        XCTAssertTrue(audio.muted, "Early-to-active is still the same call")
        audio.update(call: call, auth: auth, gateway: gateway)
        XCTAssertTrue(audio.muted)
        call.generation += 1; audio.update(call: call, auth: auth, gateway: gateway)
        XCTAssertFalse(audio.muted, "A replacement call must not inherit mute")
        audio.setMuted(true); audio.endCall()
        XCTAssertFalse(audio.muted)
    }
    func testLateSystemMuteCannotAffectReplacementAndPreBindIntentIsDeliveredOnce() {
        var registry = CallMuteRegistry()
        let old = UUID(), current = UUID()
        registry.register(old)
        XCTAssertEqual(registry.receive(old, muted: true, bound: false), .pending)
        registry.remove(old); registry.register(current)
        XCTAssertEqual(registry.receive(old, muted: true, bound: true), .unknown)
        XCTAssertNil(registry.bind(current))
        XCTAssertEqual(registry.receive(current, muted: true, bound: false), .pending)
        XCTAssertEqual(registry.bind(current), true)
        XCTAssertNil(registry.bind(current), "Later snapshots must not reapply an old system mute")
        XCTAssertEqual(registry.receive(current, muted: false, bound: true), .apply)
        registry.remove(current)
        XCTAssertEqual(registry.receive(current, muted: false, bound: false), .unknown)
        XCTAssertTrue(registry.ids.isEmpty)
    }
}
