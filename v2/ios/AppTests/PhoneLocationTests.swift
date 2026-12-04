import XCTest
@testable import AirSIMCloudV2

@MainActor final class PhoneLocationTests: XCTestCase {
    func testBundledDatabaseContainsVerifiedPrefixes() throws {
        let directory = try XCTUnwrap(PhoneLocationDirectory.shared)
        XCTAssertEqual(directory.count, 497210)
        XCTAssertEqual(directory.lookup("13800138000")?.description, "北京 · 中国移动")
        XCTAssertEqual(directory.lookup("18957509123")?.description, "浙江 绍兴 · 中国电信")
        XCTAssertEqual(directory.lookup("16601750925")?.description, "上海 · 中国联通")
        XCTAssertEqual(directory.lookup("19812345678")?.description, "浙江 杭州 · 中国移动")
    }
    func testCountryPrefixesAndUnsupportedNumbers() throws {
        let directory = try XCTUnwrap(PhoneLocationDirectory.shared)
        let original = directory.lookup("13800138000")
        for number in ["+86 (138) 0013-8000", "008613800138000", "8613800138000"] {
            XCTAssertEqual(directory.lookup(number), original)
        }
        for number in ["", "1380013", "10086", "10655000", "+12125550100", "13800138000;2", "13800138000转2"] {
            XCTAssertNil(directory.lookup(number), number)
        }
    }
    func testMalformedIndexFailsWithoutCrashing() {
        XCTAssertNil(PhoneLocationDirectory(data: Data()))
        XCTAssertNil(PhoneLocationDirectory(data: Data("ASPHDB01".utf8)))
        var header = Data("ASPHDB01".utf8); header.append(contentsOf: Array(repeating: 255, count: 8))
        XCTAssertNil(PhoneLocationDirectory(data: header))
    }
    func testContactIdentityKeepsNameAndOriginalNumberSeparate() {
        let store = CloudStore(loadSession: false)
        store.contacts = [LocalContact(id: "invalid", name: "无号码", numbers: [""]),
                          LocalContact(id: "valid", name: "张伟", numbers: ["13800138000"])]
        XCTAssertEqual(store.displayName(""), "")
        XCTAssertEqual(store.displayName("unknown"), "unknown")
        XCTAssertEqual(store.displayName("+8613800138000"), "张伟")
        XCTAssertEqual(store.systemCallerName("+8613800138000"), "张伟 · 北京 · 中国移动")
    }
}
