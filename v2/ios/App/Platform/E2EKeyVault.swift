import Foundation
import CryptoKit
import Security
import AirSIMMedia

enum E2EKeyVault {
    private static let service="com.voxora.ios.e2ee-pins.v1"
    static func scope(owner:SessionOwner,gateway:String) throws -> E2EScope {
        try E2EScope(accountID:owner.accountId,principalID:owner.principalId,deviceID:owner.deviceId,gatewayID:gateway)
    }
    private static func query(_ scope:E2EScope) throws -> [String:Any] {
        let bytes=try JSONEncoder().encode([scope.accountID,scope.principalID,scope.deviceID,scope.gatewayID])
        let id=SHA256.hash(data:bytes).map {String(format:"%02x",$0)}.joined()
        return [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:id]
    }
    static func load(owner:SessionOwner,gateway:String) throws -> E2ETrustRecord? {
        let scope=try scope(owner:owner,gateway:gateway)
        var query=try query(scope);query[kSecReturnData as String]=true;query[kSecMatchLimit as String]=kSecMatchLimitOne
        var value:CFTypeRef?;let status=SecItemCopyMatching(query as CFDictionary,&value)
        if status==errSecItemNotFound {return nil}
        guard status==errSecSuccess,let bytes=value as? Data,bytes.count<=8192 else {throw SessionVault.VaultError.unavailable}
        let record=try JSONDecoder().decode(E2ETrustRecord.self,from:bytes)
        _ = try record.validate(expected:scope,role:.client)
        return record
    }
    static func prepare(_ bytes:Data,owner:SessionOwner,gateways:Set<String>) throws -> E2ETrustRecord {
        guard bytes.count<=8192 else {throw E2EError.invalidEnvelope}
        let record=try JSONDecoder().decode(E2ETrustRecord.self,from:bytes)
        guard gateways.contains(record.scope.gatewayID) else {throw E2EError.untrustedPeer}
        _ = try record.validate(expected:scope(owner:owner,gateway:record.scope.gatewayID),role:.client)
        if let previous=try load(owner:owner,gateway:record.scope.gatewayID) {
            guard record.epoch>=previous.epoch,
                  record.epoch>previous.epoch || (record.localKeyID==previous.localKeyID && record.peerKeyID==previous.peerKeyID) else {throw E2EError.untrustedPeer}
        }
        return record
    }
    static func save(_ record:E2ETrustRecord,owner:SessionOwner,gateways:Set<String>) throws {
        let data=try JSONEncoder().encode(record)
        _ = try prepare(data,owner:owner,gateways:gateways)
        let query=try query(record.scope)
        let values:[String:Any]=[kSecValueData as String:data,kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status=SecItemUpdate(query as CFDictionary,values as CFDictionary)
        if status==errSecItemNotFound {
            guard SecItemAdd(query.merging(values){_,new in new} as CFDictionary,nil)==errSecSuccess else {throw SessionVault.VaultError.unavailable}
        } else if status != errSecSuccess {throw SessionVault.VaultError.unavailable}
    }
}
