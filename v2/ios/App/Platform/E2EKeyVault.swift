import Foundation
import CryptoKit
import Security
import AirSIMMedia

enum E2EKeyVault {
    private static let service="com.voxora.ios.e2ee-pins.v1"
    static func scope(owner:SessionOwner,gateway:String) throws -> E2EScope {
        try E2EScope(accountID:owner.accountId,principalID:owner.principalId,deviceID:owner.deviceId,gatewayID:gateway)
    }
    private static func query(_ scope:E2EScope,keyID:String?=nil) throws -> [String:Any] {
        let bytes=try JSONEncoder().encode([scope.accountID,scope.principalID,scope.deviceID,scope.gatewayID])
        let id=SHA256.hash(data:bytes).map {String(format:"%02x",$0)}.joined()
        if let keyID {guard keyID.utf8.count==64,keyID.utf8.allSatisfy({(48...57).contains($0)||(97...102).contains($0)}) else {throw E2EError.untrustedPeer}}
        var query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:id+(keyID.map{"."+$0} ?? "")]
        if Bundle.main.bundleIdentifier=="com.voxora.ios" {query[kSecAttrAccessGroup as String]=E2EPreviewKeychain.accessGroup}
        return query
    }
    static func load(owner:SessionOwner,gateway:String,keyID:String?=nil) throws -> E2ETrustRecord? {
        let scope=try scope(owner:owner,gateway:gateway)
        var query=try query(scope,keyID:keyID);query[kSecReturnData as String]=true;query[kSecMatchLimit as String]=kSecMatchLimitOne
        var value:CFTypeRef?;let status=SecItemCopyMatching(query as CFDictionary,&value)
        if status==errSecItemNotFound {
            if let keyID,let current=try load(owner:owner,gateway:gateway),current.localKeyID==keyID{return current}
            return nil
        }
        guard status==errSecSuccess,let bytes=value as? Data,bytes.count<=8192 else {throw SessionVault.VaultError.unavailable}
        let record=try JSONDecoder().decode(E2ETrustRecord.self,from:bytes)
        _ = try record.validate(expected:scope,role:.client)
        guard keyID==nil || record.localKeyID==keyID else {throw E2EError.untrustedPeer}
        return record
    }
    static func prepare(_ bytes:Data,owner:SessionOwner,gateways:[String]) throws -> E2ETrustRecord {
        guard bytes.count<=8192 else {throw E2EError.invalidEnvelope}
        let record=try JSONDecoder().decode(E2ETrustRecord.self,from:bytes)
        guard gateways.contains(where:{$0.utf8.elementsEqual(record.scope.gatewayID.utf8)}) else {throw E2EError.untrustedPeer}
        _ = try record.validate(expected:scope(owner:owner,gateway:record.scope.gatewayID),role:.client)
        if let previous=try load(owner:owner,gateway:record.scope.gatewayID) {
            guard record.epoch>=previous.epoch,
                  record.epoch>previous.epoch || (record.localKeyID==previous.localKeyID && record.peerKeyID==previous.peerKeyID) else {throw E2EError.untrustedPeer}
        }
        return record
    }
    static func save(_ record:E2ETrustRecord,owner:SessionOwner,gateways:[String]) throws {
        let data=try JSONEncoder().encode(record)
        _ = try prepare(data,owner:owner,gateways:gateways)
        if let previous=try load(owner:owner,gateway:record.scope.gatewayID) {try store(previous,keyID:previous.localKeyID)}
        try store(record,keyID:record.localKeyID)
        try store(record,keyID:nil)
    }
    private static func store(_ record:E2ETrustRecord,keyID:String?)throws {
        let data=try JSONEncoder().encode(record)
        let query=try query(record.scope,keyID:keyID)
        let values:[String:Any]=[kSecValueData as String:data,kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status=SecItemUpdate(query as CFDictionary,values as CFDictionary)
        if status==errSecItemNotFound {
            guard SecItemAdd(query.merging(values){_,new in new} as CFDictionary,nil)==errSecSuccess else {throw SessionVault.VaultError.unavailable}
        } else if status != errSecSuccess {throw SessionVault.VaultError.unavailable}
    }
    static func matchesDeletionOwner(accountID:String,principalID:String,deviceID:String,owner:SessionOwner) -> Bool {
        SessionOwner(accountId:accountID,principalId:principalID,deviceId:deviceID) == owner
    }
    static func eraseForDeletedAccount(_ owner: SessionOwner) throws {
        var lookup: [String: Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,
            kSecReturnAttributes as String:true,kSecReturnData as String:true,kSecMatchLimit as String:kSecMatchLimitAll]
        if Bundle.main.bundleIdentifier == "com.voxora.ios" { lookup[kSecAttrAccessGroup as String] = E2EPreviewKeychain.accessGroup }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary,&result)
        if status == errSecItemNotFound { return }
        guard status == errSecSuccess, let entries = result as? [[String:Any]] else { throw SessionVault.VaultError.unavailable }
        for entry in entries {
            guard let bytes = entry[kSecValueData as String] as? Data, bytes.count <= 8192,
                  let record = try? JSONDecoder().decode(E2ETrustRecord.self,from:bytes),
                  matchesDeletionOwner(accountID:record.scope.accountID,principalID:record.scope.principalID,deviceID:record.scope.deviceID,owner:owner),
                  let key = entry[kSecAttrAccount as String] as? String else { continue }
            let current = try query(record.scope), archived = try query(record.scope,keyID:record.localKeyID)
            let exact = [current,archived].first { $0[kSecAttrAccount as String] as? String == key }
            guard let exact else { throw SessionVault.VaultError.unavailable }
            let deleted = SecItemDelete(exact as CFDictionary)
            guard deleted == errSecSuccess || deleted == errSecItemNotFound else { throw SessionVault.VaultError.unavailable }
        }
    }
}
