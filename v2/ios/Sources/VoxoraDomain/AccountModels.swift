import Foundation

public enum AccountRole: String, Codable, Sendable, CaseIterable {
    case owner
    case `operator`
    case viewer

    public var canManageMembers: Bool { self == .owner }
    public var canManageSessions: Bool { self == .owner }
    public var canControlCallsAndSMS: Bool { self != .viewer }
}

public enum AccountMemberStatus: String, Codable, Sendable {
    case active
    case locked
    case revoked
}

public struct AccountMember: Hashable, Codable, Sendable, Identifiable {
    public var id: CloudID { principalID }
    public let accountID: CloudID
    public let principalID: CloudID
    public let displayName: String
    public let role: AccountRole
    public let status: AccountMemberStatus
    public let securityVersion: UInt64

    public init(
        accountID: CloudID,
        principalID: CloudID,
        displayName: String,
        role: AccountRole,
        status: AccountMemberStatus,
        securityVersion: UInt64
    ) throws {
        let normalizedName = displayName.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty,
              normalizedName.utf8.count <= 160,
              securityVersion > 0,
              !normalizedName.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) })
        else { throw DomainError.invalidEvent("account member is invalid") }
        self.accountID = accountID
        self.principalID = principalID
        self.displayName = normalizedName
        self.role = role
        self.status = status
        self.securityVersion = securityVersion
    }

    private enum CodingKeys: String, CodingKey {
        case accountID, principalID, displayName, role, status, securityVersion
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            accountID: values.decode(CloudID.self, forKey: .accountID),
            principalID: values.decode(CloudID.self, forKey: .principalID),
            displayName: values.decode(String.self, forKey: .displayName),
            role: values.decode(AccountRole.self, forKey: .role),
            status: values.decode(AccountMemberStatus.self, forKey: .status),
            securityVersion: values.decode(UInt64.self, forKey: .securityVersion)
        )
    }
}

public enum SessionPlatform: String, Codable, Sendable {
    case ios
    case android
    case u30air
    case web
}

public struct AccountSession: Hashable, Codable, Sendable, Identifiable {
    public var id: CloudID { sessionID }
    public let sessionID: CloudID
    public let principalID: CloudID
    public let deviceID: CloudID?
    public let deviceLabel: String
    public let platform: SessionPlatform?
    public let createdAtMilliseconds: UInt64
    public let lastSeenAtMilliseconds: UInt64
    public let absoluteExpiresAtMilliseconds: UInt64
    public let revokedAtMilliseconds: UInt64?

    public init(
        sessionID: CloudID,
        principalID: CloudID,
        deviceID: CloudID?,
        deviceLabel: String,
        platform: SessionPlatform?,
        createdAtMilliseconds: UInt64,
        lastSeenAtMilliseconds: UInt64,
        absoluteExpiresAtMilliseconds: UInt64,
        revokedAtMilliseconds: UInt64?
    ) throws {
        guard deviceLabel.utf8.count <= 160,
              !deviceLabel.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) }),
              absoluteExpiresAtMilliseconds > createdAtMilliseconds,
              lastSeenAtMilliseconds >= createdAtMilliseconds,
              lastSeenAtMilliseconds <= absoluteExpiresAtMilliseconds,
              (revokedAtMilliseconds.map { $0 >= createdAtMilliseconds } ?? true)
        else { throw DomainError.invalidEvent("account session is invalid") }
        self.sessionID = sessionID
        self.principalID = principalID
        self.deviceID = deviceID
        self.deviceLabel = deviceLabel
        self.platform = platform
        self.createdAtMilliseconds = createdAtMilliseconds
        self.lastSeenAtMilliseconds = lastSeenAtMilliseconds
        self.absoluteExpiresAtMilliseconds = absoluteExpiresAtMilliseconds
        self.revokedAtMilliseconds = revokedAtMilliseconds
    }

    public var isRevoked: Bool { revokedAtMilliseconds != nil }

    private enum CodingKeys: String, CodingKey {
        case sessionID, principalID, deviceID, deviceLabel, platform
        case createdAtMilliseconds, lastSeenAtMilliseconds, absoluteExpiresAtMilliseconds, revokedAtMilliseconds
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sessionID: values.decode(CloudID.self, forKey: .sessionID),
            principalID: values.decode(CloudID.self, forKey: .principalID),
            deviceID: values.decodeIfPresent(CloudID.self, forKey: .deviceID),
            deviceLabel: values.decode(String.self, forKey: .deviceLabel),
            platform: values.decodeIfPresent(SessionPlatform.self, forKey: .platform),
            createdAtMilliseconds: values.decode(UInt64.self, forKey: .createdAtMilliseconds),
            lastSeenAtMilliseconds: values.decode(UInt64.self, forKey: .lastSeenAtMilliseconds),
            absoluteExpiresAtMilliseconds: values.decode(UInt64.self, forKey: .absoluteExpiresAtMilliseconds),
            revokedAtMilliseconds: values.decodeIfPresent(UInt64.self, forKey: .revokedAtMilliseconds)
        )
    }
}
