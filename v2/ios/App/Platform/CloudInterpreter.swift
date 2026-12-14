import Foundation
import Observation
@preconcurrency import Speech
@preconcurrency import AVFAudio

struct InterpretationPhrase: Identifiable, Sendable {
    let id = UUID()
    let text: String
    let remote: Bool
    var typed = false
    let createdAt = Date()
    let startedAt = ProcessInfo.processInfo.systemUptime
}

struct InterpretationTurn: Identifiable, Sendable {
    enum Phase: Equatable, Sendable { case queued, translating, ready, failed, cancelled }
    var id: UUID { phrase.id }
    let phrase: InterpretationPhrase
    var translation = ""
    var phase: Phase = .queued
    var latency: TimeInterval?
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
                    self.latest = text
                    let draft = text.hasPrefix(self.committed) ? String(text.dropFirst(self.committed.count)) : text
                    self.onText?(draft.trimmingCharacters(in: .whitespacesAndNewlines), false)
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
    private(set) var turns: [InterpretationTurn] = []
    private(set) var localDraft = ""
    private(set) var remoteDraft = ""
    private(set) var manualInput = false
    var voiceEnabled = false
    var message: String?
    var onSpeak: ((String, Bool) -> Void)?
    private let local = SpeechLane(locale: "zh-CN")
    private let remote = SpeechLane(locale: "en-US")
    private var revision = UUID()
    init() {
        local.onText = { [weak self] text, final in
            guard let self, self.enabled, !self.manualInput else { return }
            self.localText = text; self.localTranslation = ""; self.localDraft = final ? "" : text
            if final { self.enqueue(text, remote: false) }
        }
        remote.onText = { [weak self] text, final in
            guard let self, self.enabled else { return }
            self.remoteText = text; self.remoteTranslation = ""; self.remoteDraft = final ? "" : text
            if final { self.enqueue(text, remote: true) }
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
        message = nil; enabled = true
        if !manualInput { local.start() }
        if enabled { remote.start() }
    }
    func append(_ pcm: Data, remote isRemote: Bool) {
        guard enabled else { return }
        if isRemote { remote.append(pcm) } else if !manualInput { local.append(pcm) }
    }
    @discardableResult func translateTyped(_ text: String) -> UUID? {
        enqueue(text, remote: false, typed: true)
    }
    /// Bounded, serial queues per direction preserve sentences while translation is busy.
    @discardableResult func enqueue(_ raw: String, remote: Bool, typed: Bool = false) -> UUID? {
        let text = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        guard !text.isEmpty else { return nil }
        let phrase = InterpretationPhrase(text: text, remote: remote, typed: typed)
        let pending = turns.filter { $0.phrase.remote == remote && [.queued, .translating].contains($0.phase) }.count
        var turn = InterpretationTurn(phrase: phrase)
        if pending >= 8 { turn.phase = .failed; message = "翻译暂时繁忙，可稍后重试这句话" }
        else { message = nil }
        turns.append(turn)
        while turns.count > 80, let index = turns.firstIndex(where: { ![.queued, .translating].contains($0.phase) }) {
            turns.remove(at: index)
        }
        advance(remote: remote)
        return phrase.id
    }
    private func advance(remote: Bool) {
        guard (remote ? remotePhrase : localPhrase) == nil,
              let index = turns.firstIndex(where: { $0.phrase.remote == remote && $0.phase == .queued }) else { return }
        turns[index].phase = .translating
        if remote { remotePhrase = turns[index].phrase } else { localPhrase = turns[index].phrase }
    }
    func translated(_ text: String, phrase: InterpretationPhrase) {
        guard (phrase.remote ? remotePhrase?.id : localPhrase?.id) == phrase.id,
              let index = turns.firstIndex(where: { $0.id == phrase.id }) else { return }
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2_000))
        guard !text.isEmpty else { failed(phrase); return }
        turns[index].translation = text; turns[index].phase = .ready
        turns[index].latency = max(0, ProcessInfo.processInfo.systemUptime - phrase.startedAt)
        if phrase.remote { remoteText = phrase.text; remoteTranslation = text }
        else { localText = phrase.text; localTranslation = text }
        finish(phrase)
        if enabled && voiceEnabled && !phrase.typed && !manualInput { onSpeak?(text, !phrase.remote) }
    }
    func failed(_ phrase: InterpretationPhrase) {
        guard (phrase.remote ? remotePhrase?.id : localPhrase?.id) == phrase.id,
              let index = turns.firstIndex(where: { $0.id == phrase.id }) else { return }
        turns[index].phase = .failed
        message = "翻译暂不可用，请检查语言资源后重试"
        finish(phrase)
    }
    private func finish(_ phrase: InterpretationPhrase) {
        if phrase.remote { remotePhrase = nil } else { localPhrase = nil }
        advance(remote: phrase.remote)
    }
    func retry(_ id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id && [.failed, .cancelled].contains($0.phase) }) else { return }
        let phrase = turns.remove(at: index).phrase
        enqueue(phrase.text, remote: phrase.remote, typed: phrase.typed)
    }
    func setManualInput(_ value: Bool) {
        guard value != manualInput else { return }
        manualInput = value; localDraft = ""
        if value { local.stop() } else if enabled { local.start() }
    }
    func stop() {
        revision = UUID(); requesting = false; enabled = false; voiceEnabled = false
        local.stop(); remote.stop(); localPhrase = nil; remotePhrase = nil
        localDraft = ""; remoteDraft = ""
        for index in turns.indices where [.queued, .translating].contains(turns[index].phase) { turns[index].phase = .cancelled }
    }
    func clear() {
        stop(); localText = ""; remoteText = ""; localTranslation = ""; remoteTranslation = ""; message = nil
        turns = []; manualInput = false
    }
}
