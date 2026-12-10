import Foundation

enum WidgetNavigation {
    static func isDeviceStatus(_ url: URL) -> Bool {
        guard let value = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return value.scheme == "voxora" && value.host == "devices" && value.path.isEmpty
            && value.user == nil && value.password == nil && value.port == nil
            && value.query == nil && value.fragment == nil
    }
}
