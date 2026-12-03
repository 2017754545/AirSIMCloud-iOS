import SwiftUI
import Contacts
import ContactsUI
import UserNotifications
import AVFAudio
import Speech

struct AccountView: View {
    @Bindable var store: CloudStore
    @State private var account = AccountManager()
    @Environment(\.palette) private var p
    var body: some View {
        CloudPage(title: "") {
            CloudPageHeading(title: "我的")
            HStack(spacing: 14) {
                Image(systemName: "person").font(.title2).foregroundStyle(p.tint)
                    .frame(width: 48, height: 48).background(p.card, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(account.profile?.name ?? store.credentials?.session.principalId ?? "").font(.title3.weight(.semibold))
                        .lineLimit(1).accessibilityIdentifier("account.name")
                    Text(account.profile?.role.label ?? "当前登录成员").font(.subheadline)
                        .foregroundStyle(p.subtle).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(.vertical, 4)
            CloudCard {
                NavigationLink { AccountSecurityView(store: store) } label: {
                    CloudRow(title: "账号安全", symbol: "lock.shield")
                }.accessibilityIdentifier("account.security")
            }
            CloudSectionHeading(title: "设备与线路")
            CloudCard {
                NavigationLink { DevicesView(store: store) } label: {
                    CloudRow(title: "设备状态", symbol: "iphone", value: "\(store.gateways.filter(\.online).count) 台在线")
                }.accessibilityIdentifier("account.devices")
                Divider().overlay(p.separator)
                NavigationLink { LinePickerView(choices: store.callLines, selection: $store.selectedCallLine) } label: {
                    CloudRow(title: "默认拨号线路", symbol: "phone", value: store.selectedCallLine?.line.caption ?? "未选择")
                }
                Divider().overlay(p.separator)
                NavigationLink { LinePickerView(choices: store.smsLines, selection: $store.selectedSMSLine) } label: {
                    CloudRow(title: "默认短信线路", symbol: "simcard", value: store.selectedSMSLine?.line.caption ?? "未选择")
                }
            }
            CloudSectionHeading(title: "通话与应用")
            CloudCard {
                NavigationLink { NotificationSettingsView() } label: {
                    CloudRow(title: "通知与系统权限", symbol: "hand.raised")
                }.accessibilityIdentifier("account.permissions")
                Divider().overlay(p.separator)
                NavigationLink { RecordingsView(recorder: store.audio.recorder) } label: {
                    CloudRow(title: "通话录音", symbol: "waveform", value: "保存在此 iPhone")
                }
                Divider().overlay(p.separator)
                NavigationLink { ContactsView(store: store) } label: {
                    CloudRow(title: "通讯录", symbol: "person.2")
                }
                Divider().overlay(p.separator)
                NavigationLink { AppearanceView() } label: {
                    CloudRow(title: "外观", symbol: "paintpalette", value: "六种主题")
                }.accessibilityIdentifier("account.appearance")
            }
            CloudSectionHeading(title: "支持")
            CloudCard {
                NavigationLink { ConnectionView(store: store) } label: {
                    CloudRow(title: "检查云端连接", symbol: "cloud")
                }.accessibilityIdentifier("account.connection")
                Divider().overlay(p.separator)
                NavigationLink { HelpView() } label: {
                    CloudRow(title: "帮助中心", symbol: "questionmark.circle")
                }.accessibilityIdentifier("account.help")
                Divider().overlay(p.separator)
                NavigationLink { AboutView() } label: {
                    CloudRow(title: "关于", symbol: "info.circle")
                }
            }
        }.toolbar(.hidden, for: .navigationBar).task { if !store.previewMode { await account.loadProfile(store) } }
    }
}
struct AppearanceView: View {
    @AppStorage("cloud-v2-theme") private var themeName = "system"
    @Environment(\.palette) private var p
    var body: some View {
        CloudPage(title: "外观") {
            Text("选择适合你的主题").font(.title2.weight(.medium))
            Text("主题会应用到全部页面，也包括通话、短信和设置").font(.subheadline).foregroundStyle(p.subtle)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 16) {
                ForEach(CloudTheme.allCases) { theme in
                    Button { themeName = theme.rawValue } label: {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                RoundedRectangle(cornerRadius: 4).fill(theme.palette.text).frame(width: 40, height: 6)
                                RoundedRectangle(cornerRadius: 8).fill(theme.palette.card).frame(height: 28)
                                HStack {
                                    Circle().fill(theme.palette.tint).frame(width: 20, height: 20)
                                    RoundedRectangle(cornerRadius: 4).fill(theme.palette.secondary.opacity(0.4)).frame(width: 48, height: 4)
                                }
                            }.padding(16).frame(maxWidth: .infinity).background(theme.palette.background, in: RoundedRectangle(cornerRadius: 12))
                            HStack {
                                Text(theme.name).font(.subheadline).foregroundStyle(p.text)
                                Spacer(minLength: 0)
                                Image(systemName: themeName == theme.rawValue ? "checkmark.circle.fill" : "circle").foregroundStyle(themeName == theme.rawValue ? p.tint : p.subtle)
                            }
                        }.padding(12).background(p.card, in: RoundedRectangle(cornerRadius: 20))
                            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(themeName == theme.rawValue ? p.tint : p.separator, lineWidth: themeName == theme.rawValue ? 1.5 : 0.5))
                    }.buttonStyle(.plain).accessibilityIdentifier("theme.\(theme.rawValue)").accessibilityValue(themeName == theme.rawValue ? "已选择" : "未选择")
                }
            }
            Label("字号与 VoiceOver 跟随 iPhone 设置", systemImage: "textformat.size").font(.footnote).foregroundStyle(p.subtle)
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct DevicesView: View {
    @Bindable var store: CloudStore
    var body: some View {
        CloudPage(title: "设备状态") {
            if store.gateways.isEmpty { EmptyCloudView(title: "暂无已配置网关", message: "请检查私人服务端的设备授权与网关配对状态", symbol: "iphone") }
            ForEach(store.gateways) { gateway in
                NavigationLink { GatewayDetailView(store: store, gatewayID: gateway.id) } label: { CloudCard { CloudRow(title: gateway.name, symbol: "iphone", value: gateway.online ? "在线" : "离线") } }
            }
        }.refreshable { await store.refresh() }
    }
}
struct GatewayDetailView: View {
    @Bindable var store: CloudStore
    let gatewayID: String
    var body: some View {
        CloudPage(title: "设备与 SIM 信息") {
            if let gateway = store.gateways.first(where: { $0.id == gatewayID }) {
                CloudCard {
                    CloudRow(title: "设备", symbol: "iphone", value: gateway.name, disclosure: false)
                    CloudRow(title: "云端状态", symbol: "cloud", value: gateway.online ? "在线" : "离线", disclosure: false)
                    CloudRow(title: "设备类型", symbol: "network", value: gateway.kind == "u30air" ? "U30 Air" : "Android 网关", disclosure: false)
                    CloudRow(title: "最近上报", symbol: "clock", value: gateway.lastSeenAt.map { cloudDate($0) } ?? "尚未上报", disclosure: false)
                }
                ForEach(gateway.lines) { line in
                    CloudCard {
                        CloudRow(title: "SIM \(line.slotIndex + 1)", symbol: "simcard", value: line.numberText, disclosure: false)
                        CloudRow(title: "运营商", symbol: "antenna.radiowaves.left.and.right", value: line.carrierName.isEmpty ? "运营商未上报" : line.carrierName, disclosure: false)
                        CloudRow(title: "电话", symbol: "phone", value: line.callCapable ? "可用" : "不可用", disclosure: false)
                        CloudRow(title: "短信", symbol: "message", value: line.smsCapable ? "可用" : "不可用", disclosure: false)
                    }
                }
            } else {
                EmptyCloudView(title: "网关已不可用", message: "返回设备列表检查当前授权与连接状态", symbol: "iphone.slash")
            }
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct SessionDetailView: View {
    let store: CloudStore
    var body: some View {
        CloudPage(title: "此设备会话") {
            CloudCard {
                CloudRow(title: "设备", symbol: "iphone", value: "iPhone", disclosure: false)
                CloudRow(title: "到期时间", symbol: "clock", value: store.credentials.map { cloudDate($0.session.absoluteExpiresAt) } ?? "尚未确认", disclosure: false)
                CloudRow(title: "保持登录", symbol: "key", value: store.credentials?.refreshExpiresAt != nil ? "已开启" : "未开启", disclosure: false)
                if let expiry = store.credentials?.refreshExpiresAt {
                    CloudRow(title: "设备授权到期", symbol: "calendar", value: cloudDate(expiry), disclosure: false)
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
        CloudPage(title: "检查云端连接") {
            CloudCard {
                CloudRow(title: "云端地址", symbol: "cloud", value: "airsim.bg5ipl.top", disclosure: false)
                CloudRow(title: "传输加密", symbol: "lock.shield", value: "HTTPS", disclosure: false)
                CloudRow(title: "最近同步", symbol: "clock", value: store.lastSync.map { cloudDate($0.timeIntervalSince1970 * 1000) } ?? "尚未同步", disclosure: false)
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
                HStack { if checking { ProgressView().tint(.white) }; Text(checking ? "正在检查连接…" : "检查连接") }
            }.buttonStyle(PrimaryCloudButton()).disabled(checking).accessibilityIdentifier("connection.check")
            if let result {
                Label(result, systemImage: succeeded ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(succeeded ? p.positive : p.negative).accessibilityIdentifier("connection.result")
                CloudCard {
                    CloudRow(title: "检查时间", symbol: "clock", value: checkedAt.map { $0.formatted(date: .omitted, time: .standard) } ?? "", disclosure: false)
                    CloudRow(title: "同步耗时", symbol: "arrow.left.arrow.right", value: elapsed.map { String(format: "%.0f ms", $0) } ?? "", disclosure: false)
                    CloudRow(title: "在线网关", symbol: "iphone", value: "\(store.gateways.filter(\.online).count) / \(store.gateways.count)", disclosure: false)
                    CloudRow(title: "可用线路", symbol: "simcard", value: "\(store.callLines.count) 条电话 · \(store.smsLines.count) 条短信", disclosure: false)
                }
            }
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct HelpView: View {
    var body: some View {
        CloudPage(title: "帮助中心") {
            CloudCard {
                NavigationLink { GuideView(title: "登录与账号", text: "输入用户名、密码和验证器当前六位代码。登录后可使用账号已授权的网关与 SIM。首次打开应用会依次申请麦克风和通知权限，可在「我的 → 通知与系统权限」检查授权状态。") } label: { CloudRow(title: "登录与账号", symbol: "person") }
                NavigationLink { GuideView(title: "电话与选卡", text: "拨号前选择设备和 SIM。最近通话回拨使用记录中的原网关与 SIM；原线路不可用时，请明确选择其他线路，不会自动借用另一张卡。") } label: { CloudRow(title: "电话与选卡", symbol: "phone") }
                NavigationLink { GuideView(title: "短信与通知", text: "短信通过所选网关的 SIM 发送。系统接受发送不代表对方收到。允许系统通知后，收到的新短信可显示提醒。") } label: { CloudRow(title: "短信与通知", symbol: "message") }
            }
        }
    }
}
struct GuideView: View {
    let title: String
    let text: String
    var body: some View { CloudPage(title: title) { Text(text).font(.body).lineSpacing(6) }.navigationBarTitleDisplayMode(.inline) }
}
struct AboutView: View {
    var body: some View {
        CloudPage(title: "关于") {
            CloudCard {
                CloudRow(title: "AirSIM", symbol: "phone.connection", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"))", disclosure: false)
                CloudRow(title: "用途", symbol: "person", value: "私人云电话与短信", disclosure: false)
            }
            Text("UI 工艺参考 unslop · Damir Sokolovsky (@heydamir)，CC BY 4.0").font(.caption)
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct NotificationSettingsView: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @State private var notifications = "检查中"
    @State private var microphone = "检查中"
    @State private var speech = "检查中"
    var body: some View {
        CloudPage(title: "通知与系统权限") {
            CloudCard {
                CloudRow(title: "通知", symbol: "bell", value: notifications, disclosure: false)
                CloudRow(title: "麦克风", symbol: "mic", value: microphone, disclosure: false)
                CloudRow(title: "语音识别", symbol: "waveform", value: speech, disclosure: false)
            }
            Text("电话需要麦克风权限。来电与短信提醒需要允许通知；通讯录权限仅用于本机姓名匹配。")
            Button("允许来电与短信通知") {
                Task {
                    do {
                        if try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) {
                            UIApplication.shared.registerForRemoteNotifications()
                        }
                    } catch { notifications = "暂时无法获取权限" }
                    await updatePermissions()
                }
            }.buttonStyle(PrimaryCloudButton())
            Button("允许通话使用麦克风") {
                Task { _ = await AVAudioApplication.requestRecordPermission(); await updatePermissions() }
            }.buttonStyle(PrimaryCloudButton())
            Button("打开系统设置") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }.buttonStyle(PrimaryCloudButton())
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
    }
}
struct ContactsView: View {
    @Bindable var store: CloudStore
    @State private var query = ""
    @State private var manageAccess = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    var body: some View {
        CloudPage(title: "通讯录") {
            CloudSearchField(title: "搜索姓名或号码", text: $query)
            Text("已读取 \(store.contacts.count) 位联系人").font(.subheadline)
            if let message = store.contactMessage { Text(message).font(.footnote) }
            if store.contactPermission == .limited {
                Button("添加可访问的联系人") { manageAccess = true }.buttonStyle(PrimaryCloudButton())
            }
            if store.contactPermission == .denied || store.contactPermission == .restricted || store.contactPermission == .limited {
                Button("打开通讯录权限设置") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            }
            if store.loadingContacts { ProgressView("正在读取通讯录…") }
            if store.contacts.isEmpty && !store.loadingContacts {
                EmptyCloudView(title: "通讯录", message: "允许访问后，可在本机匹配来电姓名并选择号码", symbol: "person.crop.rectangle.stack")
                Button("读取通讯录") { Task { await store.loadContacts() } }.buttonStyle(PrimaryCloudButton())
            }
            if !store.contacts.isEmpty {
                let matches = store.contacts.filter { query.isEmpty || $0.name.contains(query) || $0.numbers.contains(where: { $0.contains(query) }) }
                if matches.isEmpty {
                    EmptyCloudView(title: "没有匹配的联系人", message: "试试其他姓名或号码", symbol: "magnifyingglass")
                } else {
                    CloudCard {
                        ForEach(matches) { contact in
                            NavigationLink { ContactDetailView(store: store, contact: contact) } label: { CloudRow(title: contact.name, symbol: "person", value: contact.numbers.first ?? "") }
                        }
                    }
                }
            }
        }.task { if !store.previewMode && store.contactPermission != .notDetermined { await store.loadContacts() } }
            .refreshable { await store.loadContacts() }
            .onChange(of: phase) { _, value in if value == .active && !store.previewMode { Task { await store.loadContacts() } } }
            .contactAccessPicker(isPresented: $manageAccess) { _ in Task { await store.loadContacts() } }
    }
}
struct ContactDetailView: View {
    @Bindable var store: CloudStore
    let contact: LocalContact
    var body: some View {
        CloudPage(title: contact.name) {
            VStack(spacing: 16) {
                CloudAvatar(name: contact.name, size: 80)
                Text(contact.name).font(.title2.weight(.medium))
                Text("选择号码，前往拨号页确认设备与 SIM").font(.subheadline)
            }.frame(maxWidth: .infinity).padding(.vertical, 24)
            CloudSectionHeading(title: "电话号码")
            if contact.numbers.isEmpty {
                Text("此联系人没有电话号码").font(.subheadline)
            }
            ForEach(contact.numbers, id: \.self) { number in
                Button { store.dialedNumber = number.filter { "+0123456789*#".contains($0) }; store.tab = 1 } label: { CloudCard { CloudRow(title: number, symbol: "phone") } }
            }
        }.navigationBarTitleDisplayMode(.inline)
    }
}
