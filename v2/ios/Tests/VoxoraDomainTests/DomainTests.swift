import XCTest
@testable import VoxoraDomain

final class DomainTests: XCTestCase {
    func testRoutingIdentifiersPreserveExactUTF8AcrossEqualityHashingAndOrdering() throws {
        let composed = try CloudID(rawValue: "tenant-\u{00e9}")
        let decomposed = try CloudID(rawValue: "tenant-e\u{0301}")
        XCTAssertNotEqual(composed, decomposed)
        XCTAssertEqual(Set([composed, decomposed]).count, 2)
        XCTAssertTrue(composed < decomposed || decomposed < composed)
        XCTAssertEqual(try JSONDecoder().decode(CloudID.self, from: JSONEncoder().encode(composed)), composed)
    }
    func testIdentifierRejectsControlsAndOversizedUTF8() throws {
        XCTAssertThrowsError(try CloudID(rawValue: "bad\nvalue"))
        XCTAssertThrowsError(try CloudID(rawValue: String(repeating: "中", count: 43)))
        XCTAssertNoThrow(try CloudID(rawValue: String(repeating: "中", count: 42)))
    }

    func testGatewayRejectsDuplicateSlotsAndDefaults() throws {
        let first = try line(id: "line-1", slot: 0, defaultCall: true)
        let duplicateSlot = try line(id: "line-2", slot: 0)
        XCTAssertThrowsError(try gateway(lines: [first, duplicateSlot]))

        let secondDefault = try line(id: "line-2", slot: 1, defaultCall: true)
        XCTAssertThrowsError(try gateway(lines: [first, secondDefault]))
    }

    func testRecentCallbackUsesOriginalActualLineInsteadOfDialerSelection() throws {
        let first = try line(id: "line-1", slot: 0)
        let second = try line(id: "line-2", slot: 1)
        let recent = try recent(actualLine: second.identity)
        let decision = RecentCallbackResolver.resolve(recent: recent, gateway: try gateway(lines: [first, second]))
        XCTAssertEqual(decision, .route(line: second, usedFallback: false))
    }

    func testRecentCallbackSingleLineFallbackIsExplicit() throws {
        let missing = try line(id: "line-old", slot: 1)
        let available = try line(id: "line-new", slot: 0)
        let decision = RecentCallbackResolver.resolve(
            recent: try recent(actualLine: missing.identity),
            gateway: try gateway(lines: [available])
        )
        XCTAssertEqual(decision, .route(line: available, usedFallback: true))
    }

    func testRecentCallbackMultipleLinesRequiresChoice() throws {
        let missing = try line(id: "line-old", slot: 2)
        let first = try line(id: "line-1", slot: 0)
        let second = try line(id: "line-2", slot: 1)
        let decision = RecentCallbackResolver.resolve(
            recent: try recent(actualLine: missing.identity),
            gateway: try gateway(lines: [first, second])
        )
        XCTAssertEqual(decision, .choose(lines: [first, second]))
    }

    func testRecentCallbackNeverBorrowsAnotherGateway() throws {
        let current = try line(id: "line-1", slot: 0)
        let recent = try recent(actualLine: current.identity)
        let other = try GatewaySnapshot(
            deviceID: CloudID(rawValue: "iphone-1"),
            gatewayID: CloudID(rawValue: "other-gateway"),
            kind: .android,
            connectionGeneration: 1,
            protocolVersion: 2,
            isOnline: true,
            lines: [current]
        )
        XCTAssertEqual(RecentCallbackResolver.resolve(recent: recent, gateway: other), .unavailable)
    }

    func testNewCallAndSMSRequireChoiceWhenMultipleCapableLinesExist() throws {
        let first = try line(id: "line-1", slot: 0)
        let second = try line(id: "line-2", slot: 1)
        let snapshot = try gateway(lines: [first, second])
        XCTAssertEqual(LineSelectionResolver.resolveNew(purpose: .call, gateway: snapshot, requestedLineID: nil), .choose(lines: [first, second]))
        XCTAssertEqual(LineSelectionResolver.resolveNew(purpose: .sms, gateway: snapshot, requestedLineID: nil), .choose(lines: [first, second]))
    }

    func testExplicitRequestedLineMustSupportTheOperation() throws {
        let callOnly = try line(id: "line-1", slot: 0, smsCapable: false)
        let snapshot = try gateway(lines: [callOnly])
        XCTAssertEqual(
            LineSelectionResolver.resolveNew(
                purpose: .sms,
                gateway: snapshot,
                requestedLineID: callOnly.identity.lineID
            ),
            .unavailable
        )
    }

    func testSMSReplyUsesItsHistoricalActualLine() throws {
        let first = try line(id: "line-1", slot: 0)
        let second = try line(id: "line-2", slot: 1)
        let snapshot = try gateway(lines: [first, second])
        let decision = LineSelectionResolver.resolveHistorical(
            purpose: .sms,
            gateway: snapshot,
            expectedDeviceID: try CloudID(rawValue: "iphone-1"),
            expectedGatewayID: try CloudID(rawValue: "xiaomi-10"),
            originalLineID: second.identity.lineID
        )
        XCTAssertEqual(decision, .route(line: second, reason: .original))
    }

    func testPushNoticeCannotContainSMSContentFields() throws {
        let notice = try DeviceEventNotice(
            protocolVersion: 2,
            eventType: "sms.received",
            eventID: CloudID(rawValue: "event-1"),
            gatewayID: CloudID(rawValue: "gateway-1"),
            sequence: 1
        )
        let data = try JSONEncoder().encode(notice)
        let encoded = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(encoded.contains("\"v\":2"))
        XCTAssertTrue(encoded.contains("\"event_id\":\"event-1\""))
        XCTAssertTrue(encoded.contains("\"gateway_id\":\"gateway-1\""))
        XCTAssertFalse(encoded.contains("body"))
        XCTAssertFalse(encoded.contains("sender"))
        XCTAssertFalse(encoded.contains("displayNumber"))
    }

    func testPushNoticeDecodesTheExactAPNsProjectionKeys() throws {
        let data = try XCTUnwrap(#"{"v":2,"event":"sms.received","event_id":"event-1","gateway_id":"gateway-1","sequence":9}"#.data(using: .utf8))
        let notice = try JSONDecoder().decode(DeviceEventNotice.self, from: data)
        XCTAssertEqual(notice.eventType, "sms.received")
        XCTAssertEqual(notice.eventID.rawValue, "event-1")
        XCTAssertEqual(notice.gatewayID.rawValue, "gateway-1")
        XCTAssertEqual(notice.sequence, 9)
    }

    func testPushNoticeDecodeReappliesProtocolValidation() throws {
        let oldVersion = try XCTUnwrap(#"{"v":1,"event":"sms.received","event_id":"event-1","gateway_id":"gateway-1","sequence":9}"#.data(using: .utf8))
        let zeroSequence = try XCTUnwrap(#"{"v":2,"event":"sms.received","event_id":"event-1","gateway_id":"gateway-1","sequence":0}"#.data(using: .utf8))
        XCTAssertThrowsError(try JSONDecoder().decode(DeviceEventNotice.self, from: oldVersion))
        XCTAssertThrowsError(try JSONDecoder().decode(DeviceEventNotice.self, from: zeroSequence))
    }

    func testGatewayDecodeReappliesLineUniquenessValidation() throws {
        let first = try line(id: "line-1", slot: 0)
        let duplicate = try line(id: "line-2", slot: 0)
        let unchecked = UncheckedGateway(
            deviceID: try CloudID(rawValue: "iphone-1"),
            gatewayID: try CloudID(rawValue: "gateway-1"),
            kind: .android,
            connectionGeneration: 1,
            protocolVersion: 2,
            isOnline: true,
            lines: [first, duplicate]
        )
        let data = try JSONEncoder().encode(unchecked)
        XCTAssertThrowsError(try JSONDecoder().decode(GatewaySnapshot.self, from: data))
    }

    func testAccountRolesExposeOnlyTheirAllowedControls() {
        XCTAssertTrue(AccountRole.owner.canManageMembers)
        XCTAssertTrue(AccountRole.owner.canManageSessions)
        XCTAssertTrue(AccountRole.`operator`.canControlCallsAndSMS)
        XCTAssertFalse(AccountRole.`operator`.canManageMembers)
        XCTAssertFalse(AccountRole.viewer.canControlCallsAndSMS)
    }

    func testAccountSessionProjectionCannotEncodeTokenMaterial() throws {
        let session = try AccountSession(
            sessionID: CloudID(rawValue: "session-1"),
            principalID: CloudID(rawValue: "owner-1"),
            deviceID: CloudID(rawValue: "iphone-1"),
            deviceLabel: "iPhone",
            platform: .ios,
            createdAtMilliseconds: 1_000,
            lastSeenAtMilliseconds: 2_000,
            absoluteExpiresAtMilliseconds: 10_000,
            revokedAtMilliseconds: nil
        )
        let encoded = try XCTUnwrap(String(data: JSONEncoder().encode(session), encoding: .utf8))
        XCTAssertFalse(encoded.lowercased().contains("token"))
        XCTAssertFalse(encoded.lowercased().contains("hash"))
    }

    func testAccountSessionDecodeReappliesTimestampValidation() throws {
        let invalid = UncheckedSession(
            sessionID: try CloudID(rawValue: "session-1"),
            principalID: try CloudID(rawValue: "owner-1"),
            deviceID: nil,
            deviceLabel: "iPhone",
            platform: .ios,
            createdAtMilliseconds: 5_000,
            lastSeenAtMilliseconds: 4_000,
            absoluteExpiresAtMilliseconds: 10_000,
            revokedAtMilliseconds: nil
        )
        XCTAssertThrowsError(try JSONDecoder().decode(AccountSession.self, from: JSONEncoder().encode(invalid)))
    }

    private func line(
        id: String,
        slot: Int,
        defaultCall: Bool = false,
        smsCapable: Bool = true
    ) throws -> GatewayLine {
        GatewayLine(
            identity: try LineIdentity(
                lineID: CloudID(rawValue: id),
                slotIndex: slot,
                phoneAccountID: CloudID(rawValue: "phone-\(slot)"),
                subscriptionID: CloudID(rawValue: "subscription-\(slot)"),
                displayLabel: "SIM \(slot + 1)"
            ),
            carrierLabel: "Carrier",
            displayNumber: "+861380000000\(slot)",
            isCallCapable: true,
            isSMSCapable: smsCapable,
            isDefaultCall: defaultCall,
            isDefaultSMS: false,
            isESIM: false
        )
    }

    private func gateway(lines: [GatewayLine]) throws -> GatewaySnapshot {
        try GatewaySnapshot(
            deviceID: CloudID(rawValue: "iphone-1"),
            gatewayID: CloudID(rawValue: "xiaomi-10"),
            kind: .android,
            connectionGeneration: 1,
            protocolVersion: 2,
            isOnline: true,
            lines: lines
        )
    }

    private func recent(actualLine: LineIdentity) throws -> RecentCall {
        RecentCall(
            id: try CloudID(rawValue: "recent-1"),
            deviceID: try CloudID(rawValue: "iphone-1"),
            gatewayID: try CloudID(rawValue: "xiaomi-10"),
            peerDisplay: "10086",
            actualLine: actualLine,
            endedAtMilliseconds: 1_000
        )
    }
}

private struct UncheckedGateway: Encodable {
    let deviceID: CloudID
    let gatewayID: CloudID
    let kind: GatewayKind
    let connectionGeneration: UInt64
    let protocolVersion: UInt
    let isOnline: Bool
    let lines: [GatewayLine]
}

private struct UncheckedSession: Encodable {
    let sessionID: CloudID
    let principalID: CloudID
    let deviceID: CloudID?
    let deviceLabel: String
    let platform: SessionPlatform?
    let createdAtMilliseconds: UInt64
    let lastSeenAtMilliseconds: UInt64
    let absoluteExpiresAtMilliseconds: UInt64
    let revokedAtMilliseconds: UInt64?
}
