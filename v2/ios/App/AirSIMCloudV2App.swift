import SwiftUI

@main struct AirSIMCloudV2App: App {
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
        .task(id: "\(store.credentials?.session.sessionId ?? "")/\(phase == .active || store.presentedCall != nil || store.pendingDial != nil)") {
            if phase == .active || store.presentedCall != nil || store.pendingDial != nil { await store.observeEvents() }
        }
        .fullScreenCover(isPresented: Binding(get: { store.pendingDial != nil || store.presentedCall != nil },
            set: { if !$0 { store.presentedCall = nil } })) {
            if let call = store.presentedCall { ActiveCallView(store: store, initialCall: call) }
            else if let pending = store.pendingDial { PendingDialView(store: store, pending: pending) }
        }
        .alert("AirSIM", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("知道了", role: .cancel) { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .overlay(alignment: .top) {
            if store.busy { ProgressView().padding(12).background(p.card, in: Capsule()).accessibilityLabel("正在处理") }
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
        CloudPage(title: "AirSIM") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "phone.connection.fill").font(.system(size: 23, weight: .regular)).foregroundStyle(p.tint)
                        .frame(width: 48, height: 48).background(p.card, in: RoundedRectangle(cornerRadius: 14))
                    Text("你的电话，随身连接").font(.title2.weight(.semibold))
                }
                Text("通过私人云端，使用你的号码通话和收发短信").font(.subheadline).foregroundStyle(p.subtle)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
            CloudSectionHeading(title: "登录账号", detail: "由私人服务端提供")
            CloudCard {
                loginField("用户名", text: $member).textContentType(.username).accessibilityIdentifier("login.member")
                Divider().overlay(p.separator)
                SecureField("密码", text: $password, prompt: Text("密码").foregroundColor(p.subtle)).textContentType(.password).frame(minHeight: 52).accessibilityIdentifier("login.password")
                Divider().overlay(p.separator)
                TextField("六位验证器代码", text: $totp, prompt: Text("六位验证器代码").foregroundColor(p.subtle)).keyboardType(.numberPad).textContentType(.oneTimeCode).frame(minHeight: 52).accessibilityIdentifier("login.totp")
            }
            Toggle("在此 iPhone 保持登录", isOn: $rememberDevice).frame(minHeight: 44)
                .accessibilityIdentifier("login.rememberDevice")
            Text(rememberDevice ? "设备授权保存在此 iPhone 的钥匙串中，最近使用后 7 天、最多 30 天；安全操作仍需重新验证。" : "本次登录保存在此 iPhone 的钥匙串中，空闲 30 分钟或最多 12 小时后需要重新登录。")
                .font(.footnote).foregroundStyle(p.subtle)
            NavigationLink("连接与账号帮助") { HelpView() }.font(.subheadline).frame(maxWidth: .infinity)
        }.safeAreaInset(edge: .bottom, spacing: 0) {
            Button("登录") {
                Task { await store.signIn(member: member, password: password, totp: totp, rememberDevice: rememberDevice); password = ""; totp = "" }
            }.buttonStyle(PrimaryCloudButton()).disabled(store.busy || member.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty || totp.count != 6)
                .accessibilityIdentifier("login.submit").padding(.horizontal, 20).padding(.vertical, 12).background(p.background)
        }
    }
    private func loginField(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text, prompt: Text(title).foregroundColor(p.subtle)).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 52)
    }
}
