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
        NativeSettingsPage(title: "账号与安全") {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 80, weight: .ultraLight))
                        .symbolRenderingMode(.hierarchical).foregroundStyle(.gray).accessibilityHidden(true)
                    Text(model.profile?.name ?? store.credentials?.session.principalId ?? "")
                        .font(.title2).multilineTextAlignment(.center)
                    Text("Voxora 账号").font(.subheadline).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
            }.listRowBackground(Color.clear)
            Section("安全") {
                if let username = model.profile?.username { NativeValueRow(title: "用户名", value: username) }
                NavigationLink { ChangeUsernameView(store: store) } label: { CloudRow(title: "修改用户名", symbol: "person.crop.circle", disclosure: false) }
                NavigationLink { ChangePasswordView(store: store) } label: { CloudRow(title: "修改密码", symbol: "lock", disclosure: false) }

                NavigationLink("通行密钥与 Apple 登录") { NativeLoginSettingsView(store: store) }

                NativeValueRow(title: "角色", value: model.profile?.roleLabel ?? "尚未确认")

                NavigationLink { SessionDetailView(store: store) } label: { CloudRow(title: "此设备会话", symbol: "iphone", disclosure: false) }

                NavigationLink { AccountSessionsView(store: store) } label: { CloudRow(title: "登录设备与会话", symbol: "rectangle.stack.person.crop", disclosure: false) }
            }
            if model.canManageMembers(store) {
                Section("管理") {
                    NavigationLink { MembersView(store: store) } label: {
                        CloudRow(title: "成员管理", symbol: "person.2", disclosure: false)
                    }
                }
            }
            Section {
                NavigationLink { DeleteAccountView(store:store) } label: {
                    Text("注销本人账号").foregroundStyle(.red)
                }.accessibilityIdentifier("account.delete")
                Button("退出登录", role: .destructive) { confirm = true }
                    .frame(maxWidth: .infinity).buttonStyle(.borderless).disabled(store.busy)
            }
        }.navigationBarTitleDisplayMode(.inline)
            .task(id: store.credentials?.authorizationIdentity) { await model.loadProfile(store) }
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
    @State private var email = ""
    @State private var role = AccountRole.operator
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    init(store: CloudStore, model: AccountManager = AccountManager()) {
        self.store = store; _model = State(initialValue: model)
    }
    var body: some View {
        NativeSettingsPage(title: "成员管理") {
            if model.canManageMembers(store) {
            Section {
                if model.members.isEmpty { CloudRow(title: model.loading ? "正在读取成员" : "暂无成员资料", symbol: "person.2", disclosure: false) }
                ForEach(model.members) { member in
                    NavigationLink { MemberDetailView(store: store, member: member) } label: {
                        NativeValueRow(title: member.name, value: "\(member.roleLabel) · \(member.status.label)")
                    }
                }
            }
            Section("新建成员") {
            AccountInput(title: "用户名（3–32 位）", text: $principal).accessibilityIdentifier("members.new.id")
            AccountInput(title: "成员名称", text: $name).accessibilityIdentifier("members.new.name")
                if model.profile?.loginVerification == .email {
                    AccountInput(title: "接收验证码的邮箱", text: $email).keyboardType(.emailAddress).accessibilityIdentifier("members.new.email")
                }
                Picker("成员权限", selection: $role) {
                    ForEach(model.profile?.platformAdministrator == true ? [AccountRole.operator, AccountRole.viewer] : AccountRole.allCases) { item in Text(item.label).tag(item) }
                }.font(.body).frame(minHeight: 52)
            }
            Button("新建账号") {
                Task {
                    if await model.createMember(store, principal: principal.trimmingCharacters(in: .whitespacesAndNewlines), name: name.trimmingCharacters(in: .whitespacesAndNewlines), role: role, email: email.trimmingCharacters(in: .whitespacesAndNewlines)) { principal = ""; name = ""; email = "" }
                }
            }.buttonStyle(.borderless).disabled(model.busy || !AccountFormValidation.username(principal.trimmingCharacters(in: .whitespacesAndNewlines)) || !AccountFormValidation.name(name.trimmingCharacters(in: .whitespacesAndNewlines)))
                .accessibilityIdentifier("members.create")
            Text(model.profile?.platformAdministrator == true ? "每位新用户均拥有独立租户，初始密码只显示一次；网关、消息与设备密钥分别隔离。" : model.profile?.loginVerification == .email ? "初始密码只显示一次，登录验证码发送至成员绑定邮箱。修改权限后需要重新登录。" : "新账号的初始登录资料只显示一次。修改权限后需要重新登录。")
                .font(.footnote).foregroundStyle(p.subtle)
            } else { Text("正在核对管理权限").foregroundStyle(.secondary) }
        }.navigationBarTitleDisplayMode(.inline)
            .task(id: store.credentials?.authorizationIdentity) { await model.loadProfile(store); if model.canManageMembers(store) { await model.loadMembers(store) } }
            .refreshable { await model.loadProfile(store); if model.canManageMembers(store) { await model.loadMembers(store) } }
            .modifier(AccountFeedback(model: model, store: store))
            .sheet(item: $model.created, onDismiss: { model.created = nil }) { _ in
                OneTimeAccountView(credentials: $model.created)
                    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible).interactiveDismissDisabled()
            }
            .onChange(of: phase) { _, value in if value == .background { model.created = nil } }
            .onChange(of: model.profile?.role) { _, role in if let role, role != .owner { dismiss() } }
            .onChange(of: model.profile?.platformAdministrator) { _, allowed in if allowed == false { dismiss() } }
    }
}

struct MemberDetailView: View {
    @Bindable var store: CloudStore
    let member: AccountMember
    @State private var model: AccountManager
    @State private var role: AccountRole
    @State private var status: MemberStatus
    @State private var confirm = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    private var protectedAdministrator: Bool { model.profile?.platformAdministrator == true && member.platformAdministrator == true }
    init(store: CloudStore, member: AccountMember, model: AccountManager = AccountManager()) {
        self.store = store; self.member = member; _model = State(initialValue: model)
        _role = State(initialValue: member.role); _status = State(initialValue: member.status)
    }
    var body: some View {
        NativeSettingsPage(title: member.name) {
            if model.canManageMembers(store) {
            Section {
                NativeValueRow(title: "用户名", value: member.username ?? member.id)
                if model.profile?.platformAdministrator == true && member.role == .owner {
                    NativeValueRow(title: "权限", value: protectedAdministrator ? "管理员" : "普通用户")
                } else {
                    Picker("成员权限", selection: $role) { ForEach(model.profile?.platformAdministrator == true ? [AccountRole.operator, AccountRole.viewer] : AccountRole.allCases) { Text($0.label).tag($0) } }.frame(minHeight: 52)
                }

                Picker("账号状态", selection: $status) { ForEach(MemberStatus.allCases) { item in Text(model.profile?.platformAdministrator == true && item == .revoked ? "删除（不可恢复）" : item.label).tag(item) } }.frame(minHeight: 52)
            }.disabled(member.status == .revoked || protectedAdministrator)
            Text(protectedAdministrator ? "平台管理员不能在此停用或删除。" : model.profile?.platformAdministrator == true ? "此用户拥有独立租户。停用会撤销登录；删除会永久清除账号及该租户的云端资料，无法恢复。" : member.status == .revoked ? "已撤销的账号不能恢复。" : "更改角色或状态后，该成员需要重新登录。必须保留至少一位有效所有者。")
                .font(.footnote).foregroundStyle(p.subtle)
            Button(model.profile?.platformAdministrator == true && status == .revoked ? "删除用户" : "保存更改") { confirm = true }.buttonStyle(.borderless)
                .disabled(model.busy || model.profile?.role != .owner || member.status == .revoked || protectedAdministrator || (role == member.role && status == member.status))
            } else { Text("正在核对管理权限").foregroundStyle(.secondary) }
        }.navigationBarTitleDisplayMode(.inline).task(id: store.credentials?.authorizationIdentity) { await model.loadProfile(store) }
            .modifier(AccountFeedback(model: model, store: store))
            .confirmationDialog(model.profile?.platformAdministrator == true && status == .revoked ? "删除独立租户用户" : "保存成员更改", isPresented: $confirm, titleVisibility: .visible) {
                Button(status == .revoked ? (model.profile?.platformAdministrator == true ? "永久删除用户" : "撤销该成员") : "确认保存", role: status == .revoked ? .destructive : nil) {
                    Task { if await model.updateMember(store, member: member, role: role, status: status) { dismiss() } }
                }
                Button("取消", role: .cancel) {}
            } message: { Text(model.profile?.platformAdministrator == true && status == .revoked ? "将永久删除 \(member.name) 的账号及该独立租户的云端资料，无法恢复。" : "\(member.name) · \(role.label) · \(status.label)") }
    }
}

struct ChangeUsernameView: View {
    @Bindable var store: CloudStore
    @State private var model = AccountManager()
    @State private var username = ""
    @State private var confirm = false
    var body: some View {
        NativeSettingsPage(title: "修改用户名") {
            AccountInput(title: "新用户名", text: $username)
            Text("3–32 位，以字母开头，可包含数字、点、下划线和短横线。修改后使用新用户名重新登录。")
                .font(.footnote).foregroundStyle(.secondary)
            Button("重新验证身份") { model.needsReauthentication = true }.buttonStyle(.borderless)
            Button("确认修改") { confirm = true }.buttonStyle(.borderless)
                .disabled(model.busy || !AccountFormValidation.username(username))
        }.modifier(AccountFeedback(model: model, store: store))
            .confirmationDialog("修改用户名并退出登录", isPresented: $confirm, titleVisibility: .visible) {
                Button("确认修改") { Task { _ = await model.changeUsername(store, username: username) } }
                Button("取消", role: .cancel) {}
            }
    }
}

struct ChangePasswordView: View {
    @Bindable var store: CloudStore
    @State private var model = AccountManager()
    @State private var password = ""
    @State private var repeated = ""
    @State private var confirm = false
    private enum Field: Hashable { case password, repeated }
    @FocusState private var focused: Field?
    @ScaledMetric(relativeTo: .body) private var inputSize: CGFloat = 16
    @Environment(\.palette) private var p
    var body: some View {
        NativeSettingsPage(title: "修改密码") {
            Section { NativeValueRow(title: "验证方式", value: model.profile == nil ? "正在读取" : model.profile?.loginVerification == .password ? "用户名与密码" : model.profile?.loginVerification == .email ? "密码与邮箱验证码" : "密码与验证码") }
            Button("重新验证身份") { model.needsReauthentication = true }.buttonStyle(.borderless)
            FloatingLabelField(title: "新密码（至少 12 位）", hasText: !password.isEmpty, focused: focused == .password) {
                SecureField("", text: $password).textContentType(.newPassword).font(.system(size: inputSize)).frame(minHeight: 44)
                    .focused($focused, equals: .password).submitLabel(.next).onSubmit { focused = .repeated }
                    .accessibilityLabel("新密码（至少 12 位）").accessibilityIdentifier("password.new")
            }.listRowSeparator(.hidden)
            FloatingLabelField(title: "再次输入新密码", hasText: !repeated.isEmpty, focused: focused == .repeated) {
                SecureField("", text: $repeated).textContentType(.newPassword).font(.system(size: inputSize)).frame(minHeight: 44)
                    .focused($focused, equals: .repeated).submitLabel(.done).onSubmit { focused = nil }
                    .accessibilityLabel("再次输入新密码").accessibilityIdentifier("password.repeat")
            }.listRowSeparator(.hidden)
            if !password.isEmpty {
                Label(AccountFormValidation.password(password) ? "密码长度符合要求" : "请使用至少 12 个字符",
                    systemImage: AccountFormValidation.password(password) ? "checkmark.circle" : "info.circle")
                    .font(.footnote).foregroundStyle(AccountFormValidation.password(password) ? p.positive : p.negative)
                    .accessibilityIdentifier("password.strength")
            }
            if !repeated.isEmpty && password != repeated {
                Text("两次输入的密码不一致").font(.footnote).foregroundStyle(p.negative).accessibilityIdentifier("password.mismatch")
            }
            Text("修改成功后，当前成员的所有设备都会退出登录。验证身份后，请在五分钟内完成修改。")
                .font(.footnote).foregroundStyle(p.subtle)
            Button("确认修改") { confirm = true }.buttonStyle(.borderless)
                .disabled(model.busy || !AccountFormValidation.password(password) || password != repeated)
                .accessibilityIdentifier("password.submit")
        }.navigationBarTitleDisplayMode(.inline).modifier(AccountFeedback(model: model, store: store))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if focused != nil {
                    HStack { Spacer(); Button("完成") { focused = nil }.accessibilityIdentifier("password.dismissKeyboard") }
                        .padding(.horizontal, 20).frame(minHeight: 44).background(.bar)
                }
            }
            .task(id: store.credentials?.authorizationIdentity) { await model.loadProfile(store) }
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
        NativeSettingsPage(title: "登录设备与会话") {
            Section {
                ForEach(model.sessions) { session in
                    NavigationLink { AccountSessionRecordView(store: store, session: session) } label: {
                        CloudRow(title: session.name, symbol: session.platform == "ios" ? "iphone" : "display", value: session.current ? "此设备" : session.principalId, disclosure: false)
                    }
                }
            }
            if model.sessions.isEmpty { EmptyCloudView(title: model.loading ? "正在读取会话" : "暂无会话资料", message: "下拉刷新可重新获取登录设备状态", symbol: "rectangle.stack.person.crop") }
            if model.hasMoreSessions { Button("加载更多") { Task { await model.loadSessions(store, reset: false) } }.buttonStyle(.borderless).disabled(model.loading) }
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
        NativeSettingsPage(title: "登录会话") {
            Section {
                NativeValueRow(title: "设备", value: session.name)
                NativeValueRow(title: "成员", value: session.principalId)
                NativeValueRow(title: "状态", value: session.valid(at: Date().timeIntervalSince1970 * 1000) ? "有效" : "已失效")
                NativeValueRow(title: "最近活跃", value: cloudDate(session.lastSeenAt))
                NativeValueRow(title: "到期时间", value: cloudDate(session.absoluteExpiresAt))
            }
            if session.revokedAt == nil {
                Button(session.current ? "退出此设备" : "撤销该会话", role: .destructive) { confirm = true }.buttonStyle(.borderless).disabled(model.busy)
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
                    Text("账号：\(value.username ?? value.principalId)").font(.system(size: 13, design: .monospaced))
                    Text("初始密码：\(value.temporaryPassword)").font(.system(size: 13, design: .monospaced)).privacySensitive()
                    if let uri = value.totpUri { Text("验证器：\(uri)").font(.system(size: 12, design: .monospaced)).privacySensitive() }
                    if value.verification == .email { Text("登录验证码发送至成员绑定的邮箱。") }
                } else { Text("账号资料已隐藏").font(.footnote).foregroundStyle(p.subtle) }
                Button("完成") { credentials = nil; dismiss() }.buttonStyle(.borderless)
            }.padding(24)
        }.background(p.background).foregroundStyle(p.text).onDisappear { credentials = nil }
    }
}

struct AccountFeedback: ViewModifier {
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
    @State private var verification = LoginVerification()
    private enum Field: Hashable { case password, code }
    @FocusState private var editing: Field?
    @ScaledMetric(relativeTo: .body) private var inputSize: CGFloat = 16
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    var body: some View {
        NativeSettingsPage(title: "验证身份") {
            Text(store.credentials?.session.loginName ?? "验证当前账号").font(.headline)
            FloatingLabelField(title: "当前密码", hasText: !password.isEmpty, focused: editing == .password) {
                SecureField("", text: $password).textContentType(.password).font(.system(size: inputSize))
                    .focused($editing, equals: .password).accessibilityLabel("当前密码")
            }.listRowSeparator(.hidden)
            if verification.mode == .email || verification.mode == .totp {
                FloatingLabelField(title: verification.codePrompt, hasText: !totp.isEmpty, focused: editing == .code) {
                    TextField("", text: $totp).textContentType(.oneTimeCode).keyboardType(.numberPad)
                        .font(.system(size: inputSize)).focused($editing, equals: .code).accessibilityLabel(verification.codePrompt)
                        .onChange(of: totp) { _, value in let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6)); if digits != value { totp = digits } }
                }.listRowSeparator(.hidden)
            }
            if verification.mode == .email {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let wait = max(0, Int(ceil(verification.resendAt.timeIntervalSince(context.date))))
                    Button(wait > 0 ? "\(wait) 秒后重新发送" : "发送邮箱验证码") {
                        guard let auth = store.credentials else { return }
                        editing = nil; totp = ""
                        Task { await verification.send(store.api, account: auth.session.accountId, member: auth.session.principalId, device: auth.session.deviceId, password: password) }
                    }.disabled(wait > 0 || verification.sending || password.isEmpty)
                }
            }
            if let failure = verification.errorMessage { Text(failure).font(.footnote).foregroundStyle(p.negative) }
            if let error { Text(error).font(.footnote).foregroundStyle(p.negative) }
            Button("确认验证") {
                guard let auth = store.credentials else { dismiss(); return }
                Task {
                    let accepted = await store.signIn(account: auth.session.accountId, member: auth.session.principalId, device: auth.session.deviceId, password: password, totp: totp, rememberDevice: auth.refreshExpiresAt != nil, reportError: false, emailChallenge: verification.challenge)
                    password = ""; totp = ""
                    if accepted { dismiss() } else { error = "验证未完成，请检查当前登录信息" }
                }
            }.buttonStyle(.borderless).disabled(store.busy || verification.sending || !verification.canSubmit || password.isEmpty || (verification.mode != .password && totp.count != 6))
        }.navigationBarTitleDisplayMode(.inline).toolbar { Button("取消") { dismiss() } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if editing != nil { HStack { Spacer(); Button("完成") { editing = nil } }.padding(.horizontal, 20).frame(minHeight: 44).background(.bar) }
            }
            .task { await verification.load(store.api) }
            .onChange(of: password) { _, _ in verification.invalidate(); totp = "" }
            .onDisappear { password = ""; totp = "" }
    }
}
private struct AccountInput: View {
    @FocusState private var focused: Bool
    @ScaledMetric(relativeTo: .body) private var inputSize: CGFloat = 16
    let title: String
    @Binding var text: String
    var body: some View {
        FloatingLabelField(title: title, hasText: !text.isEmpty, focused: focused) {
            TextField("", text: $text).font(.system(size: inputSize)).focused($focused).accessibilityLabel(title)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }.listRowSeparator(.hidden)
    }
}
