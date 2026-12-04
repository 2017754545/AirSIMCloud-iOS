import Foundation

struct PhoneLocation: Decodable, Equatable, Sendable {
    let province: String
    let city: String
    let carrier: String
    var area: String { province == city ? city : [province, city].filter { !$0.isEmpty }.joined(separator: " ") }
    var carrierLabel: String {
        switch carrier {
        case "电信": "中国电信"
        case "电信/虚拟": "中国电信虚拟运营商"
        case "移动/虚拟": "中国移动虚拟运营商"
        default: carrier
        }
    }
    var description: String { [area, carrierLabel].filter { !$0.isEmpty }.joined(separator: " · ") }
}

final class PhoneLocationDirectory: Sendable {
    static let shared: PhoneLocationDirectory? = {
        guard let url = Bundle.main.url(forResource: "PhoneLocation", withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return PhoneLocationDirectory(data: data)
    }()
    private let data: Data
    static func label(_ value: String) -> String? {
        if let location = shared?.lookup(value) { return location.description }
        guard let number = PhoneNumberText.dialable(value) else { return nil }
        switch number {
        case "10010", "10011": return "中国联通 · 全国客服"
        case "10086": return "中国移动 · 全国客服"
        case "10000", "10001": return "中国电信 · 全国客服"
        case "10099": return "中国广电 · 全国客服"
        default: return nil
        }
    }
    private let locations: [PhoneLocation]
    let count: Int
    private let start: Int
    init?(data: Data) {
        guard data.count >= 16, data.prefix(8) == Data("ASPHDB01".utf8) else { return nil }
        func word(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(data[at + $1]) << ($1 * 8) } }
        let count = word(8), size = word(12)
        guard count > 0, count <= 1_000_000, size > 0, size <= 1_000_000,
              data.count == 16 + size + count * 6,
              let locations = try? JSONDecoder().decode([PhoneLocation].self, from: data.subdata(in: 16..<(16 + size))),
              !locations.isEmpty, locations.count <= 65536 else { return nil }
        self.data = data; self.locations = locations; self.count = count; start = 16 + size
    }
    static func mobile(_ value: String) -> String? {
        guard var number = PhoneNumberText.dialable(value) else { return nil }
        if number.hasPrefix("+86") { number.removeFirst(3) }
        else if number.hasPrefix("0086") { number.removeFirst(4) }
        else if number.count == 13 && number.hasPrefix("86") { number.removeFirst(2) }
        guard number.count == 11, number.first == "1", let second = number.dropFirst().first,
              "3456789".contains(second), number.allSatisfy({ "0123456789".contains($0) }) else { return nil }
        return number
    }
    func lookup(_ value: String) -> PhoneLocation? {
        guard let number = Self.mobile(value), let prefix = Int(number.prefix(7)) else { return nil }
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2, offset = start + middle * 6
            let candidate = (0..<4).reduce(0) { $0 | Int(data[offset + $1]) << ($1 * 8) }
            if candidate < prefix { low = middle + 1 }
            else if candidate > prefix { high = middle }
            else {
                let id = Int(data[offset + 4]) | Int(data[offset + 5]) << 8
                return locations.indices.contains(id) ? locations[id] : nil
            }
        }
        return nil
    }
}
