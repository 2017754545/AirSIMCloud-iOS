import Foundation
import CryptoKit
import VoxoraMedia
typealias MediaPeerKeyProvider = @Sendable (SessionOwner,String)throws -> E2ETrustRecord?

enum CloudMediaError: LocalizedError {
    case unavailable, invalidFrame, unconfirmed, untrustedPeer
    case gatewayRejected(String), connectionClosed(Int), networkInterrupted, sessionExpired
    var retryable: Bool {
        switch self {
        case .invalidFrame, .untrustedPeer: false
        case .gatewayRejected(let code):
            !["media_key_unavailable", "media_audio_permission_denied", "gateway_identity_changed"].contains(code)
        default: true
        }
    }
    var errorDescription: String? {
        switch self {
        case .unavailable: "通话音频暂不可用，请检查网关的音频桥状态"
        case .invalidFrame: "通话音频校验失败，已停止音频连接"
        case .unconfirmed: "网关尚未确认音频连接，请检查设备状态"
        case .untrustedPeer: "请在“我的—设备状态”中扫描网关二维码，完成加密配置后重试"
        case .connectionClosed(let code): "媒体连接关闭（\(code)）"
        case .networkInterrupted: "音频网络连接中断"
        case .sessionExpired: "本次音频会话已到期，请重新建立音频连接"
        case .gatewayRejected(let code):
            switch code {
            case "media_key_unavailable": "网关加密配置不可用，请在设备状态中重新扫码配对"
            case "media_audio_permission_denied": "网关音频权限不可用，请检查安卓的 Shizuku 授权"
            case "gateway_identity_changed": "网关授权已变化，请检查设备状态"
            case "media_audio_capture_route_discovery", "media_audio_capture_route", "media_audio_playback_route":
                "安卓电话音频路由尚未就绪"
            case "media_audio_capture_create", "media_audio_capture_start": "安卓电话音频采集未能启动"
            case "media_audio_playback_create": "安卓电话音频输出未能启动"
            case "media_audio_unavailable": "安卓电话音频服务未能启动"
            default: "网关未能启动本次通话音频"
            }
        }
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
    private let keyProvider:MediaPeerKeyProvider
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
    init(api: CloudAPI,keyProvider:@escaping MediaPeerKeyProvider = {try E2EKeyVault.load(owner:$0,gateway:$1)}) { self.api = api;self.keyProvider=keyProvider }

    func start(call: CallDTO, auth: SessionCredentials, early: Bool,
               ready: @escaping @MainActor @Sendable () -> Void = {},
               receive: @escaping @MainActor @Sendable (Data) -> Void,
               failed: @escaping @MainActor @Sendable (CloudMediaError) -> Void) async throws {
        let auth = try await api.credentials(for: auth)
        try Task.checkCancellation()
        guard lease == nil else { throw CloudMediaError.unavailable }
        if let previous = pendingStop, previous.owner != auth.owner {
            // Its socket and keys are already closed. Never forward another
            // owner's cleanup using the current login, or block its new call.
            pendingStop = nil; stopOperation = nil
        }
        if pendingStop != nil, !(await closePendingLease()) { throw CloudMediaError.unconfirmed }
        guard lease == nil, pendingStop == nil else { throw CloudMediaError.unavailable }
        let id = UUID().uuidString.lowercased()
        let expiresAt = Int64(Date().timeIntervalSince1970 * 1000) + 3_540_000
        let key = SymmetricKey(size: .bits256)
        var root = key.withUnsafeBytes { Data($0) }
        defer { root.resetBytes(in: root.startIndex..<root.endIndex) }
        let binding = try MediaBinding(accountID: auth.session.accountId, deviceID: auth.session.deviceId,
            gatewayID: call.gatewayId, callID: call.callId, generation: Int64(call.generation),
            actualLineID: call.actualLineId, sessionID: id, expiresAt: expiresAt)
        let frameCipher = try MediaFrameCipher(rootKey: root, binding: binding)
        let commandId = UUID().uuidString.lowercased()
        let wrappedKey:String
        if Bundle.main.object(forInfoDictionaryKey:"VoxoraDistribution") as? String == "testflight" {
            guard let record=try keyProvider(auth.owner,call.gatewayId) else {throw CloudMediaError.untrustedPeer}
            _ = try record.validate(expected:E2EKeyVault.scope(owner:auth.owner,gateway:call.gatewayId),role:.client)
            wrappedKey=try E2EMessage.seal(root,record:record,purpose:.mediaKey,line:call.actualLineId,
                operation:call.callId,instance:id,generation:Int64(call.generation),expires:expiresAt,
                now:Int64(Date().timeIntervalSince1970*1000)).encoded()
        } else {wrappedKey=root.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")}
        let command = MediaStartCommand(commandId: commandId, operationId: commandId, gatewayId: call.gatewayId,
            call: call.commandCall, payload: .init(sessionId: id, state: early ? "early" : "active", expiresAt: expiresAt,
            mediaKey:wrappedKey))
        // Commit transport state only after trust lookup and key wrapping succeed.
        lease=MediaLease(id:id,call:call,owner:auth.owner,expiresAt:expiresAt)
        stopped=false;cipher=frameCipher;sequence=0;canSend = !early
        do {
            let accepted = try await api.post(CommandResponse.self, path: "commands", body: command, auth: auth)
            guard accepted.commandId == commandId else { throw CloudError.invalidResponse }
            if ["failed", "expired", "cancelled"].contains(accepted.state) {
                throw CloudMediaError.gatewayRejected(accepted.resultCode ?? "media_start_failed")
            }
            var confirmed = ["leased", "completed"].contains(accepted.state)
            // A lease is usable only after the gateway has claimed the start command.
            for _ in 0..<20 {
                if confirmed { break }
                try Task.checkCancellation()
                guard lease?.id == id else { throw CancellationError() }
                let state = try await api.get(CommandResponse.self, path: "commands/\(commandId)", auth: auth)
                guard state.commandId == commandId else { throw CloudError.invalidResponse }
                if ["leased", "completed"].contains(state.state) { confirmed = true; break }
                if ["failed", "expired", "cancelled"].contains(state.state) {
                    throw CloudMediaError.gatewayRejected(state.resultCode ?? "media_start_failed")
                }
                try await Task.sleep(for: .milliseconds(250))
            }
            guard confirmed else { throw CloudMediaError.unconfirmed }
            try Task.checkCancellation()
            guard lease?.id == id else { throw CancellationError() }
            var request = URLRequest(url: try CloudAPI.socketEndpoint("media/socket"))
            request.timeoutInterval = 10
            let fields = [
                "Authorization": "Bearer \(auth.accessToken)", "x-voxora-principal-id": auth.session.principalId,
                "x-voxora-account-id": auth.session.accountId, "x-voxora-device-id": auth.session.deviceId,
                "x-voxora-gateway-id": call.gatewayId, "x-voxora-call-id": call.callId,
                "x-voxora-call-generation": String(call.generation), "x-voxora-actual-line-id": call.actualLineId,
                "x-voxora-media-session-id": id, "x-voxora-media-state": early ? "early" : "active",
                "x-voxora-media-expires-at": String(expiresAt), "x-voxora-media-role": "client"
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
                        let pcm = try await self.decrypt(message, leaseID: id)
                        await receive(pcm)
                    }
                } catch {
                    guard let self, await self.isCurrent(id), !Task.isCancelled else { return }
                    let detail = ws.closeCode.rawValue
                    let integrityFailure = error is CloudMediaError || error is MediaCipherError
                    var reason: CloudMediaError = integrityFailure
                        ? .invalidFrame : (detail > 0 ? .connectionClosed(detail) : .networkInterrupted)
                    // A gateway can fail audio startup after claiming the command.
                    // Resolve that exact command rather than treating a permanent
                    // permission/key rejection as a new network connection attempt.
                    if !integrityFailure,
                       let result = try? await self.api.get(CommandResponse.self, path: "commands/\(commandId)", auth: auth),
                       result.commandId == commandId, result.state == "failed" {
                        reason = .gatewayRejected(result.resultCode ?? "media_start_failed")
                    }
                    guard await self.isCurrent(id), !Task.isCancelled else { return }
                    await failed(reason)
                    if await self.isCurrent(id) { await self.stop(leaseID: id) }
                }
            }
            expiry = Task { [weak self] in
                do {
                    let remaining = max(0, expiresAt - Int64(Date().timeIntervalSince1970 * 1000))
                    try await Task.sleep(for: .milliseconds(remaining))
                } catch { return }
                guard let self, await self.isCurrent(id) else { return }
                await self.stop(leaseID: id)
                await failed(.sessionExpired)
            }
        } catch {
            await stop(leaseID: id)
            throw error
        }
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
