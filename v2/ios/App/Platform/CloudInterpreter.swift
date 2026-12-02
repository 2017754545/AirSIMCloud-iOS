import Foundation
import Observation
@preconcurrency import Speech
@preconcurrency import AVFAudio

struct InterpretationPhrase: Identifiable, Sendable {
    let id = UUID()
    let text: String
    let remote: Bool
}

@MainActor private final class SpeechLane {
    private var recognizer: SFSpeechRecognizer?
    private let locale: String
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var segment: Task<Void, Never>?
    private var generation = UUID()
    private var enabled = false
    private var settled: Task<Void, Never>?
    private var committed = ""
    private var latest = ""
    var onText: ((String, Bool) -> Void)?
    var onUnavailable: (() -> Void)?
    init(locale: String) { self.locale = locale }
    func prepare() { if recognizer == nil { recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)) } }
    var supported: Bool { recognizer?.supportsOnDeviceRecognition == true && recognizer?.isAvailable == true }
    func start() {
        stop(); enabled = true; beginSegment()
    }
    private func beginSegment() {
        guard enabled, let recognizer, supported else { onUnavailable?(); return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        committed = ""; latest = ""
        request.requiresOnDeviceRecognition = true; request.shouldReportPartialResults = true
        self.request = request
        generation = UUID(); let epoch = generation
        task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal == true, failed = error != nil
            Task { @MainActor in
                guard let self, self.enabled, self.generation == epoch else { return }
                if !text.isEmpty {
                    self.latest = text; self.onText?(text, false)
                    self.settled?.cancel()
                    if final { self.commitPhrase() }
                    else {
                        self.settled = Task { [weak self] in
                            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
                            guard let self, self.generation == epoch else { return }
                            self.commitPhrase()
                        }
                    }
                }
                if final || failed {
                    self.segment?.cancel(); self.task = nil; self.request = nil
                    self.segment = Task { [weak self] in
                        do { try await Task.sleep(for: .milliseconds(failed ? 1_000 : 100)) } catch { return }
                        self?.beginSegment()
                    }
                }
            }
        }
        segment = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            guard let self, self.generation == epoch else { return }
            self.request?.endAudio()
        }
    }
    private func commitPhrase() {
        guard latest != committed else { return }
        let delta = latest.hasPrefix(committed) ? String(latest.dropFirst(committed.count)) : latest
        committed = latest
        let phrase = delta.trimmingCharacters(in: .whitespacesAndNewlines)
        if !phrase.isEmpty { onText?(phrase, true) }
    }
    func append(_ data: Data) {
        guard enabled, let request, let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 8_000, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160), let channel = buffer.floatChannelData?[0], data.count == 320 else { return }
        let bytes = [UInt8](data)
        for i in 0..<160 { channel[i] = Float(Int16(bitPattern: UInt16(bytes[2 * i]) | UInt16(bytes[2 * i + 1]) << 8)) / 32768 }
        buffer.frameLength = 160; request.append(buffer)
    }
    func stop() {
        enabled = false; generation = UUID(); segment?.cancel(); segment = nil; settled?.cancel(); settled = nil
        request?.endAudio(); task?.cancel(); request = nil; task = nil
    }
}

@Observable @MainActor final class CloudInterpreter {
    private(set) var enabled = false
    private(set) var requesting = false
    private(set) var localText = ""
    private(set) var remoteText = ""
    private(set) var localTranslation = ""
    private(set) var remoteTranslation = ""
    private(set) var localPhrase: InterpretationPhrase?
    private(set) var remotePhrase: InterpretationPhrase?
    var voiceEnabled = false
    var message: String?
    var onSpeak: ((String, Bool) -> Void)?
    private let local = SpeechLane(locale: "zh-CN")
    private let remote = SpeechLane(locale: "en-US")
    private var revision = UUID()
    init() {
        local.onText = { [weak self] text, final in
            self?.localText = text
            if final { self?.localPhrase = InterpretationPhrase(text: text, remote: false) }
        }
        remote.onText = { [weak self] text, final in
            self?.remoteText = text
            if final { self?.remotePhrase = InterpretationPhrase(text: text, remote: true) }
        }
        local.onUnavailable = { [weak self] in self?.stop(); self?.message = "此设备的中文离线识别暂不可用" }
        remote.onUnavailable = { [weak self] in self?.stop(); self?.message = "此设备的英文离线识别暂不可用" }
    }
    func start() async {
        guard !enabled, !requesting else { return }
        requesting = true; revision = UUID(); let epoch = revision
        defer { if revision == epoch { requesting = false } }
        let granted = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status == .authorized) }
        }
        guard revision == epoch else { return }
        guard granted else { message = "请在系统设置中允许语音识别"; return }
        local.prepare(); remote.prepare()
        guard local.supported, remote.supported else { message = "请先在系统设置中下载中英文语音识别资源，或使用文字翻译"; return }
        message = nil; enabled = true; local.start(); remote.start()
    }
    func append(_ pcm: Data, remote isRemote: Bool) {
        guard enabled else { return }
        if isRemote { remote.append(pcm) } else { local.append(pcm) }
    }
    func translateTyped(_ text: String) {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !text.isEmpty else { return }
        localText = text; localPhrase = InterpretationPhrase(text: text, remote: false)
    }
    func translated(_ text: String, phrase: InterpretationPhrase) {
        guard (phrase.remote ? remotePhrase?.id : localPhrase?.id) == phrase.id else { return }
        if phrase.remote { remoteTranslation = text } else { localTranslation = text }
        if enabled && voiceEnabled { onSpeak?(text, !phrase.remote) }
    }
    func stop() {
        revision = UUID(); requesting = false; enabled = false; voiceEnabled = false
        local.stop(); remote.stop(); localPhrase = nil; remotePhrase = nil
    }
    func clear() {
        stop(); localText = ""; remoteText = ""; localTranslation = ""; remoteTranslation = ""; message = nil
    }
}
