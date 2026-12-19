import XCTest
import UIKit

final class ThemeSmokeTests: XCTestCase {
    @MainActor func testGatewayBatteryStatesRemainTruthfulAcrossPalettes() {
        for theme in ["light", "dark"] {
            let app=XCUIApplication()
            app.launchEnvironment["VOXORA_UI_CAPTURE"]="battery-devices"
            app.launchEnvironment["VOXORA_CAPTURE_WIDTH"]="320"
            app.launchEnvironment["VOXORA_CAPTURE_HEIGHT"]="740"
            app.launchArguments=["-cloud-v2-theme",theme];app.launch()
            let current=app.buttons["gateway.device.xiaomi"]
            XCTAssertTrue(current.waitForExistence(timeout:10))
            XCTAssertTrue(current.label.contains("68%"));XCTAssertTrue(current.label.contains("充电中"))
            XCTAssertTrue(app.buttons["gateway.device.linux"].label.contains("42%"))
            XCTAssertTrue(app.buttons["gateway.device.unknown"].label.contains("未知"))
            let stale=app.buttons["gateway.device.stale"]
            XCTAssertTrue(stale.label.contains("已过期"));XCTAssertFalse(stale.label.contains("100%"))
            XCTAssertTrue(app.buttons["gateway.device.unreported"].label.contains("未上报"))
            let list=XCTAttachment(screenshot:app.screenshot());list.name="battery-list-compact-\(theme)";list.lifetime = .keepAlways;add(list)
            current.tap()
            XCTAssertTrue(app.descendants(matching:.any)["gateway.battery.xiaomi"].waitForExistence(timeout:5))
            let detail=XCTAttachment(screenshot:app.screenshot());detail.name="battery-detail-compact-\(theme)";detail.lifetime = .keepAlways;add(detail)
            app.terminate()
        }
    }
    @MainActor private func valueRow(_ title: String, in app: XCUIApplication) -> XCUIElement {
        // LabeledContent exposes a title/value accessibility element on iOS 27,
        // rather than two independently addressable static text elements.
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }
    @MainActor func testOrdinaryUsersCanConfirmTheirGatewayWithoutSeeingMemberAdministration() {
        let security=XCUIApplication()
        security.launchEnvironment["VOXORA_UI_CAPTURE"]="security-user"
        security.launchArguments=["-cloud-v2-theme","light"];security.launch()
        let role = valueRow("角色", in: security)
        for _ in 0..<3 { if role.exists { break }; security.swipeUp() }
        XCTAssertTrue(role.waitForExistence(timeout:10))
        XCTAssertTrue(role.label.contains("普通用户") || (role.value as? String)?.contains("普通用户") == true)
        XCTAssertFalse(security.buttons["成员管理"].exists)
        XCTAssertTrue(security.buttons["修改密码"].exists)
        let accountImage=XCTAttachment(screenshot:security.screenshot())
        accountImage.name="ordinary-account-security";accountImage.lifetime = .keepAlways;add(accountImage)
        security.terminate()
        let gateway=XCUIApplication()
        gateway.launchEnvironment["VOXORA_UI_CAPTURE"]="gateway-pending-user"
        gateway.launchArguments=["-cloud-v2-theme","light"];gateway.launch()
        XCTAssertTrue(gateway.buttons["gateway.join"].waitForExistence(timeout:10))
        gateway.buttons["gateway.device.xiaomi"].tap()
        XCTAssertTrue(gateway.buttons["gateway.pending.confirm"].waitForExistence(timeout:5))
        XCTAssertTrue(gateway.buttons["gateway.pending.confirm"].isEnabled)
        let deviceImage=XCTAttachment(screenshot:gateway.screenshot())
        deviceImage.name="ordinary-pending-gateway";deviceImage.lifetime = .keepAlways;add(deviceImage)
        gateway.buttons["gateway.pending.confirm"].tap()
        XCTAssertTrue(gateway.descendants(matching:.any)["pairing.screen"].waitForExistence(timeout:5))
        XCTAssertFalse(gateway.textFields["gateway.join.code"].exists)
        XCTAssertTrue(gateway.buttons["pairing.scan"].exists)
        gateway.terminate()
    }
    @MainActor func testPasswordFormRetainsFieldMeaningAndRejectsMismatchAcrossAppearances() {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "password"
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launch()
            let password = app.secureTextFields["password.new"], repeated = app.secureTextFields["password.repeat"]
            XCTAssertTrue(password.waitForExistence(timeout: 10))
            password.tap(); password.typeText("disposable-password")
            XCTAssertEqual(password.label, "新密码（至少 12 位）")
            let done = app.buttons["password.dismissKeyboard"]
            XCTAssertTrue(done.isHittable); done.tap()
            repeated.tap(); repeated.typeText("different-password")
            XCTAssertEqual(repeated.label, "再次输入新密码")
            XCTAssertTrue(done.isHittable); done.tap()
            let mismatch = app.descendants(matching: .any)["password.mismatch"]
            for _ in 0..<3 where !mismatch.isHittable { app.swipeUp() }
            XCTAssertTrue(mismatch.exists)
            XCTAssertFalse(app.buttons["password.submit"].isEnabled)
            XCTAssertFalse(app.textFields["login.member"].exists)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "floating-password-\(theme)"; shot.lifetime = .keepAlways; add(shot)
            app.terminate()
        }
    }
    @MainActor func testNativeBindingVerifiesInPlaceWithoutOpeningLoginOrRequestingCode() {
        for kind in ["passkey", "apple"] {
            let app = XCUIApplication()
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "native-binding"
            app.launchEnvironment["VOXORA_BINDING_KIND"] = kind
            app.launchArguments = ["-cloud-v2-theme", "light"]
            app.launch()
            let username = app.textFields["nativeBinding.username"]
            let password = app.secureTextFields["nativeBinding.password"]
            XCTAssertTrue(username.waitForExistence(timeout: 10)); XCTAssertTrue(password.exists)
            XCTAssertFalse(app.textFields["login.member"].exists); XCTAssertFalse(app.textFields["login.totp"].exists)
            XCTAssertFalse(app.buttons["nativeBinding.continue"].isEnabled)
            password.tap(); password.typeText("disposable-password")
            let done = app.buttons["nativeBinding.dismissKeyboard"]
            XCTAssertTrue(done.isHittable); done.tap()
            let proceed = app.buttons["nativeBinding.continue"]
            if !proceed.isHittable { app.swipeUp() }
            XCTAssertTrue(proceed.isEnabled); proceed.tap()
            XCTAssertTrue(app.descendants(matching: .any)["nativeBinding.error"].waitForExistence(timeout: 5))
            XCTAssertTrue(password.exists); XCTAssertFalse(app.textFields["login.member"].exists)
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "native-binding-in-place-\(kind)"; shot.lifetime = .keepAlways; add(shot)
            app.terminate()
        }
    }
    @MainActor func testNotificationDestinationsOpenMessageCallAndVoicemailDetails() {
        for kind in ["sms", "call", "voicemail"] {
            let app = XCUIApplication()
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "notification-routing"
            app.launchArguments = ["-cloud-v2-theme", kind == "call" ? "dark" : "light"]
            app.launch()
            let notification = app.buttons["notification.\(kind)"]
            XCTAssertTrue(notification.waitForExistence(timeout: 10)); notification.tap()
            if kind == "sms" { XCTAssertTrue(app.buttons["thread.contact"].waitForExistence(timeout: 10)) }
            if kind == "call" {
                let history = app.buttons["call.detail.history"]
                for _ in 0..<4 { if history.isHittable { break }; app.swipeUp() }
                XCTAssertTrue(history.isHittable)
            }
            if kind == "voicemail" { XCTAssertTrue(app.navigationBars["语音留言"].waitForExistence(timeout: 10)) }
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "notification-\(kind)-detail"; shot.lifetime = .keepAlways; add(shot)
            app.terminate()
        }
    }
    @MainActor func testVOXORACallControlsAndNativeInterpretation() {
        for theme in ["light", "dark"] {
            let app = XCUIApplication(); app.launchArguments = ["-cloud-v2-theme", theme]
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "call"; app.launch()
            XCTAssertTrue(app.buttons["call.options"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["更多"].exists)
            XCTAssertTrue(app.buttons["录音"].exists)
            XCTAssertFalse(app.buttons["通话录音"].exists)
            XCTAssertFalse(app.buttons["通话质量"].exists)
            app.buttons["同声传译"].tap()
            XCTAssertTrue(app.navigationBars["同声传译"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.segmentedControls["interpretation.lane"].exists)
            XCTAssertTrue(app.scrollViews["interpretation.transcript"].exists)
            XCTAssertTrue(app.buttons["interpretation.compose"].isHittable)
            XCTAssertTrue(app.buttons["interpretation.settings"].isHittable)
            let translation = XCTAttachment(screenshot: app.screenshot()); translation.name = "voxora-interpretation-\(theme)"; translation.lifetime = .keepAlways; add(translation)
            app.buttons["完成"].tap()
            app.buttons["call.options"].tap(); app.buttons["通话质量"].tap()
            XCTAssertTrue(app.navigationBars["通话质量"].waitForExistence(timeout: 5)); app.buttons["完成"].tap()
            let call = XCTAttachment(screenshot: app.screenshot()); call.name = "voxora-call-\(theme)"; call.lifetime = .keepAlways; add(call)
            app.terminate()
        }
    }
    @MainActor func testInterpretationConversationAndRealProcessingStatesFitCompactGlassPages() {
        for theme in ["light", "dark"] {
            for state in ["conversation", "empty", "pending", "error"] {
                let app = XCUIApplication()
                app.launchEnvironment["VOXORA_UI_CAPTURE"] = "interpretation-\(state)"
                app.launchEnvironment["VOXORA_CAPTURE_WIDTH"] = "320"
                app.launchEnvironment["VOXORA_CAPTURE_HEIGHT"] = "568"
                app.launchArguments = ["-cloud-v2-theme", theme]; app.launch()
                XCTAssertTrue(app.scrollViews["interpretation.transcript"].waitForExistence(timeout: 10))
                XCTAssertFalse(app.segmentedControls["interpretation.lane"].exists)
                let compose = app.buttons["interpretation.compose"]
                XCTAssertTrue(compose.isHittable); XCTAssertGreaterThanOrEqual(compose.frame.height, 44)
                if state == "conversation" { XCTAssertTrue(app.staticTexts["Three in the afternoon. See you online."].exists) }
                if state == "error" { XCTAssertTrue(app.descendants(matching: .any)["interpretation.error"].exists) }
                if state == "pending" { XCTAssertTrue(app.staticTexts["正在翻译"].exists) }
                if state == "empty" { XCTAssertTrue(app.descendants(matching: .any)["interpretation.empty"].exists) }
                let image = XCTAttachment(screenshot: app.screenshot())
                image.name = "interpretation-\(state)-\(theme)-compact"; image.lifetime = .keepAlways; add(image)
                XCTAssertEqual(app.alerts.count, 0); app.terminate()
            }
        }
    }
    @MainActor func testInterpretationTypingPreviewAndSettingsHaveSeparateReachableControls() {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "interpretation-empty"
        app.launchEnvironment["VOXORA_INTERPRETATION_COMPOSER_PREVIEW"] = "1"
        app.launchArguments = ["-cloud-v2-theme", "dark"]; app.launch()
        let compose = app.buttons["interpretation.compose"]
        XCTAssertTrue(compose.waitForExistence(timeout: 10)); compose.tap()
        let translated = app.textViews["interpretation.previewText"]
        XCTAssertTrue(translated.waitForExistence(timeout: 5))
        // TextEditor focuses at the beginning when tapped below its single line.
        // Place the caret after this short fixture before testing an empty edit.
        translated.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.15)).tap()
        translated.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))
        XCTAssertEqual(translated.value as? String, "")
        XCTAssertTrue(translated.exists, "The editable preview remains present after clearing all text")
        app.buttons["收起键盘"].tap()
        let copy = app.buttons["interpretation.copyPreview"]
        for _ in 0..<4 { if copy.exists { break }; app.swipeUp() }
        XCTAssertTrue(copy.exists); XCTAssertFalse(copy.isEnabled)
        for _ in 0..<4 { if translated.isHittable { break }; app.swipeDown() }
        translated.tap(); translated.typeText("Please wait here."); app.buttons["收起键盘"].tap()
        for _ in 0..<4 { if copy.exists { break }; app.swipeUp() }
        XCTAssertTrue(copy.exists); XCTAssertTrue(copy.isEnabled)
        let edited = XCTAttachment(screenshot: app.screenshot())
        edited.name = "interpretation-edited-preview-dark"; edited.lifetime = .keepAlways; add(edited)
        let input = app.textFields["interpretation.input"].firstMatch
        let multiline = app.textViews["interpretation.input"].firstMatch
        let field = input.exists ? input : multiline
        for _ in 0..<4 { if field.isHittable { break }; app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("Preview only")
        let hide = app.buttons["收起键盘"]
        XCTAssertTrue(hide.isHittable); hide.tap()
        XCTAssertFalse(translated.exists, "Changing the source invalidates the previous translation preview")
        let playback = app.buttons["interpretation.speakPreview"]
        for _ in 0..<3 { if playback.exists { break }; app.swipeUp() }
        XCTAssertTrue(playback.exists)
        XCTAssertFalse(playback.isEnabled, "Typing is never an implicit broadcast")
        XCTAssertTrue(app.buttons["interpretation.preview"].exists)
        XCTAssertFalse(app.buttons["interpretation.preview"].isEnabled, "Offline preview cannot translate or touch an active call")
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "interpretation-manual-preview-dark"; image.lifetime = .keepAlways; add(image)
        app.navigationBars["手动输入播报"].buttons["完成"].tap()
        app.buttons["interpretation.settings"].tap()
        XCTAssertTrue(app.navigationBars["同传设置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["自动播放译文"].exists)
        app.navigationBars["同传设置"].buttons["完成"].tap()
        XCTAssertTrue(app.buttons["interpretation.compose"].isHittable)
        app.terminate()
    }
    @MainActor func testVoicemailAndNativeContactFormsAcrossPalettes() {
        for theme in ["light", "dark"] {
            let app = XCUIApplication(); app.launchArguments = ["-cloud-v2-theme", theme]
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "account"; app.launch()
            let inbox = app.buttons["account.voicemail"]
            for _ in 0..<6 { if inbox.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(inbox.isHittable); inbox.tap()
            XCTAssertTrue(app.navigationBars["语音信箱"].waitForExistence(timeout: 5))
            app.buttons["语音信箱设置"].tap()
            XCTAssertTrue(app.navigationBars["语音信箱设置"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["网关尚未提供语音信箱"].exists)
            let settings = XCTAttachment(screenshot: app.screenshot()); settings.name = "voicemail-settings-\(theme)"; settings.lifetime = .keepAlways; add(settings)
            app.terminate(); app.launchEnvironment["VOXORA_UI_CAPTURE"] = "unknown-call-detail"; app.launch()
            let create = app.buttons["contact.create"]
            for _ in 0..<6 { if create.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(create.isHittable); create.tap()
            let cancel = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "取消", "Cancel")).firstMatch
            XCTAssertTrue(cancel.waitForExistence(timeout: 5))
            XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5), "Native contact editor must contain editable fields")
            let form = XCTAttachment(screenshot: app.screenshot()); form.name = "system-new-contact-\(theme)"; form.lifetime = .keepAlways; add(form)
            cancel.tap()
            XCTAssertTrue(create.waitForExistence(timeout: 5)); XCTAssertEqual(app.alerts.count, 0)
            let existing = app.buttons["contact.addExisting"]
            for _ in 0..<3 { if existing.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(existing.isHittable); existing.tap()
            XCTAssertTrue(cancel.waitForExistence(timeout: 5)); cancel.tap()
            XCTAssertTrue(existing.waitForExistence(timeout: 5)); XCTAssertEqual(app.alerts.count, 0)
            app.terminate()
        }
    }
    @MainActor func testNativeMessagesUseContactEntryAndKeepDraft() {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "messages"
            app.launch()
            XCTAssertTrue(app.navigationBars["信息"].waitForExistence(timeout: 10))
            let listShot = XCTAttachment(screenshot: app.screenshot())
            listShot.name = "native-messages-list-\(theme)"; listShot.lifetime = .keepAlways; add(listShot)
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "在忙吗，晚点联系你")).firstMatch.tap()
            let contact = app.buttons["thread.contact"]
            XCTAssertTrue(contact.waitForExistence(timeout: 5)); XCTAssertTrue(contact.isHittable)
            XCTAssertTrue(app.buttons["对话选项"].isHittable)
            let threadShot = XCTAttachment(screenshot: app.screenshot())
            threadShot.name = "native-messages-thread-\(theme)"; threadShot.lifetime = .keepAlways; add(threadShot)
            let composer = app.textFields["thread.composer"].exists ? app.textFields["thread.composer"] : app.textViews["thread.composer"]
            XCTAssertTrue(composer.isHittable); composer.tap(); composer.typeText("draft retained")
            // Opening a contact must preserve the in-progress SMS and remain inside Voxora.
            contact.tap()
            XCTAssertTrue(app.buttons["信息"].waitForExistence(timeout: 5))
            app.buttons["完成"].tap()
            XCTAssertEqual(composer.value as? String, "draft retained")
            XCTAssertFalse(app.staticTexts["dial.pending"].exists)
            app.terminate()
        }
    }
    @MainActor func testUnverifiedPrefixLocationIsNotInventedInPhoneContactAndSMS() {
        for theme in ["light", "dark"] {
            for page in ["dial", "call", "thread", "contact", "call-detail"] {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["VOXORA_UI_CAPTURE"] = page
                app.launch()
                if page == "dial" {
                    XCTAssertTrue(app.descendants(matching:.any)["dial.number"].waitForExistence(timeout:10))
                } else { XCTAssertTrue(app.staticTexts["张伟"].firstMatch.waitForExistence(timeout:10),page) }
                XCTAssertFalse(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@","北京 · 中国移动")).firstMatch.exists,page)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "offline-location-\(page)-\(theme)"; shot.lifetime = .keepAlways; add(shot)
                app.terminate()
            }
        }
    }
    @MainActor func testNativeContactCardsAndCallHistoryAcrossPalettes() {
        for theme in ["light", "dark"] {
            for page in ["contact", "call-detail"] {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["VOXORA_UI_CAPTURE"] = "home"
                app.launch()
                if page == "contact" {
                    XCTAssertTrue(app.tabBars.buttons["联系人"].waitForExistence(timeout: 10))
                    app.tabBars.buttons["联系人"].tap(); app.buttons["contact.contact"].tap()
                } else {
                    let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "张伟")).firstMatch
                    XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
                }
                XCTAssertTrue(app.buttons["信息"].waitForExistence(timeout: 10))
                XCTAssertTrue(app.buttons["呼叫"].isHittable)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "native-card-\(page)-\(theme)"; shot.lifetime = .keepAlways; add(shot)
                app.buttons["信息"].tap()
                XCTAssertTrue(app.navigationBars["新短信"].waitForExistence(timeout: 5))
                XCTAssertEqual(app.textFields["sms.recipient"].value as? String, "13800000000")
                app.buttons["取消"].tap()
                let history = app.buttons[page == "contact" ? "contact.history" : "call.detail.history"]
                for _ in 0..<4 { if history.isHittable { break }; app.swipeUp() }
                XCTAssertTrue(history.isHittable); history.tap()
                XCTAssertTrue(app.staticTexts["通话记录"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.navigationBars.firstMatch.exists)
                XCTAssertFalse(app.staticTexts["还没有通话记录"].exists)
                XCTAssertFalse(app.staticTexts["dial.pending"].exists)
                let historyShot = XCTAttachment(screenshot: app.screenshot())
                historyShot.name = "native-history-\(page)-\(theme)"; historyShot.lifetime = .keepAlways; add(historyShot)
                app.navigationBars.buttons.firstMatch.tap()
                app.terminate()
            }
        }
    }
    @MainActor func testAppearancePickerOffersOnlyTwoPalettesAndSystem() {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "account"
        app.launch()
        let entry = app.buttons["account.appearance"]
        for _ in 0..<6 { if entry.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(entry.isHittable); entry.tap()
        for retired in ["ocean", "forest", "rose"] { XCTAssertFalse(app.buttons["theme.\(retired)"].exists) }
        for mode in ["dark", "light"] {
            let choice = app.buttons["theme.\(mode)"]
            XCTAssertTrue(choice.isHittable); choice.tap()
            XCTAssertEqual(choice.value as? String, "已选择")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "appearance-picker-\(mode)"; shot.lifetime = .keepAlways; add(shot)
        }
        let automatic = app.switches["theme.system"]
        XCTAssertTrue(automatic.isHittable); tapSwitchControl(automatic)
        XCTAssertEqual(automatic.value as? String, "1")
        app.buttons["theme.dark"].tap()
        XCTAssertEqual(automatic.value as? String, "0")
        tapSwitchControl(automatic)
        let systemShot = XCTAttachment(screenshot: app.screenshot())
        systemShot.name = "appearance-picker-system"; systemShot.lifetime = .keepAlways; add(systemShot)
    }
    @MainActor func testDialWithoutDefaultChoosesBeforePreparingCall() {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "dial-no-default"
        app.launch()
        let dial = app.buttons["dial.call"]
        XCTAssertTrue(dial.waitForExistence(timeout: 10)); XCTAssertTrue(dial.isEnabled)
        dial.tap()
        XCTAssertTrue(app.navigationBars["设备与号码选择"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["dial.pending"].exists)
        app.buttons["取消"].tap()
        XCTAssertEqual(app.staticTexts["dial.number"].label, "13800000000")
        dial.tap()
        let route = app.buttons["line.xiaomi/sim-1"]
        XCTAssertTrue(route.waitForExistence(timeout: 5)); route.tap()
        XCTAssertTrue(app.descendants(matching: .any)["call.state"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "native-route-confirmed"; shot.lifetime = .keepAlways; add(shot)
    }
    @MainActor func testDTMFShowsEnteredDigitsAndRetainsThemWhenReopened() {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "call"
        app.launch()
        XCTAssertFalse(app.staticTexts["Voxora 通话"].exists)
        XCTAssertTrue(app.buttons["键盘"].waitForExistence(timeout: 10)); app.buttons["键盘"].tap()
        for digit in ["1", "0", "#", "*"] { app.buttons["key.\(digit)"].tap() }
        XCTAssertEqual(app.staticTexts["call.dtmfInput"].label, "10#*")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "native-dtmf-input"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["call.hideKeypad"].tap(); app.buttons["键盘"].tap()
        XCTAssertEqual(app.staticTexts["call.dtmfInput"].label, "10#*")
    }
    @MainActor func testNativeContactsNavigateToDialConfirmation() {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "home"
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["联系人"].waitForExistence(timeout: 10)); app.tabBars.buttons["联系人"].tap()
        app.buttons["contact.contact"].tap()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "13800000000")).firstMatch.tap()
        XCTAssertTrue(app.buttons["dial.call"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["dial.number"].label, "13800000000")
        XCTAssertFalse(app.staticTexts["dial.pending"].exists)
    }
    @MainActor func testMyTabKeepsPreviousSecondaryAndTertiaryMenus() {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "home"
        app.launch()
        let my = app.tabBars.buttons["我的"]
        XCTAssertTrue(my.waitForExistence(timeout: 10)); my.tap()
        XCTAssertFalse(app.tabBars.buttons["搜索"].exists)
        let security = app.buttons["account.security"]
        XCTAssertTrue(security.waitForExistence(timeout: 5)); security.tap()
        XCTAssertTrue(app.navigationBars["账号与安全"].waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "此设备会话")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["此设备会话"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "native-my-tertiary-session"; shot.lifetime = .keepAlways; add(shot)
        app.navigationBars.buttons.firstMatch.tap(); app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["account.permissions"].exists)
        for id in ["account.appearance", "account.connection", "account.help"] {
            let entry = app.buttons[id]
            for _ in 0..<5 { if entry.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(entry.isHittable, id)
            entry.tap(); app.navigationBars.buttons.firstMatch.tap()
        }
    }
    @MainActor func testAudioToolsAcrossSupportedPalettes() {
        for theme in ["light", "dark"] {
            for page in ["quality", "recordings", "call"] {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["VOXORA_UI_CAPTURE"] = page
                app.launch()
                XCTAssertTrue(app.descendants(matching: .any)["capture.\(page)"].waitForExistence(timeout: 10))
                if page == "quality" {
                    let sendDrops = valueRow("发送缓冲丢弃", in: app)
                    for _ in 0..<5 { if sendDrops.isHittable { break }; app.swipeUp() }
                    XCTAssertTrue(valueRow("采集缓冲丢弃", in: app).exists)
                    XCTAssertTrue(sendDrops.isHittable)
                    XCTAssertTrue(valueRow("播放缺帧", in: app).exists)
                }
                let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "audio-\(page)-\(theme)"; shot.lifetime = .keepAlways; add(shot)
                app.terminate()
            }
        }
    }
    @MainActor func testNativeLineMenuAndContactMessageKeepVoxoraRouting() {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "delayed-dial"
        app.launch()
        let line = app.buttons["dial.line"]
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertTrue(line.label.hasSuffix("-SIM1"))
        XCTAssertFalse(app.staticTexts["请求已提交，等待网关确认"].exists)
        XCTAssertFalse(app.staticTexts["个人收藏"].exists)
        line.tap()
        app.buttons["每次拨号时询问"].tap()
        app.buttons["dial.call"].tap()
        XCTAssertTrue(app.navigationBars["设备与号码选择"].waitForExistence(timeout: 5))
        app.buttons["取消"].tap()
        app.tabBars.buttons["联系人"].tap()
        app.buttons["contact.contact"].tap()
        app.buttons["信息"].tap()
        XCTAssertTrue(app.navigationBars["新短信"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["sms.recipient"].value as? String, "13800000000")
        XCTAssertFalse(app.staticTexts["dial.pending"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "ios27-contact-message"; shot.lifetime = .keepAlways; add(shot)
    }
    @MainActor private func tapSwitchControl(_ toggle: XCUIElement) {
        // SwiftUI exposes a full-row switch wrapper on iOS 27. Its activation
        // point is the row label; the nested UISwitch is the real touch target.
        let control = toggle.descendants(matching: .switch).firstMatch
        if control.exists {
            XCTAssertTrue(control.isHittable)
            control.tap()
        } else { toggle.tap() }
    }
    override func setUp() { super.setUp(); continueAfterFailure = false }
    @MainActor func testConnectionCheckAlwaysShowsItsResult() {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "connection"
        app.launch()
        let check = app.buttons["connection.check"]
        XCTAssertTrue(check.waitForExistence(timeout: 10)); check.tap()
        let result = app.staticTexts["connection.result"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("检查失败"))
        XCTAssertTrue(check.isEnabled)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "connection-check-feedback"; shot.lifetime = .keepAlways; add(shot)
    }
    @MainActor func testCallMetadataRemainsReadableAcrossPalettes() {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "call"
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launch()
            let timer = app.staticTexts["call.timer"]
            XCTAssertTrue(timer.waitForExistence(timeout: 10)); XCTAssertGreaterThanOrEqual(timer.frame.height, 24)
            let caller = app.staticTexts["张伟"].firstMatch
            XCTAssertTrue(caller.exists); XCTAssertGreaterThanOrEqual(caller.frame.height, 22)
            XCTAssertFalse(app.staticTexts["phone.location"].exists, "Offline fixtures must not invent attribution without the server cache")
            XCTAssertFalse(app.staticTexts["通话媒体已连接"].exists)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "call-readable-metadata-\(theme)"; shot.lifetime = .keepAlways; add(shot)
        }
    }
    @MainActor func testDialShowsPreparationWithoutWaitingForGateway() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "delayed-dial"
        app.launch()
        let button = app.buttons["dial.call"]
        XCTAssertTrue(button.waitForExistence(timeout: 10)); XCTAssertTrue(button.isHittable)
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any)["call.state"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.staticTexts["等待网关确认"].exists)
        XCTAssertFalse(app.staticTexts["通话媒体已连接"].exists)
        XCTAssertTrue(app.buttons["call.hangup"].isHittable)
        XCTAssertFalse(app.buttons["静音"].isEnabled, "Pending UI cannot control an unbound gateway call")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "dial-immediate-pending"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["call.hangup"].tap()
        XCTAssertTrue(button.waitForExistence(timeout: 5)); XCTAssertTrue(button.isHittable)
    }
    @MainActor func testProMaxLayoutsKeepControlsInsideSafeArea() throws {
        for page in ["dial", "account", "thread", "call", "early"] {
            let app = XCUIApplication()
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = page
            app.launch()
            let window = app.windows.firstMatch
            XCTAssertTrue(window.waitForExistence(timeout: 10))
            XCTAssertEqual(window.frame.width, 440, accuracy: 1)
            XCTAssertEqual(window.frame.height, 956, accuracy: 1)
            if page == "dial" {
                let before = XCTAttachment(screenshot: app.screenshot()); before.name = "promax-dial-before-input"; before.lifetime = .keepAlways; add(before)
                for key in ["1", "7", "0", "#"] {
                    let button = app.buttons["key.\(key)"]
                    XCTAssertTrue(button.isHittable, "Key \(key) must be reachable")
                    button.tap()
                }
                XCTAssertTrue(app.staticTexts["dial.number"].label.hasSuffix("170#"))
                XCTAssertTrue(app.buttons["dial.call"].isHittable)
                XCTAssertTrue(window.frame.contains(app.buttons["dial.call"].frame))
            }
            if page == "call" || page == "early" {
                XCTAssertTrue(app.buttons["call.hangup"].isHittable)
                XCTAssertTrue(window.frame.contains(app.buttons["call.hangup"].frame))
            }
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "promax-\(page)"; shot.lifetime = .keepAlways; add(shot)
            app.terminate()
        }
    }
    @MainActor func testEmptyStatesAndErrorAcrossAppearanceModes() throws {
        let states = [("empty-home", "还没有通话记录"), ("empty-messages", "还没有短信"),
                      ("empty-contacts", "允许访问后，可在本机匹配来电姓名并选择号码"),
                      ("empty-devices", "暂无已配置网关"), ("error", "云端连接暂不可用，请检查网络后重试")]
        for theme in ["light", "dark"] {
            for (page, title) in states {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["VOXORA_UI_CAPTURE"] = page
                app.launch()
                XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 10))
                XCTAssertEqual(app.alerts.count, page == "error" ? 1 : 0)
                let image = XCTAttachment(screenshot: app.screenshot())
                image.name = "\(page)-\(theme)"; image.lifetime = .keepAlways; add(image)
                app.terminate()
            }
        }
    }
    @MainActor func testSMSConfirmationKeepsDraftWhenCancelledAcrossAppearanceModes() throws {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "compose"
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
    @MainActor func testSMSFullBodySheetReturnsToThreadAcrossAppearanceModes() throws {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "thread"
            app.launch()
            let bubble = app.staticTexts["在忙吗，晚点联系你"]
            XCTAssertTrue(bubble.waitForExistence(timeout: 10))
            bubble.press(forDuration: 1)
            app.buttons["查看全文"].tap()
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
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "empty-messages"
        app.launch()
        XCTAssertTrue(app.staticTexts["还没有短信"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["capture.empty-messages"].exists)
        let search = app.searchFields["搜索姓名、号码或内容"]
        search.tap(); search.typeText("missing")
        XCTAssertTrue(app.staticTexts["没有匹配的短信"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["还没有短信"].exists)
        search.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["还没有短信"].waitForExistence(timeout: 5))
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "contacts"
        app.launch()
        let contacts = app.searchFields["搜索姓名或号码"]
        XCTAssertTrue(contacts.waitForExistence(timeout: 10))
        contacts.tap(); contacts.typeText("missing")
        XCTAssertTrue(app.staticTexts["没有匹配的联系人"].waitForExistence(timeout: 5))
        contacts.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "张伟")).firstMatch.exists)
    }
    @MainActor func testAccountMenusAcrossAppearanceModes() throws {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "account"
            app.launch()
            XCTAssertTrue(app.buttons["account.security"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.descendants(matching: .any)["account.encryption"].exists)
            XCTAssertFalse(app.buttons["设备加密"].exists)
            XCTAssertTrue(app.buttons["account.devices"].isHittable)
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = "account-reviewed-\(theme)"; image.lifetime = .keepAlways; add(image)
            XCTAssertFalse(app.buttons["来电与短信"].exists)
            for (identifier, title) in [("account.permissions", "通知与系统权限"), ("account.appearance", "外观"), ("account.connection", "检查云端连接")] {
                let entry = app.buttons[identifier]
                for _ in 0..<6 { if entry.isHittable { break }; app.swipeUp() }
                XCTAssertTrue(entry.isHittable)
                entry.tap()
                XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
                XCTAssertTrue(app.navigationBars.buttons.firstMatch.isHittable)
                app.navigationBars.buttons.firstMatch.tap()
                XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 5))
            }
            app.terminate()
        }
    }
    @MainActor func testConversationKeepsHistoryPositionAndFollowsLatest() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "thread-history"
        app.launch()
        let latest = app.staticTexts["历史消息40"]
        XCTAssertTrue(latest.waitForExistence(timeout: 10))
        let visible = NSPredicate(format: "hittable == true")
        expectation(for: visible, evaluatedWith: latest)
        waitForExpectations(timeout: 5)
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<3 { scroll.swipeDown() }
        XCTAssertFalse(latest.isHittable)
        app.buttons["追加短信"].tap()
        let jump = app.buttons["thread.newMessages"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["新消息41"].isHittable)
        jump.tap()
        expectation(for: visible, evaluatedWith: app.staticTexts["新消息41"])
        waitForExpectations(timeout: 5)
        app.buttons["追加短信"].tap()
        expectation(for: visible, evaluatedWith: app.staticTexts["新消息42"])
        waitForExpectations(timeout: 5)
        XCTAssertFalse(jump.exists)
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "thread-follow-latest"; image.lifetime = .keepAlways; add(image)
    }
    @MainActor func testLegacyGatewayJoinRejectsMalformedCode() throws {
        let app=XCUIApplication();app.launchEnvironment["VOXORA_UI_CAPTURE"]="legacy-join";app.launch()
        let code=app.textFields["gateway.join.code"]
        XCTAssertTrue(code.waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["gateway.join.submit"].isEnabled)
        code.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        code.typeText("01234")
        XCTAssertFalse(app.buttons["gateway.join.submit"].isEnabled)
        code.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:5));code.typeText("012345")
        XCTAssertTrue(app.buttons["gateway.join.submit"].isEnabled)
        XCTAssertEqual(app.alerts.count,0)
    }
    @MainActor func testQRPairingFromDevicesUsesGlassWithoutManualKeyFields() {
        for theme in ["light","dark"] {
            for compact in [false,true] {
                for page in ["pairing","devices"] {
                    let app=XCUIApplication();app.launchEnvironment["VOXORA_UI_CAPTURE"]=page
                    if compact {app.launchEnvironment["VOXORA_CAPTURE_WIDTH"]="320";app.launchEnvironment["VOXORA_CAPTURE_HEIGHT"]="568"}
                    app.launchArguments=["-cloud-v2-theme",theme];app.launch()
                    XCTAssertTrue(app.descendants(matching:.any)["capture.\(page)"].waitForExistence(timeout:10))
                    XCTAssertFalse(app.buttons["导入密钥文件"].exists)
                    XCTAssertFalse(app.buttons["导入设备密钥"].exists)
                    XCTAssertFalse(app.textFields["gateway.join.code"].exists)
                    if page == "devices" {
                        let join = app.buttons["gateway.join"]
                        XCTAssertTrue(join.waitForExistence(timeout: 5))
                        for _ in 0..<3 { if join.isHittable { break }; app.swipeUp() }
                        XCTAssertTrue(join.isHittable); XCTAssertGreaterThanOrEqual(join.frame.height, 44)
                        join.tap()
                        XCTAssertTrue(app.descendants(matching: .any)["pairing.screen"].waitForExistence(timeout: 5))
                    }
                    let scan = app.buttons["pairing.scan"]
                    for _ in 0..<3 { if scan.isHittable { break }; app.swipeUp() }
                    XCTAssertTrue(scan.isHittable); XCTAssertGreaterThanOrEqual(scan.frame.height, 44)
                    XCTAssertFalse(app.descendants(matching: .any)["pairing.camera"].exists, "Preview must not activate a physical camera")
                    let image=XCTAttachment(screenshot:app.screenshot());image.name="glass-\(page)-\(theme)-\(compact ? "compact" : "regular")";image.lifetime = .keepAlways;add(image)
                    XCTAssertEqual(app.alerts.count,0);app.terminate()
                }
            }
        }
    }
    @MainActor func testQRProgressCompletionAndErrorsFitCompactGlassPagesAcrossPalettes() {
        for theme in ["light","dark"] {
            for state in ["waiting","saving","completed","error"] {
                let app=XCUIApplication();app.launchEnvironment["VOXORA_UI_CAPTURE"]="pairing"
                app.launchEnvironment["VOXORA_PAIRING_PREVIEW_STATE"]=state
                app.launchEnvironment["VOXORA_CAPTURE_WIDTH"]="320";app.launchEnvironment["VOXORA_CAPTURE_HEIGHT"]="568"
                app.launchArguments=["-cloud-v2-theme",theme];app.launch()
                let identifier=state == "error" ? "pairing.error" : "pairing.progress"
                XCTAssertTrue(app.descendants(matching:.any)[identifier].waitForExistence(timeout:10))
                XCTAssertFalse(app.descendants(matching:.any)["pairing.camera"].exists)
                if state == "completed" {
                    XCTAssertTrue(app.buttons["pairing.done"].exists)
                    XCTAssertTrue(app.staticTexts["网关已添加，加密配置已完成"].exists)
                    XCTAssertTrue(app.descendants(matching: .any)["pairing.encryptionConfigured"].exists)
                } else {
                    XCTAssertFalse(app.descendants(matching: .any)["pairing.encryptionConfigured"].exists)
                }
                let image=XCTAttachment(screenshot:app.screenshot());image.name="glass-pairing-\(state)-\(theme)-compact";image.lifetime = .keepAlways;add(image)
                XCTAssertEqual(app.alerts.count,0);app.terminate()
            }
        }
    }
    @MainActor func testGatewayDetailReflectsSnapshotChanges() throws {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "gateway-changing"
        app.launch()
        let online = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@ AND (value == %@ OR label CONTAINS %@)","云端状态","在线","在线")).firstMatch
        let offline = app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS %@ AND (value == %@ OR label CONTAINS %@)","云端状态","离线","离线")).firstMatch
        XCTAssertTrue(online.waitForExistence(timeout: 10))
        app.buttons["模拟离线"].tap()
        XCTAssertTrue(offline.waitForExistence(timeout: 5))
        XCTAssertFalse(online.exists)
        app.buttons["模拟移除"].tap()
        XCTAssertTrue(app.staticTexts["网关已不可用"].waitForExistence(timeout: 5))
    }
    @MainActor func testSMSSearchOpensOlderMatchAndPreservesQueryAcrossAppearanceModes() throws {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "messages-history"
            app.launch()
            let search = app.searchFields["搜索姓名、号码或内容"]
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap(); search.typeText("4826")
            let match = app.staticTexts["会议验证码 4826"]
            XCTAssertTrue(match.waitForExistence(timeout: 5))
            let resultsImage = XCTAttachment(screenshot: app.screenshot())
            resultsImage.name = "sms-search-results-\(theme)"; resultsImage.lifetime = .keepAlways; add(resultsImage)
            match.tap()
            XCTAssertTrue(app.buttons["thread.contact"].waitForExistence(timeout: 5))
            expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: match)
            waitForExpectations(timeout: 5)
            XCTAssertFalse(app.staticTexts["历史消息40"].isHittable)
            let composer = app.textFields["thread.composer"].exists ? app.textFields["thread.composer"] : app.textViews["thread.composer"]
            XCTAssertTrue(composer.exists)
            XCTAssertGreaterThanOrEqual(match.frame.minY, app.buttons["thread.contact"].frame.maxY + 8)
            XCTAssertLessThanOrEqual(match.frame.maxY, composer.frame.minY - 8, "The entire search match must stay above the composer")
            let matchImage = XCTAttachment(screenshot: app.screenshot())
            matchImage.name = "sms-search-match-\(theme)"; matchImage.lifetime = .keepAlways; add(matchImage)
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            XCTAssertEqual(search.value as? String, "4826")
            search.buttons.firstMatch.tap()
            XCTAssertTrue(app.staticTexts["历史消息40"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }
    @MainActor func testPhoneAttributionSettingsExplainPrefixPrivacy() {
        let app = XCUIApplication();app.launchEnvironment["VOXORA_UI_CAPTURE"] = "account";app.launch()
        let entry = app.buttons["account.phoneLookup"]
        for _ in 0..<6 { if entry.isHittable { break };app.swipeUp() }
        XCTAssertTrue(entry.isHittable);entry.tap()
        XCTAssertTrue(app.navigationBars["号码归属地"].waitForExistence(timeout:10))
        XCTAssertTrue(app.switches["phone.lookup.enabled"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format:"label CONTAINS %@","前 7 位")).firstMatch.exists)
        let shot = XCTAttachment(screenshot:app.screenshot());shot.name="phone-attribution-settings";shot.lifetime = .keepAlways;add(shot)
        app.terminate()
    }
    @MainActor func testStoreScreenshotsUseOnlySyntheticData() {
        for page in ["home","messages","dial","devices"] {
            let app = XCUIApplication()
            app.launchArguments = ["-cloud-v2-theme","light"]
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = page
            app.launchEnvironment["VOXORA_STORE_PREVIEW"] = "1"
            app.launch()
            if page == "devices" { XCTAssertTrue(app.navigationBars["设备状态"].waitForExistence(timeout:10)) }
            else {
                let marker = ["home":"home.title","messages":"messages.title","dial":"dial.number"][page]!
                XCTAssertTrue(app.descendants(matching:.any)[marker].waitForExistence(timeout:10))
            }
            XCTAssertEqual(app.alerts.count,0)
            let shot = XCTAttachment(screenshot:app.screenshot())
            shot.name = "store-\(page)-synthetic";shot.lifetime = .keepAlways;add(shot)
            app.terminate()
        }
    }
    @MainActor func testPrimaryPagesAcrossAppearanceModes() throws {
        for theme in ["light", "dark"] {
            for page in ["home", "dial", "messages", "account", "lines", "contacts", "contact"] {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["VOXORA_UI_CAPTURE"] = page
                app.launch()
                if page == "contacts" {
                    XCTAssertTrue(app.buttons["contact.contact"].waitForExistence(timeout: 10))
                } else if page == "contact" {
                    XCTAssertTrue(app.staticTexts["张伟"].waitForExistence(timeout: 10))
                } else if page == "lines" {
                    XCTAssertTrue(app.navigationBars["设备与号码选择"].waitForExistence(timeout: 10))
                } else {
                    let marker = ["home": "home.title", "dial": "dial.number", "messages": "messages.title", "account": "account.security"][page]!
                    XCTAssertTrue(app.descendants(matching: .any)[marker].waitForExistence(timeout: 10))
                    for label in ["通话", "联系人", "拨号键盘", "消息", "我的"] { XCTAssertTrue(app.tabBars.buttons[label].exists) }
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
    @MainActor func testCallAndSecondaryPagesAcrossAppearanceModes() throws {
        let pages = ["call", "early", "interpretation", "quality", "recordings", "thread", "compose", "devices", "gateway", "appearance", "contacts", "contact", "call-detail", "security", "members", "member", "username", "password", "sessions", "delete-account", "login-methods", "login-methods-linked", "permissions", "help", "connection", "about"]
        for theme in ["light", "dark"] {
            for page in pages {
                let app = XCUIApplication()
                app.launchArguments = ["-cloud-v2-theme", theme]
                app.launchEnvironment["VOXORA_UI_CAPTURE"] = page
                app.launch()
                XCTAssertTrue(app.descendants(matching: .any)["capture.\(page)"].waitForExistence(timeout: 10))
                XCTAssertEqual(app.alerts.count, 0)
                let image = XCTAttachment(screenshot: app.screenshot())
                image.name = "\(page)-\(theme)"; image.lifetime = .keepAlways; add(image)
                if page == "call" {
                    for title in ["通话选项", "同声传译", "录音", "静音", "键盘", "扬声器", "挂断"] { XCTAssertTrue(app.buttons[title].exists) }
                    XCTAssertTrue(app.buttons["录音"].exists)
                    XCTAssertTrue(app.buttons["同声传译"].exists)
                    app.buttons["同声传译"].tap()
                    XCTAssertTrue(app.navigationBars["同声传译"].waitForExistence(timeout: 5))
                    app.buttons["完成"].tap()
                    app.buttons["call.options"].tap()
                    app.buttons["通话质量"].tap()
                    XCTAssertTrue(app.navigationBars["通话质量"].waitForExistence(timeout: 5))
                }
                if page == "early" {
                    XCTAssertFalse(app.descendants(matching: .any)["call.earlyMedia"].exists)
                    XCTAssertFalse(app.staticTexts["通话媒体已连接"].exists)
                }
                if page == "about" {
                    for _ in 0..<8 { if app.buttons["account.updates"].isHittable { break }; app.swipeUp() }
                    app.buttons["account.updates"].tap()
                    XCTAssertTrue(app.navigationBars["软件更新"].waitForExistence(timeout: 5))
                    XCTAssertTrue(app.buttons["updates.check"].exists || app.buttons["打开 TestFlight"].exists || app.links["打开 TestFlight"].exists)
                    let updateImage = XCTAttachment(screenshot: app.screenshot())
                    updateImage.name = "software-update-\(theme)"; updateImage.lifetime = .keepAlways; add(updateImage)
                }
                app.terminate()
            }
        }
    }
    @MainActor func testStandardTypographyKeepsCallControlsReachable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-cloud-v2-theme", "light"]
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "call"
        app.launch()
        XCTAssertTrue(app.staticTexts["call.timer"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["call.options"].isHittable)
        XCTAssertLessThanOrEqual(app.staticTexts["call.timer"].frame.height, 36)
        let firstRow = [app.buttons["扬声器"], app.buttons["同声传译"], app.buttons["静音"]]
        let secondRow = [app.buttons["录音"], app.buttons["挂断"], app.buttons["键盘"]]
        for row in [firstRow, secondRow] {
            XCTAssertTrue(row.allSatisfy { $0.exists })
            // Native glass buttons expose slightly different focus rectangles.
            // Verify the existing two-row/three-column layout and usable hit
            // regions, rather than treating those rectangles as drawn circles.
            for button in row {
                if button.isEnabled { XCTAssertTrue(button.isHittable) }
                XCTAssertGreaterThanOrEqual(button.frame.width, 44)
                XCTAssertGreaterThanOrEqual(button.frame.height, 44)
                XCTAssertGreaterThanOrEqual(button.frame.minX, app.frame.minX)
                XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX)
                XCTAssertGreaterThanOrEqual(button.frame.minY, app.frame.minY)
                XCTAssertLessThanOrEqual(button.frame.maxY, app.frame.maxY)
            }
            for index in 0..<2 { XCTAssertLessThan(row[index].frame.maxX, row[index+1].frame.minX) }
        }
        XCTAssertLessThan(firstRow.map { $0.frame.maxY }.max()!, secondRow.map { $0.frame.minY }.min()!)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "call-standard-text"; screenshot.lifetime = .keepAlways; add(screenshot)
        XCTAssertTrue(app.buttons["挂断"].isHittable)
        app.terminate()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "delayed-dial"
        app.launch()
        let dial = app.buttons["dial.call"]
        for _ in 0..<4 { if dial.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(dial.isHittable); dial.tap()
        let cancel = app.buttons["call.hangup"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 2)); XCTAssertTrue(cancel.isHittable)
        let pending = XCTAttachment(screenshot: app.screenshot())
        pending.name = "pending-standard-text"; pending.lifetime = .keepAlways; add(pending)
        cancel.tap()
    }
    @MainActor func testSecondaryAndTertiaryNavigationKeepsBackControls() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-cloud-v2-theme", "light"]
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "account"
        app.launch()
        XCTAssertTrue(app.buttons["account.security"].waitForExistence(timeout: 10))
        app.buttons["account.security"].tap()
        XCTAssertTrue(app.navigationBars["账号与安全"].waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "此设备会话")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["此设备会话"].waitForExistence(timeout: 5))
        let sessionImage = XCTAttachment(screenshot: app.screenshot())
        sessionImage.name = "session-detail-reviewed"; sessionImage.lifetime = .keepAlways; add(sessionImage)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["账号与安全"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["account.security"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["拨号键盘"].exists)
    }
    @MainActor func testPasswordLoginOmitsCodeAndOffersBothBoundNativeMethods() {
        let app = XCUIApplication()
        app.launchEnvironment["VOXORA_UI_CAPTURE"] = "login"
        app.launchEnvironment["VOXORA_PASSWORD_LOGIN_PREVIEW"] = "1"
        app.launchArguments = ["-cloud-v2-theme", "light"]
        app.launch()
        XCTAssertTrue(app.textFields["login.member"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["login.passkey"].exists)
        XCTAssertTrue(app.buttons["login.apple"].exists)
        XCTAssertFalse(app.textFields["login.totp"].exists)
        XCTAssertFalse(app.buttons["login.sendEmailCode"].exists)
        let member = app.textFields["login.member"], password = app.secureTextFields["login.password"]
        let submit = app.buttons["login.submit"], passkey = app.buttons["login.passkey"], apple = app.buttons["login.apple"]
        XCTAssertEqual(member.frame.height, password.frame.height, accuracy: 2)
        let viewport = app.scrollViews["login.viewport"]
        let card = app.otherElements["login.card"]
        let content = app.otherElements["login.content"], brand = app.otherElements["login.brand"]
        XCTAssertTrue(card.exists)
        XCTAssertTrue(brand.exists)
        XCTAssertLessThan(brand.frame.maxY, card.frame.minY, "The larger app identity must sit above the glass card")
        XCTAssertEqual(content.frame.midY, viewport.frame.midY, accuracy: 20, "The complete login composition must center in the available safe area")
        XCTAssertTrue(submit.isHittable)
        XCTAssertLessThan(password.frame.maxY, submit.frame.minY)
        XCTAssertLessThan(submit.frame.maxY, passkey.frame.minY)
        XCTAssertEqual(passkey.frame.minY, apple.frame.minY, accuracy: 2)
        XCTAssertLessThanOrEqual(passkey.frame.width, 56)
        XCTAssertLessThanOrEqual(apple.frame.width, 56)
        XCTAssertEqual(passkey.frame.height, apple.frame.height, accuracy: 2)
        // Accessibility frame conversion can return 43.99997 for a 44-point view.
        XCTAssertGreaterThanOrEqual(apple.frame.height, 44 - 0.001)
        XCTAssertLessThanOrEqual(apple.frame.height, 56)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "空闲")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "锁屏")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "password-and-native-login"; shot.lifetime = .keepAlways; add(shot)
        app.terminate()
    }
    @MainActor func testAllFiveTabsRemainInOneBarAndDialLayoutIsPreserved() {
        let app = XCUIApplication(); app.launchEnvironment["VOXORA_UI_CAPTURE"] = "home"
        app.launchEnvironment["VOXORA_STORE_PREVIEW"] = "1"; app.launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        for title in ["通话", "联系人", "拨号键盘", "消息", "我的"] { XCTAssertTrue(bar.buttons[title].exists, title) }
        XCTAssertEqual(bar.buttons.count, 5)
        bar.buttons["拨号键盘"].tap()
        XCTAssertTrue(app.buttons["dial.call"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "unified-five-tabs-voxora-dial"; shot.lifetime = .keepAlways; add(shot)
        app.terminate()
    }
    @MainActor func testCompactPagesKeepControlsReachable() {
        for page in ["login", "appearance", "dial", "account"] {
            let sample = page
            let app = XCUIApplication()
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = page
            app.launchEnvironment["VOXORA_PASSWORD_LOGIN_PREVIEW"] = "1"
            app.launchEnvironment["VOXORA_CAPTURE_WIDTH"] = "320"
            app.launchEnvironment["VOXORA_CAPTURE_HEIGHT"] = "568"
            app.launchArguments = ["-cloud-v2-theme", "light"]
            app.launch()
            let root = app.otherElements["capture.\(page)"]
            XCTAssertTrue(root.waitForExistence(timeout: 10))
            XCTAssertEqual(root.frame.width, 320, accuracy: 1)
            let target: XCUIElement
            switch page {
            case "login":
                XCTAssertTrue(app.textFields["login.member"].exists)
                XCTAssertFalse(app.textFields["login.totp"].exists)
                target = app.buttons["login.apple"]
            case "appearance": target = app.buttons["theme.dark"]
            case "dial": target = app.buttons["dial.call"]
            default: target = app.buttons["account.security"]
            }
            for _ in 0..<6 where !target.isHittable { app.swipeUp() }
            XCTAssertTrue(target.isHittable, "\(page) must remain usable in a compact viewport")
            XCTAssertGreaterThanOrEqual(target.frame.minX, root.frame.minX - 1)
            XCTAssertLessThanOrEqual(target.frame.maxX, root.frame.maxX + 1)
            if page == "login" {
                let methods = app.staticTexts["login.otherMethods"]
                XCTAssertTrue(methods.exists)
                XCTAssertLessThan(methods.frame.height, methods.frame.width, "Login methods must not collapse into a vertical character column")
                let card = app.otherElements["login.card"]
                XCTAssertGreaterThanOrEqual(card.frame.minX, root.frame.minX + 8)
                XCTAssertLessThanOrEqual(card.frame.maxX, root.frame.maxX - 8, "The glass card must stay within the compact viewport")
                let help = app.buttons["login.help"]
                for _ in 0..<6 where !help.isHittable { app.swipeUp() }
                XCTAssertTrue(help.isHittable)
                XCTAssertGreaterThanOrEqual(help.frame.minX, root.frame.minX + 8)
                XCTAssertLessThanOrEqual(help.frame.maxX, root.frame.maxX - 8)
            }
            if page == "account" {
                let subtitle = app.staticTexts["account.subtitle"]
                XCTAssertTrue(subtitle.exists)
                XCTAssertGreaterThan(subtitle.frame.width, 0)
                XCTAssertGreaterThanOrEqual(subtitle.frame.minX, root.frame.minX)
                XCTAssertLessThanOrEqual(subtitle.frame.maxX, root.frame.maxX)
                XCTAssertLessThan(subtitle.frame.height, subtitle.frame.width)
            }
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "compact-\(sample)"
            shot.lifetime = .keepAlways; add(shot)
            app.terminate()
        }
    }
    @MainActor func testLoginFieldsKeepEqualHeightsAndKeyboardDismisses() {
        let app = XCUIApplication(); app.launchEnvironment["VOXORA_UI_CAPTURE"] = "login"
        app.launchEnvironment["VOXORA_PASSWORD_LOGIN_PREVIEW"] = "1"
        app.launchArguments = ["-cloud-v2-theme", "light"]; app.launch()
        let member = app.textFields["login.member"], password = app.secureTextFields["login.password"]
        XCTAssertTrue(member.waitForExistence(timeout: 10))
        XCTAssertEqual(member.frame.height, password.frame.height, accuracy: 2)
        XCTAssertFalse(app.textFields["login.totp"].exists)
        member.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let focused = XCTAttachment(screenshot: app.screenshot()); focused.name = "login-floating-focus"; focused.lifetime = .keepAlways; add(focused)
        member.typeText("demouser")
        let done = app.buttons["login.dismissKeyboard"]
        XCTAssertTrue(done.isHittable); done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        password.tap(); password.typeText("ui-layout-password")
        XCTAssertTrue(done.isHittable)
        XCTAssertTrue(password.isHittable)
        XCTAssertGreaterThanOrEqual(password.frame.minY, app.frame.minY + 44)
        XCTAssertLessThanOrEqual(password.frame.maxY, done.frame.minY + 1, "The focused password field must stay above the keyboard toolbar")
        let keyboard = XCTAttachment(screenshot: app.screenshot()); keyboard.name = "login-keyboard-with-done"; keyboard.lifetime = .keepAlways; add(keyboard)
        done.tap(); XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(member.label, "用户名"); XCTAssertEqual(password.label, "密码")
        let submit = app.buttons["login.submit"]
        XCTAssertTrue(submit.isHittable); XCTAssertGreaterThanOrEqual(submit.frame.height, 40); XCTAssertLessThanOrEqual(submit.frame.height, 64)
        let form = XCTAttachment(screenshot: app.screenshot()); form.name = "login-unified-fields"; form.lifetime = .keepAlways; add(form)
        app.terminate()
    }
    @MainActor func testLegalStatementsAreAvailableBeforeLogin() {
        let app = XCUIApplication();app.launchEnvironment["VOXORA_UI_CAPTURE"] = "login";app.launch()
        XCTAssertTrue(app.textFields["login.member"].waitForExistence(timeout:10))
        let legal = app.buttons["login.legal"]
        for _ in 0..<6 where !legal.isHittable { app.swipeUp() }
        XCTAssertTrue(legal.isHittable); legal.tap()
        let entry = app.buttons["legal.privacy"]
        for _ in 0..<6 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.isHittable);entry.tap()
        XCTAssertTrue(app.navigationBars["隐私声明"].waitForExistence(timeout:5) || app.navigationBars["Privacy statement"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format:"label CONTAINS %@","Hank ZHONG")).firstMatch.exists)
        let shot = XCTAttachment(screenshot:app.screenshot());shot.name="privacy-before-login";shot.lifetime = .keepAlways;add(shot)
        app.terminate()
    }
    @MainActor func testLoginAcrossAppearanceModes() throws {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchEnvironment["VOXORA_UI_CAPTURE"] = "login"
            app.launchEnvironment["VOXORA_PASSWORD_LOGIN_PREVIEW"] = "1"
            app.launchArguments = ["-cloud-v2-theme", theme]
            app.launch()
            XCTAssertTrue(app.textFields["login.member"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.textFields["login.account"].exists)
            XCTAssertFalse(app.textFields["login.device"].exists)
            XCTAssertTrue(app.secureTextFields["login.password"].exists)
            XCTAssertFalse(app.textFields["login.totp"].exists)
            XCTAssertTrue(app.buttons["login.passkey"].exists)
            XCTAssertTrue(app.buttons["login.apple"].exists)
            XCTAssertEqual(app.alerts.count, 0, "Startup errors must fail the theme check")
            XCTAssertTrue(app.buttons["login.submit"].exists)
            XCTAssertTrue(app.buttons["login.submit"].isHittable)
            XCTAssertFalse(app.switches["login.rememberDevice"].exists)
            XCTAssertFalse(app.staticTexts["输入分配给你的用户名，无需填写账户前缀。"].exists)
            let capture = app.screenshot()
            let brand = app.descendants(matching: .any)["login.brand"].firstMatch
            XCTAssertTrue(brand.exists)
            let image = try XCTUnwrap(capture.image.cgImage)
            let scale = CGFloat(image.width) / app.frame.width
            let icon = CGRect(x: brand.frame.midX - 36, y: brand.frame.minY,
                              width: 72, height: 72).applying(CGAffineTransform(scaleX: scale, y: scale))
            let crop = try XCTUnwrap(image.cropping(to: icon))
            var pixels = [UInt8](repeating: 0, count: 32 * 32 * 4)
            let counts = try pixels.withUnsafeMutableBytes { bytes -> (Int, Int) in
                let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 32, height: 32,
                    bitsPerComponent: 8, bytesPerRow: 32 * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
                context.draw(crop, in: CGRect(x: 0, y: 0, width: 32, height: 32))
                let rgba = bytes.bindMemory(to: UInt8.self)
                var blue = 0, purple = 0
                for offset in stride(from: 0, to: rgba.count, by: 4) {
                    let red = Int(rgba[offset]), green = Int(rgba[offset + 1]), blueValue = Int(rgba[offset + 2])
                    if blueValue > red + 30 && blueValue > 80 && green > red + 15 { blue += 1 }
                    if red > green + 30 && blueValue > green + 50 { purple += 1 }
                }
                return (blue, purple)
            }
            XCTAssertGreaterThan(counts.0, 6, "The actual brand mark must retain blue pixels in \(theme)")
            XCTAssertGreaterThan(counts.1, 6, "The actual brand mark must retain purple pixels in \(theme)")
            let screenshot = XCTAttachment(screenshot: capture)
            screenshot.name = "login-\(theme)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            app.terminate()
        }
    }
}
