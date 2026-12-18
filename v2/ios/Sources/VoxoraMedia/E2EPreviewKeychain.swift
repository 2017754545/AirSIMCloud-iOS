import Foundation
import CryptoKit
import Security

public struct E2EPreviewOwner:Codable,Sendable {
    public let accountID,principalID,deviceID,loginID:String
    public let expiresAt:Double
    public init(accountID:String,principalID:String,deviceID:String,loginID:String,expiresAt:Double){
        self.accountID=accountID;self.principalID=principalID;self.deviceID=deviceID;self.loginID=loginID;self.expiresAt=expiresAt
    }
    public func matches(_ other:Self)->Bool {
        zip([accountID,principalID,deviceID,loginID],[other.accountID,other.principalID,other.deviceID,other.loginID]).allSatisfy{$0.0.utf8.elementsEqual($0.1.utf8)}
    }
}

/// Shared only by the signed main app and notification extension. Widgets do
/// not receive this Keychain entitlement or access to message keys.
public enum E2EPreviewKeychain {
    public static let accessGroup="HWUA93HFW5.com.voxora.ios.shared"
    private static var ownerQuery:[String:Any] {[kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"com.voxora.ios.e2ee-preview-owner.v1",kSecAttrAccount as String:"current",kSecAttrAccessGroup as String:accessGroup]}
    public static func clearOwner()throws {
        let result=SecItemDelete(ownerQuery as CFDictionary)
        guard result==errSecSuccess || result==errSecItemNotFound else {throw E2EError.untrustedPeer}
    }
    public static func saveOwner(_ value:E2EPreviewOwner)throws {
        let data=try JSONEncoder().encode(value)
        let values:[String:Any]=[kSecValueData as String:data,kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let result=SecItemUpdate(ownerQuery as CFDictionary,values as CFDictionary)
        if result==errSecItemNotFound {
            guard SecItemAdd(ownerQuery.merging(values){_,new in new} as CFDictionary,nil)==errSecSuccess else {throw E2EError.untrustedPeer}
        }else if result != errSecSuccess {throw E2EError.untrustedPeer}
    }
    public static func owner(now:Double)throws -> E2EPreviewOwner? {
        guard let raw=try read(ownerQuery,limit:2048) else {return nil}
        let value=try JSONDecoder().decode(E2EPreviewOwner.self,from:raw)
        guard value.expiresAt.isFinite,value.expiresAt>now,[value.accountID,value.principalID,value.deviceID,value.loginID].allSatisfy(E2EScope.validID) else {return nil}
        return value
    }
    private static func read(_ supplied:[String:Any],limit:Int)throws -> Data? {
        var query=supplied;query[kSecReturnData as String]=true;query[kSecMatchLimit as String]=kSecMatchLimitOne
        var value:CFTypeRef?;let result=SecItemCopyMatching(query as CFDictionary,&value)
        if result==errSecItemNotFound {return nil}
        guard result==errSecSuccess,let data=value as? Data,data.count<=limit else {throw E2EError.untrustedPeer};return data
    }
    public static func key(scope:E2EScope,keyID:String)throws -> E2ETrustRecord? {
        guard keyID.utf8.count==64,keyID.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else {throw E2EError.untrustedPeer}
        let raw=try JSONEncoder().encode([scope.accountID,scope.principalID,scope.deviceID,scope.gatewayID])
        let id=SHA256.hash(data:raw).map{String(format:"%02x",$0)}.joined()
        var query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:"com.voxora.ios.e2ee-pins.v1",kSecAttrAccessGroup as String:accessGroup]
        query[kSecAttrAccount as String]=id+"."+keyID
        var bytes=try read(query,limit:8192)
        if bytes==nil {query[kSecAttrAccount as String]=id;bytes=try read(query,limit:8192)}
        guard let bytes else {return nil}
        let record=try JSONDecoder().decode(E2ETrustRecord.self,from:bytes)
        _ = try record.validate(expected:scope,role:.client)
        guard record.localKeyID==keyID else {throw E2EError.untrustedPeer};return record
    }
}
