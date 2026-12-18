import Foundation
import CryptoKit
import Security

struct SignedReleaseCatalog: Codable, Sendable { let payload, signature: String }
struct SoftwareRelease: Codable, Equatable, Sendable {
    let platform, appId, architecture, version: String
    let build, minimumBuild: Int
    let revision, filename: String
    let bytes: Int
    let sha256: String
    let notes: [String]
}
private struct SoftwareReleaseCatalog: Decodable {
    let schema: Int
    let channel: String
    let publishedAt, expiresAt: Double
    let releases: [SoftwareRelease]
}
struct SoftwareUpdateResponse: Codable, Sendable {
    let state: String
    let currentBuild: Int
    let release: SoftwareRelease?
    let signedCatalog: SignedReleaseCatalog
    let downloadUrl, installManifestUrl: String?
    let downloadExpiresAt: Double?
}
struct SoftwareInstallRequest: Encodable, Sendable { let build: Int }
struct VerifiedSoftwareUpdate: Sendable {
    let state: String
    let release: SoftwareRelease?
    let installURL: URL?
    let expiresAt: Date?
}
enum SoftwareUpdateVerifier {
    private static func invalid() -> CloudError { .invalidResponse }
    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) == value.startIndex..<value.endIndex
    }
    private static func decode(_ value: String, maximum: Int) throws -> Data {
        guard value.count <= maximum * 2, matches(value, "^[A-Za-z0-9_-]+$") else { throw invalid() }
        let standard = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: standard + String(repeating: "=", count: (4 - standard.count % 4) % 4)),
              data.count <= maximum,
              data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "") == value else { throw invalid() }
        return data
    }
    private static func valid(_ item: SoftwareRelease) -> Bool {
        let identity: ([String], String, String)
        switch item.platform {
        case "ios": identity = (["com.starryxhs.airsim"], "arm64", ".ipa")
        case "android": identity = (["com.starryxhs.airsim", "com.voxora.gateway"], "universal", ".apk")
        case "u30air": identity = (["airsim-cloud-u30air-v2", "voxora-cloud-u30air-v2"], "linux-arm64", ".tar.gz")
        default: return false
        }
        return identity.0.contains(item.appId) && item.architecture == identity.1 &&
            item.build > 0 && item.build <= 2_147_483_647 && item.minimumBuild >= 0 && item.minimumBuild <= item.build &&
            item.bytes > 0 && item.bytes <= 1_073_741_824 &&
            matches(item.version, "^[0-9]{1,4}\\.[0-9]{1,4}\\.[0-9]{1,4}$") &&
            matches(item.revision, "^[a-f0-9]{40}$") && matches(item.sha256, "^[a-f0-9]{64}$") &&
            item.filename.count <= 128 && matches(item.filename, "^(?:AirSIM|Voxora)-[A-Za-z0-9][A-Za-z0-9._-]+$") &&
            !item.filename.contains("..") && item.filename.hasSuffix(identity.2) && item.notes.count <= 24 &&
            item.notes.allSatisfy { !$0.isEmpty && $0.count <= 500 &&
                $0.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t" } }
    }
    private static func download(_ value: String?, path: String, expires: Double, now: Date) throws -> URL {
        guard let value, let url = URL(string: value), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == CloudAPI.baseURL.host, parts.port == nil || parts.port == 443,
              parts.user == nil, parts.password == nil, parts.fragment == nil, parts.percentEncodedPath == path,
              let query = parts.queryItems, query.count == 2,
              query.filter({ $0.name == "expires" }).count == 1, query.filter({ $0.name == "sig" }).count == 1,
              let raw = query.first(where: { $0.name == "expires" })?.value,
              matches(raw, "^[1-9][0-9]{0,11}$"), let seconds = Double(raw), seconds * 1000 == expires,
              seconds > now.timeIntervalSince1970, seconds <= now.timeIntervalSince1970 + 3605,
              let signature = query.first(where: { $0.name == "sig" })?.value,
              matches(signature, "^[a-f0-9]{64}$") else { throw invalid() }
        return url
    }
    static func verify(_ response: SoftwareUpdateResponse, installedBuild: Int, now: Date = Date(),
                       publicKey: String = UpdateTrustKey.pem,
                       acceptRelease: (SoftwareRelease?) throws -> Void = { try SoftwareUpdateWatermark.shared.accept($0) }) throws -> VerifiedSoftwareUpdate {
        let payload = try decode(response.signedCatalog.payload, maximum: 48_000)
        let signature = try P256.Signing.ECDSASignature(derRepresentation: decode(response.signedCatalog.signature, maximum: 72))
        let key = try P256.Signing.PublicKey(pemRepresentation: publicKey)
        guard key.isValidSignature(signature, for: payload), installedBuild > 0, installedBuild <= 2_147_483_647,
              response.currentBuild == installedBuild else { throw invalid() }
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let catalog = try decoder.decode(SoftwareReleaseCatalog.self, from: payload)
        let time = now.timeIntervalSince1970 * 1000
        guard catalog.schema == 1, catalog.channel == "stable", catalog.publishedAt > 0,
              catalog.publishedAt <= time + 300_000, catalog.expiresAt > time, catalog.expiresAt > catalog.publishedAt,
              catalog.expiresAt - catalog.publishedAt <= 90 * 86_400_000,
              !catalog.releases.isEmpty, catalog.releases.count <= 3,
              Set(catalog.releases.map(\.platform)).count == catalog.releases.count,
              catalog.releases.allSatisfy(valid) else { throw invalid() }
        let latest = catalog.releases.first { $0.platform == "ios" }
        let expected = latest.map { installedBuild >= $0.build ? "up_to_date" :
            installedBuild < $0.minimumBuild ? "manual_required" : "update_available" } ?? "not_published"
        guard response.state == expected, response.release == latest else { throw invalid() }
        guard expected == "update_available", let latest else {
            guard response.downloadUrl == nil, response.installManifestUrl == nil, response.downloadExpiresAt == nil else { throw invalid() }
            try acceptRelease(latest)
            return VerifiedSoftwareUpdate(state: expected, release: latest, installURL: nil, expiresAt: nil)
        }
        guard let expires = response.downloadExpiresAt else { throw invalid() }
        let prefix = "/updates-v2/ios/\(latest.revision)/"
        _ = try download(response.downloadUrl, path: prefix + latest.filename, expires: expires, now: now)
        let manifest = try download(response.installManifestUrl, path: prefix + "manifest.plist", expires: expires, now: now)
        var install = URLComponents(); install.scheme = "itms-services"; install.host = ""
        install.queryItems = [URLQueryItem(name: "action", value: "download-manifest"), URLQueryItem(name: "url", value: manifest.absoluteString)]
        guard let url = install.url else { throw invalid() }
        try acceptRelease(latest)
        return VerifiedSoftwareUpdate(state: expected, release: latest, installURL: url, expiresAt: Date(timeIntervalSince1970: expires / 1000))
    }
}

// App-wide, retained across sign-out, and never included in device backups.
// Failure to read/write the watermark must fail closed before showing Install.
final class SoftwareUpdateWatermark: @unchecked Sendable {
    static let shared = SoftwareUpdateWatermark()
    private let lock = NSLock()
    private let service: String
    init(service: String = "com.starryxhs.airsim.v2.update-watermark") { self.service = service }
    private struct Record: Codable { let build: Int; let sha256, revision: String }
    func accept(_ release: SoftwareRelease?) throws {
        try lock.withLock {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service, kSecAttrAccount as String: "stable-ios"]
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne]) { _, new in new } as CFDictionary, &result)
            var previous: Record?
            if status == errSecSuccess {
                guard let data = result as? Data else { throw CloudError.invalidResponse }
                previous = try JSONDecoder().decode(Record.self, from: data)
            } else if status != errSecItemNotFound { throw SessionVault.VaultError.unavailable }
            guard let release else {
                if previous != nil { throw CloudError.invalidResponse }
                return
            }
            if let previous {
                guard release.build >= previous.build,
                      release.build != previous.build || (release.sha256 == previous.sha256 && release.revision == previous.revision)
                else { throw CloudError.invalidResponse }
                if release.build == previous.build { return }
            }
            let data = try JSONEncoder().encode(Record(build: release.build, sha256: release.sha256, revision: release.revision))
            let values: [String: Any] = [kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            let saved = SecItemUpdate(query as CFDictionary, values as CFDictionary)
            if saved == errSecItemNotFound {
                guard SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw SessionVault.VaultError.unavailable }
            } else if saved != errSecSuccess { throw SessionVault.VaultError.unavailable }
        }
    }
}
