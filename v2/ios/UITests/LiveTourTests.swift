import XCTest

@MainActor final class LiveTourTests: XCTestCase {
    private func pause(_ seconds: TimeInterval = 1.1) { Thread.sleep(forTimeInterval: seconds) }
    private func mark(_ name: String) { print("TOUR_MARK|\(Date().timeIntervalSince1970)|\(name)") }
    private func tap(_ item: XCUIElement, _ name: String) {
        XCTAssertTrue(item.waitForExistence(timeout: 12), name)
        XCTAssertTrue(item.isHittable, name)
        print("TOUR_TAP|\(Date().timeIntervalSince1970)|\(item.frame.midX)|\(item.frame.midY)|\(name)")
        item.tap(); pause()
    }
    private func back(_ app: XCUIApplication) { tap(app.navigationBars.buttons.firstMatch, "����") }
    private func row(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
        for _ in 0..<5 { if result.exists && result.isHittable { return result }; app.swipeUp(); pause(0.4) }
        return result
    }
    private func launch(_ page: String, theme: String = "light") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["AIRSIM_UI_CAPTURE"] = page
        app.launchEnvironment["VOXORA_DEMO_CAPTURE"] = "1"
        app.launchArguments = ["-cloud-v2-theme", theme]
        app.launch(); return app
    }
    func testActualTapTour() throws {
        var app = launch("home")
        XCTAssertTrue(app.tabBars.buttons["��ϵ��"].waitForExistence(timeout: 15))
        mark("main-start"); pause(2)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "��ͬѧ")).firstMatch, "ͨ������")
        pause(2); back(app)
        tap(app.tabBars.buttons["��ϵ��"], "��ϵ��")
        tap(app.buttons["contact.contact"], "��ϵ������")
        pause(1.5); app.swipeUp(); pause()
        back(app)
        tap(app.tabBars.buttons["���ż���"], "���ż���")
        for _ in 0..<11 { app.buttons["ɾ�����һλ"].tap() }
        pause(0.7)
        for digit in ["1", "0", "0", "8", "6"] { tap(app.buttons["key.\(digit)"], "���� \(digit)") }
        pause(1.2)
        tap(app.tabBars.buttons["��Ϣ"], "��Ϣ�б�")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "���鰲��")).firstMatch, "���ŻỰ")
        pause(2)
        back(app)
        pause(1.5)
        mark("main-end"); app.terminate()

        app = launch("call", theme: "dark")
        XCTAssertTrue(app.buttons["call.options"].waitForExistence(timeout: 15))
        mark("call-start"); pause(2)
        tap(app.buttons["����"], "����"); pause()
        tap(app.buttons["�Ѿ���"], "�ָ���˷�")
        tap(app.buttons["����"], "ͨ�����ż���")
        for digit in ["1", "2", "3", "#"] { tap(app.buttons["key.\(digit)"], "DTMF \(digit)") }
        pause(1.5); tap(app.buttons["call.hideKeypad"], "����ͨ������")
        pause(2); mark("call-end"); app.terminate()
    }
}
