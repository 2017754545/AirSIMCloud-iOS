import XCTest
import CryptoKit
@testable import AirSIMCloudV2

@MainActor final class LegalDisclosureTests: XCTestCase {
    func testStatementsAreBundledAndReadableWithoutAnAccount() throws {
        let catalog = try XCTUnwrap(LegalCatalog.load())
        XCTAssertEqual(catalog.operator,"Hank ZHONG")
        for locale in [Locale(identifier:"zh-Hans"),Locale(identifier:"en-US")] {
            let documents = catalog.documents(locale:locale)
            XCTAssertEqual(Set(documents.map(\.id)),Set(["privacy","permissions","terms","licenses"]))
            XCTAssertTrue(documents.allSatisfy { !$0.sections.isEmpty && $0.sections.allSatisfy { !$0.paragraphs.isEmpty } })
        }
    }
    func testPrivacyManifestIsInTheActualApplicationBundle() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource:"PrivacyInfo",withExtension:"xcprivacy"))
        let value = try XCTUnwrap(PropertyListSerialization.propertyList(from:Data(contentsOf:url),format:nil) as? [String:Any])
        XCTAssertEqual(value["NSPrivacyTracking"] as? Bool,false)
        let reasons = try XCTUnwrap(value["NSPrivacyAccessedAPITypes"] as? [[String:Any]])
        XCTAssertEqual(Set(reasons.compactMap { $0["NSPrivacyAccessedAPIType"] as? String }),Set(["NSPrivacyAccessedAPICategoryUserDefaults","NSPrivacyAccessedAPICategoryFileTimestamp","NSPrivacyAccessedAPICategorySystemBootTime"]))
    }
    func testAccountDeletionReplyDecodesItsConfirmedOwnerThroughTheActualAPIKeyStrategy() throws {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let bytes = Data(#"{"deleted":true,"account_id":"tenant-a","principal_id":"member-a"}"#.utf8)
        let ack = try decoder.decode(AccountDeletionAcknowledgement.self,from:bytes)
        XCTAssertTrue(ack.deleted);XCTAssertEqual(ack.accountId,"tenant-a");XCTAssertEqual(ack.principalId,"member-a")
        XCTAssertTrue(ack.permits(SessionOwner(accountId:"tenant-a",principalId:"member-a",deviceId:"iphone")))
        XCTAssertFalse(ack.permits(SessionOwner(accountId:"tenant-b",principalId:"member-a",deviceId:"iphone")))
        let unicode = AccountDeletionAcknowledgement(deleted:true,accountId:"caf\u{00e9}",principalId:"member-a")
        XCTAssertFalse(unicode.permits(SessionOwner(accountId:"cafe\u{0301}",principalId:"member-a",deviceId:"iphone")))
        XCTAssertThrowsError(try decoder.decode(AccountDeletionAcknowledgement.self,from:Data(#"{"deleted":true}"#.utf8)))
    }
    func testEndpointKeyErasureMatchesOpaqueOwnerBytesWithoutUnicodeFolding() {
        let owner=SessionOwner(accountId:"caf\u{00e9}",principalId:"member",deviceId:"iphone")
        XCTAssertTrue(E2EKeyVault.matchesDeletionOwner(accountID:owner.accountId,principalID:owner.principalId,deviceID:owner.deviceId,owner:owner))
        XCTAssertFalse(E2EKeyVault.matchesDeletionOwner(accountID:"cafe\u{0301}",principalID:owner.principalId,deviceID:owner.deviceId,owner:owner))
        XCTAssertFalse(E2EKeyVault.matchesDeletionOwner(accountID:owner.accountId,principalID:"another-member",deviceID:owner.deviceId,owner:owner))
        XCTAssertFalse(E2EKeyVault.matchesDeletionOwner(accountID:owner.accountId,principalID:owner.principalId,deviceID:"another-device",owner:owner))
    }
    private func folder(_ root:URL,_ owner:SessionOwner) throws -> URL {
        let bytes = try JSONEncoder().encode([owner.accountId,owner.principalId,owner.deviceId])
        return root.appendingPathComponent(SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined(),isDirectory:true)
    }
    func testAccountErasurePreservesOtherOwnersRecordingAndVoicemailDirectories() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let a = SessionOwner(accountId:"delete-a",principalId:"person",deviceId:"iphone")
        let b = SessionOwner(accountId:"delete-b",principalId:"person",deviceId:"iphone")
        for owner in [a,b] {
            let directory = try folder(root,owner)
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            try Data([1]).write(to:directory.appendingPathComponent("private.txt"))
        }
        let recorder = CloudCallRecorder(directory:root);recorder.bind(owner:a)
        XCTAssertThrowsError(try recorder.eraseForDeletedAccount(b))
        try recorder.eraseForDeletedAccount(a)
        XCTAssertFalse(FileManager.default.fileExists(atPath:try folder(root,a).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath:try folder(root,b).appendingPathComponent("private.txt").path))
        let files = VoicemailFiles(root:root)
        try await files.eraseForDeletedAccount(a)
        XCTAssertTrue(FileManager.default.fileExists(atPath:try folder(root,b).appendingPathComponent("private.txt").path))
    }
}
