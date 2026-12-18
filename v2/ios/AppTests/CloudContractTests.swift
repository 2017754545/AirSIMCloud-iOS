import XCTest
@testable import VoxoraCloudV2

final class CloudContractTests: XCTestCase {
    func testAuthorizationTaskIdentityDistinguishesByteDifferentServerSessions() {
        func auth(_ session:String) -> SessionCredentials {
            .init(accessToken:"fixture-token",session:.init(sessionId:session,accountId:"tenant",principalId:"user",deviceId:"iphone",absoluteExpiresAt:1_900_000_000_000),localSessionId:"same-logical-login")
        }
        let first=auth("session-" + String(UnicodeScalar(0x00e9)!))
        let second=auth("session-e" + String(UnicodeScalar(0x0301)!))
        XCTAssertEqual(first.identity,second.identity)
        XCTAssertNotEqual(first.authorizationIdentity,second.authorizationIdentity)
    }
    func testShortLoginAliasBindsCanonicalNameWithoutRenamingEncryptedIdentity() throws {
        let request = try LoginRequest.make(account: nil, member: "ZhongHX", device: nil,
            password: "fixture password", totp: "123456", rememberDevice: false)
        var session = LoginSession(sessionId: "s", accountId: "immutable-tenant", principalId: "immutable-member", deviceId: "iphone", absoluteExpiresAt: 1)
        XCTAssertFalse(request.permits(session))
        session.loginName = "zhonghx"; XCTAssertTrue(request.permits(session))
        session.loginName = "anotheruser"; XCTAssertFalse(request.permits(session))
        XCTAssertEqual(session.accountId, "immutable-tenant"); XCTAssertEqual(session.principalId, "immutable-member")
        for name in ["a/b", "ab", "user\n", "ｕｓｅｒ", "user name"] { XCTAssertFalse(AccountFormValidation.username(name)) }
    }
    func testQualifiedLoginChecksTenantAndPrincipalSeparately() throws {
        let request = try LoginRequest.make(account: nil, member: " tenant-a/owner-a ", device: "iphone-a",
            password: "fixture password", totp: "123456", rememberDevice: true)
        XCTAssertEqual(request.accountId, "tenant-a"); XCTAssertEqual(request.principalId, "owner-a"); XCTAssertNil(request.username)
        func session(_ account: String = "tenant-a", _ principal: String = "owner-a", _ device: String = "iphone-a") -> LoginSession {
            .init(sessionId: "session", accountId: account, principalId: principal, deviceId: device, absoluteExpiresAt: 1_900_000_000_000)
        }
        XCTAssertTrue(request.permits(session()))
        XCTAssertFalse(request.permits(session("tenant-b")))
        XCTAssertFalse(request.permits(session("tenant-a", "owner-b")))
        XCTAssertFalse(request.permits(session("tenant-a", "owner-a", "iphone-b")))
        XCTAssertFalse(request.permits(session("tenant-a", "tenant-a/owner-a")))
    }
    func testLoginKeepsLegacyAndExplicitIdentityBindings() throws {
        let legacy = try LoginRequest.make(account: nil, member: "owner-a", device: nil,
            password: "password", totp: "123456", rememberDevice: false)
        XCTAssertEqual(legacy.username, "owner-a"); XCTAssertNil(legacy.accountId)
        XCTAssertTrue(legacy.permits(.init(sessionId: "s", accountId: "configured-tenant", principalId: "owner-a", deviceId: "d", absoluteExpiresAt: 1)))
        let explicit = try LoginRequest.make(account: "tenant-a", member: "owner-a", device: nil,
            password: "password", totp: "123456", rememberDevice: false)
        XCTAssertNil(explicit.username); XCTAssertEqual(explicit.accountId, "tenant-a")
        for malformed in ["", "/owner-a", "tenant-a/", "tenant-a/owner-a/extra", "tenant-a/own\ner-a"] {
            XCTAssertThrowsError(try LoginRequest.make(account: nil, member: malformed, device: nil, password: "p", totp: "123456", rememberDevice: false))
        }
    }
    func testLoginIdentityDoesNotCollapseUnicodeTenantSpellings() throws {
        let request = try LoginRequest.make(account: nil, member: "caf\u{00e9}/owner", device: nil,
            password: "password", totp: "123456", rememberDevice: false)
        XCTAssertFalse(request.permits(.init(sessionId: "s", accountId: "cafe\u{0301}", principalId: "owner", deviceId: "d", absoluteExpiresAt: 1)))
    }
    func testGatewayNameAndCarrierLabelsUseReportedMetadata() throws {
        let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase
        let bytes = Data(#"{"gateway_id":"g","kind":"android","online":true,"capabilities":[],"lines":[],"display_name":"我的小米","last_seen_at":1234}"#.utf8)
        let gateway = try decoder.decode(GatewayDTO.self, from: bytes)
        XCTAssertEqual(gateway.name, "我的小米")
        XCTAssertEqual(gateway.lastSeenAt, 1234)
        let older = Data(#"{"gateway_id":"g","kind":"u30air","online":true,"capabilities":[],"lines":[]}"#.utf8)
        let linux=try decoder.decode(GatewayDTO.self, from: older)
        XCTAssertEqual(linux.name, "设备名称未上报")
        XCTAssertEqual(linux.deviceTypeName, "Linux 网关")
        XCTAssertEqual(gateway.deviceTypeName, "安卓网关")
        for (raw, expected) in [("CMCC", "中国移动"), ("China Unicom", "中国联通"), ("CTCC", "中国电信"), ("46015", "中国广电"), ("境外运营商", "境外运营商")] {
            XCTAssertEqual(CarrierNames.chinese(raw), expected)
        }
    }
    func testCloudEventContractDecodesSMSWithoutCallFieldsAndKeepsCursor() throws {
        let json = #"{"events":[{"event_id":"sms-101","gateway_id":"gateway-a","event":"sms.received","sequence":101,"payload":{"delivery_id":"delivery-1","actual_line_id":"sim-2"}}],"next_after":101}"#
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let batch = try decoder.decode(CloudEventsResponse.self, from: Data(json.utf8))
        XCTAssertEqual(batch.nextAfter, 101)
        XCTAssertEqual(batch.events.first?.payload.deliveryId, "delivery-1")
        XCTAssertNil(batch.events.first?.payload.callId)
    }

    func testDialAssociationRejectsSameNumberOnAnotherOperationGatewayGenerationOrSIM() {
        let operation = UUID()
        var record = call(id: operation.uuidString.lowercased(), line: "sim-2")
        XCTAssertTrue(record.matchesDial(command: operation, gateway: "gateway-a", line: "sim-2"))
        XCTAssertFalse(record.matchesDial(command: UUID(), gateway: "gateway-a", line: "sim-2"))
        XCTAssertFalse(record.matchesDial(command: operation, gateway: "gateway-b", line: "sim-2"))
        XCTAssertFalse(record.matchesDial(command: operation, gateway: "gateway-a", line: "sim-1"))
        record.generation = 2
        XCTAssertFalse(record.matchesDial(command: operation, gateway: "gateway-a", line: "sim-2"))
    }

    @MainActor func testCallbackUsesHistorySIMDespiteDifferentDialerSelection() {
        let store = CloudStore(loadSession: false)
        let first = line("sim-1", slot: 0)
        let second = line("sim-2", slot: 1)
        let gateway = GatewayDTO(gatewayId: "gateway-a", kind: "android", online: true, capabilities: ["call", "sms"], lines: [first, second])
        store.gateways = [gateway]
        store.selectedCallLine = LineSelection(gateway: gateway, line: first)
        XCTAssertEqual(store.callbackRoute(call(id: "historical", line: "sim-2"))?.line.id, "sim-2")
        XCTAssertEqual(store.selectedCallLine?.line.id, "sim-1")
    }

    @MainActor func testCallbackNeverBorrowsAnotherGateway() {
        let store = CloudStore(loadSession: false)
        let gateway = GatewayDTO(gatewayId: "gateway-b", kind: "android", online: true, capabilities: ["call"], lines: [line("sim-2", slot: 1)])
        store.gateways = [gateway]
        XCTAssertNil(store.callbackRoute(call(id: "historical", line: "sim-2")))
    }
    @MainActor func testCallbackDoesNotBorrowTheOnlyRemainingDifferentSIM() {
        let store = CloudStore(loadSession: false)
        store.gateways = [GatewayDTO(gatewayId: "gateway-a", kind: "android", online: true,
            capabilities: ["call"], lines: [line("sim-1", slot: 0)])]
        XCTAssertNil(store.callbackRoute(call(id: "historical", line: "sim-2")))
    }

    private func line(_ id: String, slot: Int) -> LineDTO {
        LineDTO(lineId: id, slotIndex: slot, displayLabel: "测试线路", carrierLabel: "", displayNumber: "", callCapable: true, smsCapable: true)
    }
    private func call(id: String, line: String) -> CallDTO {
        CallDTO(gatewayId: "gateway-a", callId: id, generation: 1, actualLineId: line, state: "dialing", peer: "10010", startedAt: 1, activeAt: nil, endedAt: nil, terminalReason: nil)
    }
}
