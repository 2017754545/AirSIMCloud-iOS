import SwiftUI

struct E2EKeysView: View {
    @Bindable var store: CloudStore
    @State private var account = AccountManager()
    @State private var scanning = false
    @State private var resumeGateway: String?
    @State private var revision = UUID()
    @Environment(\.palette) private var p
    var body: some View {
        NativeSettingsPage(title: "设备加密") {
            if account.loadingProfile { ProgressView("正在读取设备授权…") }
            if let error = account.errorMessage {
                Section {
                    Text(error).font(.footnote).foregroundStyle(p.negative)
                    Button("重新读取设备授权") { Task { await account.loadProfile(store) } }
                }
            }
            Section {
                ForEach(store.gateways) { gateway in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(gateway.name)
                        Text(status(gateway.gatewayId)).font(.footnote).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                    if account.canManageGateways(store), hasPending(gateway.gatewayId) {
                        Button("继续配对") { resumeGateway = gateway.gatewayId; scanning = true }.frame(minHeight: 44)
                    }
                }
                if store.gateways.isEmpty { Text("扫描安卓网关的二维码即可添加设备并自动配置加密。") }
            } footer: { Text("端点私钥在各自设备生成并保护保存。仅完成扫码认证的网关才可用于加密通信。") }
            if account.canManageGateways(store) {
                Section {
                    Button { resumeGateway = nil; scanning = true } label: { Label("扫码配置设备", systemImage: "qrcode.viewfinder") }
                        .frame(minHeight: 44).accessibilityIdentifier("encryption.scan")
                }
            }
        }.id(revision)
            .task(id: store.credentials?.authorizationIdentity) { await account.loadProfile(store) }
            .sheet(isPresented: $scanning, onDismiss: { revision = UUID() }) { QRPairingSheet(store: store, resumeGateway: resumeGateway) }
    }
    private func hasPending(_ gateway: String) -> Bool {
        guard let owner = store.credentials?.owner else { return false }
        return (try? QRPairingPendingStore.load(owner: owner, gateway: gateway)) != nil
    }
    private func status(_ gateway: String) -> String {
        guard let owner = store.credentials?.owner else { return "请先登录" }
        do {
            if try QRPairingPendingStore.load(owner: owner, gateway: gateway) != nil { return "配对未完成，可继续配置" }
            return try E2EKeyVault.load(owner: owner, gateway: gateway) == nil ? "待扫码配置" : "本机密钥已保护保存"
        } catch { return "安全存储暂不可用，请解锁后重试" }
    }
}
