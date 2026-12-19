#if DEBUG
import SwiftUI
import Foundation

// Deterministic, memory-only data for simulator screenshots. Excluded from Release.
private final class ScreenshotBlockedNetwork: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}
struct ScreenshotHost: View {
    let page: String
    @Bindable var store: CloudStore
    @State private var account: AccountManager
    init(page: String, store: CloudStore) {
        self.page = page
        self.store = store
        let model = AccountManager()
        Self.fillAccount(model, store: store)
        _account = State(initialValue: model)
    }
    @MainActor static func fillAccount(_ model: AccountManager, store: CloudStore) {
        guard let auth = store.credentials else { model.profile = nil; model.members = []; model.sessions = []; return }
        let now = Date().timeIntervalSince1970 * 1000
        let ordinary = ProcessInfo.processInfo.environment["VOXORA_UI_CAPTURE"]?.hasSuffix("-user") == true
        model.profile = .init(accountId: auth.session.accountId, principalId: auth.session.principalId,
            role: ordinary ? .operator : .owner, displayName: ordinary ? "演示用户" : "演示管理员", sessionId: auth.session.sessionId,
            username: ordinary ? "demouser" : "demoadmin", loginVerification: .password, platformAdministrator: !ordinary)
        model.members = ordinary ? [] : [
            .init(principalId: "demo-administrator", role: .owner, status: .active, displayName: "演示管理员", createdAt: now, username: "demoadmin", platformAdministrator: true),
            .init(principalId: "demo-independent-user", role: .operator, status: .active, displayName: "演示测试员", createdAt: now, username: "demotester", platformAdministrator: false)
        ]
        model.sessions = [.init(sessionId: auth.session.sessionId, principalId: auth.session.principalId,
            deviceId: auth.session.deviceId, platform: "ios", deviceLabel: "演示 iPhone", createdAt: now,
            lastSeenAt: now, absoluteExpiresAt: now + 3_600_000, revokedAt: nil, current: true)]
    }
    @MainActor static func makeStore(for page: String) -> CloudStore {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScreenshotBlockedNetwork.self]
        let store = CloudStore(loadSession: false, configuration: configuration)
        store.previewMode = true
        let line = LineDTO(lineId: "sim-1", slotIndex: 0, displayLabel: "主卡", carrierLabel: "中国移动", displayNumber: "138 0000 0000", callCapable: true, smsCapable: true)
        let gateway = GatewayDTO(gatewayId: "xiaomi", kind: "android", online: true, capabilities: ["call", "sms"], lines: [line])
        store.gateways = [gateway]
        if page == "battery-devices" {
            let now = Date().timeIntervalSince1970 * 1000
            let values: [(String, String, String, GatewayBatteryDTO?)] = [
                ("xiaomi", "android", "演示安卓网关", .init(state: "current", percent: 68, charging: true, observedAt: now, receivedAt: now)),
                ("linux", "u30air", "演示 Linux 网关", .init(state: "current", percent: 42, charging: false, observedAt: now, receivedAt: now)),
                ("unknown", "android", "未知电量网关", .init(state: "unknown")),
                ("stale", "u30air", "过期电量网关", .init(state: "stale", percent: 100)),
                ("unreported", "android", "未上报电量网关", nil)
            ]
            store.gateways = values.map { id, kind, name, battery in
                GatewayDTO(gatewayId: id, kind: kind, online: true, capabilities: [], lines: [], displayName: name, battery: battery)
            }
        }
        if page == "gateway-pending" || page == "gateway-pending-user" {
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
        store.sessionCoordinator.usePreview(SessionCredentials(accessToken: "ui-preview-no-network", session: LoginSession(sessionId: "preview", accountId: "demo-tenant", principalId: "demo-admin", deviceId: "preview", absoluteExpiresAt: Date().timeIntervalSince1970 * 1000 + 3_600_000, loginName: "demoadmin"), localSessionId: UUID().uuidString))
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
        // Bind the synthetic account first: the real owner-change barrier must
        // clear every old transcript, including data inserted by a preview.
        if page == "interpretation" || page == "interpretation-conversation" {
            let interpreter = store.audio.interpreter
            interpreter.enqueue("Could you confirm the meeting time?", remote: true)
            if let phrase = interpreter.remotePhrase { interpreter.translated("可以确认一下会议时间吗？", phrase: phrase) }
            interpreter.translateTyped("下午三点，我们线上见。")
            if let phrase = interpreter.localPhrase { interpreter.translated("Three in the afternoon. See you online.", phrase: phrase) }
        } else if page == "interpretation-error" {
            store.audio.interpreter.enqueue("Could you repeat that?", remote: true)
            if let phrase = store.audio.interpreter.remotePhrase { store.audio.interpreter.failed(phrase) }
        } else if page == "interpretation-pending" {
            store.audio.interpreter.enqueue("Let me check the details.", remote: true)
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
            else if page == "interpretation" || page.hasPrefix("interpretation-") {
                NavigationStack { InterpretationView(audio: store.audio, automaticallyStart: false) }
            }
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
            else if page == "pairing" { QRPairingSheet(store: store) }
            else if page == "legacy-join" { JoinGatewaySheet(store: store) }
            else if page == "devices" || page == "battery-devices" || page == "empty-devices" || page == "gateway-pending" || page == "gateway-pending-user" { NavigationStack { DevicesView(store: store) } }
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
            else if page == "security" || page == "security-user" { NavigationStack { AccountSecurityView(store: store, model: account) } }
            else if page == "members" { NavigationStack { MembersView(store: store, model: account) } }
            else if page == "member" { NavigationStack { MemberDetailView(store: store, member: account.members[1], model: account) } }
            else if page == "username" { NavigationStack { ChangeUsernameView(store: store) } }
            else if page == "delete-account" { NavigationStack { DeleteAccountView(store: store) } }
            else if page == "login-methods" || page == "login-methods-linked" {
                NavigationStack { NativeLoginSettingsView(store: store, initialPolicy: .init(passkey: true, apple: true,
                    passkeyRegistered: page == "login-methods-linked", appleRegistered: page == "login-methods-linked")) }
            }
            else if page == "password" { NavigationStack { ChangePasswordView(store: store) } }
            else if page == "sessions" { NavigationStack { AccountSessionsView(store: store, model: account) } }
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
