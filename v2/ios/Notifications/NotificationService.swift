import UserNotifications
import AirSIMMedia
import CryptoKit

/// Until local decryption has authenticated the tenant, member and pinned peer,
/// a relay-supplied preview must never be rendered as trusted SMS content.
final class NotificationService: UNNotificationServiceExtension {
    private let finishLock=NSLock()
    private var completion: ((UNNotificationContent) -> Void)?
    private var safeContent: UNNotificationContent?
    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        guard let content=request.content.mutableCopy() as? UNMutableNotificationContent else { contentHandler(request.content);return }
        content.title="Voxora"
        content.subtitle=""
        content.body="收到一条新消息，请打开 Voxora 查看"
        content.attachments=[]
        content.categoryIdentifier="VOXORA_SMS"
        content.threadIdentifier="voxora-sms"
        finishLock.lock()
        completion=contentHandler;safeContent=content.copy() as? UNNotificationContent
        finishLock.unlock()
        do {
            let now=Date().timeIntervalSince1970*1000
            guard let owner=try E2EPreviewKeychain.owner(now:now),
                  let wire=content.userInfo["voxora_encrypted_sms"] as? String else {finish();return}
            let message=try E2ESMS.decode(wire),m=message.metadata
            let scope=try E2EScope(accountID:owner.accountID,principalID:owner.principalID,deviceID:owner.deviceID,gatewayID:m.gatewayID)
            guard let recipient=message.recipients.first(where:{$0.context.scope==scope}),
                  let record=try E2EPreviewKeychain.key(scope:scope,keyID:recipient.context.recipientKeyID) else {finish();return}
            let expected=E2ESMSMetadata(accountID:owner.accountID,deviceID:owner.deviceID,gatewayID:m.gatewayID,lineID:m.lineID,deliveryID:m.deliveryID,
                direction:m.direction,peer:m.peer,occurredAt:m.occurredAt)
            let text=try message.open(record:record,expected:expected,now:Int64(now))
            guard let current=try E2EPreviewKeychain.owner(now:Date().timeIntervalSince1970*1000),current.matches(owner) else {finish();return}
            let scopeData=try JSONEncoder().encode([owner.accountID,owner.principalID,owner.deviceID,m.gatewayID,m.lineID,m.peer])
            content.threadIdentifier="voxora-sms-"+SHA256.hash(data:scopeData).map{String(format:"%02x",$0)}.joined()
            content.subtitle=m.peer;content.body=String(text.prefix(500))
        }catch { /* Missing, expired or mismatched local trust keeps a generic notification. */ }
        finish(content)
    }
    override func serviceExtensionTimeWillExpire() { finish() }
    private func finish(_ decrypted:UNNotificationContent?=nil) {
        finishLock.lock()
        guard let completion,let safeContent else {finishLock.unlock();return}
        self.completion=nil;self.safeContent=nil
        finishLock.unlock()
        completion(decrypted ?? safeContent)
    }
}
