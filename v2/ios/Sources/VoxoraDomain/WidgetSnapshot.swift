import Foundation

/// Widgets receive counts only. Credentials, numbers, message bodies and caller
/// names must never enter the shared app-group container.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public static let lifetime: TimeInterval = 15 * 60
    public let schema: Int
    public let ownerDigest: String
    public let sessionDigest: String
    public let updatedAt: Date
    public let gatewayCount: Int
    public let onlineCount: Int
    public let messageCount: Int
    public let voicemailCount: Int
    public init(ownerDigest: String, sessionDigest: String, updatedAt: Date, gatewayCount: Int, onlineCount: Int, messageCount: Int = 0, voicemailCount: Int = 0) {
        schema = 2
        self.ownerDigest = ownerDigest; self.sessionDigest = sessionDigest
        self.updatedAt = updatedAt; self.gatewayCount = gatewayCount; self.onlineCount = onlineCount
        self.messageCount = messageCount; self.voicemailCount = voicemailCount
    }
    public func isValid(at now: Date) -> Bool {
        func digest(_ value: String) -> Bool {
            value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        let age = now.timeIntervalSince(updatedAt)
        return schema == 2 && digest(ownerDigest) && digest(sessionDigest)
            && age >= 0 && age < Self.lifetime && (0...1000).contains(gatewayCount)
            && (0...gatewayCount).contains(onlineCount)
            && (0...100000).contains(messageCount) && (0...10000).contains(voicemailCount)
    }
}
