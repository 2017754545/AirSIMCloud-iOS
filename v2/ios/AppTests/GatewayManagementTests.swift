import XCTest
import Synchronization
@testable import AirSIMCloudV2

@MainActor final class GatewayManagementTests: XCTestCase {
    private func gateway(_ id: String = "g") -> GatewayDTO {
        .init(gatewayId:id,kind:"android",online:false,capabilities:["call"],lines:[])
    }
    private func store(_ run: String, handler: @escaping SessionStubProtocol.Handler) throws -> CloudStore {
        SessionStubProtocol.install(run,handler:handler)
        let config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[SessionStubProtocol.self]; config.httpAdditionalHeaders=["x-airsim-unit-test":run]
        let coordinator=CloudSessionCoordinator(persist:{_ in},erase:{})
        let store=CloudStore(loadSession:false,sessionCoordinator:coordinator,configuration:config)
        try coordinator.acceptLogin(.init(accessToken:"a",session:.init(sessionId:"s",accountId:"a",principalId:"p",deviceId:"d",absoluteExpiresAt:Date().timeIntervalSince1970*1000+3_600_000),localSessionId:"login"))
        return store
    }
    func testGatewayPermissionIsIndependentOfPlatformMemberAdministrationAndRequiresMatchingSession() throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let store=try store(run){_ in XCTFail("permission check must not make a request");return .init(status:500,body:Data())}
        let manager=AccountManager()
        manager.profile = .init(accountId:"a",principalId:"p",role:.owner,displayName:"Unconfirmed administrator",sessionId:"s")
        if Bundle.main.object(forInfoDictionaryKey:"VoxoraDistribution") as? String == "testflight" {
            XCTAssertFalse(manager.canManageMembers(store))
        }
        for role in AccountRole.allCases {
            manager.profile = .init(accountId:"a",principalId:"p",role:role,displayName:"Fixture",sessionId:"s",platformAdministrator:false)
            XCTAssertEqual(manager.canManageGateways(store),role != .viewer)
            XCTAssertFalse(manager.canManageMembers(store))
        }
        manager.profile = .init(accountId:"a",principalId:"p",role:.owner,displayName:"Admin",sessionId:"s",platformAdministrator:true)
        XCTAssertTrue(manager.canManageMembers(store));XCTAssertTrue(manager.canManageGateways(store))
        manager.profile = .init(accountId:"a",principalId:"p",role:.operator,displayName:"Untrusted flag",sessionId:"s",platformAdministrator:true)
        XCTAssertFalse(manager.canManageMembers(store))
        XCTAssertEqual(manager.profile?.roleLabel,"普通用户")
        manager.profile = .init(accountId:"other",principalId:"p",role:.owner,displayName:"Other",sessionId:"s",platformAdministrator:true)
        XCTAssertFalse(manager.canManageMembers(store));XCTAssertFalse(manager.canManageGateways(store))
        manager.profile = .init(accountId:"a",principalId:"p",role:.owner,displayName:"Old session",sessionId:"old",platformAdministrator:true)
        XCTAssertFalse(manager.canManageMembers(store));XCTAssertFalse(manager.canManageGateways(store))
        try store.sessionCoordinator.acceptLogin(.init(accessToken:"unicode",session:.init(sessionId:"s",accountId:"scope-\u{00e9}",principalId:"p",deviceId:"d",absoluteExpiresAt:Date().timeIntervalSince1970*1000+3_600_000)))
        manager.profile = .init(accountId:"scope-e\u{0301}",principalId:"p",role:.owner,displayName:"Different bytes",sessionId:"s",platformAdministrator:true)
        XCTAssertFalse(manager.canManageMembers(store));XCTAssertFalse(manager.canManageGateways(store))
    }
    func testPasswordOnlyIndependentUserCredentialsDoNotRequireOrDisplayAnAuthenticatorURI() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let body=Mutex<Data?>(nil)
        let store=try store(run){request in
            if request.httpMethod == "POST" && request.url?.path == "/v2/members" {
                body.withLock{$0=SessionStubProtocol.body(request)}
                return .init(status:201,body:Data(#"{"principal_id":"tester05","username":"tester05","role":"operator","temporary_password":"fixture-password-only","verification":"password"}"#.utf8))
            }
            return .init(status:200,body:Data(#"{"members":[]}"#.utf8))
        }
        let manager=AccountManager();manager.profile = .init(accountId:"a",principalId:"p",role:.owner,displayName:"Admin",sessionId:"s",loginVerification:.password,platformAdministrator:true)
        let created=await manager.createMember(store,principal:"Tester05",name:"Fixture tester",role:.operator)
        XCTAssertTrue(created);XCTAssertEqual(manager.created?.username,"tester05");XCTAssertNil(manager.created?.totpUri)
        let data=try XCTUnwrap(body.withLock{$0});let json=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:String])
        XCTAssertEqual(json["credentials_format"],"password-v1");XCTAssertNil(json["account_id"])
        XCTAssertEqual(json["principal_id"],"tester05");XCTAssertEqual(json["username"],"tester05")
    }
    func testProfileReloadAfterTokenRotationRestoresPermissionsWithoutLosingOneTimeCredentials() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let responses=try ["s","s-rotated"].map { session in
            try JSONSerialization.data(withJSONObject:["account_id":"a","principal_id":"p","role":"owner","display_name":"Fixture administrator","session_id":session,"platform_administrator":true] as [String:Any])
        }
        let store=try store(run){request in
            let index=request.value(forHTTPHeaderField:"Authorization")=="Bearer rotated" ? 1 : 0
            return .init(status:200,body:responses[index])
        }
        let manager=AccountManager();await manager.loadProfile(store)
        XCTAssertTrue(manager.canManageMembers(store));XCTAssertTrue(manager.canManageGateways(store))
        manager.created = .init(principalId:"newtester",role:.operator,temporaryPassword:"fixture-one-time-password",username:"newtester",verification:.password)
        let old=try XCTUnwrap(store.credentials),now=Date().timeIntervalSince1970*1000
        let expiring=SessionCredentials(accessToken:old.accessToken,session:.init(sessionId:"s",accountId:"a",principalId:"p",deviceId:"d",absoluteExpiresAt:now+30_000),refreshToken:"refresh-old",refreshExpiresAt:now+86_400_000,refreshIdleExpiresAt:now+86_400_000,localSessionId:old.identity,verifiedAt:now)
        try store.sessionCoordinator.restore(expiring)
        store.sessionCoordinator.renew={_ in
            .init(accessToken:"rotated",session:.init(sessionId:"s-rotated",accountId:"a",principalId:"p",deviceId:"d",absoluteExpiresAt:now+3_600_000),refreshToken:"refresh-new",refreshExpiresAt:now+86_400_000,refreshIdleExpiresAt:now+86_400_000)
        }
        let rotated=try await store.sessionCoordinator.authorize(expiring)
        XCTAssertEqual(rotated.identity,old.identity)
        XCTAssertNotEqual(rotated.authorizationIdentity,old.authorizationIdentity)
        XCTAssertFalse(manager.canManageMembers(store));XCTAssertFalse(manager.canManageGateways(store))
        await manager.loadProfile(store)
        XCTAssertTrue(manager.canManageMembers(store));XCTAssertTrue(manager.canManageGateways(store))
        XCTAssertEqual(manager.created?.temporaryPassword,"fixture-one-time-password")
        try store.sessionCoordinator.acceptLogin(rotated)
        await manager.loadProfile(store)
        XCTAssertNil(manager.created,"A new logical login must clear one-time credentials")
    }
    func testCancelledProfileReloadDoesNotClearCurrentAuthorityOrOneTimeCredentials() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let store=try store(run){_ in XCTFail("Cancelled loading must not send a request");return .init(status:500,body:Data())}
        let manager=AccountManager()
        manager.profile = .init(accountId:"a",principalId:"p",role:.owner,displayName:"Fixture",sessionId:"s",platformAdministrator:true)
        manager.created = .init(principalId:"newtester",role:.operator,temporaryPassword:"fixture-one-time-password")
        let task=Task { await manager.loadProfile(store) };task.cancel();await task.value
        XCTAssertTrue(manager.canManageMembers(store));XCTAssertTrue(manager.canManageGateways(store))
        XCTAssertEqual(manager.created?.temporaryPassword,"fixture-one-time-password")
    }
    func testProfileReloadClearsAdministratorOnlyStateAfterAuthorityIsRemoved() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let isAdmin=Mutex(true)
        let responses=try [true,false].map { administrator in
            try JSONSerialization.data(withJSONObject:["account_id":"a","principal_id":"p","role":administrator ? "owner" : "operator","display_name":"Fixture","session_id":"s","platform_administrator":administrator] as [String:Any])
        }
        let store=try store(run){_ in
            let administrator=isAdmin.withLock{$0}
            return .init(status:200,body:responses[administrator ? 0 : 1])
        }
        let manager=AccountManager();await manager.loadProfile(store)
        manager.created = .init(principalId:"newtester",role:.operator,temporaryPassword:"fixture-one-time-password")
        isAdmin.withLock{$0=false};await manager.loadProfile(store)
        XCTAssertFalse(manager.canManageMembers(store));XCTAssertTrue(manager.canManageGateways(store))
        XCTAssertNil(manager.created)
    }
    func testSessionListDoesNotTreatIdleTimeAsRevocation() {
        let now = Date().timeIntervalSince1970 * 1000
        let session = AccountSession(sessionId:"s",principalId:"p",deviceId:"d",platform:"ios",deviceLabel:"Fixture",
            createdAt:now-86_400_000,lastSeenAt:now-43_200_000,absoluteExpiresAt:now+3_600_000,revokedAt:nil,current:true)
        XCTAssertTrue(session.valid(at:now))
        XCTAssertFalse(session.valid(at:now+3_600_001))
    }
    func testCodeNormalizationRejectsPunctuationUnicodeAndAmbiguousCharacters() {
        XCTAssertEqual(GatewayJoinCode.normalize(" 012-345\n"),"012345")
        XCTAssertTrue(GatewayJoinCode.valid("012 345"))
        for value in ["012!345","０12345","AB0D1K","0123456","中文1234",""] { XCTAssertFalse(GatewayJoinCode.valid(value),value) }
    }
    func testPendingAndExpiredStatusesRemainDistinctFromOffline() throws {
        var g=gateway(); XCTAssertEqual(g.statusText,"离线")
        g.status="pending";g.joinExpiresAt=Date().timeIntervalSince1970*1000+60_000
        XCTAssertEqual(g.statusText,"待确认")
        XCTAssertTrue(g.hasLiveJoinClaim())
        g.joinExpiresAt=1;XCTAssertEqual(g.statusText,"加入码已过期")
        XCTAssertFalse(g.hasLiveJoinClaim())
        g.joinExpiresAt=2_000;XCTAssertFalse(g.hasLiveJoinClaim(at:Date(timeIntervalSince1970:2)))
        let decoder=JSONDecoder();decoder.keyDecodingStrategy = .convertFromSnakeCase
        let old=try decoder.decode(GatewayDTO.self,from:Data(#"{"gateway_id":"g","kind":"android","online":false,"capabilities":[],"lines":[]}"#.utf8))
        XCTAssertNil(old.status);XCTAssertEqual(old.statusText,"离线")
    }
    func testInvalidCodeNeverSendsNetworkRequest() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let store=try store(run){_ in XCTFail("invalid code sent");return .init(status:500,body:Data())}
        let confirmed=await store.confirmGateway(code:"AB0D1K")
        XCTAssertFalse(confirmed);XCTAssertNotNil(store.gatewayManagementError)
    }
    func testRejectedRevokeRetainsGatewayAndDisplaysPermissionError() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let store=try store(run){request in
            XCTAssertEqual(request.httpMethod,"DELETE");XCTAssertEqual(request.url?.path,"/v2/gateways/g")
            return .init(status:403,body:Data(#"{"error":"permission_denied"}"#.utf8))
        }
        store.gateways=[gateway()]
        let removed=await store.removeGateway("g")
        XCTAssertFalse(removed);XCTAssertEqual(store.gateways.count,1)
        XCTAssertEqual(store.gatewayManagementError,"当前账号没有此操作权限")
    }
    func testSuccessfulRevokeStaysRemovedWhenSubsequentRefreshFails() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let store=try store(run){request in
            if request.httpMethod == "DELETE" {return .init(status:200,body:Data(#"{"gateway_id":"g","status":"revoked"}"#.utf8))}
            return .init(status:503,body:Data(#"{"error":"unavailable"}"#.utf8))
        }
        store.gateways=[gateway(),gateway("other")]
        let removed=await store.removeGateway("g")
        XCTAssertTrue(removed);XCTAssertEqual(store.gateways.map(\.id),["other"])
    }
    func testConfirmationUsesCanonicalCodeAndRefreshesOnlyAfterSuccess() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let body=Mutex<Data?>(nil)
        let store=try store(run){request in
            if request.url?.path == "/v2/gateways/confirm" {
                body.withLock{$0=SessionStubProtocol.body(request)}
                return .init(status:200,body:Data(#"{"gateway_id":"g","status":"offline"}"#.utf8))
            }
            let name=request.url?.lastPathComponent
            return .init(status:200,body:Data((name == "gateways" ? #"{"gateways":[]}"# : name == "recent" ? #"{"calls":[]}"# : #"{"messages":[]}"#).utf8))
        }
        let result=await store.confirmGateway(code:"012 345")
        XCTAssertTrue(result)
        let data=try XCTUnwrap(body.withLock{$0})
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:String])
        XCTAssertEqual(json,["code":"012345"])
    }
    func testManualConfirmationUsesOnlySelectedGatewayAndRetainsSuccessWhenRefreshFails() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let body=Mutex<Data?>(nil)
        let store=try store(run){request in
            if request.url?.path == "/v2/gateways/confirm" {
                body.withLock{$0=SessionStubProtocol.body(request)}
                return .init(status:200,body:Data(#"{"gateway_id":"g","status":"offline"}"#.utf8))
            }
            return .init(status:503,body:Data(#"{"error":"unavailable"}"#.utf8))
        }
        var pending=gateway();pending.status="pending";pending.joinExpiresAt=Date().timeIntervalSince1970*1000+60_000
        store.gateways=[pending,gateway("other")]
        let approved=await store.confirmPendingGateway("g")
        XCTAssertTrue(approved);XCTAssertEqual(store.gateways.first?.status,"offline");XCTAssertNil(store.gateways.first?.joinExpiresAt)
        let data=try XCTUnwrap(body.withLock{$0})
        XCTAssertEqual(try JSONSerialization.jsonObject(with:data) as? [String:String],["gateway_id":"g"])
    }
    func testExpiredOrUnknownPendingGatewayDoesNotSendManualApproval() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let store=try store(run){_ in XCTFail("unavailable gateway sent");return .init(status:500,body:Data())}
        var pending=gateway();pending.status="pending";pending.joinExpiresAt=1;store.gateways=[pending]
        let expired=await store.confirmPendingGateway("g"),unknown=await store.confirmPendingGateway("unknown")
        XCTAssertFalse(expired);XCTAssertFalse(unknown);XCTAssertEqual(store.gateways.first?.status,"pending")
    }
    func testWrongManualApprovalResponseCannotChangeSelectedGateway() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let store=try store(run){_ in .init(status:200,body:Data(#"{"gateway_id":"other","status":"offline"}"#.utf8))}
        var pending=gateway();pending.status="pending";pending.joinExpiresAt=Date().timeIntervalSince1970*1000+60_000;store.gateways=[pending]
        let approved=await store.confirmPendingGateway("g")
        XCTAssertFalse(approved);XCTAssertEqual(store.gateways.first?.status,"pending")
    }
}
