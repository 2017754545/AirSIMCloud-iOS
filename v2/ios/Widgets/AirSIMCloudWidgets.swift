import SwiftUI
import WidgetKit
import AppIntents
import ActivityKit

extension CloudTheme: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "外观" }
    static var caseDisplayRepresentations: [CloudTheme: DisplayRepresentation] {
        [.system: "深海蓝", .light: "浅色", .dark: "深色", .ocean: "海蓝", .forest: "松绿", .rose: "晨霞"]
    }
}

struct DialWidgetConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "拨号小组件" }
    static var description: IntentDescription { "选择小组件外观" }
    @Parameter(title: "外观", default: .system) var theme: CloudTheme
}
struct DialWidgetEntry: TimelineEntry {
    let date: Date
    let theme: CloudTheme
}
struct DialWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DialWidgetEntry { .init(date: Date(), theme: .system) }
    func snapshot(for configuration: DialWidgetConfiguration, in context: Context) async -> DialWidgetEntry {
        .init(date: Date(), theme: configuration.theme)
    }
    func timeline(for configuration: DialWidgetConfiguration, in context: Context) async -> Timeline<DialWidgetEntry> {
        Timeline(entries: [.init(date: Date(), theme: configuration.theme)], policy: .never)
    }
}
struct CloudDialWidget: Widget {
    let kind = "com.starryxhs.airsim.dial"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: DialWidgetConfiguration.self, provider: DialWidgetProvider()) { entry in
            CloudDialWidgetContent(theme: entry.theme)
                .containerBackground(entry.theme.palette.card, for: .widget)
                .widgetURL(CloudDeepLink.dial.url)
        }.configurationDisplayName("AirSIM Cloud")
            .description("打开拨号器，选择你的号码通话。")
            .supportedFamilies([.systemSmall])
    }
}
struct CloudLockScreenDialWidget: Widget {
    let kind = "com.starryxhs.airsim.lock-screen-dial"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: LockScreenDialProvider()) { _ in
            Image(systemName: "phone.connection.fill").font(.title2)
                .containerBackground(.clear, for: .widget).widgetURL(CloudDeepLink.dial.url)
                .accessibilityLabel("打开 AirSIM 拨号器")
        }.configurationDisplayName("AirSIM 拨号").description("从锁屏打开拨号器。")
            .supportedFamilies([.accessoryCircular])
    }
}
struct LockScreenDialProvider: TimelineProvider {
    func placeholder(in context: Context) -> DialWidgetEntry { .init(date: Date(), theme: .system) }
    func getSnapshot(in context: Context, completion: @escaping (DialWidgetEntry) -> Void) { completion(.init(date: Date(), theme: .system)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DialWidgetEntry>) -> Void) {
        completion(Timeline(entries: [.init(date: Date(), theme: .system)], policy: .never))
    }
}
struct CloudCallLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CloudCallActivityAttributes.self) { context in
            let p = (CloudTheme(rawValue: context.state.theme) ?? .system).palette
            CloudCallActivityCard(state: context.state, stale: context.isStale)
                .activityBackgroundTint(p.card).activitySystemActionForegroundColor(p.text)
                .widgetURL(context.attributes.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("AirSIM Cloud", systemImage: "phone.connection.fill").font(.caption)
                }
                DynamicIslandExpandedRegion(.trailing) { activityTime(context.state, stale: context.isStale) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.displayName).font(.headline).lineLimit(1).privacySensitive()
                        Text(context.isStale ? "状态待确认" : "\(context.state.phase.label) · \(context.state.route)").font(.caption)
                        Link("返回通话", destination: context.attributes.url).font(.caption.weight(.semibold))
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: "phone.connection.fill")
            } compactTrailing: {
                activityTime(context.state, stale: context.isStale)
            } minimal: {
                Image(systemName: "phone.connection.fill")
            }.widgetURL(context.attributes.url)
        }
    }
    @ViewBuilder private func activityTime(_ state: CloudCallActivityAttributes.ContentState, stale: Bool) -> some View {
        if state.showsTimer(stale: stale, now: Date()), let start = state.activeAt {
            Text(start, style: .timer).monospacedDigit().font(.caption).frame(maxWidth: 64)
        } else { Text(stale ? "待确认" : state.phase.label).font(.caption).lineLimit(1) }
    }
}
@main struct AirSIMCloudWidgets: WidgetBundle {
    var body: some Widget {
        CloudDialWidget()
        CloudLockScreenDialWidget()
        CloudCallLiveWidget()
    }
}
