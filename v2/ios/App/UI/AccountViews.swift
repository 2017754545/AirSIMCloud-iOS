import SwiftUI
import Contacts
import UserNotifications
import AVFAudio
import Speech

struct AccountView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    var body: some View {
        CloudPage(title: "") {
            CloudPageHeading(title: "我的", subtitle: "设备、服务与个人设置")
            HStack(spacing: 16) {
                Image(systemName: "person").font(.system(size: 28, weight: .light)).foregroundStyle(p.tint)
                    .frame(width: 64, height: 64).background(p.tint.opacity(0.08), in: Circle())
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.credentials?.session.principalId ?? "").font(.title2.weight(.semibold)).accessibilityIdentifier("account.name")
                    Text(store.credentials?.session.accountId ?? "").font(.subheadline).foregroundStyle(p.subtle)
                }
                Spacer()
                Label("已登录", systemImage: "checkmark.shield").font(.caption).foregroundStyle(p.positive)
            }.padding(.vertical, 8)
            CloudCard {
                HStack(spacing: 0) {
                    accountStat(String(store.gateways.filter(\.online).count), title: "在线设备")
                    Rectangle().fill(p.separator).frame(width: 0.5, height: 32)
                    accountStat(String(store.gateways.flatMap(\.lines).count), title: "SIM 线路")
                    Rectangle().fill(p.separator).frame(width: 0.5, height: 32)
                    accountStat(String(store.contacts.count), title: "本机联系人")
                }.padding(.vertical, 20)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
                NavigationLink { DevicesView(store: store) } label: { quickAction("设备状态", symbol: "iphone") }
                NavigationLink { ConnectionView(store: store) } label: { quickAction("云端连接", symbol: "cloud") }
                NavigationLink { ContactsView(store: store) } label: { quickAction("通讯录", symbol: "person.2") }
                NavigationLink { AccountSecurityView(store: store) } label: { quickAction("账号安全", symbol: "lock.shield") }
                NavigationLink { HelpView() } label: { quickAction("帮助中心", symbol: "questionmark.circle") }
                NavigationLink { AboutView() } label: { quickAction("关于", symbol: "info.circle") }
            }.buttonStyle(.plain)
            CloudSectionHeading(title: "通话与短信")
            CloudCard {
                NavigationLink { NotificationSettingsView() } label: { CloudRow(title: "来电与短信", symbol: "phone.badge.waveform") }
                Divider().overlay(p.separator)
                NavigationLink { RecordingsView(recorder: store.audio.recorder) } label: { CloudRow(title: "通话录音", symbol: "waveform", value: "保存在此 iPhone") }
                Divider().overlay(p.separator)
                NavigationLink { LinePickerView(choices: store.smsLines, selection: $store.selectedSMSLine) } label: { CloudRow(title: "短信设备与卡", symbol: "simcard", value: store.selectedSMSLine.map { "SIM \($0.line.slotIndex + 1)" } ?? "未选择") }
            }
            CloudSectionHeading(title: "偏好")
            CloudCard {
                NavigationLink { AppearanceView() } label: { CloudRow(title: "外观", symbol: "paintpalette", value: "六种主题") }
                Divider().overlay(p.separator)
                NavigationLink { NotificationSettingsView() } label: { CloudRow(title: "系统权限与后台", symbol: "hand.raised") }
            }
        }.toolbar(.hidden, for: .navigationBar)
    }
    private func accountStat(_ value: String, title: String) -> some View {
        VStack(spacing: 8) {
            Text(value).font(.title2.weight(.medium)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(p.subtle)
        }.frame(maxWidth: .infinity)
    }
    private func quickAction(_ title: String, symbol: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 22, weight: .regular)).foregroundStyle(p.tint)
                .frame(width: 48, height: 48).background(p.card, in: RoundedRectangle(cornerRadius: 16))
            Text(title).font(.caption).foregroundStyle(p.secondary)
        }.frame(maxWidth: .infinity, minHeight: 88).contentShape(Rectangle())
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
                NavigationLink { GatewayDetailView(gateway: gateway) } label: { CloudCard { CloudRow(title: gateway.name, symbol: "iphone", value: gateway.online ? "在线" : "离线") } }
            }
        }.refreshable { await store.refresh() }
    }
}
struct GatewayDetailView: View {
    let gateway: GatewayDTO
    var body: some View {
        CloudPage(title: "网络与 SIM 信息") {
            CloudCard {
                CloudRow(title: "设备", symbol: "iphone", value: gateway.name, disclosure: false)
                CloudRow(title: "云端状态", symbol: "cloud", value: gateway.online ? "在线" : "离线", disclosure: false)
            }
            ForEach(gateway.lines) { line in
                CloudCard {
                    CloudRow(title: "SIM \(line.slotIndex + 1)", symbol: "simcard", value: line.caption, disclosure: false)
                    CloudRow(title: "运营商", symbol: "antenna.radiowaves.left.and.right", value: line.carrierLabel, disclosure: false)
                    CloudRow(title: "电话", symbol: "phone", value: line.callCapable ? "可用" : "不可用", disclosure: false)
                    CloudRow(title: "短信", symbol: "message", value: line.smsCapable ? "可用" : "不可用", disclosure: false)
                }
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
                CloudRow(title: "到期时间", symbol: "clock", value: Date(timeIntervalSince1970: (store.credentials?.session.absoluteExpiresAt ?? 0) / 1000).formatted(), disclosure: false)
                CloudRow(title: "保持登录", symbol: "key", value: store.credentials?.refreshExpiresAt != nil ? "已开启" : "未开启", disclosure: false)
                if let expiry = store.credentials?.refreshExpiresAt {
                    CloudRow(title: "设备授权到期", symbol: "calendar", value: Date(timeIntervalSince1970: expiry / 1000).formatted(), disclosure: false)
                }
            }
            Text("登录凭据由 iPhone 钥匙串保存，仅限本设备使用").font(.footnote)
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct ConnectionView: View {
    @Bindable var store: CloudStore
    var body: some View {
        CloudPage(title: "检查云端连接") {
            CloudCard {
                CloudRow(title: "安全连接", symbol: "lock.shield", value: "HTTPS", disclosure: false)
                CloudRow(title: "最近同步", symbol: "clock", value: store.lastSync?.formatted(date: .omitted, time: .standard) ?? "尚未同步", disclosure: false)
            }
            Button("检查连接") { Task { await store.refresh() } }.buttonStyle(PrimaryCloudButton())
        }.navigationBarTitleDisplayMode(.inline)
    }
}
struct HelpView: View {
    var body: some View {
        CloudPage(title: "帮助中心") {
            CloudCard {
                NavigationLink { GuideView(title: "登录与账号", text: "使用私人服务端提供的账号、成员 ID 和设备 ID 登录，并输入密码及验证器当前六位代码。设备 ID 标识此客户端；账号授权决定可使用的网关与 SIM。") } label: { CloudRow(title: "登录与账号", symbol: "person") }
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
                CloudRow(title: "AirSIM Cloud", symbol: "phone.connection", value: "2.0.0", disclosure: false)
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
        CloudPage(title: "系统权限与后台") {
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
    var body: some View {
        CloudPage(title: "通讯录") {
            CloudSearchField(title: "搜索姓名或号码", text: $query)
            if store.contacts.isEmpty {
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
        }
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
            ForEach(contact.numbers, id: \.self) { number in
                Button { store.dialedNumber = number.filter { "+0123456789*#".contains($0) }; store.tab = 1 } label: { CloudCard { CloudRow(title: number, symbol: "phone") } }
            }
        }.navigationBarTitleDisplayMode(.inline)
    }
}
