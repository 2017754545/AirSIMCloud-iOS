import Foundation
import ActivityKit
import CryptoKit

struct CloudCallIdentity: Codable, Hashable, Sendable {
    let gatewayId, callId: String
    let generation: Int
    let actualLineId: String
    func linkToken(owner: UUID) -> String {
        let fields = [owner.uuidString.lowercased(), gatewayId, callId, String(generation), actualLineId]
        let canonical = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

enum CloudCallPhase: String, Codable, Hashable, Sendable {
    case incoming, dialing, connecting, active, held, ending, ended
    var label: String {
        switch self {
        case .incoming: "来电"
        case .dialing: "正在拨号"
        case .connecting: "正在连接"
        case .active: "通话中"
        case .held: "已保留"
        case .ending: "正在挂断"
        case .ended: "通话已结束"
        }
    }
}

struct CloudCallActivityAttributes: ActivityAttributes, Hashable, Sendable {
    let owner: UUID
    let call: CloudCallIdentity
    var url: URL { CloudDeepLink.call(call.linkToken(owner: owner)).url }
    struct ContentState: Codable, Hashable, Sendable {
        let phase: CloudCallPhase
        let displayName, route, theme: String
        let activeAt: Date?
        let verifiedAt: Date
        var staleDate: Date { verifiedAt.addingTimeInterval(45) }
        func showsTimer(stale: Bool, now: Date) -> Bool {
            !stale && phase == .active && activeAt.map { $0 <= now } == true
        }
    }
}

enum CloudDeepLink: Equatable, Sendable {
    case dial
    case call(String)
    var url: URL {
        switch self {
        case .dial: URL(string: "airsim-v2://dial")!
        case .call(let token): URL(string: "airsim-v2://call/\(token)")!
        }
    }
    init?(url: URL) {
        guard url.scheme?.lowercased() == "airsim-v2", url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil else { return nil }
        if url.host == "dial", url.path.isEmpty || url.path == "/" { self = .dial; return }
        let token = String(url.path.dropFirst())
        guard url.host == "call", url.path.hasPrefix("/"), token.count == 64,
              token.allSatisfy({ "0123456789abcdef".contains($0) }) else { return nil }
        self = .call(token)
    }
}

struct CloudActivitySnapshot: Equatable, Sendable {
    let attributes: CloudCallActivityAttributes
    let state: CloudCallActivityAttributes.ContentState
}
