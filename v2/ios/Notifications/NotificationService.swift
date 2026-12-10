import UserNotifications

/// Until local decryption has authenticated the tenant, member and pinned peer,
/// a relay-supplied preview must never be rendered as trusted SMS content.
final class NotificationService: UNNotificationServiceExtension {
    private var completion: ((UNNotificationContent) -> Void)?
    private var safeContent: UNMutableNotificationContent?
    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let content=request.content.mutableCopy() as? UNMutableNotificationContent else { contentHandler(request.content);return }
        completion=contentHandler;safeContent=content
        content.title="Voxora"
        content.subtitle=""
        content.body="收到一条新消息，请打开 Voxora 查看"
        content.attachments=[]
        finish()
    }
    override func serviceExtensionTimeWillExpire() { finish() }
    private func finish() {
        guard let completion,let safeContent else { return }
        self.completion=nil;self.safeContent=nil;completion(safeContent)
    }
}
