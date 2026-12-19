import XCTest
@testable import VoxoraCloudV2

final class GatewayBatteryTests: XCTestCase {
    private let now = 1_800_000_000_000.0
    private func display(_ battery: GatewayBatteryDTO?, at time: Double? = nil) -> GatewayBatteryPresentation {
        .make(battery, at: Date(timeIntervalSince1970: (time ?? now) / 1000))
    }
    func testCurrentZeroChargingAndFullReadingsRemainDistinctFromMissingData() {
        XCTAssertEqual(display(nil).text, "未上报")
        let empty = display(.init(state: "current", percent: 0, charging: false, observedAt: now, receivedAt: now))
        XCTAssertEqual(empty.text, "0%"); XCTAssertTrue(empty.low)
        XCTAssertEqual(display(.init(state: "current", percent: 68, charging: true, observedAt: now, receivedAt: now)).text, "68% · 充电中")
        XCTAssertEqual(display(.init(state: "current", percent: 100, charging: true, observedAt: now, receivedAt: now)).text, "100% · 已充满")
        XCTAssertEqual(display(.init(state: "current", percent: 42, observedAt: now, receivedAt: now)).text, "42%")
    }
    func testAgeAndFutureClockValidationPreventMisleadingPercentages() {
        for sample in [
            GatewayBatteryDTO(state: "current", percent: 101, observedAt: now, receivedAt: now),
            .init(state: "current", percent: -1, observedAt: now, receivedAt: now),
            .init(state: "current", percent: 100, observedAt: now + 5001, receivedAt: now),
            .init(state: "current", percent: 100, observedAt: now, receivedAt: now + 5001),
            .init(state: "current", percent: 100, observedAt: .nan, receivedAt: now),
            .init(state: "current", percent: 100, observedAt: now),
            .init(state: "unknown", percent: 100, observedAt: now, receivedAt: now)
        ] { XCTAssertEqual(display(sample).text, "未知") }
        let reading = GatewayBatteryDTO(state: "current", percent: 100, observedAt: now, receivedAt: now)
        XCTAssertEqual(display(reading, at: now + 300_001).text, "已过期")
        XCTAssertEqual(display(.init(state: "stale", percent: 100)).text, "已过期")
        XCTAssertEqual(display(.init(state: "current", percent: 100, observedAt: now, receivedAt: now - 300_001)).text, "已过期")
    }
    func testWireDecodingPreservesOlderGatewaysAndMalformedOptionalFields() throws {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let old = try decoder.decode(GatewayDTO.self, from: Data(#"{"gateway_id":"fixture","kind":"android","online":true,"capabilities":[],"lines":[]}"#.utf8))
        XCTAssertNil(old.battery)
        let battery = try decoder.decode(GatewayBatteryDTO.self, from: Data(#"{"state":"current","percent":0,"charging":false,"observed_at":1800000000000,"received_at":1800000000000}"#.utf8))
        XCTAssertEqual(display(battery).text, "0%")
        let malformed = try decoder.decode(GatewayBatteryDTO.self, from: Data(#"{"state":"current","percent":50.5,"charging":"true","observed_at":1800000000000,"received_at":1800000000000}"#.utf8))
        XCTAssertNil(malformed.percent); XCTAssertNil(malformed.charging)
        XCTAssertEqual(display(malformed).text, "未知")
    }
}
