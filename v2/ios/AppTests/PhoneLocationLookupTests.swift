import XCTest
import SwiftUI
import UIKit
@testable import VoxoraCloudV2

@MainActor final class PhoneLocationLookupTests: XCTestCase {
    private func auth(_ account:String) -> SessionCredentials {
        SessionCredentials(accessToken:String(repeating:"A",count:43),session:LoginSession(sessionId:UUID().uuidString,accountId:account,principalId:"member",deviceId:"iphone",absoluteExpiresAt:Date().addingTimeInterval(3600).timeIntervalSince1970*1000),localSessionId:UUID().uuidString)
    }
    private var reply: PhoneLookupReply {
        PhoneLookupReply(prefix:"1380013",found:true,location:PhoneLocation(province:"北京",city:"北京",carrier:"中国移动"),cachedAt:1)
    }
    func testOnlySevenDigitPrefixesCanBeSubmitted() {
        XCTAssertEqual(PhoneLocationLookup.prefix("+86 (138) 0013-8000"),"1380013")
        for input in ["10010","+12025550100","1380013","13800138000转2", "１３８００１３８０００"] { XCTAssertNil(PhoneLocationLookup.prefix(input)) }
    }
    func testLookupUsesPrefixOnlyAndReusesResultsForDifferentNumbersInTheSameBlock() async {
        let coordinator=CloudSessionCoordinator(),a=auth("tenant-a");coordinator.usePreview(a)
        var sent:[String]=[]
        let lookup=PhoneLocationLookup(api:CloudAPI(coordinator:coordinator),coordinator:coordinator,defaults:nil,query:{prefix,credentials in
            sent.append(prefix);XCTAssertEqual(credentials.owner,a.owner);return self.reply
        });lookup.bind(a)
        await lookup.load("+8613800138000");await lookup.load("13800139999")
        XCTAssertEqual(sent,["1380013"]);XCTAssertEqual(lookup.label("13800131234"),"北京 · 中国移动")
    }
    func testFirstVisibleLabelStartsLookupWithoutAnyCachedText() async throws {
        let coordinator = CloudSessionCoordinator(), a = auth("tenant-first-label")
        coordinator.usePreview(a)
        let requested = expectation(description: "visible empty label requests its prefix")
        var prefixes: [String] = []
        let lookup = PhoneLocationLookup(api: CloudAPI(coordinator: coordinator), coordinator: coordinator, defaults: nil,
            query: { prefix, credentials in
                XCTAssertEqual(credentials.owner, a.owner)
                prefixes.append(prefix); requested.fulfill(); return self.reply
            })
        lookup.bind(a)
        XCTAssertNil(lookup.label("13800138000"))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: PhoneLocationLabel(number: "13800138000").environment(\.phoneLookup, lookup))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        // Do not call load manually until the actual SwiftUI task has run.
        await fulfillment(of: [requested], timeout: 3)
        await lookup.load("13800138000")
        XCTAssertEqual(prefixes, ["1380013"])
        XCTAssertEqual(lookup.label("13800138000"), "北京 · 中国移动")
    }
    func testLateLookupCannotPopulateAReplacementAccount() async {
        let coordinator=CloudSessionCoordinator(),a=auth("tenant-a"),b=auth("tenant-b");coordinator.usePreview(a)
        let started=expectation(description:"prefix request started")
        var release:CheckedContinuation<PhoneLookupReply,Never>?
        let lookup=PhoneLocationLookup(api:CloudAPI(coordinator:coordinator),coordinator:coordinator,defaults:nil,query:{_,_ in
            await withCheckedContinuation { release=$0;started.fulfill() }
        });lookup.bind(a)
        let task=Task{await lookup.load("13800138000")}
        await fulfillment(of:[started],timeout:2)
        coordinator.usePreview(b);lookup.bind(b);release?.resume(returning:reply);await task.value
        XCTAssertNil(lookup.label("13800138000"));XCTAssertEqual(lookup.identity,b.identity)
    }
    func testOptionalLookupPreferenceBelongsToTheAccountMemberAndDevice() async throws {
        let suite="voxora-prefix-test-"+UUID().uuidString,defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let coordinator=CloudSessionCoordinator(),a=auth("tenant-a"),b=auth("tenant-b");var queries=0
        let lookup=PhoneLocationLookup(api:CloudAPI(coordinator:coordinator),coordinator:coordinator,defaults:defaults,query:{_,_ in queries+=1;return self.reply})
        coordinator.usePreview(a);lookup.bind(a);lookup.setEnabled(false);await lookup.load("13800138000");XCTAssertEqual(queries,0)
        coordinator.usePreview(b);lookup.bind(b);XCTAssertTrue(lookup.enabled)
        coordinator.usePreview(a);lookup.bind(a);XCTAssertFalse(lookup.enabled)
        lookup.bind(nil);XCTAssertFalse(lookup.enabled);XCTAssertNil(lookup.label("13800138000"))
    }
    func testUnavailableOrMismatchedRepliesDoNotInventALabel() async {
        let coordinator=CloudSessionCoordinator(),a=auth("tenant-a");coordinator.usePreview(a);var queries=0
        let lookup=PhoneLocationLookup(api:CloudAPI(coordinator:coordinator),coordinator:coordinator,defaults:nil,query:{_,_ in
            queries+=1;return PhoneLookupReply(prefix:"1390013",found:true,location:self.reply.location,cachedAt:1)
        });lookup.bind(a)
        await lookup.load("13800138000");await lookup.load("13800138000")
        XCTAssertNil(lookup.label("13800138000"));XCTAssertEqual(queries,1)
    }
}
