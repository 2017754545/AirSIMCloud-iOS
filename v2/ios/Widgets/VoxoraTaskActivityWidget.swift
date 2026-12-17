import ActivityKit
import WidgetKit
import SwiftUI
import VoxoraDomain

struct VoxoraTaskActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoxoraTaskActivity.self) { context in
            HStack(spacing: 12) {
                Image(systemName: symbol(context)).font(.title2).foregroundStyle(tint(context))
                VStack(alignment: .leading, spacing: 5) {
                    Text(title(context)).font(.subheadline.weight(.medium))
                    detail(context)
                }
                Spacer(minLength: 4)
                if !context.isStale, let percent = context.state.percent { Text("\(percent)%").font(.subheadline.monospacedDigit()) }
            }.padding(16).privacySensitive().activityBackgroundTint(Color.blue.opacity(0.07))
                .activitySystemActionForegroundColor(.blue).widgetURL(link(context))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: symbol(context)).font(.title2).foregroundStyle(tint(context))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if !context.isStale, let percent = context.state.percent { Text("\(percent)%").monospacedDigit() }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(title(context)).font(.subheadline.weight(.medium))
                        detail(context)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: symbol(context)).foregroundStyle(tint(context))
            } compactTrailing: {
                if !context.isStale, let percent = context.state.percent { Text("\(percent)%").font(.caption2.monospacedDigit()) }
                else if context.attributes.kind == .recording && context.state.stage == .active && !context.isStale {
                    Text(context.state.startedAt, style: .timer).font(.caption2.monospacedDigit()).frame(maxWidth: 42)
                } else { Image(systemName: symbol(context)).foregroundStyle(tint(context)) }
            } minimal: {
                Image(systemName: symbol(context)).foregroundStyle(tint(context))
            }.widgetURL(link(context))
        }
    }
    private func link(_ c: ActivityViewContext<VoxoraTaskActivity>) -> URL? {
        URL(string: c.attributes.kind == .voicemail ? "voxora://voicemail" : "voxora://account")
    }
    private func title(_ c: ActivityViewContext<VoxoraTaskActivity>) -> String {
        if c.isStale { return "打开 Voxora 更新状态" }
        switch c.state.stage {
        case .waiting: return "等待连接恢复"
        case .saving: return "正在保存录音"
        case .completed: return c.attributes.kind == .recording ? "录音已保存" : "留言已接收"
        case .failed: return "操作未完成，请打开应用查看"
        case .active: return c.attributes.kind == .recording ? "正在录音" : "正在接收留言"
        }
    }
    private func symbol(_ c: ActivityViewContext<VoxoraTaskActivity>) -> String {
        if c.isStale { return "clock" }
        switch c.state.stage {
        case .waiting: return "hourglass"
        case .saving: return "square.and.arrow.down"
        case .completed: return "checkmark.circle"
        case .failed: return "exclamationmark.circle"
        case .active: return c.attributes.kind == .recording ? "record.circle" : "waveform"
        }
    }
    private func tint(_ c: ActivityViewContext<VoxoraTaskActivity>) -> Color {
        if c.isStale { return .gray }
        switch c.state.stage {
        case .active: return c.attributes.kind == .recording ? .red : .cyan
        case .saving: return .cyan
        case .waiting: return .orange
        case .completed: return .green
        case .failed: return .red
        }
    }
    @ViewBuilder private func detail(_ c: ActivityViewContext<VoxoraTaskActivity>) -> some View {
        if !c.isStale && c.state.stage == .active && c.attributes.kind == .recording {
            Text(c.state.startedAt, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        } else if !c.isStale, let percent = c.state.percent, c.state.stage == .active {
            ProgressView(value: Double(percent), total: 100).tint(.blue)
        } else { Text("打开 Voxora").font(.caption).foregroundStyle(.secondary) }
    }
}

