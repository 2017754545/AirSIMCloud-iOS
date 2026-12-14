import XCTest
import CallKit
@testable import AirSIMCloudV2

@MainActor final class CallKitPresentationTests: XCTestCase {
    private func login(_ account: String) -> SessionCredentials {
        SessionCredentials(accessToken: String(repeating: "A", count: 43), session: LoginSession(sessionId: UUID().uuidString,
            accountId: account, principalId: "owner", deviceId: "iphone", absoluteExpiresAt: Date().addingTimeInterval(3600).timeIntervalSince1970 * 1000),
            localSessionId: UUID().uuidString)
    }
    func testColdStartContactLookupReportsOnlyTheContactName() async {
        let store = CloudStore(loadSession: false)
        store.sessionCoordinator.usePreview(login("account-a"))
        store.callerNameLookup = { _ in "李娜" }
        let name = await store.resolveSystemCallerName("+8613800138000")
        XCTAssertEqual(name, "李娜")
        XCTAssertEqual(store.displayName("13800138000"), "李娜")
        store.sessionCoordinator.usePreview(login("account-b"))
        XCTAssertEqual(store.displayName("13800138000"), "13800138000")
    }
    func testANameLookupCompletingAfterAccountReplacementCannotUpdateTheNewAccount() async {
        let store = CloudStore(loadSession: false), gate = ControlledCallerLookup()
        store.sessionCoordinator.usePreview(login("account-a"))
        store.callerNameLookup = { _ in await gate.lookup() }
        let request = Task { await store.resolveSystemCallerName("13800138000") }
        await gate.waitUntilRequested()
        store.sessionCoordinator.usePreview(login("account-b"))
        await gate.finish("旧账号联系人")
        let result = await request.value
        XCTAssertNil(result)
        XCTAssertEqual(store.displayName("13800138000"), "13800138000")
    }
    func testSystemRecentsReceiveContactNameAndAnUnmodifiedPhoneHandle() {
        let store = CloudStore(loadSession: false)
        store.contacts = [LocalContact(id: "contact", name: "张伟", numbers: ["13800138000"])]
        let update = CloudCallKit.presentation(peer: "+8613800138000", name: store.systemCallerName("+8613800138000"))
        XCTAssertEqual(update.remoteHandle?.type, .phoneNumber)
        XCTAssertEqual(update.remoteHandle?.value, "+8613800138000")
        XCTAssertEqual(update.localizedCallerName, "张伟")
    }
    func testUnknownMobileNumberDoesNotCopyLocationIntoSystemRecents() throws {
        let store = CloudStore(loadSession: false)
        let peer = "+8613800138000"
        XCTAssertNil(PhoneLocationDirectory.shared, "The unverified prefix database must not ship in this release")
        let update = CloudCallKit.presentation(peer: peer, name: store.systemCallerName(peer))
        XCTAssertEqual(update.remoteHandle?.type, .phoneNumber)
        XCTAssertEqual(update.remoteHandle?.value, peer)
        XCTAssertEqual(update.localizedCallerName, peer)
    }
    func testUnknownAndServiceNumbersDoNotAcquireInventedLocation() {
        let store = CloudStore(loadSession: false)
        for peer in ["10086", "+12125550100"] {
            let update = CloudCallKit.presentation(peer: peer, name: store.systemCallerName(peer))
            XCTAssertEqual(update.remoteHandle?.value, peer)
            XCTAssertEqual(update.localizedCallerName, peer)
        }
    }
    func testSystemControlsOnlyAdvertiseImplementedCapabilities() {
        let call = CloudCallKit.presentation(peer: "13800138000", name: "测试来电")
        XCTAssertTrue(call.supportsDTMF)
        XCTAssertFalse(call.hasVideo)
        XCTAssertFalse(call.supportsHolding)
        XCTAssertFalse(call.supportsGrouping)
        XCTAssertFalse(call.supportsUngrouping)
        XCTAssertFalse(CloudCallKit.presentation(name: "本机测试", dtmf: false).supportsDTMF)
    }
    func testSlowContactLookupDoesNotDelayStartingTheSystemCall() async {
        let store = CloudStore(loadSession: false), gate = ControlledCallerLookup()
        store.sessionCoordinator.usePreview(login("account-a"))
        let line = LineDTO(lineId: "sim-1", slotIndex: 0, displayLabel: "SIM1", carrierLabel: "", displayNumber: "",
            callCapable: true, smsCapable: true)
        let gateway = GatewayDTO(gatewayId: "gateway-a", kind: "android", online: true, capabilities: ["call", "sms"], lines: [line])
        store.gateways = [gateway]
        store.requestMicrophonePermission = { true }; store.prepareCallAudio = {}
        store.callerNameLookup = { _ in await gate.lookup() }
        var initial: [String] = [], enriched: [String] = []
        let updated = expectation(description: "The started call gains the resolved contact name")
        store.beginSystemCall = { request in initial.append(request.displayName) }
        store.updateSystemCallerName = { _, peer, name in
            XCTAssertEqual(peer, "13800138000"); enriched.append(name); updated.fulfill()
        }
        let request = Task { await store.dial(peer: "13800138000", route: LineSelection(gateway: gateway, line: line)) }
        await gate.waitUntilRequested()
        XCTAssertEqual(initial, ["13800138000"], "Call setup must precede a blocked Contacts lookup")
        XCTAssertTrue(enriched.isEmpty)
        await gate.finish("李娜")
        await request.value
        await fulfillment(of: [updated], timeout: 2)
        XCTAssertEqual(enriched, ["李娜"])
    }
}

private actor ControlledCallerLookup {
    private var requested = false
    private var started: CheckedContinuation<Void, Never>?
    private var result: CheckedContinuation<String?, Never>?
    func lookup() async -> String? {
        await withCheckedContinuation { continuation in
            result = continuation; requested = true; started?.resume(); started = nil
        }
    }
    func waitUntilRequested() async {
        if !requested { await withCheckedContinuation { started = $0 } }
    }
    func finish(_ name: String) { result?.resume(returning: name); result = nil }
}
