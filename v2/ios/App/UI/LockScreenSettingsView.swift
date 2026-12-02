import SwiftUI

struct LockScreenSettingsView: View {
    let store: CloudStore
    @Environment(\.palette) private var p
    @AppStorage(CloudActivityPresentation.enabledKey) private var enabled = true
    @AppStorage(CloudActivityPresentation.callerKey) private var showCaller = false
    @AppStorage("cloud-v2-theme") private var theme = "system"
    var body: some View {
        CloudPage(title: "桌面与锁屏") {
            CloudSectionHeading(title: "桌面拨号")
            Button { store.open(.dial) } label: {
                CloudDialWidgetContent(theme: CloudTheme(rawValue: theme) ?? .system)
                    .padding(18).frame(width: 156, height: 156).background(p.card, in: RoundedRectangle(cornerRadius: 22))
                    .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(p.separator, lineWidth: 0.5))
            }.buttonStyle(.plain).accessibilityIdentifier("desktop.openDialer")
            Text("长按桌面空白处，添加小组件并搜索 AirSIM Cloud。长按已添加的小组件，可单独选择外观。")
                .font(.footnote).foregroundStyle(p.subtle)
            CloudSectionHeading(title: "锁屏通话")
            CloudCard {
                Toggle("显示实时通话", isOn: $enabled).frame(minHeight: 56)
                Divider().overlay(p.separator)
                Toggle("显示联系人", isOn: $showCaller).frame(minHeight: 56).disabled(!enabled)
            }
            Text("默认隐藏联系人。实时通话跟随 App 外观，轻点可返回当前通话；来电操作由 iPhone 系统通话界面提供。")
                .font(.footnote).foregroundStyle(p.subtle)
            CloudCard {
                CloudRow(title: "系统实时活动", symbol: "lock.iphone", value: store.liveActivity.systemEnabled ? "已允许" : "已关闭", disclosure: false)
                Divider().overlay(p.separator)
                CloudRow(title: "当前状态", symbol: "phone", value: store.liveActivity.status, disclosure: false)
            }
            Link("打开 iPhone 系统设置", destination: URL(string: UIApplication.openSettingsURLString)!)
                .font(.subheadline).frame(minHeight: 44)
        }.navigationBarTitleDisplayMode(.inline)
            .onChange(of: enabled) { _, _ in store.synchronizeLiveActivity() }
            .onChange(of: showCaller) { _, _ in store.synchronizeLiveActivity() }
    }
}
