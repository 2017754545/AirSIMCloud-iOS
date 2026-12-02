import XCTest

final class ThemeSmokeTests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }
    @MainActor func testRegisteredWidgetURLArrivesAtDialerWithoutPlacingCall() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-cloud-v2-theme", "system"]
        app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "account"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["account.name"].waitForExistence(timeout: 10))
        app.open(URL(string: "airsim-v2://dial")!)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let confirmation = springboard.alerts.firstMatch
        if confirmation.waitForExistence(timeout: 2) {
            let open = confirmation.buttons.matching(NSPredicate(format: "label IN %@", ["Open", "打开"])).firstMatch
            XCTAssertTrue(open.exists); open.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["dial.number"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertFalse(app.buttons["挂断"].exists)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "registered-widget-url-dialer"; image.lifetime = .keepAlways; add(image)
    }
    @MainActor func testWidgetAndLockScreenContentAcrossSixThemes() throws {
        for theme in ["system", "light", "dark", "ocean", "forest", "rose"] {
            for page in ["widget", "desktop-lockscreen", "lock-screen", "lock-screen-incoming", "lock-screen-stale"] {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["AIRSIM_UI_CAPTURE"] = page
                app.launch()
                XCTAssertTrue(app.descendants(matching: .any)["capture.\(page)"].waitForExistence(timeout: 10))
                XCTAssertEqual(app.alerts.count, 0)
                let screenshot = XCTAttachment(screenshot: app.screenshot())
                screenshot.name = "\(page)-\(theme)"; screenshot.lifetime = .keepAlways; add(screenshot)
                app.terminate()
            }
        }
    }
    @MainActor func testDesktopPreviewOpensDialerWithoutPlacingCall() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-cloud-v2-theme", "system"]
        app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "account"
        app.launch()
        for _ in 0..<4 {
            if app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "桌面与锁屏")).firstMatch.isHittable { break }
            app.swipeUp()
        }
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "桌面与锁屏")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["桌面与锁屏"].waitForExistence(timeout: 5))
        app.buttons["desktop.openDialer"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["dial.number"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.alerts.count, 0)
        XCTAssertFalse(app.buttons["挂断"].exists)
    }
    @MainActor func testPrimaryPagesAcrossSixThemes() throws {
        for theme in ["system", "light", "dark", "ocean", "forest", "rose"] {
            for page in ["home", "dial", "messages", "account", "lines"] {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["AIRSIM_UI_CAPTURE"] = page
                app.launch()
                if page == "lines" {
                    XCTAssertTrue(app.navigationBars["设备与号码选择"].waitForExistence(timeout: 10))
                } else {
                    let marker = ["home": "home.title", "dial": "dial.number", "messages": "messages.title", "account": "account.name"][page]!
                    XCTAssertTrue(app.descendants(matching: .any)[marker].waitForExistence(timeout: 10))
                    for label in ["首页", "拨号", "消息", "我的"] { XCTAssertTrue(app.tabBars.buttons[label].exists) }
                }
                XCTAssertEqual(app.alerts.count, 0)
                let image = XCTAttachment(screenshot: app.screenshot())
                image.name = "\(page)-\(theme)"
                image.lifetime = .keepAlways
                add(image)
                app.terminate()
            }
        }
    }
    @MainActor func testCallAndSecondaryPagesAcrossSixThemes() throws {
        let pages = ["call", "early", "interpretation", "quality", "recordings", "thread", "compose", "devices", "gateway", "appearance", "contacts", "contact", "call-detail", "security", "members", "password", "sessions", "permissions", "help", "connection", "about"]
        for theme in ["system", "light", "dark", "ocean", "forest", "rose"] {
            for page in pages {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["AIRSIM_UI_CAPTURE"] = page
                app.launch()
                XCTAssertTrue(app.descendants(matching: .any)["capture.\(page)"].waitForExistence(timeout: 10))
                XCTAssertEqual(app.alerts.count, 0)
                let image = XCTAttachment(screenshot: app.screenshot())
                image.name = "\(page)-\(theme)"; image.lifetime = .keepAlways; add(image)
                if page == "call" {
                    for title in ["同声传译", "录音", "通话质量", "静音", "键盘", "扬声器"] { XCTAssertTrue(app.buttons[title].exists) }
                    app.buttons["通话质量"].tap()
                    XCTAssertTrue(app.navigationBars["通话质量"].waitForExistence(timeout: 5))
                }
                if page == "early" { XCTAssertTrue(app.descendants(matching: .any)["call.earlyMedia"].exists) }
                app.terminate()
            }
        }
    }
    @MainActor func testLargeTextKeepsCallControlsReachable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-cloud-v2-theme", "light", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "call"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["call.state"].waitForExistence(timeout: 10))
        for _ in 0..<4 { if app.buttons["通话质量"].isHittable { break }; app.swipeUp() }
        XCTAssertTrue(app.buttons["通话质量"].isHittable)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "call-largest-text"; screenshot.lifetime = .keepAlways; add(screenshot)
        XCTAssertTrue(app.buttons["挂断"].isHittable)
    }
    @MainActor func testSecondaryAndTertiaryNavigationKeepsBackControls() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-cloud-v2-theme", "light"]
        app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "account"
        app.launch()
        XCTAssertTrue(app.buttons["账号安全"].waitForExistence(timeout: 10))
        app.buttons["账号安全"].tap()
        XCTAssertTrue(app.navigationBars["账号与安全"].waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "此设备会话")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["此设备会话"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["账号与安全"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["account.name"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["拨号"].exists)
    }
    @MainActor func testLoginAcrossSixThemes() throws {
        for theme in ["system", "light", "dark", "ocean", "forest", "rose"] {
            let app = XCUIApplication()
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launch()
            XCTAssertTrue(app.textFields["login.account"].waitForExistence(timeout: 10))
            XCTAssertEqual(app.alerts.count, 0, "Startup errors must fail the theme check")
            XCTAssertTrue(app.buttons["login.submit"].exists)
            XCTAssertTrue(app.buttons["login.submit"].isHittable)
            let remembered = app.switches["login.rememberDevice"]
            XCTAssertTrue(remembered.exists)
            XCTAssertEqual(remembered.value as? String, "0")
            remembered.tap()
            XCTAssertEqual(remembered.value as? String, "1")
            remembered.tap()
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "login-\(theme)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.terminate()
        }
    }
}
