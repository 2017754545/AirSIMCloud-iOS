import Foundation
import CryptoKit
import AirSIMMedia

enum CloudMediaError: LocalizedError {
    case unavailable, invalidFrame, unconfirmed
    var errorDescription: String? {
        switch self {
        case .unavailable: "通话音频暂不可用，请检查网关的音频桥状态"
        case .invalidFrame: "通话音频校验失败，已停止音频连接"
        case .unconfirmed: "网关尚未确认音频连接，请检查设备状态"
        }
    }
}

enum MediaActivationReply {
    static func accepts(_ text: String, id: String) -> Bool {
        guard text.utf8.count <= 512, let raw = text.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              value["v"] as? Int == 2, value["type"] as? String == "media.activate.result",
              value["id"] as? String == id, let body = value["body"] as? [String: Any] else { return false }
        return body["state"] as? String == "active"
    }
}

private struct MediaStartCommand: Encodable, Sendable {
    let commandId, operationId, gatewayId: String
    let kind = "start_media"
    let call: CommandCall
    let payload: Payload
    struct Payload: Encodable, Sendable {
        let sessionId, state: String
        let expiresAt: Int64
        let mediaKey: String
    }
}
private struct MediaLease: Sendable {
    let id: String
    let call: CallDTO
    let owner: SessionOwner
    let expiresAt: Int64
}

/// One transport per logical device. Keys stay in memory and never appear in a URL or log.
actor CloudMediaTransport {
    private let api: CloudAPI
    private var lease: MediaLease?
    private var pendingStop: MediaLease?
    private var stopOperation: String?
    private var cipher: MediaFrameCipher?
    private var socket: URLSessionWebSocketTask?
    private var network: URLSession?
    private var receiver: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var sequence: UInt32 = 0
    private var canSend = false
    private var stopped = true
    private var activationID: String?
    private var receivePCM: (@MainActor @Sendable (Data) -> Void)?
    private var mediaFailure: (@MainActor @Sendable (String) -> Void)?
    init(api: CloudAPI) { self.api = api }

    func start(call: CallDTO, auth: SessionCredentials, early: Bool,
               ready: @escaping @MainActor @Sendable () -> Void = {},
               receive: @escaping @MainActor @Sendable (Data) -> Void,
               failed: @escaping @MainActor @Sendable (String) -> Void) async throws {
        let auth = try await api.credentials(for: auth)
        try Task.checkCancellation()
        if let lease, !early, !canSend, !stopped, lease.call.id == call.id, lease.owner == auth.owner {
            receivePCM = receive; mediaFailure = failed
            try await activate(call: call)
            await ready()
            return
        }
        guard lease == nil else { throw CloudMediaError.unavailable }
        receivePCM = receive; mediaFailure = failed
        if let previous = pendingStop, previous.owner != auth.owner {
            // Its socket and keys are already closed. Never forward another
            // owner's cleanup using the current login, or block its new call.
            pendingStop = nil; stopOperation = nil
        }
        if pendingStop != nil, !(await closePendingLease()) { throw CloudMediaError.unconfirmed }
        guard lease == nil, pendingStop == nil else { throw CloudMediaError.unavailable }
        let id = UUID().uuidString.lowercased()
        let expiresAt = Int64(Date().timeIntervalSince1970 * 1000) + 3_590_000
        lease = MediaLease(id: id, call: call, owner: auth.owner, expiresAt: expiresAt)
        stopped = false
        let key = SymmetricKey(size: .bits256)
        var root = key.withUnsafeBytes { Data($0) }
        defer { root.resetBytes(in: root.startIndex..<root.endIndex) }
        let binding = try MediaBinding(accountID: auth.session.accountId, deviceID: auth.session.deviceId,
            gatewayID: call.gatewayId, callID: call.callId, generation: Int64(call.generation),
            actualLineID: call.actualLineId, sessionID: id, expiresAt: expiresAt)
        cipher = try MediaFrameCipher(rootKey: root, binding: binding)
        sequence = 0; canSend = !early
        let commandId = UUID().uuidString.lowercased()
        let command = MediaStartCommand(commandId: commandId, operationId: commandId, gatewayId: call.gatewayId,
            call: call.commandCall, payload: .init(sessionId: id, state: early ? "early" : "active", expiresAt: expiresAt,
            mediaKey: root.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")))
        do {
            let accepted = try await api.post(CommandResponse.self, path: "commands", body: command, auth: auth)
            guard accepted.commandId == commandId else { throw CloudError.invalidResponse }
            var confirmed = ["leased", "completed"].contains(accepted.state)
            // A lease is usable only after the gateway has claimed the start command.
            for _ in 0..<20 {
                if confirmed { break }
                try Task.checkCancellation()
                guard lease?.id == id else { throw CancellationError() }
                let state = try await api.get(CommandResponse.self, path: "commands/\(commandId)", auth: auth)
                guard state.commandId == commandId else { throw CloudError.invalidResponse }
                if ["leased", "completed"].contains(state.state) { confirmed = true; break }
                if ["failed", "expired", "cancelled"].contains(state.state) { throw CloudMediaError.unavailable }
                try await Task.sleep(for: .milliseconds(250))
            }
            guard confirmed else { throw CloudMediaError.unconfirmed }
            try Task.checkCancellation()
            guard lease?.id == id else { throw CancellationError() }
            var request = URLRequest(url: URL(string: "wss://airsim.bg5ipl.top/v2/media/socket")!)
            request.timeoutInterval = 10
            let fields = [
                "Authorization": "Bearer \(auth.accessToken)", "x-airsim-principal-id": auth.session.principalId,
                "x-airsim-account-id": auth.session.accountId, "x-airsim-device-id": auth.session.deviceId,
                "x-airsim-gateway-id": call.gatewayId, "x-airsim-call-id": call.callId,
                "x-airsim-call-generation": String(call.generation), "x-airsim-actual-line-id": call.actualLineId,
                "x-airsim-media-session-id": id, "x-airsim-media-state": early ? "early" : "active",
                "x-airsim-media-expires-at": String(expiresAt), "x-airsim-media-role": "client"
            ]
            for (name, value) in fields { request.setValue(value, forHTTPHeaderField: name) }
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil; config.httpShouldSetCookies = false
            let session = URLSession(configuration: config, delegate: CloudRedirectPolicy(), delegateQueue: nil)
            let ws = session.webSocketTask(with: request)
            ws.maximumMessageSize = MediaFrameCipher.frameBytes
            network = session; socket = ws
            await ready()
            try Task.checkCancellation()
            guard isCurrent(id) else { throw CancellationError() }
            ws.resume()
            receiver = Task { [weak self] in
                do {
                    while !Task.isCancelled {
                        let message = try await ws.receive()
                        guard let self else { return }
                        try await self.deliver(message, leaseID: id)
                    }
                } catch {
                    guard let self, await self.isCurrent(id), !Task.isCancelled else { return }
                    let detail = ws.closeCode.rawValue
                    let message = error is CloudMediaError || error is MediaCipherError
                        ? "下行音频校验失败" : (detail > 0 ? "媒体连接关闭（\(detail)）" : "音频网络连接中断")
                    await self.reportFailure(message, leaseID: id)
                    if await self.isCurrent(id) { await self.stop(leaseID: id) }
                }
            }
            expiry = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(3_590_000)) } catch { return }
                guard let self, await self.isCurrent(id) else { return }
                await self.reportFailure("本次音频会话已到期，请重新建立音频连接", leaseID: id)
                if await self.isCurrent(id) { await self.stop(leaseID: id) }
            }
        } catch {
            await stop(leaseID: id)
            throw error
        }
    }

    // The relay authorizes the exact live call before allowing uplink. Preserve
    // the socket, key and sequence when early audio becomes an active call.
    private func activate(call: CallDTO) async throws {
        guard call.state == "active", let socket, let lease, lease.call.id == call.id else { throw CloudMediaError.unavailable }
        let leaseID = lease.id, requestID = UUID().uuidString.lowercased()
        activationID = requestID
        defer { if activationID == requestID { activationID = nil } }
        let control = try JSONSerialization.data(withJSONObject: ["v": 2, "type": "media.activate", "id": requestID])
        try await socket.send(.string(String(decoding: control, as: UTF8.self)))
        for _ in 0..<100 {
            try Task.checkCancellation()
            guard isCurrent(leaseID) else { throw CloudMediaError.unavailable }
            if canSend { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw CloudMediaError.unconfirmed
    }
    private func deliver(_ message: URLSessionWebSocketTask.Message, leaseID: String) async throws {
        guard isCurrent(leaseID) else { throw CancellationError() }
        if case .string(let text) = message {
            guard let activationID, MediaActivationReply.accepts(text, id: activationID) else { throw CloudMediaError.invalidFrame }
            canSend = true
            return
        }
        let pcm = try decrypt(message, leaseID: leaseID)
        await receivePCM?(pcm)
    }
    private func reportFailure(_ message: String, leaseID: String) async {
        guard isCurrent(leaseID) else { return }
        await mediaFailure?(message)
    }

    func send(_ pcm: Data) async throws {
        guard !stopped, canSend, let socket, let lease,
              Int64(Date().timeIntervalSince1970 * 1000) < lease.expiresAt else { throw CloudMediaError.unavailable }
        guard sequence < UInt32.max / 160 else { throw CloudMediaError.unavailable }
        sequence += 1
        guard let frame = try cipher?.seal(pcm, direction: .uplink, sequence: sequence, timestamp: sequence * 160) else {
            throw CloudMediaError.unavailable
        }
        try await socket.send(.data(frame))
    }
    private func decrypt(_ message: URLSessionWebSocketTask.Message, leaseID: String) throws -> Data {
        guard !stopped, lease?.id == leaseID, let lease,
              Int64(Date().timeIntervalSince1970 * 1000) < lease.expiresAt,
              case .data(let bytes) = message, let pcm = try cipher?.open(bytes, direction: .downlink) else {
            throw CloudMediaError.invalidFrame
        }
        return pcm
    }
    private func isCurrent(_ id: String) -> Bool { !stopped && lease?.id == id }
    /// Measures only this iPhone's WSS round trip to the relay, not end-to-end voice latency.
    func probeRTT() async -> Double? {
        guard !stopped, let socket else { return nil }
        let start = Date()
        return await withCheckedContinuation { continuation in
            socket.sendPing { @Sendable error in
                continuation.resume(returning: error == nil ? Date().timeIntervalSince(start) * 1000 : nil)
            }
        }
    }
    func stop() async {
        await stop(leaseID: nil)
    }
    private func stop(leaseID expected: String?) async {
        // A failed old start/receiver/expiry may resume after a replacement.
        // Its cleanup must never close that replacement's socket or keys.
        if let expected, lease?.id != expected, pendingStop?.id != expected { return }
        let previous = lease
        stopped = true; canSend = false; lease = nil
        activationID = nil; receivePCM = nil; mediaFailure = nil
        receiver?.cancel(); receiver = nil; expiry?.cancel(); expiry = nil
        socket?.cancel(with: .normalClosure, reason: nil); socket = nil
        network?.invalidateAndCancel(); network = nil
        cipher?.close(); cipher = nil
        if let previous { pendingStop = previous; stopOperation = UUID().uuidString.lowercased() }
        _ = await closePendingLease()
    }
    private func closePendingLease() async -> Bool {
        guard let previous = pendingStop else { return true }
        let operation = stopOperation ?? UUID().uuidString.lowercased()
        stopOperation = operation
        let command = CommandRequest(commandId: operation, operationId: operation, gatewayId: previous.call.gatewayId,
            kind: "stop_media", call: previous.call.commandCall, payload: ["session_id": previous.id])
        let api = self.api
        // Cleanup must still run when the start/receive task was cancelled.
        let outcome = await Task.detached {
            try? await api.stopMedia(command, owner: previous.owner)
        }.value
        switch outcome {
        case .completed?, .leaseAbsent?: break
        case .terminalFailure?:
            // A terminal command can never progress on an idempotent retry.
            // Keep the exact old lease and use a fresh cleanup operation only
            // after its definitive result, never after an ambiguous timeout.
            if pendingStop?.id == previous.id, stopOperation == operation {
                stopOperation = UUID().uuidString.lowercased()
            }
            return false
        case .pending?, nil: return false
        }
        if pendingStop?.id == previous.id { pendingStop = nil; stopOperation = nil }
        return true
    }
}
