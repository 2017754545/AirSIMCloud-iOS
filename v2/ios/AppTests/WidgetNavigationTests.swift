import XCTest
@testable import AirSIMCloudV2

final class WidgetNavigationTests: XCTestCase {
    func testWidgetLinkCannotDialOrSupplyAnotherTenant() throws {
        XCTAssertTrue(WidgetNavigation.isDeviceStatus(try XCTUnwrap(URL(string: "voxora://devices"))))
        for value in ["voxora://devices?account_id=other", "voxora://devices/", "voxora://devices#other",
            "voxora://someone@devices", "voxora://devices:443", "voxora://call?number=10010", "https://devices"] {
            XCTAssertFalse(WidgetNavigation.isDeviceStatus(try XCTUnwrap(URL(string: value))))
        }
    }
}
