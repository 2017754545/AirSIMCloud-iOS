import SwiftUI

struct VOXORABrandHeader: View {
    var body: some View {
        VStack(spacing: 14) {
            Image("VOXORAMark").resizable().scaledToFit().frame(width: 88, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: 20)).accessibilityHidden(true)
            Text("VOXORA").font(.largeTitle.weight(.semibold))
            Text("让声音连接世界").font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).padding(.vertical, 24)
    }
}

struct VOXORAIntroduction: View {
    private let paragraphs = [
        "VOXORA 是基于 AIRSIM 云通信平台打造的新一代智能通信应用。",
        "通过整合云端服务、移动终端与实体 SIM 网关，将 iPhone、Android 设备及 U30 Air 网关连接为统一的通信生态系统。",
        "VOXORA 支持云端电话、短信收发、多设备管理、多 SIM 卡线路管理、原生通话体验及高级语音功能，让用户能够更加便捷地管理不同设备与通信线路。",
        "以云端技术为核心，以语音连接为基础，VOXORA 致力于打造更加灵活、安全、便捷的现代通信体验。"
    ]
    private let capabilities = ["云端电话与语音通信", "多设备及多 SIM 卡管理", "短信收发与会话管理", "原生 iOS 通话体验", "语音录音与音频处理", "语音信箱与手动同声传译", "云端设备管理与实时状态监控", "账号安全与设备授权管理"]
    var body: some View {
        Section { VOXORABrandHeader() }
        Section("关于 VOXORA") { ForEach(paragraphs, id: \.self) { Text($0).padding(.vertical, 4) } }
        Section("核心能力") { ForEach(capabilities, id: \.self) { Text($0) } }
        Section {} footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Powered by AIRSIM")
                Text("VOXORA — 让连接超越边界。")
            }
        }
    }
}
