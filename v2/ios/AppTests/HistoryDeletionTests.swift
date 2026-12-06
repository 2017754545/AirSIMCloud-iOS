import XCTest
import Synchronization
@testable import AirSIMCloudV2

@MainActor final class HistoryDeletionTests: XCTestCase {
    private func login(_ token:String="a") -> SessionCredentials {
        .init(accessToken:token,session:.init(sessionId:token,accountId:"a",principalId:"p",deviceId:"d",absoluteExpiresAt:Date().timeIntervalSince1970*1000+3_600_000),localSessionId:token)
    }
    private func message(_ id:String,received:Double=1000,line:String="sim1") -> SMSDTO {
        .init(gatewayId:"g",deliveryId:id,actualLineId:line,direction:"incoming",peer:"13800000000",body:"演示短信",occurredAt:1000,receivedAt:received)
    }
    private func call(_ id:String,state:String="ended") -> CallDTO {
        .init(gatewayId:"g",callId:id,generation:2,actualLineId:"sim1",state:state,peer:"10010",startedAt:1000)
    }
    private func store(_ run:String,handler:@escaping SessionStubProtocol.Handler) throws -> CloudStore {
        SessionStubProtocol.install(run,handler:handler)
        let config=URLSessionConfiguration.ephemeral;config.protocolClasses=[SessionStubProtocol.self];config.httpAdditionalHeaders=["x-airsim-unit-test":run]
        let session=CloudSessionCoordinator(persist:{_ in},erase:{})
        let store=CloudStore(loadSession:false,sessionCoordinator:session,configuration:config)
        try session.acceptLogin(login());return store
    }
    func testDeleteThreadUsesNewestReceivedAnchorAndRemovesOnlyCapturedIDsAfterServerSuccess() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let body=Mutex<Data?>(nil)
        let store=try store(run) { request in
            XCTAssertEqual(request.url?.path,"/v2/history/delete");body.withLock{$0=SessionStubProtocol.body(request)}
            return .init(status:200,body:Data(#"{"deleted":true}"#.utf8))
        }
        let first=message("first",received:1000),last=message("last",received:2000),other=message("other",line:"sim2")
        store.messages=[first,last,other]
        let ok=await store.deleteHistory(threads:[first]);XCTAssertTrue(ok);XCTAssertEqual(store.messages.map(\.id),[other.id])
        let request=try XCTUnwrap(body.withLock{$0});let json=try XCTUnwrap(JSONSerialization.jsonObject(with:request) as? [String:Any])
        let threads=try XCTUnwrap(json["threads"] as? [[String:Any]])
        XCTAssertEqual(threads.first?["delivery_id"] as? String,"last")
        XCTAssertNil(json["account_id"]);XCTAssertFalse(store.deletingHistory)
    }
    func testRejectedDeleteKeepsMessageAndActiveCallDoesNotSendRequest() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let requests=Mutex(0)
        let store=try store(run) { _ in requests.withLock{$0+=1};return .init(status:503,body:Data(#"{"error":"unavailable"}"#.utf8)) }
        let sms=message("keep");store.messages=[sms]
        let deleted=await store.deleteHistory(messages:[sms]);XCTAssertFalse(deleted);XCTAssertEqual(store.messages,[sms])
        let active=call("active",state:"active");store.calls=[active]
        let removed=await store.deleteHistory(calls:[active]);XCTAssertFalse(removed);XCTAssertEqual(store.calls,[active]);XCTAssertEqual(requests.withLock{$0},1)
    }
    func testDeletedNotificationCannotReconstructItsRetainedBody() async throws {
        let run=UUID().uuidString;defer{SessionStubProtocol.remove(run)}
        let store=try store(run) { _ in XCTFail("unexpected network request");return .init(status:500,body:Data()) }
        let json=Data(#"{"event_id":"e","event":"sms.received","gateway_id":"g","sequence":2,"record_deleted":true,"payload":{"delivery_id":"m","actual_line_id":"sim1","body":"old","peer":"10010","direction":"incoming","occurred_at":1000}}"#.utf8)
        let d=JSONDecoder();d.keyDecodingStrategy = .convertFromSnakeCase
        let event=try d.decode(CloudEventDTO.self,from:json)
        await store.openNotificationContent(event,identity:try XCTUnwrap(store.credentials?.identity))
        XCTAssertTrue(store.messages.isEmpty);XCTAssertNil(store.openedMessage);XCTAssertNotNil(store.errorMessage)
    }
}
