import XCTest

final class HistoryDeletionUITests: XCTestCase {
    @MainActor func testCallHistorySwipeDelete() {
        let app=XCUIApplication();app.launchEnvironment["AIRSIM_UI_CAPTURE"]="home";app.launchArguments=["-cloud-v2-theme","light"];app.launch()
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
}
