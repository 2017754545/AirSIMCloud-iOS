import XCTest

@MainActor final class LiveTourTests: XCTestCase {
    private func pause(_ seconds: TimeInterval = 0.9) { Thread.sleep(forTimeInterval: seconds) }
    private func marker(_ name: String) {
        print("TOUR_MARK|\(Date().timeIntervalSince1970)|\(name)")
    }
    private func tap(_ element: XCUIElement, name: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 12), name)
        XCTAssertTrue(element.isHittable, name)
        let point = element.frame
        print("TOUR_TAP|\(Date().timeIntervalSince1970)|\(point.midX)|\(point.midY)|\(name)")
        element.tap()
        pause()
    }
    private func row(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        for _ in 0..<5 {
            if item.exists && item.isHittable { return item }
            app.swipeUp()
        }
        for _ in 0..<7 {
            if item.exists && item.isHittable { return item }
            app.swipeDown()
        }
        return item
    }
    private func back(_ app: XCUIApplication) {
        tap(app.navigationBars.buttons.firstMatch, name: "返回")
    }
    private func open(_ app: XCUIApplication, _ text: String) {
        tap(row(app, text), name: text)
    }
    @MainActor func testActualTapTour() throws {
        let app = XCUIApplication()
        app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "home"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["home.title"].waitForExistence(timeout: 15))
        marker("main-start")
        pause(1.2)

        tap(app.tabBars.buttons["拨号"], name: "拨号")
        tap(app.buttons["清空"], name: "清空号码")
        for digit in ["1", "0", "0", "8", "6"] {
            tap(app.buttons["key.\(digit)"], name: "输入按键 \(digit)")
        }
        tap(app.buttons["删除最后一位"], name: "删除最后一位")
        tap(app.buttons["key.6"], name: "补回数字")
        tap(app.buttons["dial.line"], name: "选择设备与线路")
        XCTAssertTrue(app.navigationBars["设备与号码选择"].waitForExistence(timeout: 5))
        pause()
        back(app)

        tap(app.tabBars.buttons["消息"], name: "消息")
        open(app, "示例联系人")
        XCTAssertTrue(app.staticTexts["在忙吗，晚点联系你"].waitForExistence(timeout: 5))
        pause(1.2)
        back(app)
        tap(app.buttons["新短信"], name: "新短信")
        tap(app.textFields["sms.recipient"], name: "填写收件人")
        app.textFields["sms.recipient"].typeText("10086")
        pause()
        tap(app.textViews["sms.body"], name: "编辑短信内容")
        app.textViews["sms.body"].typeText("UI demo message")
        pause(1.2)
        back(app)

        tap(app.tabBars.buttons["我的"], name: "我的")
        open(app, "账号安全")
        open(app, "此设备会话")
        pause(1.2)
        back(app)
        open(app, "修改密码")
        pause()
        back(app)
        open(app, "登录设备与会话")
        pause()
        back(app)
        back(app)

        open(app, "设备状态")
        open(app, "Android 网关")
        pause(1.2)
        back(app)
        back(app)
        open(app, "默认拨号线路")
        pause()
        back(app)
        open(app, "默认短信线路")
        pause()
        back(app)
        open(app, "通话录音")
        pause()
        back(app)
        open(app, "通讯录")
        open(app, "示例联系人")
        pause()
        back(app)
        back(app)
        open(app, "通知与系统权限")
        pause(1.2)
        back(app)
        open(app, "检查云端连接")
        pause(1.2)
        back(app)
        open(app, "帮助中心")
        pause()
        back(app)
        open(app, "关于")
        pause()
        back(app)

        open(app, "外观")
        tap(app.buttons["theme.ocean"], name: "海蓝主题")
        pause(1.2)
        tap(app.buttons["theme.dark"], name: "深色主题")
        pause(1.2)
        back(app)
        tap(app.tabBars.buttons["首页"], name: "深色首页")
        pause()
        tap(app.tabBars.buttons["消息"], name: "深色消息")
        open(app, "示例联系人")
        pause()
        back(app)
        tap(app.tabBars.buttons["我的"], name: "深色我的")
        pause(1.2)
        marker("main-end")
        app.terminate()

        app.launchEnvironment["AIRSIM_UI_CAPTURE"] = "call"
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["call.state"].waitForExistence(timeout: 15))
        marker("call-start")
        pause(1.2)
        tap(app.buttons["静音"], name: "静音")
        tap(app.buttons["已静音"], name: "恢复麦克风")
        tap(app.buttons["键盘"], name: "通话键盘")
        for digit in ["1", "2", "3"] {
            tap(app.buttons["key.\(digit)"], name: "通话按键 \(digit)")
        }
        tap(app.buttons["完成"], name: "关闭通话键盘")
        tap(app.buttons["通话质量"], name: "通话质量")
        pause(1.2)
        app.swipeUp()
        pause()
        tap(app.buttons["完成"], name: "关闭通话质量")
        tap(app.buttons["同声传译"], name: "同声传译设置")
        pause(1.2)
        tap(app.buttons["完成"], name: "关闭同声传译")
        tap(app.buttons["录音"], name: "录音确认")
        pause()
        tap(app.buttons["取消"], name: "取消录音确认")
        tap(app.buttons["更多通话选项"], name: "更多通话选项")
        tap(app.buttons["通话录音"], name: "查看通话录音")
        pause(1.2)
        tap(app.buttons["完成"], name: "关闭录音列表")
        pause()
        marker("call-end")
        app.terminate()
    }
}
