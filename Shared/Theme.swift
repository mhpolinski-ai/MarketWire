import SwiftUI
import MarketWireCore

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

struct Theme: Equatable {
    var background: Color
    var panel: Color
    var text: Color
    var secondary: Color
    var divider: Color
    var positive: Color
    var negative: Color
    /// Section titles and selection.
    var accent: Color
    var link: Color
    /// Label placed on top of the accent color.
    var onAccent: Color

    static func resolve(_ id: ThemeID, dark: Bool) -> Theme {
        if dark {
            var t = Theme(background: Color(hex: 0x080B10), panel: Color(hex: 0x111720), text: Color(hex: 0xFFFFFF), secondary: Color(hex: 0x8E9BAD),
                          divider: Color(hex: 0x232C39), positive: Color(hex: 0x00D68F), negative: Color(hex: 0xFF453A),
                          accent: Color(hex: 0xFF9500), link: Color(hex: 0x2997FF), onAccent: Color(hex: 0x080B10))
            switch id {
            case .terminal: break
            case .navy:
                t.background = Color(hex: 0x0A1322); t.panel = Color(hex: 0x111E33); t.divider = Color(hex: 0x24344F); t.accent = Color(hex: 0xC5A572)
            case .minimal:
                t.background = Color(hex: 0x0B0C0E); t.panel = Color(hex: 0x17191C); t.divider = Color(hex: 0x2A2D32); t.accent = Color(hex: 0x2997FF); t.onAccent = Color(hex: 0x080B10)
            }
            return t
        }
        // The palette's green, orange and gold are darkened so they stay readable on white.
        var t = Theme(background: Color(hex: 0xF4F6F8), panel: Color(hex: 0xFFFFFF), text: Color(hex: 0x0C1118), secondary: Color(hex: 0x56616F),
                      divider: Color(hex: 0xD9DFE6), positive: Color(hex: 0x00784F), negative: Color(hex: 0xC9211A),
                      accent: Color(hex: 0xA85A00), link: Color(hex: 0x0066CC), onAccent: Color(hex: 0xFFFFFF))
        if id == .navy { t.accent = Color(hex: 0x7A5F2E) }
        if id == .minimal { t.accent = Color(hex: 0x0066CC) }
        return t
    }

    func move(_ v: Double) -> Color { v > 0 ? positive : v < 0 ? negative : secondary }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.resolve(.terminal, dark: true) }
extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

extension Font {
    /// SF Mono, used for every financial figure.
    static func figure(_ style: Font.TextStyle, _ weight: Font.Weight = .medium) -> Font { .system(style, design: .monospaced).weight(weight) }
    static func figure(size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}
