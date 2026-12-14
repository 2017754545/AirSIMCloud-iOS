import SwiftUI

struct SoftwareUpdateView: View {
    @Bindable var store: CloudStore
    @Environment(\.openURL) private var openURL
    @State private var result: VerifiedSoftwareUpdate?
    @State private var checking = false
    @State private var message: String?
    @State private var confirm = false
    @State private var task: Task<Void, Never>?
    private var build: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }
    private var canInstall: Bool {
        store.pendingDial == nil && store.presentedCall == nil && !store.audio.recordingSelected && !store.audio.recorder.saving && !store.busy
    }
    private var status: String {
        switch result?.state {
        case "up_to_date": "已是最新版本"
        case "update_available": "有可用更新"
        case "manual_required": "此版本需要重新安装"
        case "not_published": "暂未发布此设备的更新"
        default: "检查 Voxora 的可用更新"
        }
    }
    var body: some View {
        if Bundle.main.object(forInfoDictionaryKey: "VoxoraDistribution") as? String == "testflight" {
            NativeSettingsPage(title: "软件更新") {
                Section {
                    NativeValueRow(title: "当前版本", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–") (\(build))")
                    Link("打开 TestFlight", destination: URL(string: "https://testflight.apple.com/join/wBwkRbpm")!)
                } footer: { Text("测试版通过 TestFlight 接收更新。") }
            }
        } else { privateUpdateBody }
    }
    private var privateUpdateBody: some View {
        NativeSettingsPage(title: "软件更新") {
            Section {
                NativeValueRow(title: "当前版本", value: "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–") (\(build))")
                if checking { ProgressView("正在检查更新…") }
                else { Text(status) }
                Button("检查更新") { task?.cancel(); task = Task { await check() } }
                    .disabled(checking || store.credentials == nil).accessibilityIdentifier("updates.check")
            }
            if let release = result?.release, result?.state == "update_available" || result?.state == "manual_required" {
                Section("Voxora \(release.version) (\(release.build))") {
                    ForEach(Array(release.notes.enumerated()), id: \.offset) { _, note in Text(note) }
                }
            }
            if result?.installURL != nil {
                Section {
                    Button("下载并安装") { confirm = true }.disabled(!canInstall || checking)
                        .accessibilityIdentifier("updates.install")
                } footer: {
                    Text(canInstall ? "安装由 iOS 确认，适用于已登记的 iPhone。" : "通话结束并保存录音后，可以继续安装。")
                }
            }
            if let message { Section { Text(message).foregroundStyle(.secondary) } }
        }.navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("安装 Voxora 更新？", isPresented: $confirm, titleVisibility: .visible) {
                Button("继续安装") {
                    task?.cancel(); task = Task { await install() }
                }
                Button("取消", role: .cancel) {}
            } message: { Text("iOS 将显示安装确认，安装期间 Voxora 可能会关闭。") }
            .onDisappear { task?.cancel(); task = nil }
            .onChange(of: store.credentials?.identity) { _, _ in task?.cancel(); result = nil; message = nil }
    }
    @MainActor private func install() async {
        guard canInstall, let auth = store.credentials, let previous = result?.release else { return }
        checking = true; message = nil
        defer { checking = false }
        do {
            let response = try await store.api.post(SoftwareUpdateResponse.self, path: "updates/ios/install", body: SoftwareInstallRequest(build: build), auth: auth)
            guard !Task.isCancelled, store.credentials?.identity == auth.identity, canInstall else { return }
            let prepared = try SoftwareUpdateVerifier.verify(response, installedBuild: build)
            result = prepared
            guard prepared.release == previous, prepared.state == "update_available" else { message = "更新信息已变化，请确认新版本后再安装"; return }
            guard let url = prepared.installURL, let expiry = prepared.expiresAt, expiry > Date() else { message = "安装授权已过期，请重试"; return }
            openURL(url) { accepted in if !accepted { message = "系统未打开安装请求，请重新检查更新后再试" } }
        } catch {
            guard !Task.isCancelled, store.credentials?.identity == auth.identity else { return }
            message = (error as? CloudError)?.code == "update_busy" ? "请先结束通话或等待当前操作完成，再安装更新" : "暂时无法准备安装，请稍后重试。"
        }
    }
    @MainActor private func check() async {
        guard let auth = store.credentials else { return }
        checking = true; result = nil; message = nil
        defer { checking = false }
        do {
            let response = try await store.api.get(SoftwareUpdateResponse.self, path: "updates/ios?build=\(build)", auth: auth)
            guard !Task.isCancelled, store.credentials?.identity == auth.identity else { return }
            result = try SoftwareUpdateVerifier.verify(response, installedBuild: build)
        } catch {
            guard !Task.isCancelled, store.credentials?.identity == auth.identity else { return }
            message = "暂时无法获取经过验证的更新，请稍后重试。"
        }
    }
}
