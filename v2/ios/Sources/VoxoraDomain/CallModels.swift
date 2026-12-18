import Foundation

public struct CallIdentity: Hashable, Codable, Sendable {
    public let deviceID: CloudID
    public let gatewayID: CloudID
    public let callID: CloudID
    public let generation: UInt64
    public let actualLine: LineIdentity

    public init(
        deviceID: CloudID,
        gatewayID: CloudID,
        callID: CloudID,
        generation: UInt64,
        actualLine: LineIdentity
    ) throws {
        guard generation > 0 else { throw DomainError.invalidEvent("call generation must be positive") }
        self.deviceID = deviceID
        self.gatewayID = gatewayID
        self.callID = callID
        self.generation = generation
        self.actualLine = actualLine
    }

    private enum CodingKeys: String, CodingKey {
        case deviceID, gatewayID, callID, generation, actualLine
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            deviceID: values.decode(CloudID.self, forKey: .deviceID),
            gatewayID: values.decode(CloudID.self, forKey: .gatewayID),
            callID: values.decode(CloudID.self, forKey: .callID),
            generation: values.decode(UInt64.self, forKey: .generation),
            actualLine: values.decode(LineIdentity.self, forKey: .actualLine)
        )
    }
}

public enum CallPhase: String, Codable, Sendable {
    case incoming
    case dialing
    case connecting
    case active
    case held
    case ending
    case ended
}

public struct CallEvent: Hashable, Codable, Sendable, Identifiable {
    public var id: CloudID { eventID }
    public let eventID: CloudID
    public let sequence: UInt64
    public let phase: CallPhase
    public let call: CallIdentity
    public let reason: String?

    public init(eventID: CloudID, sequence: UInt64, phase: CallPhase, call: CallIdentity, reason: String?) throws {
        guard sequence > 0 else { throw DomainError.invalidEvent("call event sequence must be positive") }
        self.eventID = eventID
        self.sequence = sequence
        self.phase = phase
        self.call = call
        self.reason = reason.map { String($0.prefix(80)) }
    }

    private enum CodingKeys: String, CodingKey { case eventID, sequence, phase, call, reason }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            eventID: values.decode(CloudID.self, forKey: .eventID),
            sequence: values.decode(UInt64.self, forKey: .sequence),
            phase: values.decode(CallPhase.self, forKey: .phase),
            call: values.decode(CallIdentity.self, forKey: .call),
            reason: values.decodeIfPresent(String.self, forKey: .reason)
        )
    }
}

public struct RecentCall: Hashable, Codable, Sendable, Identifiable {
    public let id: CloudID
    public let deviceID: CloudID
    public let gatewayID: CloudID
    public let peerDisplay: String
    public let actualLine: LineIdentity
    public let endedAtMilliseconds: UInt64

    public init(
        id: CloudID,
        deviceID: CloudID,
        gatewayID: CloudID,
        peerDisplay: String,
        actualLine: LineIdentity,
        endedAtMilliseconds: UInt64
    ) {
        self.id = id
        self.deviceID = deviceID
        self.gatewayID = gatewayID
        self.peerDisplay = peerDisplay
        self.actualLine = actualLine
        self.endedAtMilliseconds = endedAtMilliseconds
    }
}

public enum RecentCallbackDecision: Equatable, Sendable {
    case route(line: GatewayLine, usedFallback: Bool)
    case choose(lines: [GatewayLine])
    case gatewayOffline
    case unavailable
}

public enum RecentCallbackResolver {
    public static func resolve(recent: RecentCall, gateway: GatewaySnapshot?) -> RecentCallbackDecision {
        switch LineSelectionResolver.resolveHistorical(
            purpose: .call,
            gateway: gateway,
            expectedDeviceID: recent.deviceID,
            expectedGatewayID: recent.gatewayID,
            originalLineID: recent.actualLine.lineID
        ) {
        case let .route(line, reason):
            return .route(line: line, usedFallback: reason == .singleAvailable)
        case let .choose(lines): return .choose(lines: lines)
        case .gatewayOffline: return .gatewayOffline
        case .unavailable: return .unavailable
        }
    }
}
