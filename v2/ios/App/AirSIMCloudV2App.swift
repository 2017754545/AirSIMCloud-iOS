import SwiftUI

@main struct VOXORACloudV2App: App {
    @UIApplicationDelegateAdaptor(CloudAppDelegate.self) private var appDelegate
    @State private var store: CloudStore
    @AppStorage("cloud-v2-theme") private var themeName = "system"
    @Environment(\.scenePhase) private var phase
    init() {
        #if DEBUG
        if let page = ProcessInfo.processInfo.environment["AIRSIM_UI_CAPTURE"] {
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
                if let page = ProcessInfo.processInfo.environment["AIRSIM_UI_CAPTURE"] { ScreenshotHost(page: page, store: store) }
                else { CloudRootView(store: store) }
                #else
                CloudRootView(store: store)
                #endif
            }
                .cloudAppearance(theme)
                .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
                .onContinueUserActivity("INStartCallIntent") { activity in
                    if let number = SystemDialRequest.number(from: activity) { store.receiveSystemDial(number) }
                }
                .onContinueUserActivity("INStartAudioCallIntent") { activity in
                    if let number = SystemDialRequest.number(from: activity) { store.receiveSystemDial(number) }
                }
                .onOpenURL { url in
                    if WidgetNavigation.isDeviceStatus(url) {
                        if store.credentials != nil { store.tab = 3; store.openDeviceStatus = true }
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
        if environment["XCTestConfigurationFilePath"] != nil && environment["AIRSIM_TEST_LAUNCH_PERMISSIONS"] != "1" { return }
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
            #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                Tab(value: 3, role: .prominent) { NavigationStack { AccountView(store: store) } } label: {
                    Label("我的", systemImage: "person.crop.circle")
                }
            } else {
                Tab("我的", systemImage: "person.crop.circle", value: 3) { NavigationStack { AccountView(store: store) } }
            }
            #else
            Tab("我的", systemImage: "person.crop.circle", value: 3) { NavigationStack { AccountView(store: store) } }
            #endif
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
            .background(p.background).navigationTitle(title)
            .toolbar(.visible, for: .navigationBar)
    }
}
// Shared native settings container for the secondary and tertiary account pages.
struct NativeSettingsPage<Content: View>: View {
    @Environment(\.palette) private var p
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        Form { content }
            .environment(\.nativeSettings, true)
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden).background(p.background)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
struct LoginView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @AppStorage("cloud-v2-member") private var member = ""
    @State private var password = ""
    @State private var totp = ""
    @State private var rememberDevice = false
    var body: some View {
        NativeSettingsPage(title: "Voxora") {
            Section {
                VStack(spacing: 16) {
                    VOXORABrandHeader()
                    Text("登录 Voxora").font(.title2.weight(.semibold))
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
            }.listRowBackground(Color.clear)
            Section {
                loginField("用户名", text: $member).textContentType(.username).accessibilityIdentifier("login.member")
                SecureField("密码", text: $password).textContentType(.password).accessibilityIdentifier("login.password")
                TextField("六位验证器代码", text: $totp).keyboardType(.numberPad).textContentType(.oneTimeCode).accessibilityIdentifier("login.totp")
            } footer: {
                if E2ESMSCodec.required {Text("请填写分配给你的完整测试登录名，格式为“账户/用户名”。")}
            }
            Section {
                Toggle("在此 iPhone 保持登录", isOn: $rememberDevice).accessibilityIdentifier("login.rememberDevice")
            } footer: {
                Text(rememberDevice ? "设备授权保存在此 iPhone 的钥匙串中，最近使用后 7 天、最多 30 天；安全操作仍需重新验证。" : "本次登录保存在此 iPhone 的钥匙串中，空闲 30 分钟或最多 12 小时后需要重新登录。")
            }
            Section { NavigationLink("连接与账号帮助") { HelpView() } }
        }.navigationBarTitleDisplayMode(.large).safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                Task { await store.signIn(member: member, password: password, totp: totp, rememberDevice: rememberDevice); password = ""; totp = "" }
            } label: { Text("登录").frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(store.busy || member.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty || totp.count != 6)
                .accessibilityIdentifier("login.submit").padding(.horizontal, 20).padding(.vertical, 12).background(.bar)
        }
    }
    private func loginField(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text, prompt: Text(title).foregroundColor(p.subtle)).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 52)
    }
}
