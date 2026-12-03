import XCTest

final class LaunchPermissionsTests: XCTestCase {
    @MainActor func testFirstLaunchRequestsPermissionsInOrderAndRemembersEachChoice() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        app.launchEnvironment["AIRSIM_TEST_LAUNCH_PERMISSIONS"] = "1"
        app.resetAuthorizationStatus(for: .microphone)
        app.launch()
        XCTAssertTrue(alert.waitForExistence(timeout: 15))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'microphone' OR label CONTAINS '麦克风'")).firstMatch.exists)
        let microphone = XCTAttachment(screenshot: springboard.screenshot())
        microphone.name = "first-launch-microphone"; microphone.lifetime = .keepAlways; add(microphone)
        alert.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许", "OK", "好"])).firstMatch.tap()

        let notificationText = springboard.alerts.staticTexts.containing(
            NSPredicate(format: "label CONTAINS[c] 'notifications' OR label CONTAINS '通知'")).firstMatch
        XCTAssertTrue(notificationText.waitForExistence(timeout: 15))
        let notification = XCTAttachment(screenshot: springboard.screenshot())
        notification.name = "first-launch-notifications"; notification.lifetime = .keepAlways; add(notification)
        alert.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许"])).firstMatch.tap()
        XCTAssertTrue(app.textFields["login.member"].waitForExistence(timeout: 10))
        app.terminate(); app.launch()
        XCTAssertTrue(app.textFields["login.member"].waitForExistence(timeout: 10))
        XCTAssertFalse(alert.waitForExistence(timeout: 3))

        app.terminate(); app.resetAuthorizationStatus(for: .microphone); app.launch()
        XCTAssertTrue(alert.waitForExistence(timeout: 15))
        alert.buttons.matching(NSPredicate(format: "label IN %@", ["Don’t Allow", "Don't Allow", "不允许"])).firstMatch.tap()
        XCTAssertTrue(app.textFields["login.member"].waitForExistence(timeout: 10))
        app.terminate(); app.launch()
        XCTAssertTrue(app.textFields["login.member"].waitForExistence(timeout: 10))
        XCTAssertFalse(alert.waitForExistence(timeout: 3))
    }
}
