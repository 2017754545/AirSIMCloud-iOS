import Foundation
import Observation
import VoxoraMedia
import UIKit
@preconcurrency import AVFAudio

enum CallAudioNotice {
    static func issue(for status: String) -> String? {
        switch status {
        case "等待通话音频", "等待系统启用通话音频", "正在连接通话音频", "接通前仅收听", "通话媒体已连接": nil
        default: status.isEmpty ? nil : status
        }
    }
}

enum CallAudioPhase: Equatable {
    case early, active
    init?(callState: String) {
        switch callState {
        case "dialing", "connecting": self = .early
        case "active": self = .active
        default: return nil
        }
    }
    var capturesMicrophone: Bool { self == .active }
    func usesSyntheticUplinkClock(microphoneAvailable: Bool) -> Bool { self == .active && !microphoneAvailable }
}

enum CallProximityPolicy {
    static func shouldMonitor(callState: String?, audioActive: Bool, ports: [AVAudioSession.Port]) -> Bool {
        audioActive && ["incoming", "dialing", "connecting", "active"].contains(callState ?? "")
            && !ports.isEmpty && ports.allSatisfy { $0 == .builtInReceiver }
    }
}

/// Only the input tap accesses its converter. The lock also serializes teardown.
final class PCMCollector: @unchecked Sendable {
    static func pcm16(_ sample: Float) -> Int16 {
        guard sample.isFinite else { return 0 }
        // Clip before scaling/converting: a finite out-of-range float can
        // overflow Int, and multiplying it first can also produce infinity.
        let clipped = max(-1, min(1, sample))
        return Int16(max(-32768, min(32767, Int((clipped * 32768).rounded()))))
    }
    private let lock = NSLock()
    private let converter: AVAudioConverter
    private let format: AVAudioFormat
    private let continuation: AsyncStream<Data>.Continuation
    private var pending = Data()
    private var closed = false
    init(input: AVAudioFormat, continuation: AsyncStream<Data>.Continuation) throws {
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: input, to: target) else { throw CloudMediaError.unavailable }
        self.format = target; self.converter = converter; self.continuation = continuation
    }
    func consume(_ input: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !closed, input.format.sampleRate > 0 else { return }
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * 8_000 / input.format.sampleRate)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var error: NSError?
        let source = ConverterInput(input)
        let status = converter.convert(to: output, error: &error) { _, state in source.next(state) }
        guard status != .error, error == nil, let samples = output.floatChannelData?[0] else { return }
        for index in 0..<Int(output.frameLength) {
            let value = Self.pcm16(samples[index])
            let bits = UInt16(bitPattern: value)
            pending.append(UInt8(bits & 255)); pending.append(UInt8(bits >> 8))
        }
        while pending.count >= 320 {
            continuation.yield(Data(pending.prefix(320)))
            pending.removeFirst(320)
        }
    }
    func close() {
        lock.lock(); defer { lock.unlock() }
        closed = true; pending.resetBytes(in: pending.startIndex..<pending.endIndex); pending.removeAll()
        continuation.finish()
    }
}
private final class ConverterInput: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        lock.lock(); defer { lock.unlock() }
        guard let value = buffer else { status.pointee = .noDataNow; return nil }
        buffer = nil; status.pointee = .haveData; return value
    }
}

private final class SpeechPCMWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var collector: PCMCollector?
    private let continuation: AsyncStream<Data>.Continuation
    init(_ continuation: AsyncStream<Data>.Continuation) { self.continuation = continuation }
    func append(_ value: AVAudioBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let pcm = value as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
            collector?.close(); continuation.finish(); return
        }
        if collector == nil { collector = try? PCMCollector(input: pcm.format, continuation: continuation) }
        collector?.consume(pcm)
    }
}

/// The input and output clocks are independent. A healthy network receiver
/// or an advancing speaker clock cannot hide a stopped microphone.
struct CallIOProgress {
    private var inputSince, outputSince: TimeInterval
    private var input: UInt32 = 0, output: UInt32 = 0
    init(now: TimeInterval) { inputSince = now; outputSince = now }

    mutating func stalled(now: TimeInterval, capture: Bool, received: Bool,
                          captured: UInt32, rendered: UInt32) -> Bool {
        if !capture || captured != input { inputSince = now }
        if !received || rendered != output { outputSince = now }
        input = captured; output = rendered
        return now - inputSince >= 2 || now - outputSince >= 2
    }
}

@MainActor private final class PCMDevice {
    private var io: OpaquePointer?
    private(set) var mode = "待启用"
    private(set) var startError: Int32 = 0
    var captured: UInt32 { io.map(CallIOCapturedSamples) ?? 0 }
    var rendered: UInt32 { io.map(CallIORenderedSamples) ?? 0 }
    var captureDrops: UInt32 { io.map(CallIODroppedInputSamples) ?? 0 }
    var outputMissing: UInt32 { io.map(CallIOOutputMissingSamples) ?? 0 }
    var inputError: Int32 { io.map(CallIOLastInputError) ?? 0 }
    var inputPeak: Int32 { io.map(CallIOTakeInputPeak) ?? 0 }
    var outputPeak: Int32 { io.map(CallIOTakeOutputPeak) ?? 0 }

    func start(capture: Bool, voice: Bool) {
        stop()
        let processing = capture && voice
        startError = CallIOStart(capture, processing, &io)
        if processing && startError != 0 {
            startError = CallIOStart(true, false, &io)
            mode = "标准双向"
        } else {
            mode = capture ? (processing ? "语音处理" : "标准双向") : "仅收听"
        }
        if startError != 0 { mode = "启动失败" }
    }
    func play(_ pcm: Data) -> Bool {
        guard let io, pcm.count == 320 else { return false }
        return pcm.withUnsafeBytes { CallIOEnqueue(io, $0.baseAddress!) }
    }
    func nextInput() -> Data? {
        guard let io else { return nil }
        var pcm = Data(count: 320)
        let ready = pcm.withUnsafeMutableBytes { CallIOReadMicrophone(io, $0.baseAddress!) }
        return ready ? pcm : nil
    }
    func stop() {
        if let io { CallIOStop(io) }
        io = nil; mode = "待启用"
    }
}

@Observable @MainActor final class CloudAudioController {
    private(set) var status = "等待通话音频" {
        didSet { connectionIssue = CallAudioNotice.issue(for: status) }
    }
    private var connectionIssue: String?
    var visibleIssue: String? { localIssue ?? connectionIssue }
    private(set) var running = false {
        didSet {
            guard oldValue != running, recorder.recording, let startedAt = recorder.startedAt else { return }
            TaskLiveActivity.set(.recording, stage: running ? .active : .waiting, startedAt: startedAt)
        }
    }
    private(set) var muted = false
    private(set) var speaker = false
    private(set) var quality = CallQualityMetrics()
    private(set) var microphoneFrames: UInt64 = 0
    private(set) var renderedFrames: UInt64 = 0
    private(set) var hardwareMode = "待启用"
    private(set) var localIssue: String?
    private(set) var inputPeak: Int32 = 0
    private(set) var outputPeak: Int32 = 0
    private(set) var hardwareRestarts = 0
    private var monitoring: Task<Void, Never>?
    private var interrupted = false
    let recorder = CloudCallRecorder()
    let interpreter = CloudInterpreter()
    private var speech: AVSpeechSynthesizer?
    private var localSpeech: AVSpeechSynthesizer?
    private var speechFrames: [Data] = []
    private var speechTask: Task<Void, Never>?
    private var speechRevision = UUID()
    private var recognitionResumeAt: TimeInterval = 0
    var speechActivity: String? {
        if localSpeech?.isSpeaking == true { return "正在本机播放中文" }
        if speechTask != nil || !speechFrames.isEmpty { return "正在向对方播报英语" }
        return nil
    }
    private var probing: Task<Void, Never>?
    private var toolsCallID: String?
    private(set) var toolsRevision = UUID()
    private(set) var recordingPending = false
    var recordingSelected: Bool { recordingPending || recorder.recording }
    var canUseTools: Bool {
        desiredCall?.state == "active" && desiredAuth != nil && desiredGateway?.capabilities.contains("media") == true
    }
    private var recovery: Task<Void, Never>?
    private(set) var reconnectAttempts = 0
    var outputName: String { AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "尚未启用" }
    private let device = PCMDevice()
    private let transport: CloudMediaTransport
    private var systemAudio = false
    private var foregroundAudio = false
    private var desiredCall: CallDTO?
    private var desiredAuth: SessionCredentials?
    private var desiredGateway: GatewayDTO?
    private var current = ""
    private var revision = UUID()
    private var transition: Task<Void, Never>?
    private var sender: Task<Void, Never>?
    private var capturePump: Task<Void, Never>?
    private(set) var uplinkQueueDrops = 0
    private(set) var capturedSampleDrops: UInt64 = 0
    private(set) var outputMissingSamples: UInt64 = 0
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    init(api: CloudAPI,keyProvider:@escaping MediaPeerKeyProvider = {try E2EKeyVault.load(owner:$0,gateway:$1)}) {
        transport = CloudMediaTransport(api: api,keyProvider:keyProvider)
        interpreter.onSpeak = { [weak self] text, toRemote in self?.speak(text, toRemote: toRemote) }
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { @Sendable [weak self] _ in
            Task { @MainActor in
                self?.speaker = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
                self?.refreshProximity()
            }
        }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { @Sendable [weak self] note in
            guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self else { return }
                if type == AVAudioSession.InterruptionType.began.rawValue {
                    self.interrupted = true
                } else if self.foregroundAudio && !self.systemAudio {
                    guard AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume),
                          let call = self.desiredCall, CallAudioPhase(callState: call.state) != nil else { return }
                    do { try self.enableForegroundAudio() }
                    catch { self.status = "系统未恢复通话音频" }
                    return
                } else {
                    self.interrupted = false
                }
                self.reconcile()
            }
        }
    }
    func prepare() throws {
        try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth])
        try AVAudioSession.sharedInstance().setPreferredSampleRate(48_000)
        try AVAudioSession.sharedInstance().setPreferredIOBufferDuration(0.02)
    }
    private func refreshProximity() {
        // Let iOS blank and restore the physical display. Do not imitate this
        // with brightness changes or a black overlay that still accepts taps.
        UIDevice.current.isProximityMonitoringEnabled = CallProximityPolicy.shouldMonitor(
            callState: desiredCall?.state, audioActive: systemAudio || foregroundAudio,
            ports: AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType))
    }
    func setSystemAudio(_ active: Bool) {
        systemAudio = active
        if active { interrupted = false; foregroundAudio = false }
        refreshProximity(); reconcile()
    }
    func enableForegroundAudio() throws {
        try prepare(); try AVAudioSession.sharedInstance().setActive(true)
        interrupted = false; foregroundAudio = true; refreshProximity(); reconcile()
    }
    func update(call: CallDTO?, auth: SessionCredentials?, gateway: GatewayDTO?) {
        if toolsCallID != call?.id || desiredAuth?.owner != auth?.owner || desiredAuth?.identity != auth?.identity {
            toolsRevision = UUID()
            setMuted(false)
            stopTools(); interpreter.clear(); quality = CallQualityMetrics(); microphoneFrames = 0; renderedFrames = 0; toolsCallID = call?.id
        }
        if call?.state != "active" || auth == nil || gateway?.capabilities.contains("media") != true { stopTools() }
        desiredCall = call; desiredAuth = auth; desiredGateway = gateway
        refreshProximity()
        reconcile()
    }
    func endCall() {
        toolsRevision = UUID()
        setMuted(false)
        stopTools(); interpreter.clear(); quality = CallQualityMetrics(); microphoneFrames = 0; renderedFrames = 0; toolsCallID = nil
        desiredCall = nil; desiredAuth = nil; desiredGateway = nil
        refreshProximity()
        current = "reset"; reconcile()
    }
    func reconnect() {
        if interrupted && foregroundAudio && !systemAudio {
            do { try enableForegroundAudio() } catch { status = "系统未恢复通话音频" }
            return
        }
        reconnectAttempts = 0; reconcile(force: true)
    }
    func setMuted(_ value: Bool) {
        muted = value
        if value { speechRevision = UUID(); speechTask?.cancel(); speechTask = nil; speech?.stopSpeaking(at: .immediate); speechFrames = [] }
    }
    func toggleMute() { setMuted(!muted) }
    func toggleSpeaker() {
        do {
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .none : .speaker)
            speaker.toggle()
            refreshProximity()
        } catch { status = "无法切换音频输出，请检查蓝牙或耳机连接" }
    }
    func startRecording() {
        guard canUseTools, !recordingSelected else { return }
        recorder.message = nil
        if running { recorder.start() } else { recordingPending = true }
    }
    func stopRecording() { recordingPending = false; recorder.stop() }
    private func record(_ pcm: Data, remote: Bool) {
        if recordingPending { recordingPending = false; recorder.start() }
        recorder.append(pcm, remote: remote, segment: revision.uuidString)
    }
    func startInterpretation() async {
        guard canUseTools else { return }
        await interpreter.start()
        if !canUseTools { interpreter.stop() }
    }
    func stopInterpretation() {
        interpreter.stop(); cancelSpeech()
    }
    func cancelSpeech() {
        speechRevision = UUID()
        speechTask?.cancel(); speechTask = nil
        speech?.stopSpeaking(at: .immediate); localSpeech?.stopSpeaking(at: .immediate); speechFrames = []
    }
    func speak(_ text: String, toRemote: Bool) {
        guard running, canUseTools, !muted || !toRemote else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.count <= 300 else { interpreter.message = "单次播报最多 300 字，请缩短译文后重试"; return }
        cancelSpeech()
        let epoch = speechRevision
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: toRemote ? "en-US" : "zh-CN")
        if !toRemote {
            if localSpeech == nil { localSpeech = AVSpeechSynthesizer() }
            localSpeech?.stopSpeaking(at: .immediate); localSpeech?.speak(utterance); return
        }
        if speech == nil { speech = AVSpeechSynthesizer() }
        speechTask?.cancel(); speech?.stopSpeaking(at: .immediate); speechFrames = []
        let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(1_500))
        let writer = SpeechPCMWriter(continuation)
        speech?.write(utterance) { @Sendable buffer in writer.append(buffer) }
        speechTask = Task { [weak self] in
            defer { if self?.speechRevision == epoch { self?.speechTask = nil } }
            for await frame in stream {
                guard let self, !Task.isCancelled, self.speechRevision == epoch, self.canUseTools else { continuation.finish(); return }
                if self.speechFrames.count < 1_500 { self.speechFrames.append(frame) }
            }
        }
    }
    private func stopTools() {
        stopRecording(); stopInterpretation(); probing?.cancel(); probing = nil
    }
    private func prepareOutgoing(_ pcm: Data, microphone: Bool) -> Data {
        let speaking = speechTask != nil || !speechFrames.isEmpty || localSpeech?.isSpeaking == true
        if speaking { recognitionResumeAt = ProcessInfo.processInfo.systemUptime + 0.3 }
        let outgoing = muted ? Data(repeating: 0, count: 320) : (speechFrames.isEmpty ? pcm : speechFrames.removeFirst())
        if microphone && !muted && !speaking && ProcessInfo.processInfo.systemUptime >= recognitionResumeAt {
            interpreter.append(pcm, remote: false)
        }
        // Preserve locally captured audio even if the live network queue must discard stale frames.
        record(outgoing, remote: false)
        return outgoing
    }
    private func transmit(_ outgoing: Data, version: UUID) async -> Bool {
        guard !Task.isCancelled, revision == version else { return false }
        do {
            // A mute applied during congestion also covers previously queued microphone frames.
            try await transport.send(muted ? Data(repeating: 0, count: 320) : outgoing)
            guard revision == version else { return false }
            quality.sent(); return true
        } catch {
            guard revision == version else { return false }
            mediaFailed("音频发送中断", version: version); return false
        }
    }
    private func mediaFailed(_ reason: String, version: UUID, retryable: Bool = true) {
        guard revision == version, !current.isEmpty else { return }
        revision = UUID()
        let epoch = revision
        recovery?.cancel(); recovery = nil
        sender?.cancel(); capturePump?.cancel(); capturePump = nil; monitoring?.cancel(); probing?.cancel(); cancelSpeech()
        device.stop(); running = false
        let previous = transition
        previous?.cancel()
        transition = Task { [weak self] in
            await previous?.value
            guard let self, self.revision == epoch else { return }
            await self.transport.stop()
        }
        guard retryable else { status = reason; return }
        guard reconnectAttempts < 6 else {
            status = "\(reason)，自动重连未成功，可手动重试"
            return
        }
        let delay = min(8, 1 << reconnectAttempts)
        reconnectAttempts += 1
        status = "\(reason)，\(delay) 秒后自动重连（第 \(reconnectAttempts) 次）"
        recovery = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, self.revision == epoch else { return }
            self.reconcile(force: true)
        }
    }
    private func monitorHardware(capture: Bool, version: UUID) {
        monitoring = Task { [weak self] in
            var progress = CallIOProgress(now: ProcessInfo.processInfo.systemUptime)
            var inputBase: UInt64 = 0, outputBase: UInt64 = 0
            var droppedBase: UInt64 = 0, missingBase: UInt64 = 0
            var lastReceived = 0
            var lastPacket = ProcessInfo.processInfo.systemUptime
            let connectedAt = lastPacket
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, self.revision == version else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let captured = self.device.captured, rendered = self.device.rendered
                self.microphoneFrames = (inputBase + UInt64(captured)) / 160
                self.renderedFrames = (outputBase + UInt64(rendered)) / 160
                self.capturedSampleDrops = droppedBase + UInt64(self.device.captureDrops)
                self.outputMissingSamples = missingBase + UInt64(self.device.outputMissing)
                self.inputPeak = self.device.inputPeak; self.outputPeak = self.device.outputPeak
                let received = self.quality.receivedFrames
                if received != lastReceived {
                    lastPacket = now
                    if now - connectedAt > 12 { self.reconnectAttempts = 0 }
                } else if self.desiredCall?.state == "active" && now - lastPacket > 10 {
                    self.mediaFailed("网关下行音频超时", version: version)
                    return
                }
                let stalled = progress.stalled(now: now, capture: capture, received: received != lastReceived,
                                              captured: captured, rendered: rendered)
                lastReceived = received
                if stalled {
                    let code = self.device.startError != 0 ? self.device.startError : self.device.inputError
                    self.localIssue = code == 0 ? "本机音频回调停滞" : "系统音频错误（\(code)）"
                    if self.hardwareRestarts < 2 {
                        self.hardwareRestarts += 1
                        inputBase += UInt64(captured); outputBase += UInt64(rendered)
                        droppedBase += UInt64(self.device.captureDrops); missingBase += UInt64(self.device.outputMissing)
                        self.device.start(capture: capture, voice: false)
                        self.hardwareMode = self.device.mode
                        progress = CallIOProgress(now: now)
                    }
                } else if self.device.startError == 0 && (!capture || captured > 0) && (received == 0 || rendered > 0) {
                    self.localIssue = nil
                }
            }
        }
    }

    private func reconcile(force: Bool = false) {
        let call = desiredCall, auth = desiredAuth, gateway = desiredGateway
        let phase = CallAudioPhase(callState: call?.state ?? "")
        let early = phase == .early
        let live = phase != nil
        let allowed = !interrupted && (systemAudio || foregroundAudio)
        let supported = gateway?.capabilities.contains("media") == true && (!early || gateway?.capabilities.contains("early_media") == true)
        let wanted = live && allowed && supported && auth != nil && call != nil
        let key = wanted ? "\(auth!.session.sessionId)/\(call!.id)/\(early ? "early" : "active")" : ""
        guard force || key != current else { return }
        recovery?.cancel(); recovery = nil
        if key != current { reconnectAttempts = 0 }
        current = key; revision = UUID()
        let version = revision
        monitoring?.cancel(); monitoring = nil
        capturePump?.cancel(); capturePump = nil; device.stop(); running = false; sender?.cancel(); sender = nil
        localIssue = nil; hardwareMode = "待启用"; hardwareRestarts = 0
        inputPeak = 0; outputPeak = 0
        uplinkQueueDrops = 0; capturedSampleDrops = 0; outputMissingSamples = 0
        quality = CallQualityMetrics(); microphoneFrames = 0; renderedFrames = 0
        probing?.cancel(); probing = nil; cancelSpeech()
        if !canUseTools { stopTools() }
        let previous = transition
        previous?.cancel()
        transition = Task { [weak self] in
            await previous?.value
            guard let self, self.revision == version else { return }
            await self.transport.stop()
            guard !Task.isCancelled, self.revision == version else { return }
            guard wanted, let call, let auth else {
                self.status = !live ? "等待通话音频" : (!supported ? "所选网关尚未提供此通话的音频桥" : "等待系统启用通话音频")
                if !live, self.foregroundAudio {
                    self.foregroundAudio = false
                    if !self.systemAudio { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
                }
                return
            }
            do {
                self.status = "正在连接通话音频"
                let capture = phase?.capturesMicrophone == true && AVAudioApplication.shared.recordPermission == .granted
                try await self.transport.start(call: call, auth: auth, early: early, ready: { [weak self] in
                    guard let self, self.revision == version else { return }
                    self.device.start(capture: capture, voice: true)
                    self.hardwareMode = self.device.mode
                }, receive: { [weak self] pcm in
                    guard let self, self.revision == version else { return }
                    let played = self.device.play(pcm)
                    self.quality.receive(at: Date().timeIntervalSince1970, played: played)
                    self.record(pcm, remote: true); self.interpreter.append(pcm, remote: true); self.running = true
                    self.status = early ? "接通前仅收听" : (capture ? "通话媒体已连接" : "麦克风未授权，可收听或输入文字发声")
                }, failed: { [weak self] message in
                    guard let self, self.revision == version else { return }
                    self.mediaFailed(message.localizedDescription, version: version, retryable: message.retryable)
                })
                guard !Task.isCancelled, self.revision == version else { self.device.stop(); await self.transport.stop(); return }
                if !early && !capture { self.status = "麦克风未授权，可收听或输入文字发声" }
                self.monitorHardware(capture: capture, version: version)
                self.probing = Task { [weak self] in
                    while !Task.isCancelled {
                        guard let self, self.revision == version else { return }
                        let rtt = await self.transport.probeRTT()
                        guard !Task.isCancelled, self.revision == version else { return }
                        self.quality.rttMilliseconds = rtt
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    }
                }
                let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(8))
                self.sender = Task { [weak self] in
                    for await frame in stream {
                        guard let self, await self.transmit(frame, version: version) else { return }
                    }
                }
                self.capturePump = Task { [weak self] in
                    defer { continuation.finish() }
                    let synthetic = phase?.usesSyntheticUplinkClock(microphoneAvailable: capture) == true
                    guard capture || synthetic else { return }
                    let clock = ContinuousClock()
                    var next = clock.now
                    while !Task.isCancelled {
                        guard let self, self.revision == version else { return }
                        if capture {
                            // Drain every available hardware frame; never await a network write here.
                            for _ in 0..<16 {
                                guard let pcm = self.device.nextInput() else { break }
                                if case .dropped = continuation.yield(self.prepareOutgoing(pcm, microphone: true)) { self.uplinkQueueDrops += 1 }
                            }
                            do { try await Task.sleep(for: .milliseconds(5)) } catch { return }
                        } else {
                            if case .dropped = continuation.yield(self.prepareOutgoing(Data(repeating: 0, count: 320), microphone: false)) { self.uplinkQueueDrops += 1 }
                            next = next.advanced(by: .milliseconds(20))
                            if next < clock.now { next = clock.now.advanced(by: .milliseconds(20)) }
                            do { try await clock.sleep(until: next) } catch { return }
                        }
                    }
                }

            } catch {
                guard self.revision == version else { return }
                self.device.stop(); self.running = false
                if !Task.isCancelled {
                    self.mediaFailed(error.userFacingDescription, version: version,
                        retryable: (error as? CloudMediaError)?.retryable ?? true)
                }
            }
        }
    }
}
