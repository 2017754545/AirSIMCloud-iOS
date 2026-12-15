import Foundation
import AirSIMMedia
import CryptoKit

@MainActor enum E2ESMSCodec {
    private static var login:String?
    private static var intents:[String:(digest:Data,wire:String,expires:Int64)]=[:]
    // The relay accepts an SMS intent envelope for at most 5 minutes measured on its own
    // clock. Keep a full minute of headroom so ordinary client/server clock skew can never
    // turn a normal send into HTTP 400 invalid_e2ee_envelope.
    private static let intentLifetime:Int64=240_000
    static var required:Bool {Bundle.main.object(forInfoDictionaryKey:"VoxoraDistribution") as? String == "testflight"}
    static func decode(_ value:SMSDTO,owner:SessionOwner) -> SMSDTO {
        var result=value
        do {
            guard value.body.hasPrefix(E2ESMS.prefix) else {
                if required {throw E2EError.invalidEnvelope};return value
            }
            guard value.occurredAt.isFinite,value.occurredAt.rounded()==value.occurredAt,
                  value.occurredAt>=946684800000,value.occurredAt<=4102444800000 else {throw E2EError.invalidContext}
            let sealed=try E2ESMS.decode(value.body)
            guard let recipient=sealed.recipients.first(where:{$0.context.scope.principalID.utf8.elementsEqual(owner.principalId.utf8)}),
                  let record=try E2EKeyVault.load(owner:owner,gateway:value.gatewayId,keyID:recipient.context.recipientKeyID) else {throw E2EError.untrustedPeer}
            let expected=E2ESMSMetadata(accountID:owner.accountId,deviceID:owner.deviceId,gatewayID:value.gatewayId,lineID:value.actualLineId,
                deliveryID:value.deliveryId,direction:value.direction,peer:value.peer,occurredAt:Int64(value.occurredAt))
            result.body=try sealed.open(record:record,expected:expected,now:Int64(Date().timeIntervalSince1970*1000))
        }catch {result.body="这条短信未能通过解密校验，请确认当前账号与设备密钥。"}
        return result
    }
    static func encode(_ text:String,peer:String,auth:SessionCredentials,gateway:String,line:String,command:String)throws -> String {
        guard required else {return text}
        guard let record=try E2EKeyVault.load(owner:auth.owner,gateway:gateway) else {throw E2EError.untrustedPeer}
        if login != auth.identity {intents.removeAll();login=auth.identity}
        let now=Int64(Date().timeIntervalSince1970*1000)
        intents=intents.filter{$0.value.expires>now}
        let digest=Data(SHA256.hash(data:try JSONEncoder().encode([gateway,line,peer,text])))
        if let existing=intents[command] {
            guard existing.digest==digest else {throw E2EError.invalidContext};return existing.wire
        }
        let plain=try JSONEncoder().encode(["peer":peer,"text":text])
        let wire=try E2EMessage.seal(plain,record:record,purpose:.sms,line:line,operation:command,instance:command,generation:1,expires:now+intentLifetime,now:now).encoded()
        if intents.count>=256 {throw E2EError.invalidContext}
        intents[command]=(digest,wire,now+intentLifetime);return wire
    }
}
