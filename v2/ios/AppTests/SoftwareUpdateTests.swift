import XCTest
import CryptoKit
import Security
@testable import AirSIMCloudV2

final class SoftwareUpdateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let key = P256.Signing.PrivateKey()
    private func release(platform: String = "ios", build: Int = 200138, minimum: Int = 1) -> SoftwareRelease {
        SoftwareRelease(platform: platform, appId: "com.starryxhs.airsim", architecture: platform == "ios" ? "arm64" : "universal",
            version: "2.0.0", build: build, minimumBuild: minimum, revision: String(repeating: "a", count: 40),
            filename: "AirSIM-\(platform)-\(build)" + (platform == "ios" ? ".ipa" : ".apk"), bytes: 1234,
            sha256: String(repeating: "b", count: 64), notes: ["改善通话界面", "保留账号与设置"])
    }
    private func envelope(_ items: [SoftwareRelease], published: Double? = nil, expiry: Double? = nil) throws -> SignedReleaseCatalog {
        struct Catalog: Encodable {
            let schema = 1, channel = "stable"
            let publishedAt, expiresAt: Double
            let releases: [SoftwareRelease]
        }
        let encoder = JSONEncoder(); encoder.keyEncodingStrategy = .convertToSnakeCase
        let payload = try encoder.encode(Catalog(publishedAt: published ?? now.timeIntervalSince1970 * 1000 - 1000,
            expiresAt: expiry ?? now.timeIntervalSince1970 * 1000 + 86_400_000, releases: items))
        func base64(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        return SignedReleaseCatalog(payload: base64(payload), signature: base64(try key.signature(for: payload).derRepresentation))
    }
    private func response(_ items: [SoftwareRelease]? = nil, installed: Int = 200137, state: String = "update_available",
                          published: Double? = nil, expiry: Double? = nil, host: String = "https://" + CloudAPI.baseURL.host!,
                          seconds: Int = 1_800_003_600) throws -> SoftwareUpdateResponse {
        let items = items ?? [release()], latest = items.first { $0.platform == "ios" }
        let prefix = "\(host)/updates-v2/ios/\(String(repeating: "a", count: 40))/"
        let query = "?expires=\(seconds)&sig=\(String(repeating: "c", count: 64))"
        return SoftwareUpdateResponse(state: state, currentBuild: installed, release: latest,
            signedCatalog: try envelope(items, published: published, expiry: expiry),
            downloadUrl: state == "update_available" ? prefix + latest!.filename + query : nil,
            installManifestUrl: state == "update_available" ? prefix + "manifest.plist" + query : nil,
            downloadExpiresAt: state == "update_available" ? Double(seconds) * 1000 : nil)
    }
    private func verify(_ value: SoftwareUpdateResponse, build: Int = 200137) throws -> VerifiedSoftwareUpdate {
        try SoftwareUpdateVerifier.verify(value, installedBuild: build, now: now, publicKey: key.publicKey.pemRepresentation, acceptRelease: { _ in })
    }
    func testSignedUpdateUsesSystemInstallerAndPreservesTheExactPackageIdentity() throws {
        let result = try verify(response())
        XCTAssertEqual(result.state, "update_available"); XCTAssertEqual(result.release?.build, 200138)
        let parts = try XCTUnwrap(URLComponents(url: XCTUnwrap(result.installURL), resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "itms-services")
        XCTAssertEqual(parts.queryItems?.first(where: { $0.name == "action" })?.value, "download-manifest")
        XCTAssertTrue(parts.queryItems?.first(where: { $0.name == "url" })?.value?.contains("/updates-v2/ios/" + String(repeating: "a", count: 40) + "/manifest.plist?expires=") == true)
    }
    func testWrongSigningKeyAndModifiedPayloadCannotBecomeInstallableUpdates() throws {
        let valid = try response()
        XCTAssertThrowsError(try SoftwareUpdateVerifier.verify(valid, installedBuild: 200137, now: now,
            publicKey: P256.Signing.PrivateKey().publicKey.pemRepresentation))
        let tampered = SoftwareUpdateResponse(state: valid.state, currentBuild: valid.currentBuild, release: valid.release,
            signedCatalog: SignedReleaseCatalog(payload: String(valid.signedCatalog.payload.dropLast()) + "A", signature: valid.signedCatalog.signature),
            downloadUrl: valid.downloadUrl, installManifestUrl: valid.installManifestUrl, downloadExpiresAt: valid.downloadExpiresAt)
        XCTAssertThrowsError(try verify(tampered))
        let substituted = SoftwareUpdateResponse(state: valid.state, currentBuild: valid.currentBuild, release: release(build: 200139),
            signedCatalog: valid.signedCatalog, downloadUrl: valid.downloadUrl, installManifestUrl: valid.installManifestUrl, downloadExpiresAt: valid.downloadExpiresAt)
        XCTAssertThrowsError(try verify(substituted))
    }
    func testDownloadsCannotEscapeTheTrustedOriginRevisionOrTicketExpiry() throws {
        for host in ["http://airsim.bg5ipl.top", "https://attacker.invalid", "https://user@airsim.bg5ipl.top", "https://airsim.bg5ipl.top:444"] {
            XCTAssertThrowsError(try verify(response(host: host)))
        }
        for expiry in [1_800_000_000, 1_800_003_606] { XCTAssertThrowsError(try verify(response(seconds: expiry))) }
        let valid = try response()
        for manifest in [valid.installManifestUrl! + "&other=1", valid.installManifestUrl! + "#hidden",
            valid.installManifestUrl!.replacingOccurrences(of: "/ios/", with: "/android/")] {
            XCTAssertThrowsError(try verify(SoftwareUpdateResponse(state: valid.state, currentBuild: valid.currentBuild,
                release: valid.release, signedCatalog: valid.signedCatalog, downloadUrl: valid.downloadUrl,
                installManifestUrl: manifest, downloadExpiresAt: valid.downloadExpiresAt)))
        }
    }
    func testCurrentNewerUnsupportedAndMinimumBuildStatesCannotSupplyInstallLinks() throws {
        for installed in [200138, 200139] {
            let result = try verify(response(installed: installed, state: "up_to_date"), build: installed)
            XCTAssertNil(result.installURL)
        }
        XCTAssertNil(try verify(response([release(minimum: 200138)], state: "manual_required")).installURL)
        XCTAssertEqual(try verify(response([release(platform: "android")], state: "not_published")).state, "not_published")
        XCTAssertThrowsError(try verify(response(state: "up_to_date")), "An unsigned status cannot hide a newer signed release")
        XCTAssertThrowsError(try verify(response(), build: 200136), "A response for another installed build must be rejected")
    }
    func testStaleFutureAndDuplicateCatalogsAreRejectedEvenWithValidSignatures() throws {
        let time = now.timeIntervalSince1970 * 1000
        XCTAssertThrowsError(try verify(response(expiry: time)))
        XCTAssertThrowsError(try verify(response(published: time + 300_001)))
        XCTAssertThrowsError(try verify(response(expiry: time + 91 * 86_400_000)))
        XCTAssertThrowsError(try verify(response([release(), release()])))
    }
    func testBundledTrustKeyIsAP256PublicKeyAndNotAPrivateKey() throws {
        XCTAssertTrue(UpdateTrustKey.pem.contains("BEGIN PUBLIC KEY"))
        XCTAssertFalse(UpdateTrustKey.pem.contains("PRIVATE"))
        XCTAssertEqual(try P256.Signing.PublicKey(pemRepresentation: UpdateTrustKey.pem).x963Representation.count, 65)
    }
    func testPreviouslySeenSignedReleaseCannotBeReplayedAcrossWatermarkReloads() throws {
        let service = "com.starryxhs.airsim.tests.update-watermark." + UUID().uuidString
        defer { SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary) }
        let watermark = SoftwareUpdateWatermark(service: service)
        let newer = try response([release(build: 200139)])
        _ = try SoftwareUpdateVerifier.verify(newer, installedBuild: 200137, now: now,
            publicKey: key.publicKey.pemRepresentation, acceptRelease: watermark.accept)
        let reloaded = SoftwareUpdateWatermark(service: service)
        XCTAssertThrowsError(try SoftwareUpdateVerifier.verify(response(), installedBuild: 200137, now: now,
            publicKey: key.publicKey.pemRepresentation, acceptRelease: reloaded.accept))
        _ = try SoftwareUpdateVerifier.verify(newer, installedBuild: 200137, now: now,
            publicKey: key.publicKey.pemRepresentation, acceptRelease: reloaded.accept)
        XCTAssertThrowsError(try reloaded.accept(nil))
    }
}
