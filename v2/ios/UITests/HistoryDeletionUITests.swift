import XCTest

final class HistoryDeletionUITests: XCTestCase {
    @MainActor func testCallHistorySwipeDelete() {
        let app=XCUIApplication();app.launchEnvironment["AIRSIM_UI_CAPTURE"]="home";app.launchArguments=["-cloud-v2-theme","light"];app.terminate();app.launch()
        // Establish a fresh foreground accessibility session after simulator boot.
        XCUIDevice.shared.press(.home);app.activate()
        let row=app.cells.containing(.staticText,identifier:"张伟").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:10));row.swipeLeft()
        let remove=app.buttons.matching(NSPredicate(format:"label == %@ OR label == %@","删除","Delete")).firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout:5));remove.tap()
        XCTAssertTrue(app.staticTexts["还没有通话记录"].waitForExistence(timeout:5))
    }
    @MainActor func testMessageConversationLongPressAndConfirmDelete() {
        let app=XCUIApplication();app.launchEnvironment["AIRSIM_UI_CAPTURE"]="messages";app.launchArguments=["-cloud-v2-theme","light"];app.launch()
        let row=app.cells.containing(.staticText,identifier:"张伟").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:10));row.press(forDuration:1)
        let remove=app.buttons.matching(identifier:"删除会话").firstMatch;XCTAssertTrue(remove.waitForExistence(timeout:5));remove.tap()
        let confirm=app.buttons.matching(identifier:"删除会话").firstMatch;XCTAssertTrue(confirm.waitForExistence(timeout:5));confirm.tap()
        XCTAssertTrue(app.staticTexts["还没有短信"].waitForExistence(timeout:5))
    }
    @MainActor func testVoicemailDetailProvidesNativeTranscriptionControlsAcrossPalettes() {
        for theme in ["light","dark"] {
            let app=XCUIApplication();app.launchEnvironment["AIRSIM_UI_CAPTURE"]="notification-routing";app.launchArguments=["-cloud-v2-theme",theme];app.launch()
            let entry=app.buttons["notification.voicemail"];XCTAssertTrue(entry.waitForExistence(timeout:10));entry.tap()
            XCTAssertTrue(app.navigationBars["语音留言"].waitForExistence(timeout:5))
            for _ in 0..<4 { if app.buttons["voicemail.transcribe"].isHittable { break };app.swipeUp() }
            XCTAssertTrue(app.buttons["voicemail.transcribe"].exists)
            XCTAssertTrue(app.staticTexts["听写文本"].exists)
            let shot=XCTAttachment(screenshot:app.screenshot());shot.name="voicemail-transcription-\(theme)";shot.lifetime = .keepAlways;add(shot)
            XCTAssertEqual(app.alerts.count,0)
            XCUIDevice.shared.press(.home)
            app.terminate()
        }
    }
}
