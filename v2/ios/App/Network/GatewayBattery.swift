import Foundation

struct GatewayBatteryDTO: Decodable, Sendable, Hashable {
    let state: String
    let percent: Int?
    let charging: Bool?
    let observedAt: Double?
    let receivedAt: Double?

    init(state: String, percent: Int? = nil, charging: Bool? = nil,
         observedAt: Double? = nil, receivedAt: Double? = nil) {
        self.state = state; self.percent = percent; self.charging = charging
        self.observedAt = observedAt; self.receivedAt = receivedAt
    }

    private enum CodingKeys: String, CodingKey { case state, percent, charging, observedAt, receivedAt }
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Optional diagnostics must not make the device list unusable if a field is malformed.
        state = (try? values.decode(String.self, forKey: .state)) ?? "unknown"
        percent = try? values.decode(Int.self, forKey: .percent)
        charging = try? values.decode(Bool.self, forKey: .charging)
        observedAt = try? values.decode(Double.self, forKey: .observedAt)
        receivedAt = try? values.decode(Double.self, forKey: .receivedAt)
    }
}

struct GatewayBatteryPresentation: Equatable {
    let text: String
    let symbol: String
    let low: Bool

    static func make(_ battery: GatewayBatteryDTO?, at date: Date = Date()) -> Self {
        let unknown = Self(text: "未知", symbol: "questionmark.circle", low: false)
        let stale = Self(text: "已过期", symbol: "clock", low: false)
        guard let battery else { return Self(text: "未上报", symbol: "questionmark.circle", low: false) }
        if battery.state == "stale" { return stale }
        guard battery.state == "current", let percent = battery.percent, (0...100).contains(percent),
              let observed = battery.observedAt, let received = battery.receivedAt else { return unknown }
        let now = date.timeIntervalSince1970 * 1000
        guard now.isFinite, observed.isFinite, received.isFinite, observed > 0, received > 0,
              observed <= now + 5000, received <= now + 5000 else { return unknown }
        guard now - observed <= 300_000, now - received <= 300_000 else { return stale }
        let suffix = battery.charging == true ? (percent == 100 ? " · 已充满" : " · 充电中") : ""
        let bucket = percent == 0 ? 0 : (percent <= 25 ? 25 : (percent <= 50 ? 50 : (percent <= 75 ? 75 : 100)))
        return Self(text: "\(percent)%\(suffix)", symbol: "battery.\(bucket)percent", low: percent <= 20 && battery.charging != true)
    }
}
