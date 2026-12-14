import UIKit
import CryptoKit
@preconcurrency import UserNotifications
@preconcurrency import PushKit

@MainActor final class CloudRuntime {
    static let shared = CloudRuntime()
    let callKit = CloudCallKit()
    weak var store: CloudStore? {
        didSet {
            if let store, let pendingNotification {
                self.pendingNotification = nil; store.queueNotification(pendingNotification)
                Task { store.processPendingNotification() }
            }
        }
    }
    private var pendingNotification: NotificationTarget?
    @discardableResult
    func openNotification(_ target: NotificationTarget) -> Bool {
        if let store { store.queueNotification(target) }
        else { pendingNotification = target }
        return true
    }
    var notificationToken: String?
    var voipToken: String?
    private var registering = false
    private var registrationPending = false
    private var registrationRetry: Task<Void, Never>?
    private var retryAttempt = 0
    private(set) var registrationMessage: String?
    private lazy var diagnosticCalls = DiagnosticCallPlayback(callKit: callKit, storeProvider: { [weak self] in self?.store })
    private init() {
        callKit.onDiagnosticControl = { [weak self] id, kind in await self?.diagnosticCalls.control(id, kind: kind) }
        callKit.onDiagnosticAudio = { [weak self] active in self?.diagnosticCalls.setAudioActive(active) }
        callKit.onDiagnosticReset = { [weak self] in self?.diagnosticCalls.cancelAll() }
    }
    func cancelDiagnostics() { diagnosticCalls.cancelAll(result: "real_call_started") }
    #if DEBUG
    static func makeForTesting() -> CloudRuntime { CloudRuntime() }
    #endif
    func registerTokens() async {
        registrationPending = true
        guard !registering else { return }
        registering = true
        defer { registering = false }
        // Token callbacks and a new login may arrive while an older request is
        // awaiting the network. Always drain the latest registration intent.
        while registrationPending {
            registrationPending = false
            await registerCurrentTokens()
        }
    }
    private func registerCurrentTokens() async {
        guard let store, !store.previewMode, let auth = store.credentials else { return }
        do {
            for (kind, token) in [("background", notificationToken), ("voip", voipToken)] {
                guard let token else { continue }
                guard self.store === store, store.credentials?.identity == auth.identity else { return }
                let response = try await store.api.post(PushRegistration.self, path: "devices/push",
                    body: PushRegistrationRequest(tokenKind: kind, environment: try PushApplication.environment(),
                        token: token, topic: try PushApplication.topic(kind: kind)), auth: auth)
                guard self.store === store, store.credentials?.identity == auth.identity else { return }
                guard response.deviceId == auth.session.deviceId else { throw CloudError.invalidResponse }
            }
            registrationRetry?.cancel(); registrationRetry = nil; retryAttempt = 0; registrationMessage = nil
        } catch {
            if store.credentials?.identity == auth.identity {
                registrationMessage = "通知注册暂未完成，恢复网络后会重试"
                guard retryAttempt < 6 else { return }
                registrationRetry?.cancel()
                let delay = min(30, 1 << retryAttempt)
                retryAttempt += 1
                registrationRetry = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    guard let self, self.store?.credentials?.identity == auth.identity else { return }
                    self.registrationRetry = nil
                    await self.registerTokens()
                }
            }
        }
    }
    // The secret arrives only over APNs, never in the registration response.
    // Echo it with the current login and current token so another installation
    // cannot enable SMS previews by submitting someone else's token.
    func confirmNotificationReceipt(_ userInfo: [AnyHashable: Any]) async -> Bool {
        guard userInfo["event"] as? String == "push.challenge" else { return false }
        guard let store, !store.previewMode, let auth = store.credentials,
              userInfo["account_id"] as? String == auth.session.accountId,
              userInfo["device_id"] as? String == auth.session.deviceId,
              let token = notificationToken,
              let proofId = userInfo["proof_id"] as? String, UUID(uuidString: proofId) != nil,
              let proof = userInfo["proof"] as? String, proof.utf8.count == 43,
              proof.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return true }
        do {
            _ = try await store.api.post(PushRegistration.self, path: "devices/push",
                body: PushReceiptConfirmation(environment: try PushApplication.environment(),
                    topic: try PushApplication.topic(kind: "background"), token: token, proofId: proofId, proof: proof), auth: auth)
        } catch {
            // Registration retries regenerate an expired receipt challenge.
            guard self.store === store, store.credentials?.identity == auth.identity else { return true }
            await registerTokens()
        }
        return true
    }
    static func callUUID(_ eventId: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(eventId.utf8)).prefix(16))
        return UUID(uuid: (bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],
            bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }
    func incomingDiagnostic(eventId: String, completion: @escaping (Error?) -> Void) {
        diagnosticCalls.receive(eventId: eventId, completion: completion)
    }
    func incoming(eventId: String, completion: @escaping (Error?) -> Void) {
        cancelDiagnostics()
        let id = Self.callUUID(eventId)
        callKit.reportIncoming(id: id, name: "Voxora 来电", completion: completion)
        Task {
            for _ in 0..<20 {
                if store?.credentials != nil { break }
                do { try await Task.sleep(for: .milliseconds(100)) } catch { callKit.end(id, reason: .failed); return }
            }
            guard let store, let owner = store.credentials?.identity else { callKit.end(id, reason: .failed); return }
            let call = await store.synchronizeEvents(eventId: eventId)
            if let call, call.isVoicemail { callKit.end(id, reason: .answeredElsewhere) }
            else if let call, ["incoming", "connecting", "active"].contains(call.state) {
                guard self.store === store, store.credentials?.identity == owner else { callKit.end(id, reason: .failed); return }
                callKit.bindIncoming(call, to: id, name: store.systemCallerName(call.peer))
                Task {
                    guard let name = await store.resolveSystemCallerName(call.peer),
                          self.store === store, store.credentials?.identity == owner else { return }
                    callKit.updateCallerName(id, peer: call.peer, name: name)
                }
                // Bind the system answer controls before draining historical events.
                await store.synchronizeEvents()
            }
            else { callKit.end(id, reason: .unanswered) }
        }
    }
}
private struct PushRegistration: Decodable, Sendable { let deviceId: String }
private struct PushRegistrationRequest: Encodable, Sendable {
    let tokenKind: String
    let environment: String
    let token: String
    let topic: String
    let diagnosticCalls = 1
}
private struct PushReceiptConfirmation: Encodable, Sendable {
    let tokenKind = "background"
    let environment: String
    let topic: String
    let diagnosticCalls = 1
    let token: String
    let proofId: String
    let proof: String
}

@MainActor final class CloudAppDelegate: NSObject, UIApplicationDelegate,
    @preconcurrency PKPushRegistryDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    private var pushRegistry: PKPushRegistry?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        TaskLiveActivity.clear()
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: "VOXORA_SMS", actions: [], intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: "收到一条新短信", options: []),
            UNNotificationCategory(identifier: "VOXORA_VOICEMAIL", actions: [], intentIdentifiers: [], hiddenPreviewsBodyPlaceholder: "收到新的语音留言", options: [])
        ])
        #if !targetEnvironment(simulator)
        // APNs tokens may change between launches; registration does not present the permission prompt.
        application.registerForRemoteNotifications()
        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        pushRegistry = registry
        #endif
        return true
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        CloudRuntime.shared.notificationToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        Task { await CloudRuntime.shared.registerTokens() }
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            application.registerForRemoteNotifications()
        }
    }
    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        CloudRuntime.shared.voipToken = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        Task { await CloudRuntime.shared.registerTokens() }
    }
    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        if type == .voIP { CloudRuntime.shared.voipToken = nil }
    }
    func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload,
                      for type: PKPushType, completion: @escaping () -> Void) {
        guard type == .voIP else { completion(); return }
        guard let eventId = payload.dictionaryPayload["event_id"] as? String, !eventId.isEmpty, eventId.utf8.count <= 128,
              let event = payload.dictionaryPayload["event"] as? String,
              ["call.incoming", "diagnostic.incoming"].contains(event) else {
            let id = UUID()
            CloudRuntime.shared.callKit.reportIncoming(id: id, name: "Voxora 来电") { _ in
                CloudRuntime.shared.callKit.end(id, reason: .failed); completion()
            }
            return
        }
        if event == "diagnostic.incoming" { CloudRuntime.shared.incomingDiagnostic(eventId: eventId) { _ in completion() } }
        else { CloudRuntime.shared.incoming(eventId: eventId) { _ in completion() } }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        Task { await CloudRuntime.shared.store?.synchronizeEvents() }
        if notification.request.content.userInfo["event"] as? String == "push.challenge" {
            Task { _ = await CloudRuntime.shared.confirmNotificationReceipt(notification.request.content.userInfo) }
            completionHandler([])
        } else { completionHandler([.banner, .sound, .badge]) }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let target = NotificationTarget(userInfo: response.notification.request.content.userInfo) {
            CloudRuntime.shared.openNotification(target)
        }
        // Accept the handoff immediately; authenticated content resolution continues in the app.
        completionHandler()
    }
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task {
            if await CloudRuntime.shared.confirmNotificationReceipt(userInfo) { completionHandler(.newData); return }
            guard let store = CloudRuntime.shared.store, store.credentials != nil else { completionHandler(.noData); return }
            let previous = store.lastSync
            await store.synchronizeEvents()
            await store.voicemail.waitForSync()
            completionHandler(store.lastSync != previous ? .newData : .failed)
        }
    }
}
