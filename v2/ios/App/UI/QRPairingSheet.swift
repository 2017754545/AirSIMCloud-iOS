import SwiftUI
import UIKit

struct QRPairingSheet: View {
    @Bindable var store: CloudStore
    var resumeGateway: String? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.palette) private var p
    @State private var coordinator = QRPairingCoordinator()
    @State private var scanning = false
    @State private var cameraFailure: String?
    @State private var cameraID = UUID()
    @State private var attemptedResume = false
    var body: some View {
        NavigationStack {
            NativeSettingsPage(title: "扫码配对") {
                Section {
                    Label("在安卓网关打开配对二维码", systemImage: "qrcode")
                    Text("扫描后自动将网关添加到当前账号，并完成端到端加密配置。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if scanning {
                    Section {
                        if store.previewMode {
                            Image(systemName: "qrcode.viewfinder").resizable().scaledToFit()
                                .padding(48).frame(maxWidth: .infinity, minHeight: 220, maxHeight: 320)
                                .accessibilityLabel("配对扫描预览")
                        } else {
                            QRPairingScanner { value in
                                scanning = false; cameraFailure = nil
                                coordinator.start(scanned: value, store: store)
                            } onFailure: { message in scanning = false; cameraFailure = message }
                                .id(cameraID).aspectRatio(1, contentMode: .fit).frame(maxHeight: 360)
                                .clipShape(RoundedRectangle(cornerRadius: 18))
                        }
                    } footer: { Text("将安卓页面的二维码放入取景框。相机画面仅在本机处理。") }
                }
                if coordinator.busy || coordinator.stage == .completed {
                    Section {
                        HStack(spacing: 12) {
                            if coordinator.busy { ProgressView() }
                            else { Image(systemName: "checkmark.shield.fill").foregroundStyle(p.positive) }
                            Text(coordinator.stageText).fixedSize(horizontal: false, vertical: true)
                        }.frame(minHeight: 44).accessibilityIdentifier("pairing.progress")
                    } footer: {
                        if coordinator.stage == .completed {
                            Text("加密连接已自动配置，无需单独设置。")
                                .accessibilityIdentifier("pairing.encryptionConfigured")
                        }
                    }
                }
                if let error = coordinator.errorMessage ?? cameraFailure {
                    Section { Text(error).font(.footnote).foregroundStyle(p.negative).accessibilityIdentifier("pairing.error") }
                }
                if coordinator.stage == .completed {
                    Button("完成") { dismiss() }.frame(minHeight: 44).accessibilityIdentifier("pairing.done")
                } else if !coordinator.busy {
                    Section {
                        Button(scanning ? "扫描中…" : "扫描二维码") { beginScan() }
                            .disabled(scanning).frame(minHeight: 44).accessibilityIdentifier("pairing.scan")
                        if let resumeGateway {
                            Button("继续未完成的配对") {
                                scanning = false; coordinator.resume(gateway: resumeGateway, store: store)
                            }.frame(minHeight: 44).accessibilityIdentifier("pairing.resume")
                        }
                        if cameraFailure != nil, let settings = URL(string: UIApplication.openSettingsURLString) {
                            Link("打开系统权限设置", destination: settings).frame(minHeight: 44)
                        }
                    }
                }
            }.accessibilityIdentifier("pairing.screen")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { coordinator.stop(); dismiss() } } }
        }
        .task {
            guard !attemptedResume else { return }; attemptedResume = true
            #if DEBUG
            if store.previewMode, let state = ProcessInfo.processInfo.environment["VOXORA_PAIRING_PREVIEW_STATE"] {
                coordinator.useScreenshotState(state, store: store); scanning = false; return
            }
            #endif
            restoreOrScan()
        }
        .onChange(of: store.credentials?.identity) { _, _ in coordinator.stop(); dismiss() }
        .onChange(of: scenePhase) { _, value in
            if value == .background { coordinator.stop(); scanning = false }
            else if value == .active, attemptedResume, !scanning, coordinator.stage == .idle, cameraFailure == nil { restoreOrScan() }
        }
        .onDisappear { coordinator.stop() }
    }
    private func beginScan() {
        coordinator.resetForScan(); cameraFailure = nil; cameraID = UUID(); scanning = true
    }
    private func restoreOrScan() {
        guard let owner = store.credentials?.owner, !store.previewMode else { beginScan(); return }
        do {
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let pending = try QRPairingPendingStore.pending(for: owner).first { pending in
                (resumeGateway.map { wanted in pending.scope.gatewayID.utf8.elementsEqual(wanted.utf8) } ?? true)
                    && (pending.offer.publicOffer.expiresAt > now || (pending.phase == .clientPersisted && pending.offer.publicOffer.expiresAt + 300000 > now))
            }
            if let pending { coordinator.resume(gateway: pending.scope.gatewayID, store: store) }
            else { beginScan() }
        } catch { cameraFailure = "无法读取安全配对状态，请解锁 iPhone 后重试。" }
    }
}
