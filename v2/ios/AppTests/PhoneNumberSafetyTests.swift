import XCTest
@testable import AirSIMCloudV2

@MainActor final class PhoneNumberSafetyTests: XCTestCase {
    func testFormattingPreservesDestinationAndRejectsUnsupportedSequences() {
        XCTAssertEqual(PhoneNumberText.dialable("+86 (138) 0000-0000"), "+8613800000000")
        XCTAssertEqual(PhoneNumberText.dialable("138\u{00a0}0000\u{202f}0000"), "13800000000")
        XCTAssertEqual(PhoneNumberText.dialable("*#06#"), "*#06#")
        for invalid in ["13800000000,123", "13800000000;123", "13800000000 ext 123",
                        "13800000000转123", "138\n00000000", "++8613800000000", "138+000", "+", "   "] {
            XCTAssertNil(PhoneNumberText.dialable(invalid), invalid)
        }
    }

    func testContactSearchMatchesFormattedDigitsWithoutTreatingNameDigitsAsPhoneQueries() {
        let contact = LocalContact(id: "contact", name: "Alice", numbers: ["+86 (138) 0000-0000"])
        for query in ["alice", "1380000", "138 0000", "+86", " "] {
            XCTAssertTrue(contact.matches(query), query)
        }
        XCTAssertFalse(contact.matches("missing"))
        XCTAssertFalse(contact.matches("missing138"))
        XCTAssertFalse(contact.matches("1390000"))
    }

    func testCallAndSMSUseTheSameConfirmedCanonicalDestination() async throws {
        let coordinator = CloudSessionCoordinator(persist: { _ in }, erase: {})
        let store = CloudStore(loadSession: false, sessionCoordinator: coordinator)
        store.previewMode = true
        let now = Date().timeIntervalSince1970 * 1000
        coordinator.usePreview(SessionCredentials(accessToken: "preview-no-network", session:
            LoginSession(sessionId: "session", accountId: "a", principalId: "p", deviceId: "d",
                         absoluteExpiresAt: now + 3_600_000), localSessionId: "phone-number-test", verifiedAt: now))
        let line = LineDTO(lineId: "sim-1", slotIndex: 0, displayLabel: "主卡", carrierLabel: "CMCC",
                           displayNumber: "13800000000", callCapable: true, smsCapable: true)
        let gateway = GatewayDTO(gatewayId: "gateway", kind: "android", online: true,
                                 capabilities: ["call", "sms"], lines: [line])
        store.gateways = [gateway]
        let route = LineSelection(gateway: gateway, line: line)
        await store.dial(peer: "+86 (138) 0000-0000", route: route)
        XCTAssertEqual(store.pendingDial?.peer, "+8613800000000")
        store.cancelPendingDial()
        await store.dial(peer: "13800000000,123", route: route)
        XCTAssertNil(store.pendingDial)
        let draft = try XCTUnwrap(store.prepareSMS(peer: "+86 (138) 0000-0000", text: "test", route: route))
        XCTAssertEqual(draft.peer, "+8613800000000")
        XCTAssertNil(store.prepareSMS(peer: "13800000000;123", text: "test", route: route))
    }
}
