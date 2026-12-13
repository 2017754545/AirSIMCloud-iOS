#if DEBUG
import SwiftUI

// Deterministic, memory-only data for simulator screenshots. Excluded from Release.
struct ScreenshotHost: View {
    let page: String
    @Bindable var store: CloudStore
    init(page: String, store: CloudStore) {
        self.page = page
        self.store = store
    }
    @MainActor static func makeStore(for page: String) -> CloudStore {
        let store = CloudStore(loadSession: false)
        store.previewMode = true
        let line = LineDTO(lineId: "sim-1", slotIndex: 0, displayLabel: "主卡", carrierLabel: "中国移动", displayNumber: "138 0000 0000", callCapable: true, smsCapable: true)
        let gateway = GatewayDTO(gatewayId: "xiaomi", kind: "android", online: true, capabilities: ["call", "sms"], lines: [line])
        store.gateways = [gateway]
        if page == "gateway-pending" {
            store.gateways[0].online = false; store.gateways[0].status = "pending"
            store.gateways[0].joinExpiresAt = Date().timeIntervalSince1970 * 1000 + 300_000
        }
        store.selectedCallLine = LineSelection(gateway: gateway, line: line)
        store.selectedSMSLine = store.selectedCallLine
        store.dialedNumber = "13800000000"
        store.contacts = [LocalContact(id: "contact", name: "张伟", numbers: ["13800000000"]),
            LocalContact(id: "contact-li", name: "李娜", numbers: ["13900000000"]),
            LocalContact(id: "contact-ai", name: "艾琳", numbers: ["13700000000"])]
        store.calls = [CallDTO(gatewayId: "xiaomi", callId: "call", generation: 1, actualLineId: "sim-1", state: "ended", peer: "13800000000", startedAt: 1796193120000, activeAt: nil, endedAt: 1796193180000, terminalReason: nil)]
        store.messages = [SMSDTO(gatewayId: "xiaomi", deliveryId: "sms", actualLineId: "sim-1", direction: "incoming", peer: "13800000000", body: "在忙吗，晚点联系你", occurredAt: 1796193120000)]
        store.sessionCoordinator.usePreview(SessionCredentials(accessToken: "ui-preview-no-network", session: LoginSession(sessionId: "preview", accountId: "私人账号", principalId: "starryxhs", deviceId: "preview", absoluteExpiresAt: 1796236320000), localSessionId: UUID().uuidString))
        if page == "call" || page == "early" {
            store.calls[0].state = page == "early" ? "dialing" : "active"
            store.calls[0].activeAt = page == "call" ? Date().addingTimeInterval(-156).timeIntervalSince1970 * 1000 : nil
            store.calls[0].endedAt = nil
        }
        if page == "thread-history" || page == "messages-history" {
            store.messages = (1...40).map { index in
                SMSDTO(gatewayId: "xiaomi", deliveryId: "history-\(index)", actualLineId: "sim-1",
                    direction: index.isMultiple(of: 2) ? "outgoing" : "incoming", peer: "13800000000",
                    body: index == 17 ? "会议验证码 4826" : "历史消息\(index)", occurredAt: 1796193120000 + Double(index) * 120000)
            }
        }
        switch page {
        case "unknown-call-detail": store.contacts = []
        case "delayed-dial": store.statusMessage = "请求已提交，等待网关确认"
        case "dial-no-default": store.selectedCallLine = nil; store.tab = 1
        case "empty-home": store.calls = []
        case "empty-messages": store.messages = []
        case "empty-contacts": store.contacts = []
        case "empty-devices":
            store.gateways = []
            store.selectedCallLine = nil
            store.selectedSMSLine = nil
        case "error": store.errorMessage = "云端连接暂不可用，请检查网络后重试"
        default: break
        }
        store.tab = ["home": 0, "empty-home": 0, "dial": 1, "delayed-dial": 1, "dial-no-default": 1, "messages": 2, "messages-history": 2, "empty-messages": 2, "account": 3][page] ?? 0
        if ProcessInfo.processInfo.environment["VOXORA_STORE_PREVIEW"] == "1" {
            // Reserved NANP fiction range; never read personal devices or accounts.
            let number = "+1 202 555 0100"
            let demoLine = LineDTO(lineId:"sim-1",slotIndex:0,displayLabel:"演示线路",carrierLabel:"演示 SIM",displayNumber:number,callCapable:true,smsCapable:true)
            let demoGateway = GatewayDTO(gatewayId:"xiaomi",kind:"android",online:true,capabilities:["call","sms"],lines:[demoLine])
            store.gateways = [demoGateway]
            store.selectedCallLine = LineSelection(gateway:demoGateway,line:demoLine)
            store.selectedSMSLine = store.selectedCallLine
            store.dialedNumber = "+12025550100"
            store.contacts = [LocalContact(id:"contact",name:"Alex",numbers:["+12025550100"])]
            store.calls = [CallDTO(gatewayId:"xiaomi",callId:"call",generation:1,actualLineId:"sim-1",state:"ended",peer:"+12025550100",startedAt:1796193120000,activeAt:nil,endedAt:1796193180000,terminalReason:nil)]
            store.messages = [SMSDTO(gatewayId:"xiaomi",deliveryId:"sms",actualLineId:"sim-1",direction:"incoming",peer:"+12025550100",body:"下午三点见，稍后联系。",occurredAt:1796193120000)]
        }
        return store
    }
    var body: some View {
        Group {
            if page == "login" { NavigationStack { LoginView(store: store) } }
            else if page == "native-binding" {
                NativeEnrollmentVerificationView(kind: ProcessInfo.processInfo.environment["VOXORA_BINDING_KIND"] == "apple" ? .apple : .passkey,
                    username: "demouser") { _, _ in throw NativeLoginFailure.invalid }
            }
            else if page == "notification-routing" {
                CloudRootView(store: store).safeAreaInset(edge: .top) {
                    HStack {
                        ForEach(["sms", "call", "voicemail"], id: \.self) { kind in
                            Button(kind) { Task { await previewNotification(kind) } }.accessibilityIdentifier("notification.\(kind)")
                        }
                    }.font(.caption).frame(maxWidth: .infinity, minHeight: 32).background(.bar)
                }
            }
            else if page == "error" || page == "delayed-dial" || page == "dial-no-default" { CloudRootView(store: store) }
            else if page == "lines" { NavigationStack { LinePickerView(choices: store.callLines, selection: $store.selectedCallLine) } }
            else if page == "call" || page == "early" {
                ActiveCallView(store: store, initialCall: store.calls[0])
            }
            else if page == "interpretation" { NavigationStack { InterpretationView(audio: store.audio) } }
            else if page == "quality" { NavigationStack { CallQualityView(audio: store.audio) } }
            else if page == "recordings" { NavigationStack { RecordingsView(store: store) } }
            else if page == "thread" || page == "thread-history" {
                NavigationStack {
                    MessageThreadView(store: store, message: store.messages[0])
                        .toolbar {
                            if page == "thread-history" {
                                Button("追加短信") {
                                    let index = store.messages.count + 1
                                    store.messages.append(SMSDTO(gatewayId: "xiaomi", deliveryId: "history-\(index)",
                                        actualLineId: "sim-1", direction: "incoming", peer: "13800000000",
                                        body: "新消息\(index)", occurredAt: (store.messages.last?.occurredAt ?? 0) + 120000))
                                }
                            }
                        }
                }
            }
            else if page == "compose" { NavigationStack { ComposeSMSView(store: store) } }
            else if page == "devices" || page == "empty-devices" || page == "gateway-pending" { NavigationStack { DevicesView(store: store) } }
            else if page == "gateway" || page == "gateway-changing" {
                NavigationStack {
                    GatewayDetailView(store: store, gatewayID: "xiaomi")
                        .toolbar {
                            if page == "gateway-changing" {
                                Button("模拟离线") {
                                    if let index = store.gateways.firstIndex(where: { $0.id == "xiaomi" }) { store.gateways[index].online = false }
                                }
                                Button("模拟移除") { store.gateways = [] }
                            }
                        }
                }
            }
            else if page == "appearance" { NavigationStack { AppearanceView() } }
            else if page == "contacts" || page == "empty-contacts" { NavigationStack { ContactsView(store: store) } }
            else if page == "contact" { NavigationStack { ContactDetailView(store: store, contact: store.contacts[0]) } }
            else if page == "call-detail" || page == "unknown-call-detail" { NavigationStack { CallDetailView(store: store, call: store.calls[0]) } }
            else if page == "security" { NavigationStack { AccountSecurityView(store: store) } }
            else if page == "members" { NavigationStack { MembersView(store: store) } }
            else if page == "password" { NavigationStack { ChangePasswordView(store: store) } }
            else if page == "sessions" { NavigationStack { AccountSessionsView(store: store) } }
            else if page == "permissions" { NavigationStack { NotificationSettingsView() } }
            else if page == "help" { NavigationStack { HelpView() } }
            else if page == "connection" { NavigationStack { ConnectionView(store: store) } }
            else if page == "about" { NavigationStack { AboutView(store: store) } }
            else { CloudTabsView(store: store) }
        }.frame(width: captureDimension("VOXORA_CAPTURE_WIDTH", in: 280...1024),
                height: captureDimension("VOXORA_CAPTURE_HEIGHT", in: 320...1366))
            .accessibilityElement(children: .contain).accessibilityIdentifier("capture.\(page)")
    }
    private func captureDimension(_ key: String, in bounds: ClosedRange<Double>) -> CGFloat? {
        guard let raw = ProcessInfo.processInfo.environment[key], let value = Double(raw),
              value.isFinite, bounds.contains(value) else { return nil }
        return CGFloat(value)
    }
    private func previewNotification(_ kind: String) async {
        guard let identity = store.credentials?.identity else { return }
        let message = store.messages[0], call = store.calls[0]
        var payload = CloudEventDTO.Payload(callId: call.callId, generation: call.generation,
            actualLineId: kind == "sms" ? message.actualLineId : call.actualLineId, deliveryId: message.deliveryId)
        if kind == "voicemail" {
            await store.voicemail.waitForSync()
            let item = VoicemailItem(id: "12345678-1234-4123-8123-123456789abc", callId: call.callId,
                actualLineId: call.actualLineId, peer: call.peer, sha256: String(repeating: "a", count: 64),
                generation: call.generation, createdAt: Date().timeIntervalSince1970 * 1000, duration: 1, bytes: 16044, partial: false)
            store.voicemail.messages = [.init(gatewayId: call.gatewayId, item: item, receiptId: "capture", acknowledged: true)]
            payload.itemId = item.id
        }
        let event = CloudEventDTO(eventId: "capture", gatewayId: kind == "sms" ? message.gatewayId : call.gatewayId,
            event: kind == "sms" ? "sms.received" : (kind == "call" ? "call.ended" : "voicemail.received"), sequence: 1, payload: payload)
        await store.openNotificationContent(event, identity: identity)
    }
}
#endif
