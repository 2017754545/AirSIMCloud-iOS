import SwiftUI

struct VOXORABrandHeader: View {
    var body: some View {
        VStack(spacing: 14) {
            Image("VOXORAMark").renderingMode(.original).resizable().scaledToFit().frame(width: 88, height: 88)
                .clipShape(RoundedRectangle(cornerRadius: 20)).accessibilityHidden(true)
            Text("Voxora").font(.title2.weight(.semibold))
            Text("让声音连接世界").font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).padding(.vertical, 24)
    }
}

struct VOXORAIntroduction: View {
    private let paragraphs = [
        "Voxora 连接你的 iPhone 与已授权的安卓网关，让电话、短信和多条 SIM 线路在一个应用中集中管理。",
        "在 iPhone 上接打电话、收发短信，查看通话记录和网关在线状态，并分别设置默认拨号与短信线路。",
        "通话时可使用拨号键盘输入分机或客服菜单，手动录音，或开启同声传译查看双方原文与译文。关闭翻译面板后，仍可在通话页面查看翻译内容。",
        "语音信箱集中保存来电留言，支持播放和语音转文字。设备与线路按账号授权管理，方便在多设备之间使用。"
    ]
    private let capabilities = ["电话接听与拨打", "短信收发与会话管理", "多设备与多 SIM 线路", "通话键盘与手动录音", "双向同声传译", "语音信箱与语音转文字", "网关状态与设备授权"]
    var body: some View {
        Section { VOXORABrandHeader() }
        Section("关于 Voxora") { ForEach(paragraphs, id: \.self) { Text($0).padding(.vertical, 4) } }
        Section("核心能力") { ForEach(capabilities, id: \.self) { Text($0) } }
        Section {} footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("需配合兼容网关、有效 SIM 卡及网络连接使用。")
                Text("语音识别与翻译的可用性取决于设备、系统版本、语言资源及相关权限。")
            }
        }
    }
}
