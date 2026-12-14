import SwiftUI

struct DeleteAccountView: View {
    @Bindable var store: CloudStore
    @State private var model = AccountManager()
    @State private var password = ""
    @State private var confirm = false
    @FocusState private var focused: Bool
    @ScaledMetric(relativeTo: .body) private var inputSize: CGFloat = 16
    var body: some View {
        NativeSettingsPage(title: "注销本人账号") {
            Section {
                Text("永久删除本人的登录资料、邮箱绑定和服务端会话，撤销本人的推送授权。共享租户中其他成员和业务记录保留；只有你一名成员时，该租户的业务数据和网关密钥一并移除。")
                Text("共享租户的最后一位管理员需先将管理权交给另一位有效成员。正在通话或保存录音时请先结束操作。")
                Text("此 iPhone 当前账号的应用内录音、留言及端点密钥也将清理。已导出、已分享、系统通讯录、运营商及备份副本不因注销自动删除；安全审计及不可重用的租户标记按隐私声明保留。")
            }
            Section("核验本人身份") {
                FloatingLabelField(title: "当前密码", hasText: !password.isEmpty, focused: focused) {
                    SecureField("", text: $password).textContentType(.password).focused($focused)
                        .font(.system(size: inputSize)).frame(minHeight: 44).accessibilityLabel("当前密码")
                        .submitLabel(.done).onSubmit { focused = false }.accessibilityIdentifier("account.delete.password")
                }.listRowSeparator(.hidden)
                Text("服务端要求最近五分钟内完成登录验证；若提示重新验证，请先重新登录。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Button("永久注销本人账号",role:.destructive) { focused = false; confirm = true }
                    .disabled(model.busy || password.isEmpty).accessibilityIdentifier("account.delete.submit")
            }
        }.navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if focused { HStack { Spacer(); Button("完成") { focused = false } }.padding(.horizontal, 20).frame(minHeight: 44).background(.bar) }
            }
            .onDisappear { password = ""; focused = false }
            .modifier(AccountFeedback(model:model,store:store))
            .confirmationDialog("永久注销本人账号？",isPresented:$confirm,titleVisibility:.visible) {
                Button("确认永久注销",role:.destructive) {
                    let entered = password; password = ""
                    Task { _ = await model.deleteSelf(store,password:entered) }
                }
                Button("取消",role:.cancel) { }
            } message: { Text("此操作不能恢复。账号注销后所有设备上的本人登录均失效。") }
    }
}
