import XCTest
@testable import AirSIMCloudV2

final class WidgetNavigationTests: XCTestCase {
    func testSessionOwnersNeverMergeCanonicallyEquivalentTenantIdentifiers() {
        let first=SessionOwner(accountId:"\u{e9}",principalId:"owner",deviceId:"iphone")
        let other=SessionOwner(accountId:"e\u{301}",principalId:"owner",deviceId:"iphone")
        XCTAssertNotEqual(first,other)
    }
    func testWidgetLinkCannotDialOrSupplyAnotherTenant() throws {
        XCTAssertTrue(WidgetNavigation.isDeviceStatus(try XCTUnwrap(URL(string: "voxora://devices"))))
        for value in ["voxora://devices?account_id=other", "voxora://devices/", "voxora://devices#other",
            "voxora://someone@devices", "voxora://devices:443", "voxora://call?number=10010", "https://devices"] {
            XCTAssertFalse(WidgetNavigation.isDeviceStatus(try XCTUnwrap(URL(string: value))))
        }
    }
}
