import XCTest
@testable import AirSIMCloudV2

final class SMSContentTests: XCTestCase {
    func testCopiesOnlyTheDigitsBesideVerificationLabels() {
        for (body, code) in [("您的 OpenAI 验证代码是：886613", "886613"),
                             ("您的 OpenAI 验证码是：886613。5 分钟内有效", "886613"),
                             ("Your MUSE CZ verification code is: 6044. Don't share this code.", "6044"),
                             ("123456 is your verification code.", "123456")] {
            let content = SMSContent(text: body)
            XCTAssertEqual(content.codes, code.isEmpty ? [] : [code])
            for item in content.items where item.code != nil { XCTAssertEqual(content.copiedCode(for: item.url), code) }
        }
    }
    func testDoesNotCopyPhoneAmountsDatesOrURLDigitsAsCodes() {
        for text in ["联系电话 13800138000，金额 6044 元", "验证码请查看 https://example.com/code/123456", "验证码 13800138000", "验证码 ABC123456XYZ"] {
            XCTAssertTrue(SMSContent(text: text).codes.isEmpty, text)
        }
        let items = SMSContent(text: "请查看 https://example.com/a?code=123456 然后回复").items
        XCTAssertEqual(items.count, 1); XCTAssertNil(items[0].code)
        XCTAssertEqual(items[0].url.absoluteString, "https://example.com/a?code=123456")
        XCTAssertFalse(SMSContent.webURL(URL(string: "javascript:alert(1)")!))
    }
}
