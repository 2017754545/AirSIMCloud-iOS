import Foundation
@preconcurrency import AVFAudio
@preconcurrency import CallKit

struct DiagnosticCallDTO: Decodable, Sendable {
    let callId: String
    let eventId: String
    let state: String
    let expiresAt: Double
    let title: String?
    let content: String?
    func playable(event: String, now: Date = Date()) -> Bool {
        eventId == event && ["received", "ringing", "answered", "playing"].contains(state)
            && expiresAt.isFinite && expiresAt > now.timeIntervalSince1970 * 1000
            && title?.isEmpty == false && (title?.count ?? 0) <= 48
            && content?.isEmpty == false && (content?.count ?? 0) <= 280
    }
}

/// A diagnostic call owns only local speech playback. It never creates a
/// gateway command, microphone stream, physical call or media lease.
@MainActor final class DiagnosticCallPlayback: NSObject, @preconcurrency AVSpeechSynthesizerDelegate {
    private final class Entry {
        let event: String
        var auth: SessionCredentials?
        var ready: Task<DiagnosticCallDTO, Error>?
        var expiry: Task<Void, Never>?
        var answered = false
        var speaking = false
        init(event: String, auth: SessionCredentials?) { self.event = event; self.auth = auth }
    }
    private let callKit: CloudCallKit
    private let storeProvider: @MainActor () -> CloudStore?
    private var entries: [UUID: Entry] = [:]
    private let speech = AVSpeechSynthesizer()
    private var speakingID: UUID?
    private var activeUtterance: AVSpeechUtterance?
    private var audioActive = false
    init(callKit: CloudCallKit, storeProvider: @escaping @MainActor () -> CloudStore?) {
        self.callKit = callKit; self.storeProvider = storeProvider
        super.init()
        speech.delegate = self
        speech.usesApplicationAudioSession = true
    }
    func receive(eventId: String, completion: @escaping (Error?) -> Void) {
        let id = CloudRuntime.callUUID(eventId)
        if entries[id] != nil {
            callKit.reportIncoming(id: id, name: "VOXORA 测试来电", completion: completion)
            return
        }
        let entry = Entry(event: eventId, auth: storeProvider()?.credentials)
        entries[id] = entry
        callKit.reportIncoming(id: id, name: "VOXORA 测试来电") { [weak self] error in
            completion(error)
            guard let self, self.entries[id] === entry else { return }
            if error != nil { self.finish(id, state: "failed", result: "callkit_rejected"); return }
            Task { [weak self] in
                guard let self else { return }
                do {
                    guard let call = try await entry.ready?.value, self.owns(id, entry), call.playable(event: entry.event) else {
                        self.finish(id, state: "failed", result: "diagnostic_expired"); return
                    }
                    self.callKit.updateIncomingName(id, name: call.title ?? "VOXORA 测试来电")
                    _ = try await self.report(entry, state: "ringing", result: "callkit_reported")
                } catch { self.finish(id, state: "failed", result: "diagnostic_fetch_failed") }
            }
        }
        entry.ready = Task { [weak self] in
            guard let self else { throw CloudError.invalidResponse }
            // A cold PushKit launch may precede construction of the SwiftUI store.
            for _ in 0..<20 {
                if self.storeProvider()?.credentials != nil { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard let store = self.storeProvider(), !store.previewMode,
                  let auth = entry.auth ?? store.credentials else { throw CloudError.invalidResponse }
            entry.auth = auth
            guard self.owns(id, entry) else { throw CloudError.invalidResponse }
            let call = try await store.api.get(DiagnosticCallDTO.self,
                path: "diagnostic-calls/\(CloudAPI.component(eventId))", auth: auth)
            guard self.owns(id, entry), call.eventId == eventId, call.state == "created" || call.playable(event: eventId) else { throw CloudError.invalidResponse }
            // Fetching metadata is read-only; record actual receipt explicitly.
            if call.state == "created" { return try await self.report(entry,state:"received",result:"pushkit_received") }
            return call
        }
        entry.expiry = Task { [weak self] in
            do {
                guard let call = try await entry.ready?.value else { return }
                let remaining = min(120, max(0, call.expiresAt / 1000 - Date().timeIntervalSince1970))
                try await Task.sleep(for: .seconds(remaining))
            } catch { return }
            self?.finish(id, state: "ended", result: "diagnostic_timeout")
        }
    }
    private func owns(_ id: UUID, _ entry: Entry) -> Bool {
        guard let auth = entry.auth else { return false }
        return entries[id] === entry && storeProvider()?.credentials?.identity == auth.identity
    }
    private func report(_ entry: Entry, state: String, result: String) async throws -> DiagnosticCallDTO {
        guard let store = storeProvider(), let auth = entry.auth,
              store.credentials?.identity == auth.identity else { throw CloudError.invalidResponse }
        return try await store.api.post(DiagnosticCallDTO.self, path: "diagnostic-calls/\(CloudAPI.component(entry.event))",
            body: ["state": state, "result_code": result], auth: auth)
    }
    func control(_ id: UUID, kind: String) async -> Bool? {
        guard let entry = entries[id] else { return nil }
        if kind == "hangup" || kind == "reject" { finish(id, state: "ended", result: "user_ended"); return true }
        guard kind == "answer" else { return false }
        do {
            guard let call = try await entry.ready?.value, owns(id, entry), call.playable(event: entry.event) else {
                finish(id, state: "failed", result: "diagnostic_expired"); return false
            }
            // An immediate answer may race the incoming-report completion task.
            _ = try await report(entry, state: "ringing", result: "callkit_reported")
            let confirmed = try await report(entry, state: "answered", result: "user_answered")
            guard owns(id, entry), ["answered", "playing"].contains(confirmed.state) else { return false }
            entry.answered = true; speakIfReady(id, entry, call: call)
            return true
        } catch { finish(id, state: "failed", result: "answer_confirmation_failed"); return false }
    }
    func setAudioActive(_ active: Bool) {
        audioActive = active
        if !active {
            if let id = speakingID { finish(id, state: "ended", result: "audio_interrupted") }
            return
        }
        for (id, entry) in entries where entry.answered {
            Task { [weak self] in
                guard let self, let call = try? await entry.ready?.value else { return }
                self.speakIfReady(id, entry, call: call)
            }
        }
    }
    private func speakIfReady(_ id: UUID, _ entry: Entry, call: DiagnosticCallDTO) {
        guard owns(id, entry), audioActive, entry.answered, !entry.speaking, call.playable(event: entry.event),
              let content = call.content else { return }
        entry.speaking = true; speakingID = id
        let utterance = AVSpeechUtterance(string: content)
        activeUtterance = utterance
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        speech.speak(utterance)
    }
    func cancelAll(result: String = "call_reset") {
        audioActive = false
        for id in Array(entries.keys) { finish(id, state: "ended", result: result) }
    }
    private func finish(_ id: UUID, state: String, result: String) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        entry.expiry?.cancel(); entry.ready?.cancel()
        if speakingID == id { speakingID = nil; activeUtterance = nil; speech.stopSpeaking(at: .immediate) }
        callKit.end(id, reason: state == "failed" ? .failed : .remoteEnded)
        Task { [weak self] in _ = try? await self?.report(entry, state: state, result: result) }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        if utterance === activeUtterance, let id = speakingID { finish(id, state: "ended", result: "speech_completed") }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        guard utterance === activeUtterance, let id = speakingID, let entry = entries[id] else { return }
        Task { [weak self] in _ = try? await self?.report(entry, state: "playing", result: "speech_started") }
    }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        if utterance === activeUtterance, let id = speakingID { finish(id, state: "failed", result: "speech_cancelled") }
    }
}
