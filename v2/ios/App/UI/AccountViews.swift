import SwiftUI
import Contacts
import ContactsUI
import UserNotifications
import AVFAudio
@preconcurrency import AVFoundation
import Speech

struct AccountView: View {
    @Bindable var store: CloudStore
    @State private var account = AccountManager()
    @AppStorage("cloud-v2-theme") private var themeName = "system"
    @Environment(\.palette) private var p
    private var profileLayout: AnyLayout {
        AnyLayout(HStackLayout(spacing: 16))
    }
    var body: some View {
        NativeSettingsPage(title: "我的") {
            Section {
                NavigationLink { AccountSecurityView(store: store) } label: {
                    profileLayout {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 60, weight: .ultraLight)).symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.gray).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(account.profile?.name ?? store.credentials?.session.principalId ?? "")
                                .font(.title2).foregroundStyle(.primary).lineLimit(1).accessibilityIdentifier("account.name")
                            Text("账号安全与登录设备").font(.footnote).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("account.subtitle")
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(.vertical, 8)
                }.accessibilityLabel("\(account.profile?.name ?? store.credentials?.session.principalId ?? "")，账号安全")
                    .accessibilityIdentifier("account.security")
            }
            Section("设备与线路") {
                NavigationLink { DevicesView(store: store) } label: {
                    NativeSettingsLabel(title: "设备状态", symbol: "iphone", value: "\(store.gateways.filter(\.online).count) 台在线", color: .gray)
                }.accessibilityIdentifier("account.devices")
                NavigationLink { LinePickerView(choices: store.callLines, selection: $store.selectedCallLine) } label: {
                    NativeSettingsLabel(title: "默认拨号线路", symbol: "phone", value: store.selectedCallLine?.line.caption ?? "未选择", color: .green)
                }
                NavigationLink { LinePickerView(choices: store.smsLines, selection: $store.selectedSMSLine, purpose: .sms) } label: {
                    NativeSettingsLabel(title: "默认短信线路", symbol: "simcard", value: store.selectedSMSLine?.line.caption ?? "未选择", color: .green)
                }
            }
            Section("通话与应用") {
                NavigationLink { PhoneLookupSettingsView(lookup:store.phoneLocations) } label: {
                    NativeSettingsLabel(title:"号码归属地",symbol:"number",color:.gray)
                }.accessibilityIdentifier("account.phoneLookup")

                NavigationLink { NotificationSettingsView() } label: {
                    NativeSettingsLabel(title: "通知与系统权限", symbol: "hand.raised", color: .red)
                }.accessibilityIdentifier("account.permissions")
                NavigationLink { VoicemailInboxView(store: store) } label: {
                    NativeSettingsLabel(title: "语音信箱", symbol: "recordingtape", value: "保存在此 iPhone", color: .blue)
                }.accessibilityIdentifier("account.voicemail")
                NavigationLink { RecordingsView(store: store) } label: {
                    NativeSettingsLabel(title: "通话录音", symbol: "waveform", value: "保存在此 iPhone", color: .orange)
                }
                NavigationLink { ContactsView(store: store) } label: {
                    NativeSettingsLabel(title: "通讯录", symbol: "person.2", color: .gray)
                }
                NavigationLink { AppearanceView() } label: {
                    NativeSettingsLabel(title: "外观", symbol: "paintpalette", value: CloudTheme.restored(themeName).name, color: .blue)
                }.accessibilityIdentifier("account.appearance")
            }
            Section("支持") {
                NavigationLink { NativeSettingsPage(title: "隐私、权限与许可") { LegalLinks() } } label: {
                    NativeSettingsLabel(title: "隐私、权限与许可", symbol: "doc.text", color: .gray)
                }.accessibilityIdentifier("account.legal")
                NavigationLink { ConnectionView(store: store) } label: {
                    NativeSettingsLabel(title: "检查云端连接", symbol: "cloud", color: .blue)
                }.accessibilityIdentifier("account.connection")
                NavigationLink { HelpView() } label: {
                    NativeSettingsLabel(title: "帮助中心", symbol: "questionmark.circle", color: .blue)
                }.accessibilityIdentifier("account.help")
                NavigationLink { AboutView(store: store) } label: {
                    NativeSettingsLabel(title: "关于", symbol: "info.circle", color: .gray)
                }
            }
        }
            .navigationDestination(isPresented: $store.openVoicemailInbox) { VoicemailInboxView(store: store) }
            .navigationDestination(isPresented: $store.openDeviceStatus) { DevicesView(store: store) }
            .task(id: store.credentials?.authorizationIdentity) { await account.loadProfile(store) }
    }
}
struct AppearanceView: View {
    @AppStorage("cloud-v2-theme") private var themeName = "system"
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        NativeSettingsPage(title: "外观") {
            Section {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) { appearanceChoice(.light); appearanceChoice(.dark) }
                    VStack(spacing: 24) { appearanceChoice(.light); appearanceChoice(.dark) }
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
                Toggle("自动", isOn: Binding(get: { CloudTheme.restored(themeName) == .system },
                    set: { themeName = $0 ? "system" : (colorScheme == .dark ? "dark" : "light") }))
                    .accessibilityIdentifier("theme.system")
            } footer: { Text("自动时跟随 iPhone 的系统外观切换浅色与深色。对比度和透明度遵循系统设置。") }
        }
    }
    private func appearanceChoice(_ theme: CloudTheme) -> some View {
        let selected = CloudTheme.restored(themeName).resolved(for: colorScheme) == theme
        let palette = theme.palette
        return Button { themeName = theme.rawValue } label: {
            VStack(spacing: 12) {
                VStack(spacing: 10) {
                    Capsule().fill(palette.text).frame(width: 28, height: 6).padding(.top, 8)
                    Spacer(minLength: 0)
                    ForEach(0..<3) { _ in
                        HStack(spacing: 6) {
                            Circle().fill(palette.tint).frame(width: 10, height: 10)
                            Capsule().fill(palette.input).frame(height: 5)
                        }
                    }
                    Spacer(minLength: 0)
                    Capsule().fill(palette.input).frame(height: 14)
                }.padding(10).frame(width: 88, height: 160)
                    .background(palette.card, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.gray.opacity(0.12), lineWidth: 0.5))
                    .accessibilityHidden(true)
                Text(theme.name).foregroundStyle(.primary)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? Color.accentColor : .secondary)
            }.frame(minWidth: 112)
        }.buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel(theme.name).accessibilityIdentifier("theme.\(theme.rawValue)")
            .accessibilityValue(selected ? "已选择" : "未选择")
    }
}
struct DevicesView: View {
    @Bindable var store: CloudStore
    @State private var joining = false
    @State private var account = AccountManager()
    @Environment(\.palette) private var p
    private var canManage: Bool { account.canManageGateways(store) }
    private var qrMode: Bool { Bundle.main.object(forInfoDictionaryKey: "VoxoraDistribution") as? String == "testflight" }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let visible = store.gateways.filter { !$0.isPending || (canManage && (qrMode || $0.hasLiveJoinClaim(at: context.date))) }
            NativeSettingsPage(title: "设备状态") {
                if account.loadingProfile { ProgressView("正在读取设备授权…") }
                if let error = account.errorMessage {
                    Section {
                        Text(error).font(.footnote).foregroundStyle(p.negative)
                        Button("重新读取设备授权") { Task { await account.loadProfile(store) } }
                    }
                }
                if visible.isEmpty { EmptyCloudView(title: "暂无已配置网关", message: qrMode ? "在安卓打开配对二维码，使用此 iPhone 扫码添加" : "在网关登录同一账号，获取 6 位数字加入码后在此确认", symbol: "iphone") }
                ForEach(visible) { gateway in
                    NavigationLink { GatewayDetailView(store: store, gatewayID: gateway.id) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            NativeValueRow(title: gateway.name, value: gateway.statusText)
                            if !gateway.isPending { GatewayBatteryIndicator(gateway: gateway) }
                        }
                    }
                        .accessibilityIdentifier("gateway.device.\(gateway.id)")
                }
                if canManage {
                    Section {
                        Button { joining = true } label: { Label(qrMode ? "扫码添加网关" : "输入加入码", systemImage: qrMode ? "qrcode.viewfinder" : "plus.circle") }
                            .buttonStyle(.borderless).accessibilityIdentifier("gateway.join")
                    } footer: {
                        Text(qrMode ? "安卓无需登录账号。扫码后自动添加网关并配置端到端加密，二维码最长 5 分钟有效。" : "加入码为 6 位数字，5 分钟内有效。也可点开待确认网关，手动确认加入。")
                    }
                }
            }
        }.refreshable { await account.loadProfile(store); await store.refresh() }
            .sheet(isPresented: $joining) {
                if qrMode { QRPairingSheet(store: store) }
                else { JoinGatewaySheet(store: store) }
            }
            .task(id: store.credentials?.authorizationIdentity) { await account.loadProfile(store) }
    }
}
struct JoinGatewaySheet: View {
    @Bindable var store: CloudStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @State private var code = ""
    @State private var busy = false
    @FocusState private var codeFocused: Bool
    private var normalized: String { GatewayJoinCode.normalize(code) }
    private var valid: Bool { GatewayJoinCode.valid(normalized) }
    var body: some View {
        NavigationStack {
            NativeSettingsPage(title: "加入网关") {
                Section {
                    TextField("6 位加入码", text: $code, prompt: Text("例如 012345").foregroundColor(p.subtle))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.numberPad)
                        .focused($codeFocused)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .onTapGesture { codeFocused = true }
                        .privacySensitive()
                        .font(.system(.title3, design: .monospaced))
                        .accessibilityIdentifier("gateway.join.code")
                } footer: {
                    Text("加入码为 6 位数字，5 分钟内有效。连续输错 10 次后作废，请在网关端重新获取。")
                }
                Button {
                    busy = true
                    Task {
                        let ok = await store.confirmGateway(code: normalized)
                        busy = false
                        if ok { dismiss() }
                    }
                } label: {
                    HStack { if busy { ProgressView() }; Text(busy ? "正在确认…" : "确认加入") }
                }.buttonStyle(.borderless).disabled(busy || !valid)
                    .accessibilityIdentifier("gateway.join.submit")
                if let error = store.gatewayManagementError {
                    Text(error).font(.footnote).foregroundStyle(p.negative)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if codeFocused { HStack { Spacer(); Button("完成") { codeFocused = false } }.padding(.horizontal, 20).frame(minHeight: 44).background(.bar) }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .task { codeFocused = true }
        }
    }
}
struct GatewayDetailView: View {
    @Bindable var store: CloudStore
    let gatewayID: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @State private var confirmRemove = false
    @State private var removing = false
    @State private var confirming = false
    @State private var account = AccountManager()
    @State private var qrPairing = false
    private var qrMode: Bool { Bundle.main.object(forInfoDictionaryKey: "VoxoraDistribution") as? String == "testflight" }
    var body: some View {
        NativeSettingsPage(title: "设备与 SIM 信息") {
            if let gateway = store.gateways.first(where: { $0.id == gatewayID }) {
                Section {
                    NativeValueRow(title: "设备", value: gateway.name)
                    NativeValueRow(title: "云端状态", value: gateway.statusText)
                    NativeValueRow(title: "设备类型", value: gateway.deviceTypeName)
                    NativeValueRow(title: "最近上报", value: gateway.lastSeenAt.map { cloudDate($0) } ?? "尚未上报")
                    if !gateway.isPending {
                        HStack {
                            Text("设备电量")
                            Spacer(minLength: 12)
                            GatewayBatteryIndicator(gateway: gateway)
                        }
                    }
                }
                if gateway.isPending && account.canManageGateways(store) {
                    Section {
                        if qrMode {
                            Button("继续扫码配对") { qrPairing = true }.frame(minHeight: 44)
                                .accessibilityIdentifier("gateway.pending.confirm")
                        } else {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Button {
                                confirming = true
                                Task { _ = await store.confirmPendingGateway(gatewayID); confirming = false }
                            } label: {
                                HStack { if confirming { ProgressView() }; Text(confirming ? "正在确认…" : "确认加入") }
                            }.disabled(confirming || !gateway.hasLiveJoinClaim(at: context.date))
                                .accessibilityIdentifier("gateway.pending.confirm")
                        }
                        }
                    } footer: {
                        Text(qrMode ? "继续完成此网关的扫码配对，加密配置会自动完成。配对完成前无法使用加密通信。" : "仅确认此网关加入当前账号和设备。端到端密钥仍需匹配并核对指纹；过期请求请在网关端重新获取加入码。")
                    }
                }
                ForEach(gateway.lines) { line in
                    Section {
                        NativeValueRow(title: "SIM \(line.slotIndex + 1)", value: line.numberText)
                        NativeValueRow(title: "运营商", value: line.carrierName.isEmpty ? "运营商未上报" : line.carrierName)
                        NativeValueRow(title: "电话", value: line.callCapable ? "可用" : "不可用")
                        NativeValueRow(title: "短信", value: line.smsCapable ? "可用" : "不可用")
                    }
                }
                if account.canManageGateways(store) {
                    Section {
                        Button(role: .destructive) { confirmRemove = true } label: {
                            HStack { if removing { ProgressView() }; Text("移除网关") }
                        }.buttonStyle(.borderless).disabled(removing)
                            .accessibilityIdentifier("gateway.remove")
                    } footer: {
                        Text(qrMode ? "移除会撤销该网关授权并中断云端连接，实体设备上的呼叫不会因此自动挂断。再次使用时重新扫码配对。" : "移除会吊销网关密钥并中断云端通话连接，实体设备上的呼叫不会因此自动挂断。再次加入需要重新登录并在 iPhone 确认。")
                    }
                }
                if let error = store.gatewayManagementError { Text(error).font(.footnote).foregroundStyle(p.negative) }
            } else {
                EmptyCloudView(title: "网关已不可用", message: "返回设备列表检查当前授权与连接状态", symbol: "iphone.slash")
            }
        }.navigationBarTitleDisplayMode(.inline)
            .task(id: store.credentials?.authorizationIdentity) { await account.loadProfile(store) }
            .sheet(isPresented: $qrPairing) { QRPairingSheet(store: store, resumeGateway: gatewayID) }
            .confirmationDialog("移除该网关", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("确认移除", role: .destructive) {
                    removing = true
                    Task { if await store.removeGateway(gatewayID) { dismiss() } else { removing = false } }
                }
                Button("取消", role: .cancel) {}
            }
    }
}
struct SessionDetailView: View {
    let store: CloudStore
    var body: some View {
        NativeSettingsPage(title: "此设备会话") {
            Section {
                NativeValueRow(title: "设备", value: "iPhone")
                NativeValueRow(title: "到期时间", value: store.credentials.map { cloudDate($0.session.absoluteExpiresAt) } ?? "尚未确认")
                NativeValueRow(title: "保持登录", value: store.credentials?.refreshExpiresAt != nil ? "已开启" : "未开启")
                if let expiry = store.credentials?.refreshExpiresAt {
                    NativeValueRow(title: "设备授权到期", value: cloudDate(expiry))
                }
            }
            Text("登录凭据由 iPhone 钥匙串保存，仅限本设备使用").font(.footnote)
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct ConnectionView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var checking = false
    @State private var checkedAt: Date?
    @State private var result: String?
    @State private var elapsed: Double?
    @State private var succeeded = false
    var body: some View {
        NativeSettingsPage(title: "检查云端连接") {
            Section {
                NativeValueRow(title: "传输加密", value: "HTTPS")
                NativeValueRow(title: "最近同步", value: store.lastSync.map { cloudDate($0.timeIntervalSince1970 * 1000) } ?? "尚未同步")
            }
            Button {
                checking = true; result = nil; elapsed = nil
                Task {
                    let start = Date()
                    succeeded = await store.refresh()
                    elapsed = Date().timeIntervalSince(start) * 1000; checkedAt = Date()
                    result = succeeded ? "连接正常，设备、通话和短信已同步" : "检查失败，请检查网络连接后重试"
                    checking = false
                }
            } label: {
                HStack { if checking { ProgressView() }; Text(checking ? "正在检查连接…" : "检查连接") }
            }.buttonStyle(.borderless).disabled(checking).accessibilityIdentifier("connection.check")
            if let result {
                Label(result, systemImage: succeeded ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(succeeded ? p.positive : p.negative).accessibilityIdentifier("connection.result")
                Section {
                    NativeValueRow(title: "检查时间", value: checkedAt.map { $0.formatted(date: .omitted, time: .standard) } ?? "")
                    NativeValueRow(title: "同步耗时", value: elapsed.map { String(format: "%.0f ms", $0) } ?? "")
                    NativeValueRow(title: "在线网关", value: "\(store.gateways.filter(\.online).count) / \(store.gateways.count)")
                    NativeValueRow(title: "可用线路", value: "\(store.callLines.count) 条电话 · \(store.smsLines.count) 条短信")
                }
            }
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct HelpView: View {
    private var loginGuide: String {
        if Bundle.main.object(forInfoDictionaryKey: "VoxoraDistribution") as? String == "testflight" {
            return "使用用户名和密码登录。通行密钥与 Apple 登录可在「账号与安全」中绑定。安卓网关无需登录账号，在「设备状态」扫描安卓显示的配对二维码，即可自动完成授权和加密配置。首次打开应用会申请麦克风和通知权限，可在「我的 → 通知与系统权限」检查授权状态。"
        }
        return "输入用户名、密码及登录页面要求的验证信息。登录后可使用账号已授权的网关与 SIM。首次打开应用会申请麦克风和通知权限，可在「我的 → 通知与系统权限」检查授权状态。"
    }
    var body: some View {
        NativeSettingsPage(title: "帮助中心") {
            Section {
                NavigationLink { GuideView(title: "登录与账号", text: loginGuide) } label: { NativeSettingsLabel(title: "登录与账号", symbol: "person.fill", color: .gray) }
                NavigationLink { GuideView(title: "电话与选卡", text: "拨号前选择设备和 SIM。最近通话回拨使用记录中的原网关与 SIM；原线路不可用时，请明确选择其他线路，不会自动借用另一张卡。") } label: { NativeSettingsLabel(title: "电话与选卡", symbol: "phone.fill", color: .green) }
                NavigationLink { GuideView(title: "短信与通知", text: "短信通过所选网关的 SIM 发送。系统接受发送不代表对方收到。允许系统通知后，收到的新短信可显示提醒。") } label: { NativeSettingsLabel(title: "短信与通知", symbol: "message.fill", color: .green) }
            }
        }
    }
}
struct GuideView: View {
    let title: String
    let text: String
    var body: some View { NativeSettingsPage(title: title) { Text(text).font(.body).lineSpacing(6) }.navigationBarTitleDisplayMode(.inline) }
}
struct AboutView: View {
    @Bindable var store: CloudStore
    var body: some View {
        NativeSettingsPage(title: "关于") {
            VOXORAIntroduction()
            Section {
                NativeValueRow(title: "Voxora", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"))")
                NativeValueRow(title: "用途", value: "私人云电话与短信")
                NavigationLink("软件更新") { SoftwareUpdateView(store: store) }
                    .accessibilityIdentifier("account.updates")
            }
            Section {} footer: { Text("归属地与运营商是号段参考资料，不代表实时位置；携号转网后运营商可能不同") }
            Section("隐私、权限与许可") { LegalLinks() }
            Section {} footer: { Text("UI 工艺参考 unslop · Damir Sokolovsky (@heydamir)，CC BY 4.0").font(.caption) }
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct NotificationSettingsView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var notifications = "检查中"
    @State private var microphone = "检查中"
    @State private var speech = "检查中"
    @State private var camera = "检查中"
    var body: some View {
        NativeSettingsPage(title: "通知与系统权限") {
            Section {
                NativeValueRow(title: "通知", value: notifications)
                NativeValueRow(title: "麦克风", value: microphone)
                NativeValueRow(title: "语音识别", value: speech)
                NativeValueRow(title: "摄像头", value: camera)
            }
            Section {
                if let document = LegalCatalog.load()?.documents().first(where: { $0.id == "permissions" }) {
                    NavigationLink(document.title) { LegalDocumentView(document: document) }
                }
            }
            Section {
            Button("允许来电与短信通知") {
                Task {
                    do {
                        if try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) {
                            UIApplication.shared.registerForRemoteNotifications()
                        }
                    } catch { notifications = "暂时无法获取权限" }
                    await updatePermissions()
                }
            }.buttonStyle(.borderless)
            Button("允许通话使用麦克风") {
                Task { _ = await AVAudioApplication.requestRecordPermission(); await updatePermissions() }
            }.buttonStyle(.borderless)
            Button("打开系统设置") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.buttonStyle(.borderless)
            } footer: { Text("通话音频需要麦克风权限。来电与短信提醒需要允许通知；摄像头仅用于在本机扫描配对二维码，通讯录用于本机姓名匹配及你确认的联系人编辑。拒绝语音识别不影响普通通话。") }
        }.navigationBarTitleDisplayMode(.inline).task { await updatePermissions() }
            .onChange(of: phase) { _, value in if value == .active { Task { await updatePermissions() } } }
    }
    private func updatePermissions() async {
        // UNNotificationSettings is not Sendable in the iOS 18 SDK. Transfer only its scalar status.
        let raw: Int = await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { @Sendable settings in
                continuation.resume(returning: settings.authorizationStatus.rawValue)
            }
        }
        switch UNAuthorizationStatus(rawValue: raw) ?? .notDetermined {
        case .authorized, .provisional, .ephemeral: notifications = "已允许"
        case .denied: notifications = "未允许"
        default: notifications = "尚未请求"
        }
        switch AVAudioApplication.shared.recordPermission {
        case .granted: microphone = "已允许"
        case .denied: microphone = "未允许"
        default: microphone = "尚未请求"
        }
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speech = "已允许"
        case .denied, .restricted: speech = "不可用"
        default: speech = "尚未请求"
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: camera = "已允许"
        case .denied, .restricted: camera = "不可用"
        default: camera = "尚未请求"
        }
    }
}
struct ContactsView: View {
    @Bindable var store: CloudStore
    @State private var query = ""
    @State private var manageAccess = false
    @State private var selectedContact: LocalContact?
    @Environment(\.palette) private var p
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    private var matches: [LocalContact] {
        store.contacts.filter { $0.matches(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var groups: [(key: String, contacts: [LocalContact])] {
        let buckets = Dictionary(grouping: matches) { contact in
            let latin = contact.name.applyingTransform(.toLatin, reverse: false)?
                .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).uppercased() ?? contact.name
            let first = String(latin.prefix(1))
            return first.range(of: "[A-Z]", options: .regularExpression) == nil ? "#" : first
        }
        return buckets.keys.sorted { $0 == "#" ? false : ($1 == "#" ? true : $0 < $1) }
            .map { (key: $0, contacts: buckets[$0] ?? []) }
    }
    var body: some View {
        List {
            if store.contactPermission == .limited || store.contactPermission == .denied || store.contactPermission == .restricted {
                Section {
                    if store.contactPermission == .limited { Button("添加可访问的联系人") { manageAccess = true } }
                    Button("打开通讯录权限设置") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                }.listRowBackground(Color.clear)
            }
            if store.loadingContacts { ProgressView("正在读取通讯录…").listRowBackground(Color.clear) }
            if let message = store.contactMessage { Text(message).font(.footnote).foregroundStyle(p.subtle).listRowBackground(Color.clear) }
            if store.contacts.isEmpty && !store.loadingContacts {
                EmptyCloudView(title: "通讯录", message: "允许访问后，可在本机匹配来电姓名并选择号码", symbol: "person.crop.rectangle.stack")
                    .listRowBackground(Color.clear)
                Button("读取通讯录") { Task { await store.loadContacts() } }.listRowBackground(Color.clear)
            } else if matches.isEmpty {
                ContentUnavailableView("没有匹配的联系人", systemImage: "magnifyingglass", description: Text("试试其他姓名或号码"))
                    .listRowBackground(Color.clear)
            }
            ForEach(groups, id: \.key) { group in
                Section(group.key) {
                    ForEach(group.contacts) { contact in
                        Button { selectedContact = contact } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(contact.name).font(.body.weight(.medium))
                                if contact.numbers.count == 1, let number = contact.numbers.first { PhoneLocationLabel(number: number) }
                            }.padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("contact.\(contact.id)")
                            .listRowBackground(Color.clear)
                    }
                }.nativeSectionIndex(group.key)
            }
            if !matches.isEmpty { Text("\(store.contacts.count) 位联系人").font(.footnote).foregroundStyle(p.subtle).frame(maxWidth: .infinity).listRowBackground(Color.clear) }
        }.listStyle(.plain).scrollContentBackground(.hidden).background { ClearGlassBackdrop() }
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationTitle("联系人").searchable(text: $query, prompt: "搜索姓名或号码")
            .navigationDestination(item: $selectedContact) { ContactDetailView(store: store, contact: $0) }
            .task { if !store.previewMode && store.contactPermission != .notDetermined { await store.loadContacts() } }
            .refreshable { await store.loadContacts() }
            .onChange(of: phase) { _, value in if value == .active && !store.previewMode { Task { await store.loadContacts() } } }
            .contactAccessPicker(isPresented: $manageAccess) { _ in Task { await store.loadContacts() } }
    }
}
private struct ContactMessageDraft: Identifiable {
    let peer: String
    var id: String { peer }
}
private enum ContactAction: Equatable { case phone, message }
struct ContactDetailView: View {
    @Bindable var store: CloudStore
    @State private var contactActions = NativeContactActions()
    let contact: LocalContact
    private var resolved: LocalContact { store.contacts.first { $0.id == contact.id } ?? contact }
    @State private var detailTab = 0
    @State private var headerVisible = true
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    @State private var choosingAction: ContactAction?
    @State private var messageDraft: ContactMessageDraft?
    @State private var invalidNumber = false
    private func perform(_ action: ContactAction, number: String) {
        guard let peer = PhoneNumberText.dialable(number) else { invalidNumber = true; return }
        if action == .phone { store.dialedNumber = peer; store.tab = 1; dismiss() }
        else { messageDraft = ContactMessageDraft(peer: peer) }
    }
    private func choose(_ action: ContactAction) {
        if resolved.numbers.count == 1, let number = resolved.numbers.first { perform(action, number: number) }
        else { choosingAction = action }
    }
    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    NativeContactHeader(name: resolved.name, number: resolved.numbers.count == 1 ? resolved.numbers[0] : "")
                        .onScrollVisibilityChange(threshold: 0.2) { headerVisible = $0 }
                    HStack(spacing: 28) {
                        NativeContactAction(title: "信息", symbol: "message.fill") { choose(.message) }
                        NativeContactAction(title: "呼叫", symbol: "phone.fill") { choose(.phone) }
                    }.frame(maxWidth: .infinity).nativeCallGroup().disabled(resolved.numbers.isEmpty)
                }.padding(.bottom, 4)
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0))
            Section {
                Picker("联系人内容", selection: $detailTab) { Text("详细信息").tag(0); Text("语音留言").tag(1) }.pickerStyle(.segmented)
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
            if detailTab == 1 {
                Section { VoicemailContactRows(store: store, numbers: resolved.numbers) }
            } else {
            Section {
                ForEach(resolved.numbers, id: \.self) { number in
                    NativePhoneNumberRow(number: number) { perform(.phone, number: number) }
                }
                if resolved.numbers.isEmpty { Text("此联系人没有电话号码").foregroundStyle(p.subtle) }
            }.listRowBackground(p.card)
            Section {
                NavigationLink {
                    ContactCallHistoryView(store: store, name: resolved.name, numbers: resolved.numbers)
                } label: { Text("通话记录") }
                    .accessibilityIdentifier("contact.history")
            } footer: { Text("轻点号码，在拨号键盘确认后使用 Voxora 拨打") }
                .listRowBackground(p.card)
            NativeContactManagementSection(actions: contactActions, name: resolved.name, numbers: resolved.numbers, contactID: resolved.id)
            }
        }.listStyle(.insetGrouped).scrollContentBackground(.hidden).background(NativeContactBackdrop())
            .modifier(NativeContactPresentation(actions: contactActions, store: store))
            .navigationTitle(headerVisible ? "" : resolved.name).navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("选择号码", isPresented: Binding(get: { choosingAction != nil }, set: { if !$0 { choosingAction = nil } })) {
                let selectedAction = choosingAction
                ForEach(resolved.numbers, id: \.self) { number in
                    Button(number) { if let action = selectedAction { choosingAction = nil; perform(action, number: number) } }
                }
                Button("取消", role: .cancel) { choosingAction = nil }
            }
            .alert("请确认电话号码", isPresented: $invalidNumber) {
                Button("好", role: .cancel) {}
            } message: { Text("此号码包含暂不支持的暂停、分机或字符。请在拨号键盘手动确认号码，避免拨打到其他号码。") }
            .sheet(item: $messageDraft) { draft in
                NavigationStack {
                    ComposeSMSView(store: store, initialPeer: draft.peer)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { messageDraft = nil } } }
                }
            }
    }
}
