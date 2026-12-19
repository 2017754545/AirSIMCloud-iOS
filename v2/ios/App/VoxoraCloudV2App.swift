import SwiftUI
import UIKit

@main struct VOXORACloudV2App: App {
    @UIApplicationDelegateAdaptor(CloudAppDelegate.self) private var appDelegate
    @State private var store: CloudStore
    @AppStorage("cloud-v2-theme") private var themeName = "system"
    @Environment(\.scenePhase) private var phase
    init() {
        #if DEBUG
        if let page = ProcessInfo.processInfo.environment["VOXORA_UI_CAPTURE"] {
            _store = State(initialValue: ScreenshotHost.makeStore(for: page))
            return
        }
        #endif
        _store = State(initialValue: CloudStore())
    }
    var body: some Scene {
        WindowGroup {
            let theme = CloudTheme.restored(themeName)
            Group {
                #if DEBUG
                if let page = ProcessInfo.processInfo.environment["VOXORA_UI_CAPTURE"] { ScreenshotHost(page: page, store: store) }
                else { CloudRootView(store: store) }
                #else
                CloudRootView(store: store)
                #endif
            }
                .environment(\.phoneLookup, store.phoneLocations)
                .cloudAppearance(theme)
                .dynamicTypeSize(.large)
                .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
                .onContinueUserActivity("INStartCallIntent") { activity in
                    if let number = SystemDialRequest.number(from: activity) { store.receiveSystemDial(number) }
                }
                .onContinueUserActivity("INStartAudioCallIntent") { activity in
                    if let number = SystemDialRequest.number(from: activity) { store.receiveSystemDial(number) }
                }
                .onOpenURL { url in
                    if let destination = WidgetNavigation.destination(url) {
                        if store.credentials != nil {
                            store.tab = destination == .messages ? 2 : 3
                            store.openDeviceStatus = destination == .devices
                            store.openVoicemailInbox = destination == .voicemail
                        }
                    } else { store.receiveDialURL(url) }
                }
                .task {
                    if themeName != theme.rawValue { themeName = theme.rawValue }
                    await requestLaunchPermissions()
                    if store.credentials != nil { await CloudRuntime.shared.registerTokens(); await store.synchronizeEvents() }
                }
                .onChange(of: phase) { _, value in
                    if value == .active {
                        Task { await requestLaunchPermissions(); await store.synchronizeEvents() }
                    }
                }
        }
    }
    private func requestLaunchPermissions() async {
        guard !store.previewMode else { return }
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["XCTestConfigurationFilePath"] != nil && environment["VOXORA_TEST_LAUNCH_PERMISSIONS"] != "1" { return }
        #endif
        await CloudLaunchPermissions.shared.requestIfNeeded()
    }
}
struct CloudRootView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Group {
            if store.credentials == nil { NavigationStack { LoginView(store: store) } }
            else {
                CloudTabsView(store: store)
            }
        }
        .foregroundStyle(p.text)
        .onChange(of: store.busy) { _, busy in
            if !busy && store.externalDial != nil { Task { await store.processExternalDial() } }
            if !busy { store.processPendingNotification() }
        }
        .task(id: "\(store.credentials?.session.sessionId ?? "")/\(phase == .active || store.presentedCall != nil || store.pendingDial != nil)") {
            if phase == .active || store.presentedCall != nil || store.pendingDial != nil { await store.observeEvents() }
        }
        .fullScreenCover(isPresented: Binding(get: { !store.callScreenHidden && (store.pendingDial != nil || store.presentedCall != nil) },
            set: { if !$0 { store.callScreenHidden = true } })) {
            ActiveCallView(store: store, initialCall: store.presentedCall, initialPending: store.pendingDial)
                .id(store.presentedCall?.id ?? store.pendingDial?.id.uuidString ?? "none")
        }
        .alert("Voxora", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("知道了", role: .cancel) { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .confirmationDialog(store.externalDialTitle, isPresented: $store.choosingExternalLine, titleVisibility: .visible) {
            ForEach(store.callLines) { route in
                Button("\(route.gateway.name) · SIM \(route.line.slotIndex + 1) · \(route.line.caption)") {
                    Task { await store.completeExternalDial(route: route) }
                }.disabled(!route.gateway.online)
            }
            Button("取消", role: .cancel) { store.cancelExternalDial() }
        }
        .overlay(alignment: .top) {
            if store.busy || store.notificationOpening { ProgressView().padding(12).background(p.card, in: Capsule()).accessibilityLabel(store.notificationOpening ? "正在打开通知" : "正在处理") }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if store.callScreenHidden && (store.presentedCall != nil || store.pendingDial != nil) {
                Button { store.callScreenHidden = false } label: {
                    Label("返回通话", systemImage: "phone.fill").frame(maxWidth: .infinity, minHeight: 44)
                }.background(.bar).accessibilityIdentifier("call.return")
            }
        }
    }
}
struct CloudTabsView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    var body: some View {
        TabView(selection: $store.tab) {
            Tab("通话", systemImage: "clock.fill", value: 0) { NavigationStack { HomeView(store: store) } }
            Tab("联系人", systemImage: "person.crop.circle.fill", value: 4) { NavigationStack { ContactsView(store: store) } }
            Tab("拨号键盘", systemImage: "circle.grid.3x3.fill", value: 1) { NavigationStack { DialView(store: store) } }
            Tab("消息", systemImage: "message.fill", value: 2) { NavigationStack { MessagesView(store: store) } }
            Tab("我的", systemImage: "person.crop.circle", value: 3) { NavigationStack { AccountView(store: store) } }
        }.nativeTabBehavior()

    }
}
struct CloudPage<Content: View>: View {
    @Environment(\.palette) private var p
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 20) { content }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity) }
            .scrollDismissesKeyboard(.interactively)
            .font(.body)
            .background { ClearGlassBackdrop() }.navigationTitle(title)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(.visible, for: .navigationBar)
    }
}
// Shared native settings container for the secondary and tertiary account pages.
struct NativeSettingsPage<Content: View>: View {
    @Environment(\.palette) private var p
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 16
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        GeometryReader { geometry in
            Form { content.listRowBackground(p.card.opacity(0.78)) }
                .contentMargins(.horizontal, geometry.size.width.isFinite ? min(max(0, geometry.size.width / 2), max(16, (geometry.size.width - 720) / 2)) : 0, for: .scrollContent)
        }
            .environment(\.nativeSettings, true)
            .font(.system(size: bodySize))
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden).background { ClearGlassBackdrop() }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
    }
}
