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
    func testCodeNormalizationRejectsPunctuationUnicodeAndAmbiguousCharacters() {
        XCTAssertEqual(GatewayJoinCode.normalize(" ab3-d7k\n"),"AB3D7K")
        XCTAssertTrue(GatewayJoinCode.valid("ab3 d7k"))
        for value in ["ABC!234","ＡBC234","AB0D1K","ABC2345","中文AB34",""] { XCTAssertFalse(GatewayJoinCode.valid(value),value) }
    }
    func testPendingAndExpiredStatusesRemainDistinctFromOffline() throws {
        var g=gateway(); XCTAssertEqual(g.statusText,"离线")
        g.status="pending";g.joinExpiresAt=Date().timeIntervalSince1970*1000+60_000
        XCTAssertEqual(g.statusText,"待确认")
        g.joinExpiresAt=1;XCTAssertEqual(g.statusText,"加入码已过期")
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
        let result=await store.confirmGateway(code:"ab3 d7k")
        XCTAssertTrue(result)
        let data=try XCTUnwrap(body.withLock{$0})
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:String])
        XCTAssertEqual(json,["code":"AB3D7K"])
    }
}
