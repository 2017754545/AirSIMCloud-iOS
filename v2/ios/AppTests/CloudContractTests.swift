import XCTest
@testable import AirSIMCloudV2

final class CloudContractTests: XCTestCase {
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
