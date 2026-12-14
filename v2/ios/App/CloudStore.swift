import SwiftUI
import Observation
import Contacts
import AVFAudio
import UserNotifications

struct LineSelection: Hashable, Identifiable, Sendable {
    let gateway: GatewayDTO
    let line: LineDTO
    var id: String { "\(gateway.id)/\(line.id)" }
}
struct SMSDraft: Identifiable, Sendable {
    let id = UUID()
    let peer, text, gatewayId, lineId, routeLabel, loginId: String
    let owner: SessionOwner
}
enum PhoneNumberText {
    private static let formatting: Set<Character> = [" ", "(", ")", "-", ".", "\u{00a0}", "\u{202f}"]
    private static let dialCharacters = Set("+0123456789*#")
    static func dialable(_ value: String) -> String? {
        guard value.allSatisfy({ formatting.contains($0) || dialCharacters.contains($0) }) else { return nil }
        let number = value.filter { !formatting.contains($0) }
        guard !number.isEmpty, number.count <= 32, number != "+",
              number.filter({ $0 == "+" }).count <= 1,
              !number.contains("+") || number.first == "+" else { return nil }
        return number
    }
    static func digits(_ value: String) -> String { value.filter { "0123456789".contains($0) } }
    static func searchDigits(_ value: String) -> String {
        value.allSatisfy { formatting.contains($0) || dialCharacters.contains($0) } ? digits(value) : ""
    }
}
struct LocalContact: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let numbers: [String]
    func matches(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = PhoneNumberText.searchDigits(term)
        return term.isEmpty || name.localizedStandardContains(term) || numbers.contains {
            $0.localizedStandardContains(term) || (!digits.isEmpty && PhoneNumberText.digits($0).contains(digits))
        }
    }
}
private struct SnapshotRequest {
    let id: UUID
    let loginIdentity: String
    let task: Task<Bool, Never>
}
struct PendingDial: Identifiable {
    let id: UUID
    let peer: String
    let route: LineSelection
    var phase = "正在准备呼叫"
    var cancellationRequested = false
}
struct SystemCallRequest: Sendable {
    let id: UUID
    let peer: String
    let displayName: String
    let perform: @MainActor @Sendable () async -> Bool
}
@Observable @MainActor final class CloudStore {
    let sessionCoordinator: CloudSessionCoordinator
    var credentials: SessionCredentials? { sessionCoordinator.credentials }
    let voicemail: CloudVoicemail
    var gateways: [GatewayDTO] = []
    var calls: [CallDTO] = []
    var messages: [SMSDTO] = []
    @ObservationIgnored var decodeSMS:@MainActor (SMSDTO,SessionOwner)->SMSDTO = {E2ESMSCodec.decode($0,owner:$1)}
    @ObservationIgnored var encodeSMS:@MainActor (String,String,SessionCredentials,String,String,String)throws->String = {
        try E2ESMSCodec.encode($0,peer:$1,auth:$2,gateway:$3,line:$4,command:$5)
    }
    var deletingHistory = false
    @ObservationIgnored var historyRevision = 0
    var gatewayManagementError: String?
    var contacts: [LocalContact] = []
    private var resolvedContactNames: [String: String] = [:]
    @ObservationIgnored var callerNameLookup: @Sendable (String) async -> String? = PhoneContactLookup.name(for:)
    var selectedCallLine: LineSelection? { didSet {
        if let selectedCallLine { preferredCallLineID = selectedCallLine.id; saveLinePreference(selectedCallLine.id, sms: false) }
    } }
    var selectedSMSLine: LineSelection? { didSet {
        if let selectedSMSLine { preferredSMSLineID = selectedSMSLine.id; saveLinePreference(selectedSMSLine.id, sms: true) }
    } }
    @ObservationIgnored private let linePreferences: LinePreferences
    @ObservationIgnored private var preferredCallLineID: String?
    @ObservationIgnored private var preferredSMSLineID: String?
    var dialedNumber = ""
    var tab = 0
    var openVoicemailInbox = false
    var openDeviceStatus = false
    var openedMessage: SMSDTO?
    var openedCall: CallDTO?
    var openedVoicemail: LocalVoicemail?
    var callScreenHidden = false
    var notificationOpening = false
    @ObservationIgnored var pendingNotification: NotificationTarget?
    @ObservationIgnored var notificationOwner: SessionOwner?
    @ObservationIgnored var notificationRevision = UUID()
    @ObservationIgnored var notificationTask: Task<Void, Never>?
    var busy = false
    var errorMessage: String?
    var statusMessage: String?
    var lastSync: Date?
    var presentedCall: CallDTO?
    var pendingDial: PendingDial?
    var externalDial: ExternalDialRequest?
    var choosingExternalLine = false
    @ObservationIgnored private var processingExternalDial = false
    @ObservationIgnored private var lastExternalDial: (peer: String, at: Date)?
    @ObservationIgnored var requestMicrophonePermission: @MainActor () async -> Bool = {
        await AVAudioApplication.requestRecordPermission()
    }
    @ObservationIgnored var prepareCallAudio: @MainActor () throws -> Void
    @ObservationIgnored var beginSystemCall: @MainActor (SystemCallRequest) async throws -> Void = { request in
        try await CloudRuntime.shared.callKit.start(id: request.id, peer: request.peer, name: request.displayName, perform: request.perform)
    }
    @ObservationIgnored var updateSystemCallerName: @MainActor (UUID, String, String) -> Void = { id, peer, name in
        CloudRuntime.shared.callKit.updateCallerName(id, peer: peer, name: name)
    }
    var contactPermission = CNContactStore.authorizationStatus(for: .contacts)
    var loadingContacts = false
    var contactMessage: String?
    let phoneLocations: PhoneLocationLookup
    let api: CloudAPI
    let audio: CloudAudioController
    let callKit = CloudRuntime.shared.callKit
    private var outgoingID: UUID?
    private var outgoingGateway: String?
    private var outgoingLine: String?
    private var commandTask: Task<Void, Never>?
    var callInterfaceMessage: String?
    @ObservationIgnored private var snapshotRequest: SnapshotRequest?
    var previewMode = false
    init(loadSession: Bool = true, sessionCoordinator supplied: CloudSessionCoordinator? = nil,
         configuration: URLSessionConfiguration? = nil, lineDefaults: UserDefaults? = nil) {
        let sessionCoordinator = supplied ?? CloudSessionCoordinator()
        self.sessionCoordinator = sessionCoordinator
        linePreferences = LinePreferences(defaults: lineDefaults ?? (loadSession ? .standard : nil))
        let client = CloudAPI(coordinator: sessionCoordinator, configuration: configuration)
        api = client
        phoneLocations = PhoneLocationLookup(api:client,coordinator:sessionCoordinator,defaults:lineDefaults ?? (loadSession ? .standard : nil))
        voicemail = CloudVoicemail(api: client)
        let audio = CloudAudioController(api: api)
        self.audio = audio
        prepareCallAudio = { try audio.prepare() }
        sessionCoordinator.renew = { try await client.refreshSession($0) }
        sessionCoordinator.discard = { await client.discardSession($0) }
        sessionCoordinator.didChange = { [weak self] old, next in
            guard let self else { return }
            if old?.identity != next?.identity {
                SharedWidgetStore.clear()
                UNUserNotificationCenter.current().removeAllDeliveredNotifications()
                UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            }
            self.phoneLocations.bind(self.previewMode ? nil : next)
            self.audio.recorder.bind(owner: next?.owner)
            if next == nil { self.clearRuntimeState(preservingIntentFor: old?.owner) }
            else if let next {
                if let old, old.owner != next.owner || old.identity != next.identity {
                    self.clearRuntimeState(preservingIntentFor: old.owner == next.owner ? next.owner : nil)
                }
                self.restoreLinePreferences()
                if old?.accessToken == next.accessToken { return }
                self.audio.update(call: self.presentedCall, auth: next,
                    gateway: self.gateways.first { $0.id == self.presentedCall?.gatewayId })
                self.voicemail.synchronize(auth: next, gateways: self.gateways)
            }
        }
        restoreLinePreferences()
        guard loadSession else { return }
        CloudRuntime.shared.store = self
        do { try sessionCoordinator.restore(SessionVault.load()) }
        catch { errorMessage = error.userFacingDescription }
        phoneLocations.bind(credentials)
        audio.recorder.bind(owner: credentials?.owner)
        restoreLinePreferences()
        callKit.onControl = { [weak self] call, kind, digit in
            guard let self else { return false }
            return await self.controlCall(call, kind: kind, digit: digit)
        }
        callKit.onReset = { [weak self] in
            self?.commandTask?.cancel()
            self?.outgoingID = nil
            self?.pendingDial = nil; self?.cancelOutgoingID = nil
            self?.callInterfaceMessage = "系统通话服务已重置，请检查当前通话状态"
            self?.audio.endCall()
        }
        callKit.onAudioActivation = { [weak self] active in self?.audio.setSystemAudio(active) }
        callKit.onPrepareAudio = { [weak self] in try self?.audio.prepare() }
        callKit.onMute = { [weak self] call, muted in
            guard let self, self.credentials != nil, self.presentedCall?.id == call.id else { return }
            self.audio.setMuted(muted)
        }
        callKit.onStartFailed = { [weak self] id in
            guard let self, self.outgoingID == id else { return }
            self.outgoingID = nil; self.outgoingGateway = nil; self.outgoingLine = nil
            self.pendingDial = nil
            self.audio.endCall(); self.errorMessage = "无法启动此次通话，请检查音频权限后重试"
        }
    }
    var callLines: [LineSelection] { lines(forSMS: false) }
    var smsLines: [LineSelection] { lines(forSMS: true) }
    func observeEvents() async {
        guard !previewMode, let auth = credentials else { return }
        await CloudEventChannel.run(api: api, auth: auth) { [weak self] events in
            guard let self, self.credentials?.identity == auth.identity,
                  await self.refresh(), self.credentials?.identity == auth.identity else { return false }
            if events.contains(where: { $0.event == "voicemail.received" }) {
                self.voicemail.synchronize(auth:auth,gateways:self.gateways,newContent:true)
            }
            return events.allSatisfy { event in
                if event.recordDeleted == true { return true }
                if event.event.hasPrefix("call.") {
                    return self.calls.contains { $0.gatewayId == event.gatewayId && $0.callId == event.payload.callId && $0.generation == event.payload.generation && $0.actualLineId == event.payload.actualLineId }
                }
                if event.event.hasPrefix("sms.") {
                    return self.messages.contains { $0.gatewayId == event.gatewayId && $0.deliveryId == event.payload.deliveryId && $0.actualLineId == event.payload.actualLineId }
                }
                return true
            }
        }
    }
    var latestMessages: [SMSDTO] { searchMessages("") }
    func searchMessages(_ query: String) -> [SMSDTO] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        return messages.sorted { $0.occurredAt > $1.occurredAt }.filter { message in
            let matches = term.isEmpty || message.peer.localizedStandardContains(term)
                || message.body.localizedStandardContains(term) || displayName(message.peer).localizedStandardContains(term)
            // Deduplicate only after matching, so a newer unrelated message cannot hide an older hit.
            return matches && seen.insert(message.threadId).inserted
        }
    }
    func lines(forSMS: Bool) -> [LineSelection] {
        gateways.flatMap { gateway in gateway.lines.filter { forSMS ? $0.smsCapable : $0.callCapable }.map { LineSelection(gateway: gateway, line: $0) } }
    }
    @discardableResult
    func signIn(account: String? = nil, member: String, device: String? = nil, password: String, totp: String, rememberDevice: Bool = false, reportError: Bool = true, emailChallenge: String? = nil) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            let previous = credentials
            var request = try LoginRequest.make(account: account, member: member, device: device,
                password: password, totp: totp, rememberDevice: rememberDevice)
            if let emailChallenge { request.emailCode = totp; request.emailChallenge = emailChallenge }
            let response = try await api.post(SessionCredentials.self, path: "session/login", body: request)
            guard request.permits(response.session),
                  !response.session.accountId.isEmpty, !response.session.deviceId.isEmpty, !response.accessToken.isEmpty,
                  !response.session.sessionId.isEmpty, response.session.absoluteExpiresAt > Date().timeIntervalSince1970 * 1000,
                  rememberDevice == (response.refreshToken?.isEmpty == false) else {
                await api.discardSession(response)
                throw CloudError.invalidResponse
            }
            do { try sessionCoordinator.acceptLogin(response) }
            catch { await api.discardSession(response); throw error }
            if let previous { await api.discardSession(previous) }
            await CloudRuntime.shared.registerTokens()
            await synchronizeEvents()
            return true
        } catch {
            if reportError { errorMessage = error.userFacingDescription }
            return false
        }
    }
    func signOut() async {
        guard !busy, !previewMode else { return }
        guard let auth = credentials else { clearLocalSession(); return }
        busy = true
        defer { busy = false }
        do {
            _ = try await api.post(CloudAcknowledgement.self, path: "session/logout", body: [String: String](), auth: auth)
            guard credentials?.identity == auth.identity else { return }
            clearLocalSession()
        } catch {
            guard credentials?.identity == auth.identity else { return }
            if (error as? CloudError)?.status == 401 { clearLocalSession() }
            else { errorMessage = "退出未完成：\(error.userFacingDescription)" }
        }
    }
    @discardableResult
    func clearLocalSession() -> Bool {
        notificationTask?.cancel(); notificationTask = nil; notificationRevision = UUID()
        pendingNotification = nil; notificationOwner = nil; externalDial = nil
        do { try sessionCoordinator.clear() }
        catch { errorMessage = error.userFacingDescription; return false }
        return true
    }
    private func clearRuntimeState(preservingIntentFor owner: SessionOwner? = nil) {
        SharedWidgetStore.clear()
        TaskLiveActivity.clear()
        let queuedNotification = owner.flatMap { expected in
            pendingNotification.flatMap { target in
                (notificationOwner == nil || notificationOwner == expected) && target.permits(expected) ? target : nil
            }
        }
        let queuedDial = owner.flatMap { expected in
            externalDial.flatMap { $0.owner == expected && Date().timeIntervalSince($0.receivedAt) < 120 ? $0 : nil }
        }
        voicemail.reset()
        openVoicemailInbox = false
        openDeviceStatus = false
        notificationTask?.cancel(); notificationTask = nil; notificationRevision = UUID(); pendingNotification = queuedNotification
        notificationOwner = queuedNotification == nil ? nil : owner
        notificationOpening = false; openedMessage = nil; openedCall = nil; openedVoicemail = nil; callScreenHidden = false
        snapshotRequest?.task.cancel(); snapshotRequest = nil
        audio.endCall()
        callKit.endAll()
        if let outgoingID { callKit.end(outgoingID, reason: .failed) }
        commandTask?.cancel(); commandTask = nil
        outgoingID = nil; outgoingGateway = nil; outgoingLine = nil
        pendingDial = nil
        externalDial = queuedDial; choosingExternalLine = false
        cancelOutgoingID = nil
        gateways = []; calls = []; messages = []
        historyRevision += 1; deletingHistory = false; gatewayManagementError = nil
        resolvedContactNames = [:]
        selectedCallLine = nil; selectedSMSLine = nil; presentedCall = nil
        preferredCallLineID = nil; preferredSMSLineID = nil
        dialedNumber = ""; lastSync = nil
    }
    @discardableResult
    func refresh() async -> Bool {
        guard !previewMode, let auth = credentials else { return false }
        if let request = snapshotRequest, request.loginIdentity == auth.identity { return await request.task.value }
        snapshotRequest?.task.cancel()
        let id = UUID()
        let task = Task { await self.fetchSnapshot(auth: auth) }
        snapshotRequest = SnapshotRequest(id: id, loginIdentity: auth.identity, task: task)
        let result = await task.value
        if snapshotRequest?.id == id { snapshotRequest = nil }
        return result
    }
    private func fetchSnapshot(auth: SessionCredentials) async -> Bool {
        let revision = historyRevision
        do {
            async let directory = api.get(GatewaysResponse.self, path: "gateways", auth: auth)
            async let history = api.get(CallsResponse.self, path: "calls/recent", auth: auth)
            async let sms = api.get(SMSResponse.self, path: "sms/messages", auth: auth)
            let result = try await (directory, history, sms)
            guard credentials?.identity == auth.identity else { return false }
            guard revision == historyRevision else { return false }
            gateways = result.0.gateways; calls = result.1.calls; messages = result.2.messages.map{decodeSMS($0,auth.owner)}
            selectedCallLine = restoreSelection(preferred: preferredCallLineID, choices: callLines, automaticSingleLine: false)
            selectedSMSLine = restoreSelection(preferred: preferredSMSLineID, choices: smsLines)
            let previousCallID = presentedCall?.id
            let liveCalls = calls.filter { $0.state != "ended" && !$0.isVoicemail }
            presentedCall = liveCalls.first { $0.id == previousCallID }
                ?? liveCalls.first { call in
                    guard let pending = pendingDial else { return false }
                    return call.matchesDial(command: pending.id, gateway: pending.route.gateway.id, line: pending.route.line.id)
                }
                ?? liveCalls.first { $0.state == "active" }
                ?? liveCalls.first
            // Establish the logical audio call before applying any mute queued by CallKit.
            if presentedCall?.id != previousCallID { callScreenHidden = false }
            audio.update(call: presentedCall, auth: credentials, gateway: gateways.first { $0.id == presentedCall?.gatewayId })
            if let outgoingID, let call = calls.first(where: {
                // Both gateway implementations use the dial command ID as the call ID.
                $0.matchesDial(command: outgoingID, gateway: outgoingGateway, line: outgoingLine)
            }) {
                callKit.bind(call, to: outgoingID, name: systemCallerName(call.peer))
                pendingDial = nil
                if cancelOutgoingID == outgoingID, call.state != "ended" {
                    cancelOutgoingID = nil
                    Task { _ = await self.controlCall(call, kind: "hangup") }
                }
                if call.state == "ended" { self.outgoingID = nil }
            }
            callKit.synchronize(calls)
            voicemail.synchronize(auth: auth, gateways: gateways)
            lastSync = Date()
            SharedWidgetStore.save(auth: auth, gateways: gateways, messageCount: messages.count, voicemailCount: voicemail.messages.count)
            if externalDial != nil { Task { await self.processExternalDial(refreshFirst: false) } }
            if pendingNotification != nil { processPendingNotification() }
            return true
        } catch {
            if credentials?.identity == auth.identity { errorMessage = error.userFacingDescription }
            return false
        }
    }
    private func restoreSelection(preferred: String?, choices: [LineSelection], automaticSingleLine: Bool = true) -> LineSelection? {
        if let preferred { return choices.first { $0.id == preferred } }
        return automaticSingleLine && choices.count == 1 ? choices.first : nil
    }
    func chooseCallLine(_ route: LineSelection?) {
        preferredCallLineID = route?.id
        saveLinePreference(route?.id, sms: false)
        selectedCallLine = route
    }
    @discardableResult
    func receiveSystemDial(_ number: String, requiresConfirmation: Bool = false) -> Bool {
        guard let number = PhoneNumberText.dialable(number) else { return false }
        if let previous = lastExternalDial, previous.peer == number, Date().timeIntervalSince(previous.at) < 3 { return true }
        guard pendingDial == nil, presentedCall == nil else { errorMessage = "已有通话正在进行"; return true }
        // An incoming link cannot replace the number currently awaiting the user's decision.
        guard externalDial == nil else { return true }
        lastExternalDial = (number, Date())
        externalDial = ExternalDialRequest(peer: number, owner: credentials?.owner, receivedAt: Date(), requiresConfirmation: requiresConfirmation)
        dialedNumber = number; tab = 1
        Task { await self.processExternalDial() }
        return true
    }
    @discardableResult
    func receiveDialURL(_ url: URL) -> Bool {
        guard let number = SystemDialRequest.number(from: url) else { return false }
        return receiveSystemDial(number, requiresConfirmation: true)
    }
    var externalDialTitle: String {
        externalDial.map { "呼叫 \($0.peer)？" } ?? "选择拨出线路"
    }
    func processExternalDial(refreshFirst: Bool = true) async {
        guard !processingExternalDial, !busy, externalDial != nil, credentials != nil else { return }
        processingExternalDial = true
        defer { processingExternalDial = false }
        if refreshFirst && !previewMode { guard await refresh() else { return } }
        guard let request = externalDial, let auth = credentials,
              request.owner == nil || request.owner == auth.owner,
              Date().timeIntervalSince(request.receivedAt) < 120 else { cancelExternalDial(); return }
        guard pendingDial == nil, presentedCall == nil else { cancelExternalDial(); return }
        if request.requiresConfirmation { choosingExternalLine = true; return }
        guard let route = selectedCallLine else { choosingExternalLine = true; return }
        externalDial = nil; choosingExternalLine = false
        await dial(peer: request.peer, route: route)
    }
    func completeExternalDial(route: LineSelection) async {
        guard let request = externalDial, let auth = credentials,
              request.owner == nil || request.owner == auth.owner,
              Date().timeIntervalSince(request.receivedAt) < 120 else { cancelExternalDial(); return }
        cancelExternalDial()
        await dial(peer: request.peer, route: route)
    }
    func cancelExternalDial() { externalDial = nil; choosingExternalLine = false }
    private func saveLinePreference(_ id: String?, sms: Bool) {
        guard let owner = credentials?.owner else { return }
        linePreferences.save(id, owner: owner, sms: sms)
    }
    private func restoreLinePreferences() {
        guard let owner = credentials?.owner else { return }
        preferredCallLineID = linePreferences.load(owner, sms: false) ?? preferredCallLineID
        preferredSMSLineID = linePreferences.load(owner, sms: true) ?? preferredSMSLineID
    }
    func displayName(_ number: String) -> String {
        guard let canonical = PhoneNumberText.dialable(number) else { return number }
        let normalized = PhoneLocationDirectory.mobile(canonical) ?? canonical
        return contacts.first { contact in
            !contact.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && contact.numbers.contains {
                guard let value = PhoneNumberText.dialable($0) else { return false }
                return (PhoneLocationDirectory.mobile(value) ?? value) == normalized
            }
        }?.name ?? resolvedContactNames[normalized] ?? number
    }
    func systemCallerName(_ number: String) -> String {
        // CallKit also persists this value in the system Phone recents. Keep
        // it strictly to contact identity; location/carrier belong in our UI.
        displayName(number)
    }
    func resolveSystemCallerName(_ number: String) async -> String? {
        guard let owner = credentials?.identity else { return nil }
        if displayName(number) == number, let canonical = PhoneNumberText.dialable(number) {
            let name = await callerNameLookup(number)
            guard !Task.isCancelled, credentials?.identity == owner else { return nil }
            if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                resolvedContactNames[PhoneLocationDirectory.mobile(canonical) ?? canonical] = name
            }
        }
        guard credentials?.identity == owner else { return nil }
        return systemCallerName(number)
    }
    func dial(peer: String? = nil, route: LineSelection? = nil) async {
        if !previewMode { CloudRuntime.shared.cancelDiagnostics() }
        guard let number = PhoneNumberText.dialable(peer ?? dialedNumber) else {
            errorMessage = "请输入有效号码"; return
        }
        guard let route = route ?? selectedCallLine else { errorMessage = "请选择设备与 SIM 卡"; return }
        guard callLines.contains(where: { $0.id == route.id && $0.gateway.online }) else { errorMessage = "所选线路已不可用，请重新选择"; return }
        guard route.gateway.online else { errorMessage = "所选网关已离线"; return }
        guard let auth = credentials, !busy else { return }
        guard outgoingID == nil, pendingDial == nil, presentedCall == nil else { errorMessage = "已有通话正在进行"; return }
        let id = UUID()
        callScreenHidden = false
        pendingDial = PendingDial(id: id, peer: number, route: route)
        #if DEBUG
        if previewMode { return }
        #endif
        guard await requestMicrophonePermission() else {
            if pendingDial?.id == id {
                pendingDial = nil
                errorMessage = "请在系统设置允许麦克风后再拨打电话"
            }
            return
        }
        guard credentials?.identity == auth.identity, pendingDial?.id == id,
              pendingDial?.cancellationRequested == false else {
            if pendingDial?.id == id { pendingDial = nil }; return
        }
        let callerName = systemCallerName(number)
        do { try prepareCallAudio() }
        catch { pendingDial = nil; errorMessage = "无法准备通话音频，请检查系统音频输出"; return }
        let operation = id.uuidString.lowercased()
        outgoingID = id; outgoingGateway = route.gateway.id; outgoingLine = route.line.id
        pendingDial?.phase = "正在提交拨号请求"
        callInterfaceMessage = nil
        let perform: @MainActor @Sendable () async -> Bool = { [weak self] in
            guard let self, self.outgoingID == id, self.credentials?.identity == auth.identity else { return false }
            if self.cancelOutgoingID == id {
                self.outgoingID = nil; self.pendingDial = nil; self.cancelOutgoingID = nil
                self.audio.endCall(); return false
            }
            let accepted = await self.submit(kind: "dial", route: route, payload: ["peer": number], operationId: operation)
            guard self.outgoingID == id, self.credentials?.identity == auth.identity else { return false }
            if !accepted { self.outgoingID = nil; self.pendingDial = nil; self.audio.endCall() }
            else {
                self.pendingDial?.phase = "正在呼叫"
                self.observeDialCommand(id: id)
            }
            return accepted
        }
        do {
            try await beginSystemCall(SystemCallRequest(id: id, peer: number, displayName: callerName, perform: perform))
            // Contact I/O enriches an already started call; it must never hold up dial submission.
            Task { [weak self] in
                guard let self, let name = await self.resolveSystemCallerName(number),
                      self.credentials?.identity == auth.identity, self.outgoingID == id, self.cancelOutgoingID != id else { return }
                self.updateSystemCallerName(id, number, name)
            }
        }
        catch {
            guard outgoingID == id, credentials?.identity == auth.identity else { return }
            // Reuse the exact operation if the system UI cannot accept the transaction.
            callInterfaceMessage = "系统通话界面暂不可用，请保持应用在前台"
            do { try audio.enableForegroundAudio() }
            catch { outgoingID = nil; pendingDial = nil; errorMessage = "无法启用应用内通话音频"; return }
            let accepted = await perform()
            if !accepted, outgoingID == id, credentials?.identity == auth.identity { outgoingID = nil }
        }
    }
    private var cancelOutgoingID: UUID?
    func cancelPendingDial() {
        guard let pending = pendingDial else { return }
        if outgoingID == nil { pendingDial = nil; return }
        cancelOutgoingID = pending.id
        pendingDial?.cancellationRequested = true
        pendingDial?.phase = "正在取消，等待网关确认"
        // The exact authoritative call is required before submitting hangup.
        // Never invent a generation/SIM identity for a call that has not arrived.
    }
    private func observeDialCommand(id: UUID) {
        commandTask?.cancel()
        guard let auth = credentials else { return }
        // Bounded reconciliation of this one submitted command, never gateway polling.
        commandTask = Task { [weak self] in
            for _ in 0..<15 {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard let self, self.credentials?.identity == auth.identity,
                      self.outgoingID == id else { return }
                do {
                    let result = try await self.api.get(CommandResponse.self, path: "commands/\(id.uuidString.lowercased())", auth: auth)
                    guard !Task.isCancelled, self.credentials?.identity == auth.identity,
                          self.outgoingID == id else { return }
                    if ["failed", "expired", "cancelled"].contains(result.state) {
                        self.callKit.end(id, reason: .failed)
                        self.audio.endCall()
                        self.outgoingID = nil
                        self.pendingDial = nil; self.cancelOutgoingID = nil
                        self.statusMessage = "拨号未完成"
                        self.errorMessage = "网关未能完成拨号，请检查设备和 SIM 卡状态（\(result.resultCode ?? result.state)）"
                        _ = await self.refresh()
                        return
                    }
                    if result.state == "completed" {
                        await self.synchronizeEvents()
                        return
                    }
                } catch {
                    guard !Task.isCancelled, self.credentials?.identity == auth.identity,
                          self.outgoingID == id else { return }
                    // A lost response does not mean a failed call; keep the same operation ID.
                    self.statusMessage = "正在确认本次拨号结果"
                }
            }
            guard let self, !Task.isCancelled, self.credentials?.identity == auth.identity,
                  self.outgoingID == id else { return }
            self.statusMessage = "拨号结果尚未确认，请检查云端连接后刷新"
        }
    }
    func callbackRoute(_ call: CallDTO) -> LineSelection? {
        callLines.first { $0.gateway.id == call.gatewayId && $0.line.id == call.actualLineId }
    }
    func prepareSMS(peer: String, text: String, route: LineSelection) -> SMSDraft? {
        guard let normalizedPeer = PhoneNumberText.dialable(peer),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "请输入有效的收件人号码与短信内容"; return nil
        }
        guard let auth = credentials, let loginId = auth.localSessionId, !loginId.isEmpty else {
            errorMessage = "登录状态已变化，请重新登录后发送"; return nil
        }
        guard let current = smsLines.first(where: { $0.gateway.id == route.gateway.id && $0.line.id == route.line.id }),
              current.gateway.online else {
            errorMessage = "所选短信线路已不可用，请重新选择"; return nil
        }
        return SMSDraft(peer: normalizedPeer, text: text, gatewayId: current.gateway.id, lineId: current.line.id,
            routeLabel: "\(current.gateway.name) · SIM \(current.line.slotIndex + 1) · \(current.line.caption)",
            loginId: loginId, owner: auth.owner)
    }
    func sendSMS(_ draft: SMSDraft) async -> Bool {
        guard let auth = credentials, auth.localSessionId == draft.loginId, auth.owner == draft.owner else {
            errorMessage = "登录状态已变化，请重新确认短信"; return false
        }
        guard let route = smsLines.first(where: { $0.gateway.id == draft.gatewayId && $0.line.id == draft.lineId }),
              route.gateway.online else {
            errorMessage = "所确认的短信线路已不可用，请重新选择并确认"; return false
        }
        do {
            let id=draft.id.uuidString.lowercased()
            let text=try encodeSMS(draft.text,draft.peer,auth,draft.gatewayId,draft.lineId,id)
            return await submit(kind:"send_sms",route:route,payload:["peer":draft.peer,"text":text],operationId:id,expectedLoginId:draft.loginId)
        }catch {errorMessage="短信加密未完成，请在“我的—设备状态”中扫描网关二维码后重试";return false}
    }
    @discardableResult
    func submit(kind: String, route: LineSelection, payload: [String: String] = [:], call: CallDTO? = nil, operationId: String? = nil, expectedLoginId: String? = nil) async -> Bool {
        guard !previewMode, let auth = credentials, !busy else { return false }
        guard expectedLoginId == nil || auth.localSessionId == expectedLoginId else { return false }
        busy = true
        defer { busy = false }
        let id = operationId ?? UUID().uuidString.lowercased()
        let command = CommandRequest(commandId: id, operationId: id, gatewayId: route.gateway.id, kind: kind,
            requestedLineId: call == nil ? route.line.id : nil, call: call?.commandCall, payload: payload)
        do {
            let result = try await api.post(CommandResponse.self, path: "commands", body: command, auth: auth)
            guard credentials?.identity == auth.identity else { return false }
            guard !["failed", "expired", "cancelled"].contains(result.state) else {
                errorMessage = "网关未完成操作（\(result.resultCode ?? result.state)）"; return false
            }
            statusMessage = result.state == "completed" ? "操作已完成" : "请求已提交，等待网关确认"
            // CallKit must activate audio as soon as the dial command is accepted.
            // SMS/history/directory I/O must not hold up CXStartCallAction.fulfill().
            if kind == "dial" { Task { _ = await self.refresh() } }
            else { await refresh() }
            return true
        } catch {
            if credentials?.identity == auth.identity { errorMessage = error.userFacingDescription }
            return false
        }
    }
    func controlCall(_ call: CallDTO, kind: String, digit: String? = nil) async -> Bool {
        if kind == "dtmf" {
            guard let digit, digit.count == 1, "0123456789*#".contains(digit),
                  calls.contains(where: { $0.id == call.id && $0.generation == call.generation && $0.actualLineId == call.actualLineId && $0.state == "active" }) else { return false }
        }
        guard !previewMode, let auth = credentials, ["answer", "reject", "hangup", "dtmf"].contains(kind) else { return false }
        let id = UUID().uuidString.lowercased()
        do {
            let command = CommandRequest(commandId: id, operationId: id, gatewayId: call.gatewayId, kind: kind,
                call: call.commandCall, payload: digit.map { ["digit": $0] } ?? [:])
            let result = try await api.post(CommandResponse.self, path: "commands", body: command, auth: auth)
            guard credentials?.identity == auth.identity else { return false }
            guard !["failed", "expired", "cancelled"].contains(result.state) else {
                errorMessage = "网关未完成操作（\(result.resultCode ?? result.state)）"; return false
            }
            await refresh()
            return true
        } catch {
            if credentials?.identity == auth.identity { errorMessage = error.userFacingDescription }
            return false
        }
    }
    func confirmGateway(code: String) async -> Bool {
        gatewayManagementError = nil
        let normalized = GatewayJoinCode.normalize(code)
        guard !previewMode, GatewayJoinCode.valid(normalized), let auth = credentials else {
            gatewayManagementError = "请输入安卓网关显示的 6 位加入码"
            return false
        }
        do {
            _ = try await api.confirmGateway(normalized, auth: auth)
            guard credentials?.identity == auth.identity else { return false }
            historyRevision += 1
            snapshotRequest?.task.cancel(); snapshotRequest = nil
            await refresh()
            return true
        } catch {
            if credentials?.identity == auth.identity { gatewayManagementError = error.userFacingDescription }
            return false
        }
    }
    func confirmPendingGateway(_ gatewayID: String) async -> Bool {
        gatewayManagementError = nil
        guard !previewMode, let auth = credentials,
              gateways.contains(where: { $0.gatewayId == gatewayID && $0.hasLiveJoinClaim() }) else {
            gatewayManagementError = "加入请求已过期或不可用，请在网关端重新获取加入码"
            return false
        }
        do {
            let result = try await api.confirmGateway(gatewayID: gatewayID, auth: auth)
            guard credentials?.identity == auth.identity else { return false }
            guard result.gatewayId == gatewayID && result.status == "offline" else { throw CloudError.invalidResponse }
            if let index = gateways.firstIndex(where: { $0.gatewayId == gatewayID }) {
                gateways[index].status = "offline"; gateways[index].joinExpiresAt = nil
            }
            historyRevision += 1
            snapshotRequest?.task.cancel(); snapshotRequest = nil
            await refresh()
            return true
        } catch {
            if credentials?.identity == auth.identity { gatewayManagementError = error.userFacingDescription }
            return false
        }
    }
    func removeGateway(_ gatewayID: String) async -> Bool {
        gatewayManagementError = nil
        guard !previewMode, let auth = credentials else { return false }
        do {
            _ = try await api.revokeGateway(gatewayID, auth: auth)
            guard credentials?.identity == auth.identity else { return false }
            historyRevision += 1
            snapshotRequest?.task.cancel(); snapshotRequest = nil
            gateways.removeAll { $0.gatewayId == gatewayID }
            if let pending = try QRPairingPendingStore.load(owner: auth.owner, gateway: gatewayID) {
                try QRPairingPendingStore.clear(owner: auth.owner, gateway: gatewayID, offerID: pending.offer.publicOffer.offerId)
            }
            await refresh()
            return true
        } catch {
            if credentials?.identity == auth.identity { gatewayManagementError = error.userFacingDescription }
            return false
        }
    }
    func loadContacts() async {
        guard !loadingContacts else { return }
        loadingContacts = true
        defer { loadingContacts = false }
        do {
            let contactStore = CNContactStore()
            if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
                _ = try await contactStore.requestAccess(for: .contacts)
            }
            contactPermission = CNContactStore.authorizationStatus(for: .contacts)
            guard contactPermission == .authorized || contactPermission == .limited else {
                contacts = []; contactMessage = "请在系统设置中允许访问通讯录"; return
            }
            contacts = try await Task.detached {
                let keys = [CNContactIdentifierKey, CNContactPhoneNumbersKey] as [CNKeyDescriptor]
                    + [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
                let request = CNContactFetchRequest(keysToFetch: keys)
                request.unifyResults = true
                var fetched: [LocalContact] = []
                try CNContactStore().enumerateContacts(with: request) { contact, _ in
                    let name = CNContactFormatter.string(from: contact, style: .fullName) ?? "未命名联系人"
                    fetched.append(LocalContact(id: contact.identifier, name: name,
                        numbers: Array(Set(contact.phoneNumbers.map { $0.value.stringValue })).sorted()))
                }
                return fetched.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }.value
            resolvedContactNames = [:]
            contactMessage = contactPermission == .limited ? "当前仅允许访问部分联系人，可添加更多联系人或在系统设置改为完全访问" : nil
        } catch { contactMessage = "读取通讯录失败，请重试或在系统设置检查权限" }
    }
    @discardableResult
    func synchronizeEvents(eventId: String? = nil) async -> CallDTO? {
        if let eventId { return await resolveIncomingEvent(eventId) }
        guard !previewMode, let auth = credentials else { return nil }
        do {
            guard await refresh() else { return nil }
            var cursor = 0
            // Drain a bounded backlog with the server cursor; unconfirmed events stay pending.
            for _ in 0..<10 {
              let batch = try await api.get(CloudEventsResponse.self, path: "events?limit=100&after=\(cursor)", auth: auth)
              guard credentials?.identity == auth.identity else { return nil }
              for event in batch.events {
                if event.recordDeleted == true {
                    _ = try await api.post(CloudAcknowledgement.self, path: "events/\(CloudAPI.component(event.eventId))/ack", body: [String:String](), auth: auth)
                    continue
                }
                let matchingCall = calls.first {
                    $0.gatewayId == event.gatewayId && $0.callId == event.payload.callId
                        && $0.generation == event.payload.generation && $0.actualLineId == event.payload.actualLineId
                }
                // Only acknowledge call transitions after matching the authoritative history.
                if event.event.hasPrefix("call."), matchingCall == nil { continue }
                if event.event == "voicemail.received" {
                    await voicemail.waitForSync()
                    guard credentials?.identity == auth.identity else { return nil }
                    if !voicemail.messages.contains(where: { $0.gatewayId == event.gatewayId && $0.item.id == event.payload.itemId }) { continue }
                }
                if event.event.hasPrefix("sms."), !messages.contains(where: {
                    $0.gatewayId == event.gatewayId && $0.deliveryId == event.payload.deliveryId && $0.actualLineId == event.payload.actualLineId
                }) { continue }
                let pathId = event.eventId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))) ?? ""
                guard !pathId.isEmpty else { continue }
                _ = try await api.post(CloudAcknowledgement.self, path: "events/\(pathId)/ack", body: [String: String](), auth: auth)
              }
              guard batch.events.count == 100, batch.nextAfter > cursor else { break }
              cursor = batch.nextAfter
            }
            return nil
        } catch {
            if credentials?.identity == auth.identity { errorMessage = error.userFacingDescription }
            return nil
        }
    }
    private func resolveIncomingEvent(_ eventId: String) async -> CallDTO? {
        guard !previewMode, let auth = credentials, !eventId.isEmpty, eventId.utf8.count <= 128,
              let segment = eventId.addingPercentEncoding(withAllowedCharacters:
                .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))) else { return nil }
        do {
            // A foreground socket may already have acknowledged this event.
            // Read its exact retained identity; never guess from the latest call.
            let response = try await api.get(CloudEventResponse.self, path: "events/\(segment)", auth: auth)
            guard credentials?.identity == auth.identity, response.event.eventId == eventId,
                  response.event.event == "call.incoming", await refresh(),
                  credentials?.identity == auth.identity else { return nil }
            let event = response.event
            return calls.first {
                $0.gatewayId == event.gatewayId && $0.callId == event.payload.callId
                    && $0.generation == event.payload.generation && $0.actualLineId == event.payload.actualLineId
                    && ["incoming", "connecting", "active"].contains($0.state)
            }
        } catch {
            if !Task.isCancelled, credentials?.identity == auth.identity, (error as? CloudError)?.status != 404 {
                errorMessage = error.userFacingDescription
            }
            return nil
        }
    }
}

extension CloudStore {
    func signInNative(member: String, kind: NativeLoginKind, authorization: NativeLoginAuthorization) async {
        guard !busy, !previewMode else { return }
        busy = true; defer { busy = false }
        let previous = credentials
        do {
            let request = try LoginRequest.make(account: nil, member: member, device: nil, password: "", totp: "", rememberDevice: true)
            let challenge = try await api.post(NativeLoginChallenge.self, path: "session/native/options", body: NativeLoginRequest(login: request, kind: kind))
            let proof = try await authorization.perform(challenge, kind: kind, registration: false)
            let response = try await api.post(SessionCredentials.self, path: "session/native/verify", body: NativeLoginRequest(login: request, kind: kind, proof: proof))
            guard credentials?.identity == previous?.identity, challenge.owner.permits(response.session), request.permits(response.session),
                  !response.accessToken.isEmpty, !response.session.sessionId.isEmpty,
                  response.session.absoluteExpiresAt > Date().timeIntervalSince1970 * 1000,
                  response.refreshToken?.isEmpty == false else { await api.discardSession(response); throw CloudError.invalidResponse }
            // Use the same owner-scoped session/key coordinator as password login.
            do { try sessionCoordinator.acceptLogin(response) }
            catch { await api.discardSession(response); throw error }
            if let previous { await api.discardSession(previous) }
            await CloudRuntime.shared.registerTokens(); await synchronizeEvents()
        } catch NativeLoginFailure.cancelled { }
        catch { errorMessage = error.userFacingDescription }
    }
}
