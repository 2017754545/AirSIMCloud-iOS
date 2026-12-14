import Foundation

public enum DomainError: Error, Equatable, Sendable {
    case invalidIdentifier(String)
    case invalidLine(String)
    case invalidGateway(String)
    case invalidEvent(String)
}

public struct CloudID: Hashable, Codable, Sendable, Comparable {
    public let rawValue: String

    public init(rawValue: String) throws {
        guard !rawValue.isEmpty,
              rawValue.lengthOfBytes(using: .utf8) <= 128,
              !rawValue.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) })
        else {
            throw DomainError.invalidIdentifier("identifier must contain 1 to 128 UTF-8 bytes without controls")
        }
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        do {
            try self.init(rawValue: value)
        } catch {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "invalid Cloud V2 identifier")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func == (lhs: CloudID, rhs: CloudID) -> Bool {
        lhs.rawValue.utf8.elementsEqual(rhs.rawValue.utf8)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(rawValue.utf8.count)
        for byte in rawValue.utf8 { hasher.combine(byte) }
    }

    public static func < (lhs: CloudID, rhs: CloudID) -> Bool {
        lhs.rawValue.utf8.lexicographicallyPrecedes(rhs.rawValue.utf8)
    }
}

public struct LineIdentity: Hashable, Codable, Sendable {
    public let lineID: CloudID
    public let slotIndex: Int
    public let phoneAccountID: CloudID
    public let subscriptionID: CloudID?
    public let displayLabel: String

    public init(
        lineID: CloudID,
        slotIndex: Int,
        phoneAccountID: CloudID,
        subscriptionID: CloudID?,
        displayLabel: String
    ) throws {
        guard slotIndex >= 0 else { throw DomainError.invalidLine("slot index must be zero or greater") }
        self.lineID = lineID
        self.slotIndex = slotIndex
        self.phoneAccountID = phoneAccountID
        self.subscriptionID = subscriptionID
        self.displayLabel = String(displayLabel.prefix(80))
    }

    private enum CodingKeys: String, CodingKey {
        case lineID, slotIndex, phoneAccountID, subscriptionID, displayLabel
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            lineID: values.decode(CloudID.self, forKey: .lineID),
            slotIndex: values.decode(Int.self, forKey: .slotIndex),
            phoneAccountID: values.decode(CloudID.self, forKey: .phoneAccountID),
            subscriptionID: values.decodeIfPresent(CloudID.self, forKey: .subscriptionID),
            displayLabel: values.decode(String.self, forKey: .displayLabel)
        )
    }
}

public struct GatewayLine: Hashable, Codable, Sendable, Identifiable {
    public var id: CloudID { identity.lineID }
    public let identity: LineIdentity
    public let carrierLabel: String
    public let displayNumber: String
    public let isCallCapable: Bool
    public let isSMSCapable: Bool
    public let isDefaultCall: Bool
    public let isDefaultSMS: Bool
    public let isESIM: Bool

    public init(
        identity: LineIdentity,
        carrierLabel: String,
        displayNumber: String,
        isCallCapable: Bool,
        isSMSCapable: Bool,
        isDefaultCall: Bool,
        isDefaultSMS: Bool,
        isESIM: Bool
    ) {
        self.identity = identity
        self.carrierLabel = String(carrierLabel.prefix(80))
        self.displayNumber = String(displayNumber.prefix(80))
        self.isCallCapable = isCallCapable
        self.isSMSCapable = isSMSCapable
        self.isDefaultCall = isDefaultCall
        self.isDefaultSMS = isDefaultSMS
        self.isESIM = isESIM
    }

    private enum CodingKeys: String, CodingKey {
        case identity, carrierLabel, displayNumber, isCallCapable, isSMSCapable
        case isDefaultCall, isDefaultSMS, isESIM
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            identity: try values.decode(LineIdentity.self, forKey: .identity),
            carrierLabel: try values.decode(String.self, forKey: .carrierLabel),
            displayNumber: try values.decode(String.self, forKey: .displayNumber),
            isCallCapable: try values.decode(Bool.self, forKey: .isCallCapable),
            isSMSCapable: try values.decode(Bool.self, forKey: .isSMSCapable),
            isDefaultCall: try values.decode(Bool.self, forKey: .isDefaultCall),
            isDefaultSMS: try values.decode(Bool.self, forKey: .isDefaultSMS),
            isESIM: try values.decode(Bool.self, forKey: .isESIM)
        )
    }
}

public enum GatewayKind: String, Codable, Sendable {
    case android
    case u30air
}

public struct GatewaySnapshot: Hashable, Codable, Sendable, Identifiable {
    public var id: CloudID { gatewayID }
    public let deviceID: CloudID
    public let gatewayID: CloudID
    public let kind: GatewayKind
    public let connectionGeneration: UInt64
    public let protocolVersion: UInt
    public let isOnline: Bool
    public let lines: [GatewayLine]

    public init(
        deviceID: CloudID,
        gatewayID: CloudID,
        kind: GatewayKind,
        connectionGeneration: UInt64,
        protocolVersion: UInt,
        isOnline: Bool,
        lines: [GatewayLine]
    ) throws {
        guard connectionGeneration > 0, protocolVersion >= 2, lines.count <= 8 else {
            throw DomainError.invalidGateway("gateway generation, protocol, or line count is invalid")
        }
        guard Set(lines.map(\.identity.lineID)).count == lines.count,
              Set(lines.map(\.identity.slotIndex)).count == lines.count,
              lines.filter(\.isDefaultCall).count <= 1,
              lines.filter(\.isDefaultSMS).count <= 1
        else {
            throw DomainError.invalidGateway("gateway lines contain duplicate identities, slots, or defaults")
        }
        self.deviceID = deviceID
        self.gatewayID = gatewayID
        self.kind = kind
        self.connectionGeneration = connectionGeneration
        self.protocolVersion = protocolVersion
        self.isOnline = isOnline
        self.lines = lines
    }

    private enum CodingKeys: String, CodingKey {
        case deviceID, gatewayID, kind, connectionGeneration, protocolVersion, isOnline, lines
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            deviceID: values.decode(CloudID.self, forKey: .deviceID),
            gatewayID: values.decode(CloudID.self, forKey: .gatewayID),
            kind: values.decode(GatewayKind.self, forKey: .kind),
            connectionGeneration: values.decode(UInt64.self, forKey: .connectionGeneration),
            protocolVersion: values.decode(UInt.self, forKey: .protocolVersion),
            isOnline: values.decode(Bool.self, forKey: .isOnline),
            lines: values.decode([GatewayLine].self, forKey: .lines)
        )
    }
}
