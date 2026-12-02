import Foundation

public enum LinePurpose: String, Codable, Sendable {
    case call
    case sms
}

public enum LineSelectionReason: String, Codable, Sendable {
    case requested
    case original
    case singleAvailable
}

public enum LineSelectionDecision: Equatable, Sendable {
    case route(line: GatewayLine, reason: LineSelectionReason)
    case choose(lines: [GatewayLine])
    case gatewayOffline
    case unavailable
}

public enum LineSelectionResolver {
    public static func resolveNew(
        purpose: LinePurpose,
        gateway: GatewaySnapshot,
        requestedLineID: CloudID?
    ) -> LineSelectionDecision {
        guard gateway.isOnline else { return .gatewayOffline }
        let capable = lines(for: purpose, in: gateway)
        if let requestedLineID {
            guard let requested = capable.first(where: { $0.identity.lineID == requestedLineID }) else {
                return .unavailable
            }
            return .route(line: requested, reason: .requested)
        }
        if capable.count == 1, let only = capable.first {
            return .route(line: only, reason: .singleAvailable)
        }
        if capable.count > 1 { return .choose(lines: capable) }
        return .unavailable
    }

    public static func resolveHistorical(
        purpose: LinePurpose,
        gateway: GatewaySnapshot?,
        expectedDeviceID: CloudID,
        expectedGatewayID: CloudID,
        originalLineID: CloudID
    ) -> LineSelectionDecision {
        guard let gateway,
              gateway.deviceID == expectedDeviceID,
              gateway.gatewayID == expectedGatewayID
        else { return .unavailable }
        guard gateway.isOnline else { return .gatewayOffline }
        let capable = lines(for: purpose, in: gateway)
        if let original = capable.first(where: { $0.identity.lineID == originalLineID }) {
            return .route(line: original, reason: .original)
        }
        if capable.count == 1, let only = capable.first {
            return .route(line: only, reason: .singleAvailable)
        }
        if capable.count > 1 { return .choose(lines: capable) }
        return .unavailable
    }

    private static func lines(for purpose: LinePurpose, in gateway: GatewaySnapshot) -> [GatewayLine] {
        gateway.lines.filter { line in
            switch purpose {
            case .call: line.isCallCapable
            case .sms: line.isSMSCapable
            }
        }
    }
}
