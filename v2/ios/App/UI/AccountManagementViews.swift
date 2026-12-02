import SwiftUI

struct AccountSecurityView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var model: AccountManager
    @State private var confirm = false
    init(store: CloudStore, model: AccountManager = AccountManager()) {
        self.store = store; _model = State(initialValue: model)
    }
    var body: some View {
        CloudPage(title: "账号与安全") {
            HStack(spacing: 8) {
                Text("我的账号").font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 44).background(p.card, in: RoundedRectangle(cornerRadius: 10))
                NavigationLink { MembersView(store: store) } label: { Text("成员管理").font(.system(size: 13)).frame(maxWidth: .infinity, minHeight: 44) }
                    .disabled(model.profile?.role != .owner)
            }.padding(4).background(p.input, in: RoundedRectangle(cornerRadius: 12))
            CloudCard {
                HStack(spacing: 14) {
                    Image(systemName: "person").font(.system(size: 22)).foregroundStyle(p.tint).frame(width: 52, height: 52).background(p.tint.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.profile?.displayName.isEmpty == false ? model.profile!.displayName : store.credentials?.session.principalId ?? "").font(.system(size: 17, weight: .semibold))
                        Text(store.credentials?.session.accountId ?? "").font(.caption).foregroundStyle(p.subtle)
                    }
                    Spacer()
                }.padding(.vertical, 16)
            }
            Text("安全").font(.caption).foregroundStyle(p.subtle)
            CloudCard {
                NavigationLink { ChangePasswordView(store: store) } label: { CloudRow(title: "修改密码", symbol: "lock") }
                Divider().overlay(p.separator)
                CloudRow(title: "角色", symbol: "person.badge.key", value: model.profile?.role.label ?? "尚未确认", disclosure: false)
                Divider().overlay(p.separator)
                NavigationLink { SessionDetailView(store: store) } label: { CloudRow(title: "此设备会话", symbol: "iphone") }
                Divider().overlay(p.separator)
                NavigationLink { AccountSessionsView(store: store) } label: { CloudRow(title: "登录设备与会话", symbol: "rectangle.stack.person.crop") }
            }
            Button("退出登录", role: .destructive) { confirm = true }.buttonStyle(AccountSecondaryButton(destructive: true)).disabled(store.busy)
        }.navigationBarTitleDisplayMode(.inline)
            .task { await model.loadProfile(store) }
            .modifier(AccountFeedback(model: model, store: store))
            .confirmationDialog("退出此设备", isPresented: $confirm, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) { Task { await store.signOut() } }
                Button("取消", role: .cancel) {}
            } message: { Text("撤销此设备当前登录，并清除本机保存的会话。") }
    }
}

struct MembersView: View {
    @Bindable var store: CloudStore
    @Environment(\.palette) private var p
    @State private var model: AccountManager
    @State private var principal = ""
    @State private var name = ""
    @State private var role = AccountRole.operator
    @Environment(\.scenePhase) private var phase
    init(store: CloudStore, model: AccountManager = AccountManager()) {
        self.store = store; _model = State(initialValue: model)
    }
    var body: some View {
        CloudPage(title: "成员管理") {
            CloudCard {
                if model.members.isEmpty { CloudRow(title: model.loading ? "正在读取成员" : "暂无成员资料", symbol: "person.2", disclosure: false) }
                ForEach(model.members) { member in
                    NavigationLink { MemberDetailView(store: store, member: member) } label: {
                        CloudRow(title: member.name, symbol: "person", value: "\(member.role.label) · \(member.status.label)")
                    }
                    if member.id != model.members.last?.id { Divider().overlay(p.separator) }
                }
            }
            Text("新建成员").font(.caption).foregroundStyle(p.subtle)
            AccountInput(title: "成员 ID（至少 3 位）", text: $principal).accessibilityIdentifier("members.new.id")
            AccountInput(title: "成员名称", text: $name).accessibilityIdentifier("members.new.name")
            CloudCard {
                Picker("成员权限", selection: $role) {
                    ForEach(AccountRole.allCases) { item in Text(item.label).tag(item) }
                }.font(.system(size: 15)).frame(minHeight: 52)
            }
            Button("新建账号") {
                Task {
                    if await model.createMember(store, principal: principal.trimmingCharacters(in: .whitespacesAndNewlines), name: name.trimmingCharacters(in: .whitespacesAndNewlines), role: role) { principal = ""; name = "" }
                }
            }.buttonStyle(PrimaryCloudButton()).disabled(model.busy || model.profile?.role != .owner || !AccountFormValidation.memberID(principal.trimmingCharacters(in: .whitespacesAndNewlines)) || !AccountFormValidation.name(name.trimmingCharacters(in: .whitespacesAndNewlines)))
                .accessibilityIdentifier("members.create")
            Text("新账号的初始密码和验证器资料只显示一次。修改权限会使该成员已登录的会话失效。")
                .font(.footnote).foregroundStyle(p.subtle)
        }.navigationBarTitleDisplayMode(.inline)
            .task { await model.loadProfile(store); if model.profile?.role == .owner { await model.loadMembers(store) } }
            .refreshable { await model.loadMembers(store) }
            .modifier(AccountFeedback(model: model, store: store))
            .sheet(item: $model.created, onDismiss: { model.created = nil }) { _ in
                OneTimeAccountView(credentials: $model.created)
                    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).interactiveDismissDisabled()
            }
            .onChange(of: phase) { _, value in if value == .background { model.created = nil } }
    }
}

struct MemberDetailView: View {
    @Bindable var store: CloudStore
    let member: AccountMember
    @State private var model = AccountManager()
    @State private var role: AccountRole
    @State private var status: MemberStatus
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    init(store: CloudStore, member: AccountMember) {
        self.store = store; self.member = member
        _role = State(initialValue: member.role); _status = State(initialValue: member.status)
    }
    var body: some View {
        CloudPage(title: member.name) {
            CloudCard {
                CloudRow(title: "成员 ID", symbol: "person", value: member.id, disclosure: false)
                Picker("成员权限", selection: $role) { ForEach(AccountRole.allCases) { Text($0.label).tag($0) } }.frame(minHeight: 52)
                Divider().overlay(p.separator)
                Picker("账号状态", selection: $status) { ForEach(MemberStatus.allCases) { Text($0.label).tag($0) } }.frame(minHeight: 52)
            }.disabled(member.status == .revoked)
            Text(member.status == .revoked ? "已撤销的账号不能恢复。" : "更改角色或状态后，该成员需要重新登录。必须保留至少一位有效所有者。")
                .font(.footnote).foregroundStyle(p.subtle)
            Button("保存更改") { confirm = true }.buttonStyle(PrimaryCloudButton())
                .disabled(model.busy || model.profile?.role != .owner || member.status == .revoked || (role == member.role && status == member.status))
        }.navigationBarTitleDisplayMode(.inline).task { await model.loadProfile(store) }
            .modifier(AccountFeedback(model: model, store: store))
            .confirmationDialog("保存成员更改", isPresented: $confirm, titleVisibility: .visible) {
                Button(status == .revoked ? "撤销该成员" : "确认保存", role: status == .revoked ? .destructive : nil) {
                    Task { if await model.updateMember(store, member: member, role: role, status: status) { dismiss() } }
                }
                Button("取消", role: .cancel) {}
            } message: { Text("\(member.name) · \(role.label) · \(status.label)") }
    }
}

struct ChangePasswordView: View {
    @Bindable var store: CloudStore
    @State private var model = AccountManager()
    @State private var password = ""
    @State private var repeated = ""
    @State private var confirm = false
    @Environment(\.palette) private var p
    var body: some View {
        CloudPage(title: "修改密码") {
            CloudCard { CloudRow(title: "验证方式", symbol: "lock.shield", value: "密码与验证器", disclosure: false) }
            Button("重新验证身份") { model.needsReauthentication = true }.buttonStyle(AccountSecondaryButton())
            SecureField("新密码（至少 12 位）", text: $password, prompt: Text("新密码（至少 12 位）").foregroundColor(p.subtle))
                .textContentType(.newPassword).padding(14).background(p.input, in: RoundedRectangle(cornerRadius: 12)).accessibilityIdentifier("password.new")
            SecureField("再次输入新密码", text: $repeated, prompt: Text("再次输入新密码").foregroundColor(p.subtle))
                .textContentType(.newPassword).padding(14).background(p.input, in: RoundedRectangle(cornerRadius: 12)).accessibilityIdentifier("password.repeat")
            Text("修改成功后，当前成员的所有设备都会退出登录。验证身份后，请在五分钟内完成修改。")
                .font(.footnote).foregroundStyle(p.subtle)
            Button("确认修改") { confirm = true }.buttonStyle(PrimaryCloudButton())
                .disabled(model.busy || !AccountFormValidation.password(password) || password != repeated)
                .accessibilityIdentifier("password.submit")
        }.navigationBarTitleDisplayMode(.inline).modifier(AccountFeedback(model: model, store: store))
            .confirmationDialog("修改密码并退出所有设备", isPresented: $confirm, titleVisibility: .visible) {
                Button("确认修改", role: .destructive) {
                    Task { _ = await model.changePassword(store, password: password); password = ""; repeated = "" }
                }
                Button("取消", role: .cancel) {}
            }
            .onDisappear { password = ""; repeated = "" }
    }
}

struct AccountSessionsView: View {
    @Bindable var store: CloudStore
    @State private var model: AccountManager
    @Environment(\.palette) private var p
    init(store: CloudStore, model: AccountManager = AccountManager()) {
        self.store = store; _model = State(initialValue: model)
    }
    var body: some View {
        CloudPage(title: "登录设备与会话") {
            CloudCard {
                ForEach(model.sessions) { session in
                    NavigationLink { AccountSessionRecordView(store: store, session: session) } label: {
                        CloudRow(title: session.name, symbol: session.platform == "ios" ? "iphone" : "display", value: session.current ? "此设备" : session.principalId)
                    }
                    if session.id != model.sessions.last?.id { Divider().overlay(p.separator) }
                }
            }
            if model.sessions.isEmpty { EmptyCloudView(title: model.loading ? "正在读取会话" : "暂无会话资料", message: "下拉刷新可重新获取登录设备状态", symbol: "rectangle.stack.person.crop") }
            if model.hasMoreSessions { Button("加载更多") { Task { await model.loadSessions(store, reset: false) } }.buttonStyle(AccountSecondaryButton()).disabled(model.loading) }
        }.navigationBarTitleDisplayMode(.inline).task { await model.loadSessions(store) }
            .refreshable { await model.loadSessions(store) }.modifier(AccountFeedback(model: model, store: store))
    }
}
struct AccountSessionRecordView: View {
    @Bindable var store: CloudStore
    let session: AccountSession
    @State private var model = AccountManager()
    @State private var confirm = false
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        CloudPage(title: "登录会话") {
            CloudCard {
                CloudRow(title: "设备", symbol: "iphone", value: session.name, disclosure: false)
                CloudRow(title: "成员", symbol: "person", value: session.principalId, disclosure: false)
                CloudRow(title: "状态", symbol: "lock.shield", value: session.valid(at: Date().timeIntervalSince1970 * 1000) ? "有效" : "已失效", disclosure: false)
                CloudRow(title: "最近活跃", symbol: "clock", value: accountDate(session.lastSeenAt), disclosure: false)
                CloudRow(title: "到期时间", symbol: "calendar", value: accountDate(session.absoluteExpiresAt), disclosure: false)
            }
            if session.revokedAt == nil {
                Button(session.current ? "退出此设备" : "撤销该会话", role: .destructive) { confirm = true }.buttonStyle(AccountSecondaryButton(destructive: true)).disabled(model.busy)
            }
            Text("撤销后，该会话不能继续访问云端。其他会话按各自授权状态保留。")
                .font(.footnote).foregroundStyle(p.subtle)
        }.navigationBarTitleDisplayMode(.inline).modifier(AccountFeedback(model: model, store: store))
            .confirmationDialog("撤销登录会话", isPresented: $confirm, titleVisibility: .visible) {
                Button("确认撤销", role: .destructive) { Task { if await model.revokeSession(store, session: session) { dismiss() } } }
                Button("取消", role: .cancel) {}
            }
    }
}

struct OneTimeAccountView: View {
    @Binding var credentials: OneTimeMemberCredentials?
    @Environment(\.palette) private var p
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("一次性账号资料").font(.title2.weight(.semibold))
                Text("请立即保存在安全位置。关闭后不会再次显示。")
                    .font(.footnote).foregroundStyle(p.secondary)
                if phase == .active, let value = credentials {
                    Text("账号：\(value.principalId)").font(.system(size: 13, design: .monospaced))
                    Text("初始密码：\(value.temporaryPassword)").font(.system(size: 13, design: .monospaced)).privacySensitive()
                    Text("验证器：\(value.totpUri)").font(.system(size: 12, design: .monospaced)).privacySensitive()
                } else { Text("账号资料已隐藏").font(.footnote).foregroundStyle(p.subtle) }
                Button("完成") { credentials = nil; dismiss() }.buttonStyle(PrimaryCloudButton())
            }.padding(24)
        }.background(p.background).foregroundStyle(p.text).onDisappear { credentials = nil }
    }
}

private struct AccountFeedback: ViewModifier {
    @Bindable var model: AccountManager
    let store: CloudStore
    func body(content: Content) -> some View {
        content.alert("账号与安全", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("知道了", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
            .sheet(isPresented: $model.needsReauthentication) { NavigationStack { AccountReauthenticationView(store: store) } }
            .overlay { if model.busy { ProgressView().padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
    }
}
private struct AccountReauthenticationView: View {
    @Bindable var store: CloudStore
    @State private var password = ""
    @State private var totp = ""
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    var body: some View {
        CloudPage(title: "验证身份") {
            Text(store.credentials?.session.principalId ?? "").font(.headline)
            SecureField("当前密码", text: $password, prompt: Text("当前密码").foregroundColor(p.subtle)).textContentType(.password).padding(14).background(p.input, in: RoundedRectangle(cornerRadius: 12))
            TextField("六位验证器代码", text: $totp, prompt: Text("六位验证器代码").foregroundColor(p.subtle)).textContentType(.oneTimeCode).keyboardType(.numberPad).padding(14).background(p.input, in: RoundedRectangle(cornerRadius: 12))
            if let error { Text(error).font(.footnote).foregroundStyle(p.negative) }
            Button("确认验证") {
                guard let auth = store.credentials else { dismiss(); return }
                Task {
                    let accepted = await store.signIn(account: auth.session.accountId, member: auth.session.principalId, device: auth.session.deviceId, password: password, totp: totp, rememberDevice: auth.refreshExpiresAt != nil, reportError: false)
                    password = ""; totp = ""
                    if accepted { dismiss() } else { error = "验证未完成，请检查密码与当前六位验证码" }
                }
            }.buttonStyle(PrimaryCloudButton()).disabled(store.busy || password.isEmpty || totp.count != 6)
        }.navigationBarTitleDisplayMode(.inline).toolbar { Button("取消") { dismiss() } }
            .onDisappear { password = ""; totp = "" }
    }
}
private struct AccountInput: View {
    @Environment(\.palette) private var p
    let title: String
    @Binding var text: String
    var body: some View {
        TextField(title, text: $text, prompt: Text(title).foregroundColor(p.subtle)).font(.system(size: 15))
            .textInputAutocapitalization(.never).autocorrectionDisabled().padding(14).background(p.input, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(p.separator, lineWidth: 0.5))
    }
}
private struct AccountSecondaryButton: ButtonStyle {
    @Environment(\.palette) private var p
    @Environment(\.isEnabled) private var enabled
    var destructive = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(enabled ? (destructive ? p.negative : p.tint) : p.subtle)
            .background(p.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(p.tint.opacity(0.35), lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}
private func accountDate(_ time: Double) -> String {
    Date(timeIntervalSince1970: time / 1000).formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier: "zh_Hans_CN")))
}
