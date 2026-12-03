import XCTest

final class ShowcaseCaptureTests: XCTestCase {
    @MainActor func testRedactedShowcase() throws {
        let light = ["home", "dial", "lines", "call", "early", "interpretation", "quality", "recordings",
                     "messages", "thread", "compose", "account", "devices", "gateway", "contacts", "contact",
                     "call-detail", "security", "members", "password", "sessions", "permissions",
                     "appearance", "connection", "help", "about"]
        let dark = ["home", "dial", "call", "messages", "thread", "account", "appearance"]
        for (theme, pages) in [("light", light), ("dark", dark)] {
            for page in pages {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["AIRSIM_UI_CAPTURE"] = page
                app.launch()
                XCTAssertTrue(app.descendants(matching: .any)["capture.\(page)"].waitForExistence(timeout: 12))
                let image = XCTAttachment(screenshot: app.screenshot())
                image.name = "showcase-\(theme)-\(page)"
                image.lifetime = .keepAlways
                add(image)
                app.terminate()
            }
        }
    }
}
