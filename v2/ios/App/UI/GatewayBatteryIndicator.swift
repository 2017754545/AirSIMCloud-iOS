import SwiftUI

struct GatewayBatteryIndicator: View {
    let gateway: GatewayDTO
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let display = GatewayBatteryPresentation.make(gateway.battery, at: context.date)
            HStack(spacing: 5) {
                Image(systemName: display.symbol).accessibilityHidden(true)
                Text(display.text)
            }
            .font(.caption)
            .foregroundStyle(display.low ? Color.orange : Color.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("设备电量，\(display.text)")
            .accessibilityIdentifier("gateway.battery.\(gateway.id)")
        }
    }
}
