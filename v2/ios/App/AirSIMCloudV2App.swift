import SwiftUI
import UIKit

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
                .environment(\.phoneLookup, store.phoneLocations)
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
    private let rememberDevice = true
    @State private var verification = LoginVerification()
    @State private var nativeAuthorization = NativeLoginAuthorization()
    private enum Field: Hashable { case member, password, totp }
    @FocusState private var focusedField: Field?
    var body: some View {
        ScrollViewReader { proxy in
            form
                .onChange(of: focusedField) { _, field in reveal(field, in: proxy) }
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidChangeFrameNotification)) { _ in
                    reveal(focusedField, in: proxy)
                }
        }
    }
    private func reveal(_ field: Field?, in proxy: ScrollViewProxy) {
        guard let field else { return }
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(field, anchor: .center) }
    }
    private var form: some View {
        NativeSettingsPage(title: "Voxora") {
            Section {
                VStack(spacing: 12) {
                    Image("VOXORAMark").resizable().scaledToFit().frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 16)).accessibilityHidden(true)
                    Text("登录 Voxora").font(.title2.weight(.semibold))
                    Text("让声音连接世界").font(.subheadline).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.vertical, 12)
            }.listRowBackground(Color.clear)
            Section {
                TextField("用户名", text: $member).textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focusedField, equals: .member).submitLabel(.next)
                    .onSubmit { focusedField = .password }.frame(minHeight: 44).accessibilityIdentifier("login.member").id(Field.member)
                SecureField("密码", text: $password).textContentType(.password)
                    .focused($focusedField, equals: .password).submitLabel(verification.mode == .password ? .done : .next)
                    .onSubmit { focusedField = verification.mode == .password ? nil : .totp }.frame(minHeight: 44).accessibilityIdentifier("login.password").id(Field.password)
                if verification.mode != .password {
                TextField(verification.codePrompt, text: $totp).keyboardType(.numberPad).textContentType(.oneTimeCode)
                    .focused($focusedField, equals: .totp).frame(minHeight: 44).accessibilityIdentifier("login.totp").id(Field.totp)
                    .onChange(of: totp) { _, value in
                        let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                        if digits != value { totp = digits }
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            if verification.nativeLogin.passkey || verification.nativeLogin.apple {
                Section {
                    if verification.nativeLogin.passkey {
                        Button("使用通行密钥登录", systemImage: "person.badge.key.fill") {
                            focusedField = nil
                            Task { await store.signInNative(member: member, kind: .passkey, authorization: nativeAuthorization) }
                        }.accessibilityIdentifier("login.passkey")
                    }
                    if verification.nativeLogin.apple {
                        Button { focusedField = nil; Task { await store.signInNative(member: member, kind: .apple, authorization: nativeAuthorization) } } label: {
                            Label("通过 Apple 登录", systemImage: "apple.logo").font(.system(size: 17, weight: .medium)).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 44)
                        }.listRowBackground(Color.black).accessibilityIdentifier("login.apple")
                    }
                } header: { Text("快捷登录") } footer: { Text("填写用户名后，使用已在「账号与安全 → 快捷登录」中绑定的方式。无需验证码。") }
                .disabled(store.busy || member.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if verification.mode == .email {
                Section {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let wait = max(0, Int(ceil(verification.resendAt.timeIntervalSince(context.date))))
                        Button(verification.sending ? "正在发送…" : wait > 0 ? "\(wait) 秒后重新发送" : "发送邮箱验证码") {
                            focusedField = nil; totp = ""
                            Task { await verification.send(store.api, member: member, password: password) }
                        }.disabled(verification.sending || wait > 0 || member.isEmpty || password.isEmpty || store.busy)
                            .accessibilityIdentifier("login.sendEmailCode")
                    }
                } footer: { Text("验证码发送至账号绑定邮箱，5 分钟内有效。") }
            }
            if let error = verification.errorMessage {
                Section {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                    if verification.mode == nil { Button("重新连接") { Task { await verification.load(store.api) } } }
                }
            }
            Section {
                Text("登录状态由此 iPhone 的钥匙串安全保存，空闲或锁屏不会自动退出。主动退出或授权失效后需要重新登录。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Button {
                    focusedField = nil
                    Task {
                        let success = await store.signIn(member: member, password: password, totp: totp, rememberDevice: rememberDevice, emailChallenge: verification.challenge)
                        totp = ""
                        verification.invalidate()
                        if success { password = "" }
                    }
                } label: { Text("登录").font(.headline).frame(maxWidth: .infinity, minHeight: 28) }
                    .buttonStyle(.borderedProminent).controlSize(.regular)
                    .disabled(store.busy || verification.sending || !verification.canSubmit || member.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty || (verification.mode != .password && totp.count != 6))
                    .accessibilityIdentifier("login.submit")
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            Section { NavigationLink("连接与账号帮助") { HelpView() } }
            Section("隐私、权限与许可") { LegalLinks() }
        }.navigationBarTitleDisplayMode(.inline)
        .task {
            #if DEBUG
            if store.previewMode { verification.usePreview(passwordOnly: ProcessInfo.processInfo.environment["VOXORA_PASSWORD_LOGIN_PREVIEW"] == "1"); return }
            #endif
            await verification.load(store.api)
        }
        .onChange(of: member) { _, _ in verification.invalidate(); totp = "" }
        .onChange(of: password) { _, _ in verification.invalidate(); totp = "" }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if focusedField != nil {
                HStack {
                    Spacer()
                    Button("完成") { focusedField = nil }.accessibilityIdentifier("login.dismissKeyboard")
                }.padding(.horizontal, 20).frame(minHeight: 44).background(.bar)
            }
        }
    }
}
