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
                    if let number = SystemDialRequest.number(from: url) { store.receiveSystemDial(number) }
                }
                .task {
                    if themeName != theme.rawValue { themeName = theme.rawValue }
                    await requestLaunchPermissions()
                    if !store.previewMode && store.credentials != nil { await CloudRuntime.shared.registerTokens(); await store.synchronizeEvents() }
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
        .alert("VOXORA", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("֪����", role: .cancel) { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .confirmationDialog("ѡ�񲦳���·", isPresented: $store.choosingExternalLine, titleVisibility: .visible) {
            ForEach(store.callLines) { route in
                Button("\(route.gateway.name) �� SIM \(route.line.slotIndex + 1) �� \(route.line.caption)") {
                    Task { await store.completeExternalDial(route: route) }
                }.disabled(!route.gateway.online)
            }
            Button("ȡ��", role: .cancel) { store.cancelExternalDial() }
        }
        .overlay(alignment: .top) {
            if store.busy || store.notificationOpening { ProgressView().padding(12).background(p.card, in: Capsule()).accessibilityLabel(store.notificationOpening ? "���ڴ�֪ͨ" : "���ڴ���") }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if store.callScreenHidden && (store.presentedCall != nil || store.pendingDial != nil) {
                Button { store.callScreenHidden = false } label: {
                    Label("����ͨ��", systemImage: "phone.fill").frame(maxWidth: .infinity, minHeight: 44)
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
            Tab("ͨ��", systemImage: "clock.fill", value: 0) { NavigationStack { HomeView(store: store) } }
            Tab("��ϵ��", systemImage: "person.crop.circle.fill", value: 4) { NavigationStack { ContactsView(store: store) } }
            Tab("���ż���", systemImage: "circle.grid.3x3.fill", value: 1) { NavigationStack { DialView(store: store) } }
            Tab("��Ϣ", systemImage: "message.fill", value: 2) { NavigationStack { MessagesView(store: store) } }
            #if compiler(>=6.4)
            if #available(iOS 27.0, *) {
                Tab(value: 3, role: .prominent) { NavigationStack { AccountView(store: store) } } label: {
                    Label("�ҵ�", systemImage: "person.crop.circle")
                }
            } else {
                Tab("�ҵ�", systemImage: "person.crop.circle", value: 3) { NavigationStack { AccountView(store: store) } }
            }
            #else
            Tab("�ҵ�", systemImage: "person.crop.circle", value: 3) { NavigationStack { AccountView(store: store) } }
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
        NativeSettingsPage(title: "VOXORA") {
            Section {
                VStack(spacing: 16) {
                    VOXORABrandHeader()
                    Text("��¼ VOXORA").font(.title2.weight(.semibold))
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
            }.listRowBackground(Color.clear)
            Section {
                loginField("�û���", text: $member).textContentType(.username).accessibilityIdentifier("login.member")
                SecureField("����", text: $password).textContentType(.password).accessibilityIdentifier("login.password")
                TextField("��λ��֤������", text: $totp).keyboardType(.numberPad).textContentType(.oneTimeCode).accessibilityIdentifier("login.totp")
            }
            Section {
                Toggle("�ڴ� iPhone ���ֵ�¼", isOn: $rememberDevice).accessibilityIdentifier("login.rememberDevice")
            } footer: {
                Text(rememberDevice ? "�豸��Ȩ�����ڴ� iPhone ��Կ�״��У����ʹ�ú� 7 �졢��� 30 �죻��ȫ��������������֤��" : "���ε�¼�����ڴ� iPhone ��Կ�״��У����� 30 ���ӻ���� 12 Сʱ����Ҫ���µ�¼��")
            }
            Section { NavigationLink("�������˺Ű���") { HelpView() } }
        }.navigationBarTitleDisplayMode(.large).safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                Task { await store.signIn(member: member, password: password, totp: totp, rememberDevice: rememberDevice); password = ""; totp = "" }
            } label: { Text("��¼").frame(maxWidth: .infinity, minHeight: 32) }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(store.busy || member.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty || totp.count != 6)
                .accessibilityIdentifier("login.submit").padding(.horizontal, 20).padding(.vertical, 12).background(.bar)
        }
    }
    private func loginField(_ title: String, text: Binding<String>) -> some View {
        TextField(title, text: text, prompt: Text(title).foregroundColor(p.subtle)).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight: 52)
    }
}
