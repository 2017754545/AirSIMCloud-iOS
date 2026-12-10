import Foundation
import Security
import AirSIMMedia

enum SessionVault {
    private static let service = "com.starryxhs.airsim.v2.session"
    static func load() throws -> SessionCredentials? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "current",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw VaultError.unavailable }
        return try JSONDecoder().decode(SessionCredentials.self, from: data)
    }
    static func save(_ credentials: SessionCredentials) throws {
        let shared=Bundle.main.bundleIdentifier=="com.voxora.ios"
        if shared {
            let previous=try load()
            if previous?.owner != credentials.owner || credentials.refreshAttempted==true {try E2EPreviewKeychain.clearOwner()}
        }
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "current"]
        let values: [String: Any] = [kSecValueData as String: try JSONEncoder().encode(credentials),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw VaultError.unavailable }
        } else if status != errSecSuccess { throw VaultError.unavailable }
        if shared && credentials.refreshAttempted != true {
            // Failure leaves generic previews; never retain another account's
            // preview owner after a successful identity change.
            try? E2EPreviewKeychain.saveOwner(E2EPreviewOwner(accountID:credentials.session.accountId,
                principalID:credentials.session.principalId,deviceID:credentials.session.deviceId,
                loginID:credentials.identity,expiresAt:credentials.session.absoluteExpiresAt))
        }
    }
    static func clear() throws {
        if Bundle.main.bundleIdentifier=="com.voxora.ios" {try E2EPreviewKeychain.clearOwner()}
        let status = SecItemDelete([kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "current"] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.unavailable }
    }
    enum VaultError: LocalizedError {
        case unavailable
        var errorDescription: String? { "无法访问安全凭据，请解锁 iPhone 后重试" }
    }
}
