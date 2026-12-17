import SwiftUI
import WidgetKit
import VoxoraDomain

private struct GatewayEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}
private struct GatewayProvider: TimelineProvider {
    func placeholder(in context: Context) -> GatewayEntry { GatewayEntry(date: .now, snapshot: nil) }
    func getSnapshot(in context: Context, completion: @escaping (GatewayEntry) -> Void) { completion(read()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<GatewayEntry>) -> Void) {
        let current = read()
        var entries = [current]
        if let snapshot = current.snapshot {
            entries.append(GatewayEntry(date: snapshot.updatedAt.addingTimeInterval(WidgetSnapshot.lifetime), snapshot: nil))
        }
        completion(Timeline(entries: entries, policy: .after(current.date.addingTimeInterval(300))))
    }
    private func read() -> GatewayEntry {
        let now = Date()
        guard let data = UserDefaults(suiteName: "group.com.voxora.ios")?.data(forKey: "voxora.widget.snapshot.v1"),
              data.count < 2048, let value = try? JSONDecoder().decode(WidgetSnapshot.self, from: data),
              value.isValid(at: now) else { return GatewayEntry(date: now, snapshot: nil) }
        return GatewayEntry(date: now, snapshot: value)
    }
}
private struct GatewayWidgetView: View {
    let entry: GatewayEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Voxora", systemImage: "phone.connection.fill").font(.headline)
            if let value = entry.snapshot {
                Text("\(value.onlineCount) / \(value.gatewayCount)").font(.system(.title, design: .rounded).weight(.semibold))
                Text("网关在线").font(.caption).foregroundStyle(.secondary)
                Text(value.updatedAt, style: .time).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("打开应用查看网关").font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color.blue.opacity(0.08), Color.purple.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .widgetURL(URL(string: "voxora://devices"))
    }
}
private struct GatewayStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VOXORAGatewayStatus", provider: GatewayProvider()) { entry in GatewayWidgetView(entry: entry) }
            .configurationDisplayName("网关状态")
            .description("查看 Voxora 网关在线概况。")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
import ActivityKit

private struct QuickAccessWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VoxoraQuickAccess", provider: GatewayProvider()) { _ in
            VStack(alignment: .leading, spacing: 12) {
                Text("Voxora").font(.subheadline.weight(.semibold))
                HStack {
                    entry("设备", "iphone", "devices")
                    entry("消息", "message", "messages")
                    entry("留言", "recordingtape", "voicemail")
                    entry("我的", "person.crop.circle", "account")
                }
            }.containerBackground(for: .widget) {
                LinearGradient(colors: [Color.blue.opacity(0.08), Color.purple.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }.configurationDisplayName("快捷入口").description("打开页面，不直接拨号。").supportedFamilies([.systemMedium])
    }
    private func entry(_ title: String, _ symbol: String, _ path: String) -> some View {
        Link(destination: URL(string: "voxora://"+path)!) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3).frame(width: 44, height: 44).background(.white.opacity(0.25), in: Circle())
                Text(title).font(.caption2)
            }.frame(maxWidth: .infinity)
        }.foregroundStyle(.blue)
    }
}
private struct CommunicationSummaryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VoxoraCommunicationSummary", provider: GatewayProvider()) { entry in
            VStack(alignment: .leading, spacing: 10) {
                Label("通信概况", systemImage: "message").font(.subheadline.weight(.medium)).foregroundStyle(.blue)
                if let value = entry.snapshot {
                    HStack(spacing: 20) {
                        VStack(alignment: .leading) {
                            Text("\(value.messageCount)").font(.title2.weight(.semibold))
                            Text("已同步消息").font(.caption2)
                        }
                        VStack(alignment: .leading) {
                            Text("\(value.voicemailCount)").font(.title2.weight(.semibold))
                            Text("本机留言").font(.caption2)
                        }
                    }
                    Text(value.updatedAt, style: .time).font(.caption2).foregroundStyle(.secondary)
                } else { Text("打开应用更新").font(.subheadline) }
            }.privacySensitive().containerBackground(for: .widget) {
                LinearGradient(colors: [Color.blue.opacity(0.08), Color.purple.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }.widgetURL(URL(string: "voxora://messages"))
        }.configurationDisplayName("通信概况").description("仅显示已同步消息与本机留言数量。").supportedFamilies([.systemSmall, .systemMedium])
    }
}
@main struct VOXORAWidgets: WidgetBundle {
    var body: some Widget {
        GatewayStatusWidget()
        CommunicationSummaryWidget()
        QuickAccessWidget()
        VoxoraTaskActivityWidget()
    }
}

