import SwiftUI
import WidgetKit
import AirSIMDomain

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
                Text("\(value.onlineCount) / \(value.gatewayCount)").font(.system(.largeTitle, design: .rounded).weight(.semibold))
                Text("网关在线").font(.caption).foregroundStyle(.secondary)
                Text(value.updatedAt, style: .time).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("打开应用查看网关").font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
        .containerBackground(.fill.tertiary, for: .widget)
        .widgetURL(URL(string: "voxora://devices"))
    }
}
@main struct VOXORAWidgets: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "VOXORAGatewayStatus", provider: GatewayProvider()) { entry in GatewayWidgetView(entry: entry) }
            .configurationDisplayName("网关状态")
            .description("查看 Voxora 网关在线概况。")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
