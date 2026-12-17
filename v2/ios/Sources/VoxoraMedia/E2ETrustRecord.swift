import Foundation
import CryptoKit

/// Offline enrollment material. A relay response must never be imported through
/// this interface. Keep the private record in endpoint-local protected storage.
public struct E2ETrustRecord: Codable, Sendable {
    public let version: Int
    public let scope: E2EScope
    public let localRole: E2ERole
    public let privateKey, peerPublicKey: Data
    public let localKeyID, peerKeyID: String
    public let epoch: Int64

    public init(scope:E2EScope,localRole:E2ERole,privateKey:Data,peerPublicKey:Data,
                localKeyID:String,peerKeyID:String,epoch:Int64) throws {
        version=1;self.scope=scope;self.localRole=localRole;self.privateKey=privateKey;self.peerPublicKey=peerPublicKey
        self.localKeyID=localKeyID;self.peerKeyID=peerKeyID;self.epoch=epoch
        _ = try validate(expected:scope,role:localRole)
    }
    public func validate(expected:E2EScope,role:E2ERole) throws -> (P256.KeyAgreement.PrivateKey,PinnedE2EPeer) {
        guard version==1,scope==expected,localRole==role,epoch>0,epoch<=9_007_199_254_740_991,
              privateKey.count==32,localKeyID != peerKeyID else { throw E2EError.untrustedPeer }
        let local=try P256.KeyAgreement.PrivateKey(rawRepresentation:privateKey)
        guard E2EEnvelope.keyID(local.publicKey)==localKeyID else { throw E2EError.untrustedPeer }
        let peer=try PinnedE2EPeer(scope:scope,role:role.opposite,publicKey:peerPublicKey,independentlyVerifiedFingerprint:peerKeyID)
        return (local,peer)
    }
}

public struct E2EMessage: Codable, Sendable {
    public let context:E2EContext
    public let envelope:E2ESealedEnvelope
    public init(context:E2EContext,envelope:E2ESealedEnvelope) {self.context=context;self.envelope=envelope}
    public static let prefix="voxora-e2ee-v1:"
    public func encoded() throws -> String {
        let data=try JSONEncoder().encode(self)
        guard data.count<=49152 else {throw E2EError.invalidEnvelope}
        return Self.prefix+data.base64EncodedString()
    }
    public static func decode(_ value:String) throws -> Self {
        guard value.hasPrefix(prefix),value.utf8.count<=65550,
              let data=Data(base64Encoded:String(value.dropFirst(prefix.count))),data.count<=49152 else {throw E2EError.invalidEnvelope}
        return try JSONDecoder().decode(Self.self,from:data)
    }
    @available(iOS 17, macOS 14, *)
    public static func seal(_ plain:Data,record:E2ETrustRecord,purpose:E2EPurpose,line:String,
                            operation:String,instance:String,generation:Int64,expires:Int64,now:Int64) throws -> Self {
        let (key,peer)=try record.validate(expected:record.scope,role:record.localRole)
        let context=try E2EContext(scope:record.scope,purpose:purpose,senderRole:record.localRole,lineID:line,
            operationID:operation,instanceID:instance,generation:generation,senderKeyID:record.localKeyID,recipientKeyID:record.peerKeyID,expiresAt:expires)
        return try Self(context:context,envelope:E2EEnvelope.seal(plain,context:context,sender:key,recipient:peer,now:now))
    }
    @available(iOS 17, macOS 14, *)
    public func open(record:E2ETrustRecord,purpose:E2EPurpose,line:String,operation:String,instance:String,generation:Int64,now:Int64) throws -> Data {
        let (key,peer)=try record.validate(expected:context.scope,role:context.senderRole.opposite)
        guard context.purpose==purpose,context.lineID.utf8.elementsEqual(line.utf8),
              context.operationID.utf8.elementsEqual(operation.utf8),context.instanceID.utf8.elementsEqual(instance.utf8),
              context.generation==generation else {throw E2EError.invalidContext}
        return try E2EEnvelope.open(envelope,expectedContext:context,recipient:key,sender:peer,now:now)
    }
}
