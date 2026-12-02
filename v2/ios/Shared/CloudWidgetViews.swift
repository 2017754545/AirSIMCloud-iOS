import SwiftUI

struct CloudDialWidgetContent: View {
    let theme: CloudTheme
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "phone.connection.fill").font(.system(size: 22)).foregroundStyle(theme.palette.tint)
                .accessibilityHidden(true)
            Spacer(minLength: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text("AirSIM Cloud").font(.subheadline.weight(.semibold)).foregroundStyle(theme.palette.text)
                Text("打开拨号器").font(.caption).foregroundStyle(theme.palette.secondary)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

struct CloudCallActivityCard: View {
    let state: CloudCallActivityAttributes.ContentState
    var stale = false
    private var p: Palette { (CloudTheme(rawValue: state.theme) ?? .system).palette }
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "phone.connection.fill").font(.title2).foregroundStyle(p.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(state.displayName).font(.headline).lineLimit(1).privacySensitive()
                Text(stale ? "状态待确认，轻点查看" : "\(state.phase.label) · \(state.route)")
                    .font(.caption).foregroundStyle(p.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            if state.showsTimer(stale: stale, now: Date()), let start = state.activeAt {
                Text(start, style: .timer).monospacedDigit().font(.subheadline).multilineTextAlignment(.trailing)
                    .frame(maxWidth: 90).accessibilityLabel("通话时长")
            }
        }.foregroundStyle(p.text).padding(18)
    }
}
