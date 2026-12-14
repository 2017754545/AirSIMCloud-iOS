import Foundation

enum AccountRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case owner, `operator`, viewer
    var id: String { rawValue }
    var label: String {
        switch self { case .owner: "管理员"; case .operator: "普通用户"; case .viewer: "只读用户" }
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
    var username: String? = nil
    var loginVerification: LoginVerificationMode? = nil
    var platformAdministrator: Bool? = nil
    var name: String { displayName.isEmpty ? principalId : displayName }
    var roleLabel: String {
        guard let platformAdministrator else { return role.label }
        return platformAdministrator && role == .owner ? "管理员" : role == .viewer ? "只读用户" : "普通用户"
    }
}
struct AccountMember: Decodable, Identifiable, Sendable {
    var id: String { principalId }
    let principalId: String
    let role: AccountRole
    let status: MemberStatus
    let displayName: String
    let createdAt: Double
    var username: String? = nil
    var platformAdministrator: Bool? = nil
    var name: String { displayName.isEmpty ? principalId : displayName }
    var roleLabel: String {
        guard let platformAdministrator else { return role.label }
        return platformAdministrator && role == .owner ? "管理员" : role == .viewer ? "只读用户" : "普通用户"
    }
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
    let temporaryPassword: String
    var totpUri: String? = nil
    var username: String? = nil
    var verification: LoginVerificationMode? = nil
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
        revokedAt == nil && absoluteExpiresAt.isFinite && absoluteExpiresAt > now
    }
}
struct AccountSessionsResponse: Decodable, Sendable { let sessions: [AccountSession]; let nextBefore: String? }
struct PasswordChangeResponse: Decodable, Sendable { let changed, signInRequired: Bool }

enum AccountFormValidation {
    static func username(_ value: String) -> Bool {
        value.range(of: "^[a-zA-Z][a-zA-Z0-9_.-]{2,31}$", options: .regularExpression) == (value.startIndex..<value.endIndex)
    }
    static func email(_ value: String) -> Bool {
        value.utf8.count <= 254 && value.range(of: "^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,63}$", options: .regularExpression) == (value.startIndex..<value.endIndex)
    }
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
