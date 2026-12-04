import XCTest
import Intents
@testable import AirSIMCloudV2

@MainActor final class SystemDialTests: XCTestCase {
    func testPhoneIntentUsesOnlyTheExactPhoneHandle() {
        func person(_ value: String, type: INPersonHandleType = .phoneNumber) -> INPerson {
            INPerson(personHandle: INPersonHandle(value: value, type: type), nameComponents: nil,
                     displayName: "联系人", image: nil, contactIdentifier: nil, customIdentifier: nil)
        }
        XCTAssertEqual(SystemDialRequest.number(from: INStartAudioCallIntent(contacts: [person("+86 138 0000 0000")])), "+8613800000000")
        XCTAssertNil(SystemDialRequest.number(from: INStartAudioCallIntent(contacts: [person("13800000000"), person("13900000000")])))
        XCTAssertNil(SystemDialRequest.number(from: INStartAudioCallIntent(contacts: [person("13800000000", type: .emailAddress)])))
        XCTAssertNil(SystemDialRequest.number(from: INStartAudioCallIntent(contacts: [person("13800000000;123")])))
        XCTAssertNil(SystemDialRequest.number(from: NSUserActivity(activityType: "unrelated")))
    }
    func testDialURLsRejectExtraDestinationsAndPostDialSequences() {
        XCTAssertEqual(SystemDialRequest.number(from: URL(string: "tel:+8613800000000")!), "+8613800000000")
        XCTAssertEqual(SystemDialRequest.number(from: URL(string: "voxora://call?number=%2B8613800000000")!), "+8613800000000")
        for value in ["https://example.com/13800000000", "tel:13800000000;123", "tel://13800000000", "voxora://call?number=13800000000&number=13900000000"] {
            XCTAssertNil(SystemDialRequest.number(from: URL(string: value)!))
        }
    }
    func testRoutingPreferencesAreIsolatedByAccountMemberAndDevice() throws {
        let suite = "voxora-isolation-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = LinePreferences(defaults: defaults)
        let owner = SessionOwner(accountId: "a", principalId: "p", deviceId: "d")
        preferences.save("gateway/sim-2", owner: owner, sms: false)
        preferences.save("gateway/sim-1", owner: owner, sms: true)
        XCTAssertEqual(preferences.load(owner, sms: false), "gateway/sim-2")
        for other in [SessionOwner(accountId: "b", principalId: "p", deviceId: "d"), SessionOwner(accountId: "a", principalId: "q", deviceId: "d"), SessionOwner(accountId: "a", principalId: "p", deviceId: "e")] {
            XCTAssertNil(preferences.load(other, sms: false)); XCTAssertNil(preferences.load(other, sms: true))
        }
    }
    func testCallHistoryEnabledAndNormalAudioMessagesAreHidden() {
        XCTAssertTrue(CloudCallKit.configuration().includesCallsInRecents)
        for text in ["等待通话音频", "等待系统启用通话音频", "正在连接通话音频", "接通前仅收听", "通话媒体已连接"] { XCTAssertNil(CallAudioNotice.issue(for: text)) }
        XCTAssertEqual(CallAudioNotice.issue(for: "网关下行音频超时"), "网关下行音频超时")
        XCTAssertEqual(PhoneLocationDirectory.label("10010"), "中国联通 · 全国客服")
        XCTAssertEqual(PhoneLocationDirectory.label("+8613800138000"), "北京 · 中国移动")
        XCTAssertNil(PhoneLocationDirectory.label("+12125550100"))
    }
    func testMediaUpgradeRequiresMatchingSuccessfulServerReply() {
        let accepted = "{\"v\":2,\"id\":\"request\",\"type\":\"media.activate.result\",\"body\":{\"state\":\"active\"}}"
        XCTAssertTrue(MediaActivationReply.accepts(accepted, id: "request"))
        XCTAssertFalse(MediaActivationReply.accepts(accepted, id: "other"))
        XCTAssertFalse(MediaActivationReply.accepts(accepted.replacingOccurrences(of: "active", with: "early"), id: "request"))
        XCTAssertFalse(MediaActivationReply.accepts("{}", id: "request"))
    }
}
