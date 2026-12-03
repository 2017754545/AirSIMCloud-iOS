import Foundation
import Observation
import UIKit
@preconcurrency import AVFAudio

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
            let sample = samples[index].isFinite ? samples[index] : 0
            let value = Int16(max(-32768, min(32767, Int((sample * 32768).rounded()))))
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

@MainActor private final class PCMDevice {
    var onPlayed: (() -> Void)?
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var microphoneMixer: AVAudioMixerNode?
    private var collector: PCMCollector?
    private var installedTap = false
    private var queued = 0
    private var epoch = UUID()
    var isRunning: Bool { engine?.isRunning == true }
    func start(capture: Bool) throws -> AsyncStream<Data> {
        stop()
        let (stream, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(8))
        let engine = AVAudioEngine(), player = AVAudioPlayerNode()
        self.engine = engine; self.player = player
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8_000, channels: 1, interleaved: false) else {
            throw CloudMediaError.unavailable
        }
        do {
            if capture { try engine.inputNode.setVoiceProcessingEnabled(true) }
            engine.attach(player); engine.connect(player, to: engine.mainMixerNode, format: format)
            if capture {
                let input = engine.inputNode.outputFormat(forBus: 0)
                guard input.sampleRate > 0, input.channelCount > 0 else { throw CloudMediaError.unavailable }
                // Keep the microphone on a rendered graph branch. Its mixer is
                // silent: local microphone audio must never play into the ear.
                let microphoneMixer = AVAudioMixerNode()
                self.microphoneMixer = microphoneMixer
                engine.attach(microphoneMixer)
                engine.connect(engine.inputNode, to: microphoneMixer, format: input)
                engine.connect(microphoneMixer, to: engine.mainMixerNode, format: input)
                microphoneMixer.outputVolume = 0
                let collector = try PCMCollector(input: input, continuation: continuation)
                self.collector = collector
                engine.inputNode.installTap(onBus: 0, bufferSize: 960, format: input) { @Sendable buffer, _ in collector.consume(buffer) }
                installedTap = true
            } else { continuation.finish() }
            engine.prepare(); try engine.start(); player.play()
            return stream
        } catch { stop(); throw error }
    }
    @discardableResult func play(_ pcm: Data) -> Bool {
        guard pcm.count == 320, queued < 8, let player, engine?.isRunning == true,
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8_000, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160), let channel = buffer.floatChannelData?[0] else { return false }
        let bytes = [UInt8](pcm)
        for index in 0..<160 {
            channel[index] = Float(Int16(bitPattern: UInt16(bytes[index * 2]) | (UInt16(bytes[index * 2 + 1]) << 8))) / 32768
        }
        buffer.frameLength = 160
        queued += 1
        let generation = epoch
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Task { @MainActor in
                guard let self, self.epoch == generation else { return }
                self.queued = max(0, self.queued - 1)
                self.onPlayed?()
            }
        }
        return true
    }
    func stop() {
        epoch = UUID(); queued = 0
        engine?.stop()
        if installedTap { engine?.inputNode.removeTap(onBus: 0); installedTap = false }
        collector?.close(); collector = nil
        player?.stop(); player = nil; microphoneMixer = nil; engine = nil
    }
}

@Observable @MainActor final class CloudAudioController {
    private(set) var status = "等待通话音频"
    private(set) var running = false
    private(set) var muted = false
    private(set) var speaker = false
    private(set) var quality = CallQualityMetrics()
    private(set) var microphoneFrames: UInt64 = 0
    private(set) var renderedFrames: UInt64 = 0
    let recorder = CloudCallRecorder()
    let interpreter = CloudInterpreter()
    private var speech: AVSpeechSynthesizer?
    private var localSpeech: AVSpeechSynthesizer?
    private var speechFrames: [Data] = []
    private var speechTask: Task<Void, Never>?
    private var probing: Task<Void, Never>?
    private var toolsCallID: String?
    var canUseTools: Bool { running && desiredCall?.state == "active" }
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
    private var routeObserver: NSObjectProtocol?
    private var configurationObserver: NSObjectProtocol?
    init(api: CloudAPI) {
        transport = CloudMediaTransport(api: api)
        device.onPlayed = { [weak self] in self?.renderedFrames += 1 }
        interpreter.onSpeak = { [weak self] text, toRemote in self?.speak(text, toRemote: toRemote) }
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { @Sendable [weak self] _ in
            Task { @MainActor in
                self?.speaker = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .builtInSpeaker }
                self?.refreshProximity()
            }
        }
        configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil) { @Sendable [weak self] _ in
            Task { @MainActor in
                guard let self, self.running, !self.device.isRunning,
                      CallAudioPhase(callState: self.desiredCall?.state ?? "") != nil else { return }
                self.reconnect()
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
    func setSystemAudio(_ active: Bool) { systemAudio = active; refreshProximity(); reconcile() }
    func enableForegroundAudio() throws {
        try prepare(); try AVAudioSession.sharedInstance().setActive(true)
        foregroundAudio = true; refreshProximity(); reconcile()
    }
    func update(call: CallDTO?, auth: SessionCredentials?, gateway: GatewayDTO?) {
        if toolsCallID != call?.id {
            stopTools(); interpreter.clear(); quality = CallQualityMetrics(); microphoneFrames = 0; renderedFrames = 0; toolsCallID = call?.id
        }
        if call?.state != "active" { stopTools() }
        desiredCall = call; desiredAuth = auth; desiredGateway = gateway
        refreshProximity()
        reconcile()
    }
    func endCall() {
        stopTools(); interpreter.clear(); quality = CallQualityMetrics(); microphoneFrames = 0; renderedFrames = 0; toolsCallID = nil
        desiredCall = nil; desiredAuth = nil; desiredGateway = nil
        refreshProximity()
        current = "reset"; reconcile()
    }
    func reconnect() { current = "retry"; reconcile() }
    func setMuted(_ value: Bool) {
        muted = value
        if value { speechTask?.cancel(); speechTask = nil; speech?.stopSpeaking(at: .immediate); speechFrames = [] }
    }
    func toggleMute() { setMuted(!muted) }
    func toggleSpeaker() {
        do {
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .none : .speaker)
            speaker.toggle()
            refreshProximity()
        } catch { status = "无法切换音频输出，请检查蓝牙或耳机连接" }
    }
    func startRecording() { if canUseTools { recorder.start() } }
    func startInterpretation() async {
        guard canUseTools else { return }
        await interpreter.start()
        if !canUseTools { interpreter.stop() }
    }
    func stopInterpretation() {
        interpreter.stop(); cancelSpeech()
    }
    func cancelSpeech() {
        speechTask?.cancel(); speechTask = nil
        speech?.stopSpeaking(at: .immediate); localSpeech?.stopSpeaking(at: .immediate); speechFrames = []
    }
    func speak(_ text: String, toRemote: Bool) {
        guard canUseTools, !muted || !toRemote else { return }
        let utterance = AVSpeechUtterance(string: String(text.prefix(300)))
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
            for await frame in stream {
                guard let self, !Task.isCancelled, self.canUseTools else { continuation.finish(); return }
                if self.speechFrames.count < 1_500 { self.speechFrames.append(frame) }
            }
        }
    }
    private func stopTools() {
        recorder.stop(); stopInterpretation(); probing?.cancel(); probing = nil
    }
    private func transmit(_ pcm: Data, version: UUID, microphone: Bool) async -> Bool {
        guard !Task.isCancelled, revision == version else { return false }
        let outgoing = muted ? Data(repeating: 0, count: 320) : (speechFrames.isEmpty ? pcm : speechFrames.removeFirst())
        if microphone && !muted && localSpeech?.isSpeaking != true { interpreter.append(pcm, remote: false) }
        recorder.append(outgoing, remote: false)
        do {
            try await transport.send(outgoing)
            guard revision == version else { return false }
            quality.sent(); return true
        } catch {
            guard revision == version else { return false }
            device.stop(); running = false; stopTools(); status = "音频发送已停止，请检查网关连接"
            await transport.stop(); return false
        }
    }
    private func reconcile() {
        let call = desiredCall, auth = desiredAuth, gateway = desiredGateway
        let phase = CallAudioPhase(callState: call?.state ?? "")
        let early = phase == .early
        let live = phase != nil
        let allowed = systemAudio || foregroundAudio
        let supported = gateway?.capabilities.contains("media") == true && (!early || gateway?.capabilities.contains("early_media") == true)
        let wanted = live && allowed && supported && auth != nil && call != nil
        let key = wanted ? "\(auth!.session.sessionId)/\(call!.id)/\(early ? "early" : "active")" : ""
        guard key != current else { return }
        current = key; revision = UUID()
        let version = revision
        device.stop(); running = false; sender?.cancel(); sender = nil
        stopTools()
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
                let started = Date()
                let input = try self.device.start(capture: capture)
                try await self.transport.start(call: call, auth: auth, early: early, receive: { [weak self] pcm in
                    guard let self, self.revision == version else { return }
                    let played = self.device.play(pcm)
                    self.quality.receive(at: Date().timeIntervalSince1970, played: played)
                    self.recorder.append(pcm, remote: true); self.interpreter.append(pcm, remote: true); self.running = true
                    if capture && self.microphoneFrames == 0 && Date().timeIntervalSince(started) > 2 {
                        self.status = "下行已收到，麦克风尚未产生音频"
                    } else {
                        self.status = early ? "正在播放接通前音频" : (capture ? "通话音频已连接" : "麦克风未授权，可收听或输入文字发声")
                    }
                }, failed: { [weak self] message in
                    guard let self, self.revision == version else { return }
                    self.device.stop(); self.sender?.cancel(); self.running = false; self.stopTools(); self.status = message
                })
                guard !Task.isCancelled, self.revision == version else { self.device.stop(); await self.transport.stop(); return }
                if !early && !capture { self.status = "麦克风未授权，可收听或输入文字发声" }
                self.probing = Task { [weak self] in
                    while !Task.isCancelled {
                        guard let self, self.revision == version else { return }
                        let rtt = await self.transport.probeRTT()
                        guard !Task.isCancelled, self.revision == version else { return }
                        self.quality.rttMilliseconds = rtt
                        do { try await Task.sleep(for: .seconds(3)) } catch { return }
                    }
                }
                self.sender = Task { [weak self] in
                    if phase?.usesSyntheticUplinkClock(microphoneAvailable: capture) == true {
                        while !Task.isCancelled {
                            guard let self, await self.transmit(Data(repeating: 0, count: 320), version: version, microphone: false) else { return }
                            do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                        }
                        return
                    }
                    for await pcm in input {
                        guard let self, self.revision == version else { return }
                        self.microphoneFrames += 1
                        guard await self.transmit(pcm, version: version, microphone: true) else { return }
                    }
                }
            } catch {
                guard self.revision == version else { return }
                self.device.stop(); self.running = false
                self.stopTools()
                if !Task.isCancelled { self.status = error.localizedDescription }
            }
        }
    }
}
