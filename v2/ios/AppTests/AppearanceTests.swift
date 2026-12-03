import XCTest
import SwiftUI
@testable import AirSIMCloudV2

final class AppearanceTests: XCTestCase {
    func testSystemAppearanceResolvesBothPalettesWithoutForcingAScheme() {
        XCTAssertNil(CloudTheme.system.scheme)
        XCTAssertEqual(CloudTheme.system.resolved(for: .light), .light)
        XCTAssertEqual(CloudTheme.system.resolved(for: .dark), .dark)
        XCTAssertEqual(CloudTheme.light.resolved(for: .dark), .light)
        XCTAssertEqual(CloudTheme.dark.resolved(for: .light), .dark)
        XCTAssertEqual(CloudTheme.dark.palette.bg, 0x060b1b)
        XCTAssertEqual(CloudTheme.allCases.map(\.name), ["跟随系统", "浅色", "深色"])
    }
    func testRetiredThemePreferencesMigrateToSupportedAppearance() {
        XCTAssertEqual(CloudTheme.restored("ocean"), .dark)
        XCTAssertEqual(CloudTheme.restored("forest"), .dark)
        XCTAssertEqual(CloudTheme.restored("rose"), .light)
        XCTAssertEqual(CloudTheme.restored("unknown"), .system)
    }
}
