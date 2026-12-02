#if DEBUG
import SwiftUI

// Deterministic, memory-only data for simulator screenshots. Excluded from Release.
struct ScreenshotHost: View {
    let page: String
    @Bindable var store: CloudStore
    @AppStorage("cloud-v2-theme") private var theme = "system"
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
        store.selectedCallLine = LineSelection(gateway: gateway, line: line)
        store.selectedSMSLine = store.selectedCallLine
        store.dialedNumber = "13800000000"
        store.contacts = [LocalContact(id: "contact", name: "张伟", numbers: ["13800000000"])]
        store.calls = [CallDTO(gatewayId: "xiaomi", callId: "call", generation: 1, actualLineId: "sim-1", state: "ended", peer: "13800000000", startedAt: 1796193120000, activeAt: nil, endedAt: 1796193180000, terminalReason: nil)]
        store.messages = [SMSDTO(gatewayId: "xiaomi", deliveryId: "sms", actualLineId: "sim-1", direction: "incoming", peer: "13800000000", body: "在忙吗，晚点联系你", occurredAt: 1796193120000)]
        store.sessionCoordinator.usePreview(SessionCredentials(accessToken: "ui-preview-no-network", session: LoginSession(sessionId: "preview", accountId: "私人账号", principalId: "starryxhs", deviceId: "preview", absoluteExpiresAt: 1796236320000), localSessionId: UUID().uuidString))
        if page == "call" || page == "early" {
            store.calls[0].state = page == "early" ? "dialing" : "active"
            store.calls[0].activeAt = page == "call" ? Date().addingTimeInterval(-156).timeIntervalSince1970 * 1000 : nil
            store.calls[0].endedAt = nil
        }
        store.tab = ["home": 0, "dial": 1, "messages": 2, "account": 3][page] ?? 0
        return store
    }
    var body: some View {
        Group {
            if page == "lines" { NavigationStack { LinePickerView(choices: store.callLines, selection: $store.selectedCallLine) } }
            else if page == "call" || page == "early" {
                ActiveCallView(store: store, initialCall: store.calls[0])
            }
            else if page == "interpretation" { NavigationStack { InterpretationView(audio: store.audio) } }
            else if page == "quality" { NavigationStack { CallQualityView(audio: store.audio) } }
            else if page == "recordings" { NavigationStack { RecordingsView(recorder: store.audio.recorder) } }
            else if page == "thread" { NavigationStack { MessageThreadView(store: store, message: store.messages[0]) } }
            else if page == "compose" { NavigationStack { ComposeSMSView(store: store) } }
            else if page == "devices" { NavigationStack { DevicesView(store: store) } }
            else if page == "gateway" { NavigationStack { GatewayDetailView(gateway: store.gateways[0]) } }
            else if page == "appearance" { NavigationStack { AppearanceView() } }
            else if page == "contacts" { NavigationStack { ContactsView(store: store) } }
            else if page == "contact" { NavigationStack { ContactDetailView(store: store, contact: store.contacts[0]) } }
            else if page == "call-detail" { NavigationStack { CallDetailView(store: store, call: store.calls[0]) } }
            else if page == "security" { NavigationStack { AccountSecurityView(store: store) } }
            else if page == "members" { NavigationStack { MembersView(store: store) } }
            else if page == "password" { NavigationStack { ChangePasswordView(store: store) } }
            else if page == "sessions" { NavigationStack { AccountSessionsView(store: store) } }
            else if page == "permissions" { NavigationStack { NotificationSettingsView() } }
            else if page == "help" { NavigationStack { HelpView() } }
            else if page == "connection" { NavigationStack { ConnectionView(store: store) } }
            else if page == "about" { NavigationStack { AboutView() } }
            else if page == "desktop-lockscreen" { NavigationStack { LockScreenSettingsView(store: store) } }
            else if page == "widget" {
                NavigationStack {
                    CloudPage(title: "桌面小组件") {
                        CloudDialWidgetContent(theme: CloudTheme(rawValue: theme) ?? .system)
                            .padding(18).frame(width: 156, height: 156)
                            .background((CloudTheme(rawValue: theme) ?? .system).palette.card, in: RoundedRectangle(cornerRadius: 22))
                    }
                }
            }
            else if ["lock-screen", "lock-screen-incoming", "lock-screen-stale"].contains(page) {
                NavigationStack {
                    CloudPage(title: "锁屏通话") {
                        CloudCallActivityCard(state: .init(phase: page == "lock-screen-incoming" ? .incoming : .active,
                            displayName: "张伟", route: "Android 网关 · SIM 1", theme: theme,
                            activeAt: Date().addingTimeInterval(-156), verifiedAt: Date()), stale: page == "lock-screen-stale")
                            .background((CloudTheme(rawValue: theme) ?? .system).palette.card, in: RoundedRectangle(cornerRadius: 22))
                    }
                }
            }
            else { CloudTabsView(store: store) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("capture.\(page)")
    }
}
#endif
