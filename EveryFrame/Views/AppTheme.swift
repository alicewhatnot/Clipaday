import SwiftUI
import UIKit

/// A colour theme, chosen in Settings. Every colour has a light and a dark value.
///
/// To tweak a theme, edit its row in `all`. The accent is the theme's main colour: it's
/// the swatch in Settings and the tint for buttons, toggles, pickers, today's outline and
/// the progress bars. Light backgrounds are kept very light; dark ones are near-black
/// with a hint of the theme.
struct AppTheme: Identifiable, Hashable {
    let id: String
    let name: String
    /// Light-mode accent, and the theme's swatch.
    let accent: UInt32
    /// Dark-mode accent: the main colour unless it's too dark to see on black.
    let accentDark: UInt32
    /// Page and form background.
    let canvasLight: UInt32
    let canvasDark: UInt32
    /// An empty day's square in dark mode. In light mode it's the accent, faintly.
    let dayFillDark: UInt32

    static let all: [AppTheme] = [
        //        id         name       accent    accentDark canvasLight canvasDark dayFillDark
        AppTheme("plum", "Plum", 0x824C71, 0xB57FA5, 0xF9F6EE, 0x0B060A, 0x291426),
        AppTheme("olive", "Olive", 0x636B2F, 0x636B2F, 0xF7F9EC, 0x090A06, 0x222415),
        AppTheme("indigo", "Indigo", 0x505081, 0x8686AC, 0xE9E9F0, 0x02020B, 0x080827),
        AppTheme("ember", "Ember", 0xCD1C18, 0xCD1C18, 0xFFEFEC, 0x080002, 0x1F0006),
        AppTheme("slate", "Slate", 0x6D8196, 0x6D8196, 0xFFFFE3, 0x0B0B0B, 0x292929),
        AppTheme("violet", "Violet", 0x9400D3, 0x9400D3, 0xF7F7FF, 0x160020, 0x510074),
        AppTheme("orchid", "Orchid", 0xCF6DFC, 0xCF6DFC, 0xFDFBD4, 0x1C1C10, 0x68663A),
        AppTheme("mauve", "Mauve", 0x692475, 0xA47DAB, 0xE8F0E8, 0x10100C, 0x3A3B2B),
    ]

    static let standard = all[0]

    static func named(_ id: String) -> AppTheme {
        all.first { $0.id == id } ?? standard
    }

    private init(_ id: String, _ name: String, _ accent: UInt32, _ accentDark: UInt32,
                 _ canvasLight: UInt32, _ canvasDark: UInt32, _ dayFillDark: UInt32) {
        self.id = id
        self.name = name
        self.accent = accent
        self.accentDark = accentDark
        self.canvasLight = canvasLight
        self.canvasDark = canvasDark
        self.dayFillDark = dayFillDark
    }

    // MARK: - Colours

    /// With Increase Contrast on, the accent is darkened in light mode until white text
    /// on it, and it on the page, reach 4.5:1, and lightened in dark mode until it reads
    /// on the dark page. Otherwise it's the theme's own colour, unchanged.
    var uiAccent: UIColor {
        let light = accent, dark = accentDark, canvasLight = canvasLight, canvasDark = canvasDark
        return UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            guard traits.accessibilityContrast == .high else { return .hex(isDark ? dark : light) }
            return isDark
                ? .hex(Contrast.adjusted(dark, toward: 0xFFFFFF, against: [canvasDark]))
                : .hex(Contrast.adjusted(light, toward: 0x000000, against: [0xFFFFFF, canvasLight]))
        }
    }
    var accentColor: Color { Color(uiColor: uiAccent) }
    var canvas: Color { Color(uiColor: .dynamic(light: canvasLight, dark: canvasDark)) }
    /// An empty day's square. With Increase Contrast on, a little stronger in light mode,
    /// so the grid's squares stand out from the page.
    var dayFill: Color {
        let accent = accent, dayFillDark = dayFillDark
        return Color(uiColor: UIColor { traits in
            if traits.userInterfaceStyle == .dark { return .hex(dayFillDark) }
            return .hex(accent, alpha: traits.accessibilityContrast == .high ? 0.22 : 0.12)
        })
    }
    var swatch: Color { Color(uiColor: .hex(accent)) }
}

/// WCAG contrast, for Increase Contrast's stronger accents.
enum Contrast {
    static let minimum = 4.5

    /// The colour moved towards `target` in small steps until it reaches `minimum`
    /// against every colour in `backgrounds` (or reaches `target`).
    static func adjusted(_ color: UInt32, toward target: UInt32, against backgrounds: [UInt32]) -> UInt32 {
        var amount = 0.0
        var result = color
        while amount < 1, backgrounds.contains(where: { ratio(result, $0) < minimum }) {
            amount += 0.05
            result = mix(color, target, amount)
        }
        return result
    }

    static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func luminance(_ value: UInt32) -> Double {
        func channel(_ shift: UInt32) -> Double {
            let c = Double((value >> shift) & 0xFF) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    private static func mix(_ a: UInt32, _ b: UInt32, _ amount: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
            return UInt32((x + (y - x) * amount).rounded()) << shift
        }
        return channel(16) | channel(8) | channel(0)
    }
}

extension UIColor {
    static func hex(_ value: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: alpha
        )
    }

    static func dynamic(light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? .hex(dark) : .hex(light, alpha: lightAlpha)
        }
    }
}

extension EnvironmentValues {
    /// The chosen theme, set once at the root so every screen and sheet follows it.
    @Entry var appTheme: AppTheme = .standard
}

extension View {
    /// The theme's background behind a form, in place of the system's grey.
    func canvasFormBackground() -> some View {
        modifier(CanvasFormBackground())
    }
}

private struct CanvasFormBackground: ViewModifier {
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background(theme.canvas)
    }
}
