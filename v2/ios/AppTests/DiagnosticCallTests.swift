import XCTest
@testable import AirSIMCloudV2

@MainActor final class DiagnosticCallTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    func testDiagnosticMetadataRequiresExactEventAndUnexpiredPlayableState() throws {
        let value = DiagnosticCallDTO(callId: "test", eventId: "event", state: "received",
            expiresAt: now.timeIntervalSince1970 * 1000 + 30_000, title: "测试来电", content: "测试播报")
        XCTAssertTrue(value.playable(event: "event", now: now))
        XCTAssertFalse(value.playable(event: "different-event", now: now))
        XCTAssertFalse(value.playable(event: "event", now: now.addingTimeInterval(31)))
        let ended = DiagnosticCallDTO(callId: "test", eventId: "event", state: "ended",
            expiresAt: value.expiresAt, title: nil, content: nil)
        XCTAssertFalse(ended.playable(event: "event", now: now))
    }
    func testIncomingCallIdentityIsStableAcrossRetriesAndDistinctPerEvent() {
        XCTAssertEqual(CloudRuntime.callUUID("event-a"), CloudRuntime.callUUID("event-a"))
        XCTAssertNotEqual(CloudRuntime.callUUID("event-a"), CloudRuntime.callUUID("event-b"))
    }
}
