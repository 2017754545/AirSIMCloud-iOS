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
        pause(1.5); app.swipeUp(); pause(1)
        tap(row(app, "ͨ����¼"), "ͬһ��ϵ�˵�ͨ����¼"); pause(1.5)
        back(app); back(app)
        tap(app.tabBars.buttons["��ϵ��"], "��ϵ��")
        tap(app.buttons["contact.contact"], "��ϵ������")
        pause(1.5); app.swipeUp(); pause()
        tap(app.segmentedControls.buttons["��������"], "��ϵ����������"); pause()
        tap(app.segmentedControls.buttons["��ϸ��Ϣ"], "��ϵ����ϸ��Ϣ")
        back(app)
        tap(app.tabBars.buttons["���ż���"], "���ż���")
        tap(app.buttons["dial.line"], "��������·�˵�"); pause(1.5)
        // Dismiss the native menu without selecting or placing a real call.
        app.tap(); pause()
        for _ in 0..<11 { app.buttons["ɾ�����һλ"].tap() }
        pause(0.7)
        for digit in ["1", "0", "0", "8", "6"] { tap(app.buttons["key.\(digit)"], "���� \(digit)") }
        pause(1.2)
        tap(app.tabBars.buttons["��Ϣ"], "��Ϣ�б�")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "���鰲��")).firstMatch, "���ŻỰ")
        pause(2)
        tap(app.buttons["thread.contact"], "������ϵ������"); pause(1.3)
        tap(app.buttons["���"], "�ر���ϵ������")
        back(app)
        tap(app.buttons["�¶���"], "�¶���")
        tap(app.textFields["sms.recipient"], "�ռ�������")
        app.textFields["sms.recipient"].typeText("10086"); pause()
        let body = app.textViews["sms.body"].exists ? app.textViews["sms.body"] : app.textFields["sms.body"]
        tap(body, "���Ųݸ�����"); body.typeText("Hello from VOXORA"); pause(1.5)
        back(app)
        tap(app.tabBars.buttons["�ҵ�"], "�ҵ�")
        XCTAssertFalse(app.buttons["����"].exists)
        tap(app.buttons["account.devices"], "�豸״̬"); pause()
        tap(row(app, "��ʾ����"), "�豸��SIM����"); pause(1.5)
        back(app); back(app)
        tap(row(app, "Ĭ�϶�����·"), "Ĭ�϶�����·"); pause(1.5); back(app)
        tap(row(app, "��������"), "��������"); pause(1.5); back(app)
        tap(row(app, "���"), "���")
        tap(app.buttons["theme.dark"], "�л���ɫ"); pause(1.5); back(app)
        tap(app.tabBars.buttons["��ϵ��"], "��ɫ��ϵ��"); pause()
        tap(app.tabBars.buttons["��Ϣ"], "��ɫ��Ϣ"); pause()
        tap(app.tabBars.buttons["ͨ��"], "��ɫͨ���б�"); pause(2)
        mark("main-end"); app.terminate()

        app = launch("call", theme: "dark")
        XCTAssertTrue(app.buttons["call.options"].waitForExistence(timeout: 15))
        mark("call-start"); pause(2)
        tap(app.buttons["����"], "����"); pause()
        tap(app.buttons["�Ѿ���"], "�ָ���˷�")
        tap(app.buttons["����"], "ͨ�����ż���")
        for digit in ["1", "2", "3", "#"] { tap(app.buttons["key.\(digit)"], "DTMF \(digit)") }
        pause(1.5); tap(app.buttons["call.hideKeypad"], "����ͨ������")
        tap(app.buttons["ͬ������"], "ͬ����������"); pause(1.5)
        tap(app.segmentedControls["interpretation.lane"].buttons["�ҷ�"], "�鿴�ҷ�����"); pause()
        tap(app.navigationBars.buttons["���"], "����ͨ��")
        tap(app.buttons["¼��"], "¼����ʾ��"); pause(2)
        tap(app.alerts.buttons["ȡ��"], "ȡ��¼��")
        pause(2); mark("call-end"); app.terminate()
    }
}
