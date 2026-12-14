import SwiftUI

enum CloudTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var name: String { switch self { case .system: "跟随系统"; case .light: "浅色"; case .dark: "深色" } }
    var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
    static func restored(_ value: String) -> CloudTheme {
        switch value { case "ocean", "forest": .dark; case "rose": .light; default: CloudTheme(rawValue: value) ?? .system }
    }
    func resolved(for systemScheme: ColorScheme) -> CloudTheme { self == .system ? (systemScheme == .dark ? .dark : .light) : self }
    var palette: Palette {
        switch self {
        case .light: Palette(bg: 0xf1f5ff, surface: 0xffffff, field: 0xe8effb, ink: 0x14213d, sub: 0x43546f, muted: 0x586880, accent: 0x2563d9, green: 0x247552, red: 0xc63645)
        case .system, .dark: Palette(bg: 0x0b1426, surface: 0x19283f, field: 0x25354e, ink: 0xffffff, sub: 0xcbd6e8, muted: 0xa5b5cc, accent: 0x80b7ff, green: 0x71d6ab, red: 0xff8e99)
        }
    }
}

private struct CloudAppearance: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 16
    @Environment(\.colorScheme) private var systemScheme
    let theme: CloudTheme
    func body(content: Content) -> some View {
        let palette = theme.resolved(for: systemScheme).palette
        content.environment(\.palette, palette).tint(palette.tint).font(.system(size: bodySize))
    }
}
extension View {
    func cloudAppearance(_ theme: CloudTheme) -> some View {
        modifier(CloudAppearance(theme: theme)).preferredColorScheme(theme.scheme)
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
private struct NativeSettingsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var nativeSettings: Bool { get { self[NativeSettingsKey.self] } set { self[NativeSettingsKey.self] = newValue } }
    var palette: Palette { get { self[PaletteKey.self] } set { self[PaletteKey.self] = newValue } }
}
struct CloudCard<Content: View>: View {
    @Environment(\.palette) private var p
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }.padding(.horizontal, 16)
            .background(p.card.opacity(0.82), in: RoundedRectangle(cornerRadius: 12))
    }
}
struct ClearGlassBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.palette) private var p
    var body: some View {
        if reduceTransparency { p.background.ignoresSafeArea() }
        else {
            LinearGradient(colors: scheme == .dark
                ? [Color(hex: 0x0b1426), Color(hex: 0x172940), Color(hex: 0x201d38)]
                : [Color(hex: 0xf1f7ff), Color(hex: 0xe7efff), Color(hex: 0xf0ecff)],
                startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
        }
    }
}
struct CloudRow: View {
    @Environment(\.palette) private var p
    @Environment(\.nativeSettings) private var nativeSettings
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
        }.padding(.vertical, nativeSettings ? 4 : 12).frame(minHeight: nativeSettings ? 36 : 52).contentShape(Rectangle())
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
            Text(title).font(.title2.weight(.semibold)).foregroundStyle(p.text).accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(p.subtle) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Match the Chinese app language even when the system region is English.
func cloudDate(_ milliseconds: Double) -> String {
    Date(timeIntervalSince1970: milliseconds / 1000).formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier: "zh_Hans_CN")))
}

// System materials, with compatibility fallbacks for pre-Liquid Glass devices.
private struct NativeCallSurface: ViewModifier {
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var tint: Color?
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular.tint(tint).interactive(), in: Circle())
        } else { content.background(tint ?? p.input, in: Circle()) }
        #else
        content.background(tint ?? p.input, in: Circle())
        #endif
    }
}
private struct NativeCallGroup: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { GlassEffectContainer(spacing: 8) { content } }
        else { content }
        #else
        content
        #endif
    }
}
private struct NativeMessageSurface: ViewModifier {
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26))
        } else { content.background(p.card, in: RoundedRectangle(cornerRadius: 26)) }
        #else
        content.background(p.card, in: RoundedRectangle(cornerRadius: 26))
        #endif
    }
}
private struct NativeTabBehavior: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { content.tabBarMinimizeBehavior(.onScrollDown) }
        else { content }
        #else
        content
        #endif
    }
}
private struct NativeSectionIndex: ViewModifier {
    let label: String
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { content.sectionIndexLabel(Text(label)) }
        else { content }
        #else
        content
        #endif
    }
}
extension View {
    func nativeCallSurface(tint: Color? = nil) -> some View { modifier(NativeCallSurface(tint: tint)) }
    func nativeCallGroup() -> some View { modifier(NativeCallGroup()) }
    func nativeMessageSurface() -> some View { modifier(NativeMessageSurface()) }
    func nativeTabBehavior() -> some View { modifier(NativeTabBehavior()) }
    func nativeSectionIndex(_ label: String) -> some View { modifier(NativeSectionIndex(label: label)) }
}

// Settings navigation uses the same icon tile and label hierarchy as iOS Settings.
struct NativeSettingsLabel: View {
    @Environment(\.palette) private var p
    let title: String
    let symbol: String
    var value: String = ""
    var color: Color = .blue
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .foregroundStyle(p.tint).frame(width: 28, height: 28)
                .background(p.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 8)
            if !value.isEmpty { Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing).lineLimit(2) }
        }.frame(minHeight: 32)
    }
}
struct NativeValueRow: View {
    let title: String
    let value: String
    var body: some View {
        LabeledContent(title) {
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 2)
    }
}
