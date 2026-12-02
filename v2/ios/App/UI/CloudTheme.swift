import SwiftUI

enum CloudTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case system, light, dark, ocean, forest, rose
    var id: String { rawValue }
    var name: String {
        switch self {
        case .system: "深海蓝（默认）"
        case .light: "浅色"
        case .dark: "深色"
        case .ocean: "海蓝"
        case .forest: "松绿"
        case .rose: "晨霞"
        }
    }
    var scheme: ColorScheme { self == .light || self == .rose ? .light : .dark }
    var palette: Palette {
        switch self {
        case .system: Palette(bg: 0x060b1b, surface: 0x11141c, field: 0x141a26, ink: 0xffffff, sub: 0xc2ccdb, muted: 0x8e9bb0, accent: 0x0a8ffa, green: 0x30d158, red: 0xff453a)
        case .light: Palette(bg: 0xf7f9ff, surface: 0xffffff, field: 0xffffff, ink: 0x101820, sub: 0x3c4a5d, muted: 0x6b7a8f, accent: 0x007aa6, green: 0x1a9c46, red: 0xd9382d)
        case .dark: Palette(bg: 0x12131c, surface: 0x1c1d26, field: 0x23242e, ink: 0xf5f6fa, sub: 0xc5c8d4, muted: 0x9296a5, accent: 0x0a8ffa, green: 0x30d158, red: 0xff453a)
        case .ocean: Palette(bg: 0x0a1a38, surface: 0x102347, field: 0x122a52, ink: 0xeaf2ff, sub: 0xb8cbe8, muted: 0x87a0c4, accent: 0x0a8ffa, green: 0x3fd07f, red: 0xff5d5d)
        case .forest: Palette(bg: 0x0d211a, surface: 0x143024, field: 0x173628, ink: 0xeafff2, sub: 0xb6d9c5, muted: 0x86ae98, accent: 0x63d68f, green: 0x63d68f, red: 0xff6b6b)
        case .rose: Palette(bg: 0xfff5f8, surface: 0xffffff, field: 0xffffff, ink: 0x2a1220, sub: 0x5d3a4b, muted: 0x8a6576, accent: 0xc7477a, green: 0x2e9e63, red: 0xd9385a)
        }
    }
}
struct Palette: Sendable {
    let bg, surface, field, ink, sub, muted, accent, green, red: UInt
    var background: Color { Color(hex: bg) }
    var card: Color { Color(hex: surface) }
    var input: Color { Color(hex: field) }
    var text: Color { Color(hex: ink) }
    var secondary: Color { Color(hex: sub) }
    var subtle: Color { Color(hex: muted) }
    var tint: Color { Color(hex: accent) }
    var positive: Color { Color(hex: green) }
    var negative: Color { Color(hex: red) }
    var separator: Color { text.opacity(0.09) }
    var onTint: Color {
        func linear(_ shift: UInt) -> Double {
            let value = Double((accent >> shift) & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
        return luminance > 0.179 ? Color(hex: 0x07111b) : .white
    }
}
extension Color {
    init(hex: UInt) { self.init(.sRGB, red: Double((hex >> 16) & 255) / 255,
        green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1) }
}
private struct PaletteKey: EnvironmentKey { static let defaultValue = CloudTheme.system.palette }
extension EnvironmentValues {
    var palette: Palette { get { self[PaletteKey.self] } set { self[PaletteKey.self] = newValue } }
}
struct CloudCard<Content: View>: View {
    @Environment(\.palette) private var p
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }.padding(.horizontal, 16)
            .background(p.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(p.separator, lineWidth: 0.5))
    }
}
struct CloudRow: View {
    @Environment(\.palette) private var p
    let title: String
    var symbol: String = "chevron.right"
    var value: String = ""
    var disclosure = true
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18, weight: .regular)).foregroundStyle(p.secondary).frame(width: 24)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(title).font(.body).foregroundStyle(p.text).fixedSize()
                    Spacer(minLength: 8)
                    Text(value).font(.subheadline).foregroundStyle(p.subtle).multilineTextAlignment(.trailing).lineLimit(2)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body).foregroundStyle(p.text)
                    if !value.isEmpty { Text(value).font(.subheadline).foregroundStyle(p.subtle) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if disclosure { Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium)).foregroundStyle(p.subtle) }
        }.padding(.vertical, 12).frame(minHeight: 56).contentShape(Rectangle())
    }
}
struct EmptyCloudView: View {
    @Environment(\.palette) private var p
    let title: String
    let message: String
    let symbol: String
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(p.tint)
                .frame(width: 72, height: 72).background(p.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
            Text(title).font(.title3.weight(.medium)).foregroundStyle(p.text)
            Text(message).font(.subheadline).foregroundStyle(p.subtle).multilineTextAlignment(.center)
        }.padding(24).frame(maxWidth: .infinity, minHeight: 280)
    }
}
struct PrimaryCloudButton: ButtonStyle {
    @Environment(\.palette) private var p
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 16, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(isEnabled ? p.onTint : p.subtle).background(isEnabled ? p.tint : p.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isEnabled ? Color.clear : p.separator, lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
struct CloudSearchField: View {
    @Environment(\.palette) private var p
    let title: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 16)).foregroundStyle(p.subtle)
            TextField(title, text: $text, prompt: Text(title).foregroundColor(p.subtle))
                .font(.subheadline).foregroundStyle(p.text).textInputAutocapitalization(.never).autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(p.subtle).frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel("清除搜索")
            }
        }.padding(.horizontal, 12).frame(minHeight: 44).background(p.input, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct CloudSectionHeading: View {
    @Environment(\.palette) private var p
    let title: String
    var detail: String = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(p.secondary)
            Spacer()
            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(p.subtle) }
        }.padding(.top, 8).accessibilityAddTraits(.isHeader)
    }
}

struct CloudAvatar: View {
    @Environment(\.palette) private var p
    let name: String
    var size: CGFloat = 48
    var body: some View {
        Text(String(name.prefix(1))).font(.system(size: size * 0.38, weight: .medium))
            .foregroundStyle(p.secondary).frame(width: size, height: size).background(p.input, in: Circle())
            .accessibilityHidden(true)
    }
}

struct CloudPageHeading: View {
    @Environment(\.palette) private var p
    let title: String
    var subtitle: String = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.largeTitle.weight(.semibold)).foregroundStyle(p.text).accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(p.subtle) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Match the Chinese app language even when the system region is English.
func cloudDate(_ milliseconds: Double) -> String {
    Date(timeIntervalSince1970: milliseconds / 1000).formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier: "zh_Hans_CN")))
}
