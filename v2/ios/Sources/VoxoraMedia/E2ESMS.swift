import Foundation
import CryptoKit

public struct E2ESMSMetadata: Codable, Sendable {
    public let accountID,deviceID,gatewayID,lineID,deliveryID,direction,peer:String
    public let occurredAt:Int64
    public init(accountID:String,deviceID:String,gatewayID:String,lineID:String,deliveryID:String,direction:String,peer:String,occurredAt:Int64) {
        self.accountID=accountID;self.deviceID=deviceID;self.gatewayID=gatewayID;self.lineID=lineID;self.deliveryID=deliveryID;self.direction=direction;self.peer=peer;self.occurredAt=occurredAt
    }
    public var authenticatedData:Data {
        var result=Data()
        for value in ["voxora.sms.v1",accountID,deviceID,gatewayID,lineID,deliveryID,direction,peer,String(occurredAt)] {
            let bytes=Data(value.utf8);result.append(UInt8(truncatingIfNeeded:bytes.count>>8));result.append(UInt8(truncatingIfNeeded:bytes.count));result.append(bytes)
        }
        return result
    }
    public var bindingID:String {SHA256.hash(data:authenticatedData).map{String(format:"%02x",$0)}.joined()}
    func validate(now:Int64)throws {
        guard [accountID,deviceID,gatewayID,lineID,deliveryID].allSatisfy(E2EScope.validID),["incoming","outgoing"].contains(direction),
              !peer.isEmpty,peer.utf8.count<=256,occurredAt>=946684800000,occurredAt<=now+300000 else {throw E2EError.invalidContext}
    }
}

/// Encrypt the SMS once; independently wrap its random key for each enrolled
/// member. The ciphertext does not grow with message length times member count.
public struct E2ESMS: Codable, Sendable {
    public static let prefix="voxora-sms-e2ee-v1:"
    public let version:Int
    public let metadata:E2ESMSMetadata
    public let payload:Data
    public let recipients:[E2EMessage]
    public func encoded()throws -> String {
        let raw=try JSONEncoder().encode(self)
        guard raw.count<=45000 else {throw E2EError.invalidEnvelope}
        return Self.prefix+raw.base64EncodedString()
    }
    public static func decode(_ value:String)throws -> Self {
        guard value.hasPrefix(prefix),value.utf8.count<=60020,
              let bytes=Data(base64Encoded:String(value.dropFirst(prefix.count))),bytes.count<=45000 else {throw E2EError.invalidEnvelope}
        return try JSONDecoder().decode(Self.self,from:bytes)
    }
    @available(iOS 17,macOS 14,*)
    public static func seal(_ text:String,metadata:E2ESMSMetadata,records:[E2ETrustRecord],now:Int64)throws -> Self {
        try metadata.validate(now:now)
        let plain=Data(text.utf8)
        guard !plain.isEmpty,plain.count<=16384,!records.isEmpty,records.count<=16 else {throw E2EError.invalidEnvelope}
        let key=SymmetricKey(size:.bits256)
        var root=key.withUnsafeBytes{Data($0)}
        defer{root.resetBytes(in:root.startIndex..<root.endIndex)}
        let cipher=try AES.GCM.seal(plain,using:key,authenticating:metadata.authenticatedData)
        guard let payload=cipher.combined else {throw E2EError.invalidEnvelope}
        let recipients=try records.map { record in
            guard record.localRole == .gateway,record.scope.accountID.utf8.elementsEqual(metadata.accountID.utf8),
                  record.scope.deviceID.utf8.elementsEqual(metadata.deviceID.utf8),record.scope.gatewayID.utf8.elementsEqual(metadata.gatewayID.utf8) else {throw E2EError.untrustedPeer}
            return try E2EMessage.seal(root,record:record,purpose:.sms,line:metadata.lineID,operation:metadata.deliveryID,
                instance:metadata.bindingID,generation:1,expires:metadata.occurredAt+7*86400000,now:metadata.occurredAt)
        }
        return Self(version:1,metadata:metadata,payload:payload,recipients:recipients)
    }
    @available(iOS 17,macOS 14,*)
    public func open(record:E2ETrustRecord,expected:E2ESMSMetadata,now:Int64)throws -> String {
        try expected.validate(now:now)
        guard version==1,metadata.authenticatedData==expected.authenticatedData,payload.count>=29,payload.count<=16412,
              !recipients.isEmpty,recipients.count<=16,record.localRole == .client,
              let recipient=recipients.first(where:{$0.context.recipientKeyID==record.localKeyID&&$0.context.scope==record.scope}),
              recipient.context.expiresAt==metadata.occurredAt+7*86400000 else {throw E2EError.invalidEnvelope}
        // This is a read-only historical record. Authenticate the original
        // delivery time, rather than treating old history as a live command.
        var root=try recipient.open(record:record,purpose:.sms,line:metadata.lineID,operation:metadata.deliveryID,
            instance:metadata.bindingID,generation:1,now:metadata.occurredAt)
        defer{root.resetBytes(in:root.startIndex..<root.endIndex)}
        guard root.count==32 else {throw E2EError.invalidEnvelope}
        let plain=try AES.GCM.open(AES.GCM.SealedBox(combined:payload),using:SymmetricKey(data:root),authenticating:metadata.authenticatedData)
        guard let text=String(data:plain,encoding:.utf8),!text.isEmpty else {throw E2EError.invalidEnvelope}
        return text
    }
}
