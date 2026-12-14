import XCTest
import Intents
@testable import AirSIMCloudV2

@MainActor final class SystemDialTests: XCTestCase {
    private func routedStore() throws -> CloudStore {
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {})
        try coordinator.restore(.init(accessToken: "fixture", session: .init(sessionId: "s", accountId: "a", principalId: "p", deviceId: "d", absoluteExpiresAt: Date().timeIntervalSince1970 * 1000 + 3600000)))
        let store = CloudStore(loadSession: false, sessionCoordinator: coordinator)
        store.previewMode = true // No network, CallKit or physical calls in this regression.
        let line = LineDTO(lineId: "sim1", slotIndex: 0, displayLabel: "SIM 1", carrierLabel: "", displayNumber: "", callCapable: true, smsCapable: true)
        let gateway = GatewayDTO(gatewayId: "g", kind: "android", online: true, capabilities: ["call"], lines: [line])
        store.gateways = [gateway]; store.selectedCallLine = LineSelection(gateway: gateway, line: line)
        return store
    }
    func testExternalLinkAlwaysNeedsExplicitConfirmationEvenWithDefaultLine() async throws {
        let store = try routedStore()
        XCTAssertTrue(store.receiveDialURL(URL(string: "voxora://call?number=10010")!))
        await store.processExternalDial(refreshFirst: false)
        XCTAssertEqual(store.externalDial?.peer, "10010"); XCTAssertTrue(store.choosingExternalLine)
        XCTAssertEqual(store.externalDialTitle, "呼叫 10010？"); XCTAssertNil(store.pendingDial)
        XCTAssertTrue(store.receiveDialURL(URL(string: "voxora://call?number=10086")!))
        XCTAssertEqual(store.externalDial?.peer, "10010", "A second link must not replace the number being confirmed")
        store.cancelExternalDial(); XCTAssertNil(store.externalDial); XCTAssertFalse(store.choosingExternalLine)
    }
    func testPhoneIntentStillTakesTheAutomaticRouteWithoutURLConfirmation() async throws {
        let store = try routedStore()
        XCTAssertTrue(store.receiveSystemDial("10010"))
        await store.processExternalDial(refreshFirst: false)
        XCTAssertNil(store.externalDial); XCTAssertFalse(store.choosingExternalLine)
    }
    func testPhoneIntentUsesOnlyTheExactPhoneHandle() {
        func person(_ value: String, type: INPersonHandleType = .phoneNumber) -> INPerson {
            INPerson(personHandle: INPersonHandle(value: value, type: type), nameComponents: nil,
                     displayName: "联系人", image: nil, contactIdentifier: nil, customIdentifier: nil)
        }
        XCTAssertEqual(SystemDialRequest.number(from: INStartAudioCallIntent(contacts: [person("+86 138 0000 0000")])), "+8613800000000")
        XCTAssertNil(SystemDialRequest.number(from: INStartAudioCallIntent(contacts: [person("13800000000"), person("13900000000")])))
        XCTAssertNil(SystemDialRequest.number(from: INStartAudioCallIntent(contacts: [person("13800000000", type: .emailAddress)])))
        XCTAssertNil(SystemDialRequest.number(from: INStartAudioCallIntent(contacts: [person("13800000000;123")])))
        XCTAssertNil(SystemDialRequest.number(from: NSUserActivity(activityType: "unrelated")))
    }
    func testDialURLsRejectExtraDestinationsAndPostDialSequences() {
        XCTAssertEqual(SystemDialRequest.number(from: URL(string: "tel:+8613800000000")!), "+8613800000000")
        XCTAssertEqual(SystemDialRequest.number(from: URL(string: "voxora://call?number=%2B8613800000000")!), "+8613800000000")
        for value in ["https://example.com/13800000000", "tel:13800000000;123", "tel://13800000000", "voxora://call?number=13800000000&number=13900000000"] {
            XCTAssertNil(SystemDialRequest.number(from: URL(string: value)!))
        }
    }
    func testRoutingPreferencesAreIsolatedByAccountMemberAndDevice() throws {
        let suite = "voxora-isolation-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = LinePreferences(defaults: defaults)
        let owner = SessionOwner(accountId: "a", principalId: "p", deviceId: "d")
        preferences.save("gateway/sim-2", owner: owner, sms: false)
        preferences.save("gateway/sim-1", owner: owner, sms: true)
        XCTAssertEqual(preferences.load(owner, sms: false), "gateway/sim-2")
        for other in [SessionOwner(accountId: "b", principalId: "p", deviceId: "d"), SessionOwner(accountId: "a", principalId: "q", deviceId: "d"), SessionOwner(accountId: "a", principalId: "p", deviceId: "e")] {
            XCTAssertNil(preferences.load(other, sms: false)); XCTAssertNil(preferences.load(other, sms: true))
        }
    }
    func testCallHistoryEnabledAndNormalAudioMessagesAreHidden() {
        XCTAssertTrue(CloudCallKit.configuration().includesCallsInRecents)
        for text in ["等待通话音频", "等待系统启用通话音频", "正在连接通话音频", "接通前仅收听", "通话媒体已连接"] { XCTAssertNil(CallAudioNotice.issue(for: text)) }
        XCTAssertEqual(CallAudioNotice.issue(for: "网关下行音频超时"), "网关下行音频超时")
        XCTAssertEqual(PhoneLocationDirectory.label("10010"), "中国联通 · 全国客服")
        XCTAssertNil(PhoneLocationDirectory.label("+8613800138000"), "Do not invent prefix metadata when no licensed database is bundled")
        XCTAssertNil(PhoneLocationDirectory.label("+12125550100"))
    }
}
