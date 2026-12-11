import XCTest
@testable import AirSIMCloudV2

@MainActor final class PhoneLocationTests: XCTestCase {
    private func fixture() throws -> Data {
        let locations = [["province":"北京","city":"北京","carrier":"中国移动"],
            ["province":"上海","city":"上海","carrier":"中国联通"],
            ["province":"浙江","city":"绍兴","carrier":"中国电信"],
            ["province":"浙江","city":"杭州","carrier":"中国移动"]]
        let json = try JSONSerialization.data(withJSONObject:locations,options:[.sortedKeys])
        func bytes(_ value:Int,_ count:Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded:value >> ($0*8)) } }
        var data=Data("ASPHDB01".utf8);data.append(contentsOf:bytes(4,4));data.append(contentsOf:bytes(json.count,4));data.append(json)
        for (id,prefix) in [1380013,1660175,1895750,1981234].enumerated() { data.append(contentsOf:bytes(prefix,4));data.append(contentsOf:bytes(id,2)) }
        return data
    }
    func testSyntheticPrefixIndexMatchesKnownRecords() throws {
        let directory = try XCTUnwrap(PhoneLocationDirectory(data: fixture()))
        XCTAssertEqual(directory.count, 4)
        XCTAssertEqual(directory.lookup("13800138000")?.description, "北京 · 中国移动")
        XCTAssertEqual(directory.lookup("18957509123")?.description, "浙江 绍兴 · 中国电信")
        XCTAssertEqual(directory.lookup("16601750925")?.description, "上海 · 中国联通")
        XCTAssertEqual(directory.lookup("19812345678")?.description, "浙江 杭州 · 中国移动")
    }
    func testCountryPrefixesAndUnsupportedNumbers() throws {
        let directory = try XCTUnwrap(PhoneLocationDirectory(data: fixture()))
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
        XCTAssertEqual(store.systemCallerName("+8613800138000"), "张伟")
    }
}
