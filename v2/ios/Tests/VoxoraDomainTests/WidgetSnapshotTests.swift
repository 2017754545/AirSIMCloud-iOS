import Foundation
import XCTest
@testable import VoxoraDomain

final class WidgetSnapshotTests: XCTestCase {
    func testExpiredFutureAndInvalidCountsAreHidden() throws {
        let now = Date(timeIntervalSince1970: 10000)
        func snapshot(date: Date, gateways: Int = 2, online: Int = 1) -> WidgetSnapshot {
            WidgetSnapshot(ownerDigest: String(repeating: "a", count: 64), sessionDigest: String(repeating: "b", count: 64),
                updatedAt: date, gatewayCount: gateways, onlineCount: online)
        }
        XCTAssertTrue(snapshot(date: now).isValid(at: now))
        XCTAssertFalse(snapshot(date: now.addingTimeInterval(-900)).isValid(at: now))
        XCTAssertFalse(snapshot(date: now.addingTimeInterval(1)).isValid(at: now))
        XCTAssertFalse(snapshot(date: now, gateways: 1, online: 2).isValid(at: now))
        XCTAssertFalse(snapshot(date: now, gateways: -1, online: 0).isValid(at: now))
    }
    func testWidgetProjectionContainsNoAccountIdentifierOrMessageContent() throws {
        let value = WidgetSnapshot(ownerDigest: String(repeating: "a", count: 64), sessionDigest: String(repeating: "b", count: 64),
            updatedAt: Date(), gatewayCount: 2, onlineCount: 1)
        let encoded = try JSONEncoder().encode(value)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["schema", "ownerDigest", "sessionDigest", "updatedAt", "gatewayCount", "onlineCount", "messageCount", "voicemailCount"])
        XCTAssertEqual(try JSONDecoder().decode(WidgetSnapshot.self, from: encoded), value)
    }
}
