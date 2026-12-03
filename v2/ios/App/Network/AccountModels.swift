import Foundation

enum AccountRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case owner, `operator`, viewer
    var id: String { rawValue }
    var label: String {
        switch self { case .owner: "所有者"; case .operator: "操作员"; case .viewer: "只读成员" }
    }
}
enum MemberStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case active, locked, revoked
    var id: String { rawValue }
    var label: String {
        switch self { case .active: "正常"; case .locked: "已锁定"; case .revoked: "已撤销" }
    }
}
struct AccountProfile: Decodable, Sendable {
    let accountId, principalId: String
    let role: AccountRole
    let displayName, sessionId: String
    var name: String { displayName.isEmpty ? principalId : displayName }
}
struct AccountMember: Decodable, Identifiable, Sendable {
    var id: String { principalId }
    let principalId: String
    let role: AccountRole
    let status: MemberStatus
    let displayName: String
    let createdAt: Double
    var name: String { displayName.isEmpty ? principalId : displayName }
}
struct AccountMembersResponse: Decodable, Sendable { let members: [AccountMember] }
struct MemberMutationResponse: Decodable, Sendable {
    let principalId: String
    let role: AccountRole
    let status: MemberStatus
    let duplicate: Bool
}
struct OneTimeMemberCredentials: Decodable, Identifiable, Sendable {
    var id: String { principalId }
    let principalId: String
    let role: AccountRole
    let temporaryPassword, totpUri: String
}
struct AccountSession: Decodable, Identifiable, Sendable {
    var id: String { sessionId }
    let sessionId, principalId: String
    let deviceId: String?
    let platform, deviceLabel: String
    let createdAt, lastSeenAt, absoluteExpiresAt: Double
    let revokedAt: Double?
    let current: Bool
    var name: String { deviceLabel.isEmpty ? (platform == "ios" ? "iPhone" : platform) : deviceLabel }
    func valid(at now: Double) -> Bool {
        revokedAt == nil && absoluteExpiresAt > now && lastSeenAt > now - 1_800_000
    }
}
struct AccountSessionsResponse: Decodable, Sendable { let sessions: [AccountSession]; let nextBefore: String? }
struct PasswordChangeResponse: Decodable, Sendable { let changed, signInRequired: Bool }

enum AccountFormValidation {
    static func memberID(_ value: String) -> Bool {
        value.count >= 3 && value.utf8.count <= 128 && !controls(value)
    }
    static func name(_ value: String) -> Bool { !value.isEmpty && value.utf8.count <= 160 && !controls(value) }
    static func password(_ value: String) -> Bool {
        value.count >= 12 && value.utf8.count <= 256 && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private static func controls(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0.value < 32 || (127...159).contains($0.value) }
    }
}
