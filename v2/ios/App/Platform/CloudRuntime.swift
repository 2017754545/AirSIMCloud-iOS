import UIKit
import CryptoKit
@preconcurrency import UserNotifications
@preconcurrency import PushKit

@MainActor final class CloudRuntime {
    static let shared = CloudRuntime()
    let callKit = CloudCallKit()
    weak var store: CloudStore?
    var notificationToken: String?
    var voipToken: String?
    private init() {}
    func registerTokens() async {
        guard let store, !store.previewMode, let auth = store.credentials else { return }
        do {
            for (kind, token) in [("background", notificationToken), ("voip", voipToken)] {
                guard let token else { continue }
                let response = try await store.api.post(PushRegistration.self, path: "devices/push", body: [
                    "token_kind": kind, "environment": "sandbox", "token": token
                ], auth: auth)
                guard response.deviceId == auth.session.deviceId else { throw CloudError.invalidResponse }
            }
        } catch {
            if store.credentials?.identity == auth.identity {
                store.errorMessage = "通知注册未完成：\(error.localizedDescription)"
            }
        }
    }
    func incoming(eventId: String, completion: @escaping (Error?) -> Void) {
        let bytes = Array(SHA256.hash(data: Data(eventId.utf8)).prefix(16))
        let id = UUID(uuid: (bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],
            bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
        callKit.reportIncoming(id: id, name: "AirSIM 来电", completion: completion)
        Task {
            guard let store else { return }
            let call = await store.synchronizeEvents(eventId: eventId)
            if let call, ["incoming", "connecting", "active"].contains(call.state) { callKit.bindIncoming(call, to: id) }
            else { callKit.end(id, reason: .unanswered) }
        }
    }
}
private struct PushRegistration: Decodable, Sendable { let deviceId: String }

@MainActor final class CloudAppDelegate: NSObject, UIApplicationDelegate,
    @preconcurrency PKPushRegistryDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    private var pushRegistry: PKPushRegistry?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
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
        CloudRuntime.shared.store?.errorMessage = "无法注册系统通知，请检查网络与应用签名权限"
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
        guard type == .voIP, let eventId = payload.dictionaryPayload["event_id"] as? String,
              payload.dictionaryPayload["event"] as? String == "call.incoming", !eventId.isEmpty else {
            completion(); return
        }
        CloudRuntime.shared.incoming(eventId: eventId) { _ in completion() }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        Task { await CloudRuntime.shared.store?.synchronizeEvents() }
        completionHandler([.banner, .sound, .badge])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { await CloudRuntime.shared.store?.synchronizeEvents(); completionHandler() }
    }
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        Task {
            guard let store = CloudRuntime.shared.store, store.credentials != nil else { completionHandler(.noData); return }
            let previous = store.lastSync
            await store.synchronizeEvents()
            completionHandler(store.lastSync != previous ? .newData : .failed)
        }
    }
}
