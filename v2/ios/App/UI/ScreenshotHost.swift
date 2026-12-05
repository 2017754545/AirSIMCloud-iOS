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
        let line = LineDTO(lineId: "sim-1", slotIndex: 0, displayLabel: "����", carrierLabel: "�й��ƶ�", displayNumber: "139 **** 1001", callCapable: true, smsCapable: true)
        let gateway = GatewayDTO(gatewayId: "xiaomi", kind: "android", online: true, capabilities: ["call", "sms", "media"], lines: [line], displayName: "��ʾ����")
        store.gateways = [gateway]
        store.selectedCallLine = LineSelection(gateway: gateway, line: line)
        store.selectedSMSLine = store.selectedCallLine
        store.dialedNumber = "138****0000"
        store.contacts = [LocalContact(id: "contact", name: "��ͬѧ", numbers: ["138****0000"]),
            LocalContact(id: "contact-li", name: "��ͬѧ", numbers: ["139****0000"]),
            LocalContact(id: "contact-ai", name: "������ϵ", numbers: ["137****0000"])]
        let now = Date().timeIntervalSince1970 * 1000
        var demoCalls: [CallDTO] = []
        for index in 0..<4 {
            let offset: Double = Double(index) * 3600000.0
            let started: Double = now - offset - 180000.0
            let active: Double = started + 10000.0
            let ended: Double = started + 150000.0
            let peer: String = index.isMultiple(of: 2) ? "138****0000" : "139****0000"
            let reason: String? = index == 3 ? "missed" : nil
            let call = CallDTO(gatewayId: "xiaomi", callId: "demo-call-\(index)", generation: 1,
                actualLineId: "sim-1", state: "ended", peer: peer, startedAt: started,
                activeAt: active, endedAt: ended, terminalReason: reason)
            demoCalls.append(call)
        }
        store.calls = demoCalls
        store.messages = [
            SMSDTO(gatewayId: "xiaomi", deliveryId: "demo-sms-1", actualLineId: "sim-1", direction: "incoming", peer: "138****0000", body: "����Ļ��鰲��������ʮ�㣬�ص���ȷ�ϡ�", occurredAt: now - 180000),
            SMSDTO(gatewayId: "xiaomi", deliveryId: "demo-sms-2", actualLineId: "sim-1", direction: "outgoing", peer: "138****0000", body: "�յ��������������", occurredAt: now - 120000),
            SMSDTO(gatewayId: "xiaomi", deliveryId: "demo-sms-3", actualLineId: "sim-1", direction: "incoming", peer: "138****0000", body: "���鰲����ȷ�ϡ���ʾ��֤�룺4826�������ڽ���չʾ��", occurredAt: now - 60000),
            SMSDTO(gatewayId: "xiaomi", deliveryId: "demo-sms-4", actualLineId: "sim-1", direction: "incoming", peer: "139****0000", body: "��ĩһ��ȥ��չ���ɡ�", occurredAt: now - 3600000)
        ]
        store.sessionCoordinator.usePreview(SessionCredentials(accessToken: "ui-preview-no-network", session: LoginSession(sessionId: "preview", accountId: "demo-account", principalId: "��ʾ�û�", deviceId: "preview", absoluteExpiresAt: 1796236320000), localSessionId: UUID().uuidString))
        if page == "call" || page == "early" {
            store.calls[0].state = page == "early" ? "dialing" : "active"
            store.calls[0].activeAt = page == "call" ? Date().addingTimeInterval(-156).timeIntervalSince1970 * 1000 : nil
            store.calls[0].endedAt = nil
        }
        if page == "thread-history" || page == "messages-history" {
            store.messages = (1...40).map { index in
                SMSDTO(gatewayId: "xiaomi", deliveryId: "history-\(index)", actualLineId: "sim-1",
                    direction: index.isMultiple(of: 2) ? "outgoing" : "incoming", peer: "138****0000",
                    body: index == 17 ? "������֤�� 4826" : "��ʷ��Ϣ\(index)", occurredAt: 1796193120000 + Double(index) * 120000)
            }
        }
        switch page {
        case "unknown-call-detail": store.contacts = []
        case "delayed-dial": store.statusMessage = "�������ύ���ȴ�����ȷ��"
        case "dial-no-default": store.selectedCallLine = nil; store.tab = 1
        case "empty-home": store.calls = []
        case "empty-messages": store.messages = []
        case "empty-contacts": store.contacts = []
        case "empty-devices":
            store.gateways = []
            store.selectedCallLine = nil
            store.selectedSMSLine = nil
        case "error": store.errorMessage = "�ƶ������ݲ����ã��������������"
        default: break
        }
        store.tab = ["home": 0, "empty-home": 0, "dial": 1, "delayed-dial": 1, "dial-no-default": 1, "messages": 2, "messages-history": 2, "empty-messages": 2, "account": 3][page] ?? 0
        if page == "call" { store.audio.update(call: store.calls.first, auth: store.credentials, gateway: gateway) }
        return store
    }
    var body: some View {
        Group {
            if page == "notification-routing" {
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
                                Button("׷�Ӷ���") {
                                    let index = store.messages.count + 1
                                    store.messages.append(SMSDTO(gatewayId: "xiaomi", deliveryId: "history-\(index)",
                                        actualLineId: "sim-1", direction: "incoming", peer: "138****0000",
                                        body: "����Ϣ\(index)", occurredAt: (store.messages.last?.occurredAt ?? 0) + 120000))
                                }
                            }
                        }
                }
            }
            else if page == "compose" { NavigationStack { ComposeSMSView(store: store) } }
            else if page == "devices" || page == "empty-devices" { NavigationStack { DevicesView(store: store) } }
            else if page == "gateway" || page == "gateway-changing" {
                NavigationStack {
                    GatewayDetailView(store: store, gatewayID: "xiaomi")
                        .toolbar {
                            if page == "gateway-changing" {
                                Button("ģ������") {
                                    if let index = store.gateways.firstIndex(where: { $0.id == "xiaomi" }) { store.gateways[index].online = false }
                                }
                                Button("ģ���Ƴ�") { store.gateways = [] }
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
            else { CloudTabsView(store: store) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("capture.\(page)")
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
