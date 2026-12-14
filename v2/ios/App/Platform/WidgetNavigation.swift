import Foundation

enum WidgetNavigation {
    enum Destination: String { case devices, messages, voicemail, account }
    static func destination(_ url: URL) -> Destination? {
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false), value.scheme == "voxora",
              value.path.isEmpty, value.user == nil, value.password == nil, value.port == nil,
              value.query == nil, value.fragment == nil, let host = value.host else { return nil }
        return Destination(rawValue: host)
    }
    static func isDeviceStatus(_ url: URL) -> Bool {
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return value.scheme == "voxora" && value.host == "devices" && value.path.isEmpty
            && value.user == nil && value.password == nil && value.port == nil
            && value.query == nil && value.fragment == nil
    }
}
