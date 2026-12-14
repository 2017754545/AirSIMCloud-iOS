import Foundation
import Observation
@preconcurrency import Speech

struct VoicemailTranscript: Codable, Equatable, Sendable {
    let audioSHA256, locale, text: String
    let lowConfidence: Bool
    var valid: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf8.count <= 64000 && ["zh-CN", "en-US"].contains(locale) }
}
struct VoicemailSpeechResult: Sendable { let text: String; let lowConfidence: Bool }
enum VoicemailSpeechFailure: LocalizedError {
    case permission, unavailable, empty, timeout
    var errorDescription: String? {
        switch self {
        case .permission: "请在系统设置中允许 Voxora 使用语音识别，再重试听写。"
        case .unavailable: "此语言的本机语音识别暂不可用，请检查系统听写语言资源后重试。"
        case .empty: "未识别到清晰语音，可以播放原音或重新听写。"
        case .timeout: "听写暂未完成，请稍后重试。"
        }
    }
}

// The gateway produces validated 8 kHz, 16-bit mono WAVs. Keep each speech request
// below Apple's one-minute limit, including for a full two-minute voicemail.
enum VoicemailSpeechAudio {
    static func chunks(_ wav: Data) throws -> [Data] {
        guard wav.count > 44, wav.count <= 1_920_044, (wav.count-44)%2 == 0,
              wav.prefix(4) == Data("RIFF".utf8), wav[8..<16] == Data("WAVEfmt ".utf8),
              wav[20..<28] == Data([1,0,1,0,0x40,0x1f,0,0]), wav[34..<40] == Data([16,0,100,97,116,97]) else { throw VoicemailFailure.invalid }
        return stride(from: 44, to: wav.count, by: 45*16000).map { offset in
            let end = min(wav.count, offset+45*16000), size = end-offset
            var chunk = Data(wav.prefix(44))
            func writeLE(_ value: Int, at start: Int) { for byte in 0..<4 { chunk[start+byte] = UInt8(truncatingIfNeeded: value >> (byte*8)) } }
            writeLE(size+36, at: 4); writeLE(size, at: 40); chunk.append(wav[offset..<end]); return chunk
        }
    }
}

@MainActor private final class VoicemailSpeechRequest {
    private var recognizer: SFSpeechRecognizer?
    private var recognition: SFSpeechRecognitionTask?
    private var continuation: CheckedContinuation<VoicemailSpeechResult, Error>?
    private var deadline: Task<Void, Never>?
    static func transcribe(_ url: URL, locale: String) async throws -> VoicemailSpeechResult {
        let request = VoicemailSpeechRequest()
        return try await request.run(url, locale: locale)
    }
    private func run(_ url: URL, locale: String) async throws -> VoicemailSpeechResult {
        try Task.checkCancellation()
        let allowed: Bool
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            allowed = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status == .authorized) }
            }
        } else { allowed = SFSpeechRecognizer.authorizationStatus() == .authorized }
        try Task.checkCancellation()
        guard allowed else { throw VoicemailSpeechFailure.permission }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable,
              recognizer.supportsOnDeviceRecognition else { throw VoicemailSpeechFailure.unavailable }
        self.recognizer = recognizer
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true; request.shouldReportPartialResults = false; request.addsPunctuation = true
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                self.continuation = continuation
                recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
                    let text = result?.bestTranscription.formattedString ?? ""
                    let scores = result?.bestTranscription.segments.map { Double($0.confidence) } ?? []
                    let low = scores.isEmpty || scores.reduce(0,+)/Double(max(1,scores.count)) < 0.5
                    let final = result?.isFinal == true, failed = error != nil
                    Task { @MainActor in
                        if final && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self?.finish(.success(VoicemailSpeechResult(text: text, lowConfidence: low)))
                        } else if failed || final { self?.finish(.failure(VoicemailSpeechFailure.empty)) }
                    }
                }
                deadline = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                    self?.finish(.failure(VoicemailSpeechFailure.timeout))
                }
            }
        } onCancel: { Task { @MainActor in self.finish(.failure(CancellationError())) } }
    }
    private func finish(_ result: Result<VoicemailSpeechResult, Error>) {
        guard let continuation else { return }
        self.continuation = nil; deadline?.cancel(); deadline = nil
        recognition?.cancel(); recognition = nil; recognizer = nil; continuation.resume(with: result)
    }
}

@Observable @MainActor final class VoicemailTranscription {
    var transcript: VoicemailTranscript?
    var working = false
    var error: String?
    var locale = "zh-CN"
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var epoch = UUID()
    @ObservationIgnored private let recognize: @MainActor (URL, String) async throws -> VoicemailSpeechResult
    init(recognize: (@MainActor (URL, String) async throws -> VoicemailSpeechResult)? = nil) {
        self.recognize = recognize ?? { try await VoicemailSpeechRequest.transcribe($0, locale: $1) }
    }
    func load(_ memo: LocalVoicemail, files: VoicemailFiles, owner: SessionOwner) async {
        let generation = epoch
        do {
            let value = try await files.transcript(memo, owner: owner)
            guard !Task.isCancelled, epoch == generation else { return }
            transcript = value; if let value { locale = value.locale }
        } catch {
            guard !Task.isCancelled, epoch == generation else { return }
            self.error = "已保存的听写文本暂不可用，可以重新听写。"
        }
    }
    func start(_ memo: LocalVoicemail, files: VoicemailFiles, owner: SessionOwner) {
        guard !working else { return }
        working = true; error = nil; epoch = UUID(); let epoch = epoch, locale = locale
        operation = Task {
            var directory: URL?
            do {
                let urls = try await files.speechChunks(memo, owner: owner); directory = urls.first?.deletingLastPathComponent()
                var results: [VoicemailSpeechResult] = []
                for url in urls { try Task.checkCancellation(); results.append(try await recognize(url,locale)) }
                try Task.checkCancellation()
                let value = VoicemailTranscript(audioSHA256: memo.item.sha256, locale: locale,
                    text: results.map(\.text).joined(separator: "\n"), lowConfidence: memo.item.partial || results.contains(where: \.lowConfidence))
                guard value.valid else { throw VoicemailSpeechFailure.empty }
                try await files.saveTranscript(value, memo: memo, owner: owner)
                try Task.checkCancellation()
                if self.epoch == epoch { transcript = value }
            } catch is CancellationError {} catch { if self.epoch == epoch { self.error = error.userFacingDescription } }
            if let directory { await files.removeSpeechChunks(directory, owner: owner) }
            if self.epoch == epoch { working = false; operation = nil }
        }
    }
    func cancel() { epoch = UUID(); operation?.cancel(); working = false; transcript = nil; error = nil }
    func wait() async { await operation?.value }
}
