import Foundation

public struct DeviceEventNotice: Hashable, Codable, Sendable {
    public let protocolVersion: UInt
    public let eventType: String
    public let eventID: CloudID
    public let gatewayID: CloudID
    public let sequence: UInt64

    public init(
        protocolVersion: UInt,
        eventType: String,
        eventID: CloudID,
        gatewayID: CloudID,
        sequence: UInt64
    ) throws {
        guard protocolVersion == 2,
              sequence > 0,
              !eventType.isEmpty,
              eventType.utf8.count <= 48,
              !eventType.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) })
        else {
            throw DomainError.invalidEvent("device event notice is invalid")
        }
        self.protocolVersion = protocolVersion
        self.eventType = eventType
        self.eventID = eventID
        self.gatewayID = gatewayID
        self.sequence = sequence
    }

    private enum CodingKeys: String, CodingKey {
        case protocolVersion = "v"
        case eventType = "event"
        case eventID = "event_id"
        case gatewayID = "gateway_id"
        case sequence
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            protocolVersion: values.decode(UInt.self, forKey: .protocolVersion),
            eventType: values.decode(String.self, forKey: .eventType),
            eventID: values.decode(CloudID.self, forKey: .eventID),
            gatewayID: values.decode(CloudID.self, forKey: .gatewayID),
            sequence: values.decode(UInt64.self, forKey: .sequence)
        )
    }
}

public struct SMSMessage: Hashable, Codable, Sendable, Identifiable {
    public enum Direction: String, Codable, Sendable { case incoming, outgoing }

    public var id: CloudID { deliveryID }
    public let deliveryID: CloudID
    public let eventID: CloudID
    public let deviceID: CloudID
    public let gatewayID: CloudID
    public let actualLine: LineIdentity
    public let direction: Direction
    public let peer: String
    public let body: String
    public let occurredAtMilliseconds: UInt64

    public init(
        deliveryID: CloudID,
        eventID: CloudID,
        deviceID: CloudID,
        gatewayID: CloudID,
        actualLine: LineIdentity,
        direction: Direction,
        peer: String,
        body: String,
        occurredAtMilliseconds: UInt64
    ) throws {
        guard !peer.isEmpty, peer.utf8.count <= 256, !body.isEmpty, body.utf8.count <= 16_384 else {
            throw DomainError.invalidEvent("SMS content exceeds the Cloud V2 boundary")
        }
        self.deliveryID = deliveryID
        self.eventID = eventID
        self.deviceID = deviceID
        self.gatewayID = gatewayID
        self.actualLine = actualLine
        self.direction = direction
        self.peer = peer
        self.body = body
        self.occurredAtMilliseconds = occurredAtMilliseconds
    }

    private enum CodingKeys: String, CodingKey {
        case deliveryID, eventID, deviceID, gatewayID, actualLine, direction, peer, body, occurredAtMilliseconds
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            deliveryID: values.decode(CloudID.self, forKey: .deliveryID),
            eventID: values.decode(CloudID.self, forKey: .eventID),
            deviceID: values.decode(CloudID.self, forKey: .deviceID),
            gatewayID: values.decode(CloudID.self, forKey: .gatewayID),
            actualLine: values.decode(LineIdentity.self, forKey: .actualLine),
            direction: values.decode(Direction.self, forKey: .direction),
            peer: values.decode(String.self, forKey: .peer),
            body: values.decode(String.self, forKey: .body),
            occurredAtMilliseconds: values.decode(UInt64.self, forKey: .occurredAtMilliseconds)
        )
    }
}
