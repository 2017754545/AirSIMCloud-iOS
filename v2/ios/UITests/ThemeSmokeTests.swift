import XCTest

final class ThemeSmokeTests: XCTestCase {
    override func setUp() { super.setUp(); continueAfterFailure = false }
    @MainActor func testEmptyStatesAndErrorAcrossSixThemes() throws {
        let states = [("empty-home", "还没有通话记录"), ("empty-messages", "还没有短信"),
                      ("empty-contacts", "允许访问后，可在本机匹配来电姓名并选择号码"),
                      ("empty-devices", "暂无已配置网关"), ("error", "云端连接暂不可用，请检查网络后重试")]
        for theme in ["system", "light", "dark", "ocean", "forest", "rose"] {
            for (page, title) in states {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["AIRSIM_UI_CAPTURE"] = page
                app.launch()
                XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
                XCTAssertEqual(app.alerts.count, page == "error" ? 1 : 0)
                let image = XCTAttachment(screenshot: app.screenshot())
                image.name = "\(page)-\(theme)"; image.lifetime = .keepAlways; add(image)
                app.terminate()
            }
        }
    }
    @MainActor func testSMSConfirmationKeepsDraftWhenCancelledAcrossSixThemes() throws {
        for theme in ["system", "light", "dark", "ocean", "forest", "rose"] {
            let app = XCUIApplication()
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "compose"
            app.launch()
            let peer = app.textFields["sms.recipient"]
            XCTAssertTrue(peer.waitForExistence(timeout: 10))
            peer.tap(); peer.typeText("10086")
            let body = app.textViews["sms.body"]
            body.tap(); body.typeText("fixture message")
            let send = app.buttons["sms.submit"]
            XCTAssertTrue(send.isHittable)
            send.tap()
            let confirmation = app.alerts["确认发送短信"]
            XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
            XCTAssertTrue(confirmation.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "10086")).firstMatch.exists)
            XCTAssertTrue(confirmation.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "SIM 1")).firstMatch.exists)
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = "sms-confirm-\(theme)"; image.lifetime = .keepAlways; add(image)
            confirmation.buttons["取消"].tap()
            XCTAssertEqual(peer.value as? String, "10086")
            XCTAssertEqual(body.value as? String, "fixture message")
            app.terminate()
        }
    }
    @MainActor func testSMSFullBodySheetReturnsToThreadAcrossSixThemes() throws {
        for theme in ["system", "light", "dark", "ocean", "forest", "rose"] {
            let app = XCUIApplication()
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "thread"
            app.launch()
            let bubble = app.buttons["在忙吗，晚点联系你"]
            XCTAssertTrue(bubble.waitForExistence(timeout: 10))
            bubble.tap()
            XCTAssertTrue(app.staticTexts["sms.fullBody"].waitForExistence(timeout: 5))
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = "sms-full-\(theme)"; image.lifetime = .keepAlways; add(image)
            app.buttons["完成"].tap()
            XCTAssertTrue(bubble.waitForExistence(timeout: 5))
            XCTAssertFalse(app.staticTexts["sms.fullBody"].exists)
            app.terminate()
        }
    }
    @MainActor func testEmptySMSAndContactSearchShowOneMatchingState() throws {
        let app = XCUIApplication()
        app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "empty-messages"
        app.launch()
        XCTAssertTrue(app.staticTexts["还没有短信"].waitForExistence(timeout: 10))
        let search = app.textFields["搜索姓名、号码或内容"]
        search.tap(); search.typeText("missing")
        XCTAssertTrue(app.staticTexts["没有匹配的短信"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["还没有短信"].exists)
        app.buttons["清除搜索"].tap()
        XCTAssertTrue(app.staticTexts["还没有短信"].waitForExistence(timeout: 5))
        app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "contacts"
        app.launch()
        let contacts = app.textFields["搜索姓名或号码"]
        XCTAssertTrue(contacts.waitForExistence(timeout: 10))
        contacts.tap(); contacts.typeText("missing")
        XCTAssertTrue(app.staticTexts["没有匹配的联系人"].waitForExistence(timeout: 5))
        app.buttons["清除搜索"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "张伟")).firstMatch.exists)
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
