import Foundation
@preconcurrency import CallKit
@preconcurrency import AVFAudio

@MainActor final class CloudCallKit: NSObject, @preconcurrency CXProviderDelegate {
    private let provider: CXProvider
    private let controller = CXCallController()
    private var starters: [UUID: @MainActor () async -> Bool] = [:]
    private var calls: [UUID: CallDTO] = [:]
    private var incomingIDs = Set<UUID>()
    private var muteRegistry = CallMuteRegistry()
    var onDiagnosticControl: (@MainActor (UUID, String) async -> Bool?)?
    var onDiagnosticAudio: (@MainActor (Bool) -> Void)?
    var onDiagnosticReset: (@MainActor () -> Void)?
    var onControl: (@MainActor (CallDTO, String, String?) async -> Bool)?
    var onAudioActivation: (@MainActor (Bool) -> Void)?
    var onReset: (@MainActor () -> Void)?
    var onPrepareAudio: (@MainActor () throws -> Void)?
    var onMute: (@MainActor (CallDTO, Bool) -> Void)?
    var onStartFailed: (@MainActor (UUID) -> Void)?
    static func configuration() -> CXProviderConfiguration {
        let config = CXProviderConfiguration()
        config.supportedHandleTypes = [.phoneNumber]
        config.maximumCallsPerCallGroup = 1
        config.maximumCallGroups = 1
        config.supportsVideo = false
        config.includesCallsInRecents = true
        return config
    }
    override init() {
        provider = CXProvider(configuration: Self.configuration())
        super.init()
        provider.setDelegate(self, queue: .main)
    }
    static func presentation(peer: String? = nil, name: String? = nil, dtmf: Bool = true) -> CXCallUpdate {
        let update = CXCallUpdate()
        if let peer { update.remoteHandle = CXHandle(type: .phoneNumber, value: peer) }
        update.localizedCallerName = name
        update.hasVideo = false
        update.supportsDTMF = dtmf
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        return update
    }
    func start(id: UUID, peer: String, name: String? = nil, perform: @escaping @MainActor () async -> Bool) async throws {
        muteRegistry.register(id)
        starters[id] = perform
        let action = CXStartCallAction(call: id, handle: CXHandle(type: .phoneNumber, value: peer))
        do {
            try await controller.request(CXTransaction(action: action))
            if muteRegistry.contains(id) { provider.reportCall(with: id, updated: Self.presentation(peer: peer, name: name)) }
        }
        catch { starters.removeValue(forKey: id); muteRegistry.remove(id); throw error }
    }
    func bind(_ call: CallDTO, to id: UUID, name: String? = nil) {
        guard muteRegistry.contains(id) else { return }
        let previous = calls.updateValue(call, forKey: id)
        if let muted = muteRegistry.bind(id) { onMute?(call, muted) }
        provider.reportCall(with: id, updated: Self.presentation(peer: call.peer, name: name))
        if call.state == "active" && previous?.state != "active" { provider.reportOutgoingCall(with: id, connectedAt: call.activeAt.map { Date(timeIntervalSince1970: $0 / 1000) }) }
        if call.state == "ended" { end(id, reason: .remoteEnded) }
    }
    func bindIncoming(_ call: CallDTO, to id: UUID, name: String? = nil) {
        guard muteRegistry.contains(id) else { return }
        calls[id] = call
        if let muted = muteRegistry.bind(id) { onMute?(call, muted) }
        provider.reportCall(with: id, updated: Self.presentation(peer: call.peer, name: name))
    }
    func synchronize(_ snapshots: [CallDTO]) {
        for (id, previous) in Array(calls) {
            guard let current = snapshots.first(where: { $0.id == previous.id }) else { continue }
            if current.isVoicemail { end(id, reason: .answeredElsewhere) }
            else if current.state == "ended" { end(id, reason: .remoteEnded) }
            else { calls[id] = current }
        }
    }
    func reportIncoming(id: UUID, name: String, completion: @escaping (Error?) -> Void) {
        muteRegistry.register(id)
        incomingIDs.insert(id)
        provider.reportNewIncomingCall(with: id, update: Self.presentation(name: name), completion: completion)
    }
    func updateIncomingName(_ id: UUID, name: String) {
        provider.reportCall(with: id, updated: Self.presentation(name: name, dtmf: false))
    }
    func updateCallerName(_ id: UUID, peer: String, name: String) {
        guard muteRegistry.contains(id), calls[id]?.peer == nil || calls[id]?.peer == peer else { return }
        provider.reportCall(with: id, updated: Self.presentation(peer: peer, name: name))
    }
    func end(_ id: UUID, reason: CXCallEndedReason) {
        provider.reportCall(with: id, endedAt: Date(), reason: reason)
        calls.removeValue(forKey: id)
        starters.removeValue(forKey: id)
        incomingIDs.remove(id)
        muteRegistry.remove(id)
    }
    func endAll() {
        onDiagnosticReset?()
        for id in Set(calls.keys).union(starters.keys).union(incomingIDs).union(muteRegistry.ids) { end(id, reason: .failed) }
        onAudioActivation?(false)
    }
    func providerDidReset(_ provider: CXProvider) {
        onDiagnosticReset?(); incomingIDs.removeAll(); muteRegistry = CallMuteRegistry()
        calls.removeAll(); starters.removeAll(); onAudioActivation?(false); onReset?()
    }
    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        guard let perform = starters.removeValue(forKey: action.callUUID) else { action.fail(); return }
        do { try onPrepareAudio?() } catch {
            action.fail(); end(action.callUUID, reason: .failed); onStartFailed?(action.callUUID); return
        }
        Task { @MainActor in
            let accepted = await perform()
            guard muteRegistry.contains(action.callUUID) else { action.fail(); return }
            if accepted {
                self.provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
                action.fulfill()
            } else {
                action.fail(); end(action.callUUID, reason: .failed); onStartFailed?(action.callUUID)
            }
        }
    }
    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        do { try onPrepareAudio?() } catch { action.fail(); return }
        control(action.callUUID, kind: "answer", action: action)
    }
    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        guard let onMute else { action.fail(); return }
        let call = calls[action.callUUID]
        switch muteRegistry.receive(action.callUUID, muted: action.isMuted, bound: call != nil) {
        case .unknown: action.fail()
        case .pending: action.fulfill()
        case .apply:
            guard let call else { action.fail(); return }
            onMute(call, action.isMuted); action.fulfill()
        }
    }
    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        control(action.callUUID, kind: "hangup", action: action)
    }
    func provider(_ provider: CXProvider, perform action: CXPlayDTMFCallAction) {
        guard action.digits.count == 1 else { action.fail(); return }
        control(action.callUUID, kind: "dtmf", digit: action.digits, action: action)
    }
    private func control(_ id: UUID, kind: String, digit: String? = nil, action: CXAction) {
        Task { @MainActor in
            if let handled = await onDiagnosticControl?(id, kind) {
                if handled { action.fulfill() } else { action.fail() }
                return
            }
            // A user can answer before the event fetch has bound its exact call identity.
            for _ in 0..<30 {
                if calls[id] != nil { break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { action.fail(); return }
            }
            guard let call = calls[id], let onControl else { action.fail(); return }
            if await onControl(call, kind, digit) { action.fulfill() }
            else { action.fail() }
        }
    }
    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) { onAudioActivation?(true); onDiagnosticAudio?(true) }
    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) { onDiagnosticAudio?(false); onAudioActivation?(false) }
}
