import SwiftUI

/// The label retains the field's meaning after entry, without moving the input
/// or changing its hit area when focus changes.
struct FloatingLabelField<Content: View>: View {
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var inputSize: CGFloat = 16
    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 12
    let title: String
    let hasText: Bool
    let focused: Bool
    @ViewBuilder let content: Content
    private var raised: Bool { focused || hasText }

    var body: some View {
        content.font(.system(size: inputSize)).frame(minHeight: 44)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.input.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(focused ? p.tint.opacity(0.8) : p.subtle.opacity(0.22), lineWidth: focused ? 1 : 0.5)
            }
            .overlay(alignment: .leading) {
                Text(title).font(.system(size: raised ? labelSize : inputSize))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(focused ? p.tint : p.subtle)
                    .padding(.horizontal, 4)
                    .background { if raised { p.card.clipShape(RoundedRectangle(cornerRadius: 3)) } }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: raised ? .topLeading : .leading)
                    .offset(y: raised ? -labelSize * 0.65 : 0)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .padding(.top, labelSize * 0.65)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: raised)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: focused)
    }
}
