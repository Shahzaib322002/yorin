import SwiftUI

/// The colours of one theme in one mode. Names follow J2K's theme attributes.
struct Palette: Equatable {
    var primary: Color
    var secondary: Color
    var onPrimary: Color
    var background: Color
    var onSurface: Color

    /// A card or sheet surface: the background tinted 7.5% toward the primary colour, as J2K's
    /// overflow card and bottom sheets do.
    var surface: Color {
        background.blended(with: primary, ratio: 0.075)
    }
}

/// TachiyomiJ2K's themes (`util/system/Themes.kt`), with colours resolved from its
/// `values` and `values-night` resources. Material You (`MONET`) has no iOS equivalent.
enum AppTheme: String, CaseIterable, Identifiable {
    case tachiyomi = "DEFAULT"
    /// Not in J2K: Aidoku's default look, the iOS system pink tint on grouped system backgrounds.
    case aidoku = "AIDOKU"
    case springAndDusk = "SPRING_AND_DUSK"
    case strawberries = "STRAWBERRIES"
    case tealAndSapphire = "TEAL_AND_SAPPHIRE"
    case lavender = "LAVENDER"
    case tokyoNight = "TOKYO_NIGHT"
    case tako = "TAKO"
    /// Not in J2K: Tako's layered surfaces with blue accents in place of purple and orange.
    case blueTako = "BLUE_TAKO"
    case yinAndYang = "YIN_AND_YANG"
    case lime = "LIME"
    case yotsuba = "YOTSUBA"

    var id: String {
        rawValue
    }

    /// Light and dark names, as J2K shows them in its theme picker.
    var lightName: String {
        switch self {
        case .tachiyomi: "White"
        case .aidoku: "Aidoku"
        case .springAndDusk: "Spring blossom"
        case .strawberries: "Strawberry daiquiri"
        case .tealAndSapphire: "Teal & turquoise"
        case .lavender: "Lavender"
        case .tokyoNight: "Tokyo light"
        case .tako: "Tako"
        case .blueTako: "Blue Tako"
        case .yinAndYang: "Yang"
        case .lime: "Lime time"
        case .yotsuba: "Yotsuba"
        }
    }

    var darkName: String {
        switch self {
        case .tachiyomi: "Dark"
        case .aidoku: "Aidoku"
        case .springAndDusk: "Midnight dusk"
        case .strawberries: "Chocolate strawberries"
        case .tealAndSapphire: "Sapphire dusk"
        case .lavender: "Violet"
        case .tokyoNight: "Tokyo night"
        case .tako: "Tako"
        case .blueTako: "Blue Tako"
        case .yinAndYang: "Yin"
        case .lime: "Flat lime"
        case .yotsuba: "Yotsuba"
        }
    }

    /// Yotsuba is light only in J2K.
    var hasDarkVariant: Bool {
        self != .yotsuba
    }

    func palette(dark: Bool, amoled: Bool = false) -> Palette {
        var palette = dark && hasDarkVariant ? darkPalette : lightPalette
        if dark, amoled {
            palette.background = .black
        }
        return palette
    }

    private var lightPalette: Palette {
        switch self {
        case .tachiyomi: Palette(hex: 0x1C67E9, 0x0D2F68, 0xFFFFFF, 0xF2F2F2, 0x000000)
        // systemPink and systemGroupedBackground, light.
        case .aidoku: Palette(hex: 0xFF2D55, 0x8C1A30, 0xFFFFFF, 0xF2F2F7, 0x000000)
        case .springAndDusk: Palette(hex: 0xC43C97, 0x4C163A, 0xFFFFFF, 0xF7F4F8, 0x000000)
        case .strawberries: Palette(hex: 0xD52946, 0x68101F, 0xFFFFFF, 0xF2F2F2, 0x000000)
        case .tealAndSapphire: Palette(hex: 0x05B1A4, 0x12524B, 0x000000, 0xE8F2F2, 0x000000)
        case .lavender: Palette(hex: 0x7B46AF, 0x4D2078, 0xEDE2FF, 0xEDE2FF, 0x000000)
        case .tokyoNight: Palette(hex: 0x007197, 0x006A83, 0xFFFFFF, 0xE1E2E7, 0x000000)
        case .tako: Palette(hex: 0x66577E, 0x3F2B49, 0xF3B375, 0xF2EDF7, 0x000000)
        case .blueTako: Palette(hex: 0x2F5FA8, 0x1B3A6B, 0xD6E8FF, 0xEBF0F8, 0x000000)
        case .yinAndYang: Palette(hex: 0x000000, 0x000000, 0xFFFFFF, 0xF2F2F2, 0x000000)
        case .lime: Palette(hex: 0x12803B, 0x065124, 0xFFFFFF, 0xE9EFEB, 0x000000)
        case .yotsuba: Palette(hex: 0xAE3200, 0x4E1E0A, 0xFFFFFF, 0xF2F2F2, 0x000000)
        }
    }

    private var darkPalette: Palette {
        switch self {
        case .tachiyomi: Palette(hex: 0x3399FF, 0xCCE5FF, 0x071D39, 0x1C1C1D, 0xFFFFFF)
        // systemPink and systemGroupedBackground, dark.
        case .aidoku: Palette(hex: 0xFF375F, 0xFFB3C1, 0xFFFFFF, 0x000000, 0xFFFFFF)
        case .springAndDusk: Palette(hex: 0xF02475, 0xFFC1DA, 0x370318, 0x16151D, 0xFFFFFF)
        case .strawberries: Palette(hex: 0xCC4444, 0xF9BAB2, 0xFFFFFF, 0x1A1716, 0xFFFFFF)
        case .tealAndSapphire: Palette(hex: 0x589AB8, 0xB5EBFF, 0x02212C, 0x14191B, 0xFFFFFF)
        case .lavender: Palette(hex: 0xA177FF, 0xC3A8FD, 0x111129, 0x111129, 0xFFFFFF)
        case .tokyoNight: Palette(hex: 0x82AAFF, 0xC8F3FF, 0x1B1D2B, 0x222436, 0xFFFFFF)
        case .tako: Palette(hex: 0xF3B375, 0xF4D1AF, 0x242431, 0x21212E, 0xFFFFFF)
        case .blueTako: Palette(hex: 0x6AA8FF, 0xBFDBFF, 0x0B1E3A, 0x1E2332, 0xFFFFFF)
        case .yinAndYang: Palette(hex: 0xFFFFFF, 0xFFFFFF, 0x000000, 0x1C1C1D, 0xFFFFFF)
        case .lime: Palette(hex: 0x7CF7A5, 0xCBFFE0, 0x043314, 0x202125, 0xFFFFFF)
        case .yotsuba: lightPalette
        }
    }
}

extension Palette {
    init(hex primary: UInt32, _ secondary: UInt32, _ onPrimary: UInt32, _ background: UInt32, _ onSurface: UInt32) {
        self.init(
            primary: Color(hex: primary),
            secondary: Color(hex: secondary),
            onPrimary: Color(hex: onPrimary),
            background: Color(hex: background),
            onSurface: Color(hex: onSurface)
        )
    }
}

extension Color {
    /// Linear blend of two colours, as Android's `ColorUtils.blendARGB`.
    func blended(with other: Color, ratio: Double) -> Color {
        let lhs = rgba
        let rhs = other.rgba
        let mix = zip(lhs, rhs).map { $0 * (1 - ratio) + $1 * ratio }
        return Color(.sRGB, red: mix[0], green: mix[1], blue: mix[2], opacity: mix[3])
    }

    /// Red, green, blue and alpha in sRGB.
    private var rgba: [Double] {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha].map(Double.init)
    }

    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

extension Color {
    /// The Novels mode accent (`accent.novels`, #FFC27A, the same on every platform): the chip, the Continue button
    /// and the progress bars of Novels screens. As a fill it takes `novelsOnAccent` (#1A1208) for text; it is too
    /// light to be text on a light background.
    static let novelsAccent = Color(hex: 0xFFC27A)
    static let novelsOnAccent = Color(hex: 0x1A1208)
    /// The Novels accent as text or an icon: the darker gold #8A5200 on light backgrounds (the accent is too pale to
    /// read there), the accent itself on dark ones. Fills keep `novelsAccent`.
    static let novelsAccentText = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(Color.novelsAccent) : UIColor(Color(hex: 0x8A5200))
    })
    /// Grey text that carries information (hints, meta lines) on Novels screens: at least 4.5:1 on both the light
    /// (#F2F2F7) and the dark backgrounds; the system's secondary label is about 3.3:1 on light.
    static let novelsMuted = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(Color(hex: 0xA6A6AE)) : UIColor(Color(hex: 0x5C5C63))
    })
    /// Error text on Novels screens (4.5:1 or better in both appearances).
    static let novelsError = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(Color(hex: 0xFF8F87)) : UIColor(Color(hex: 0xB3261E))
    })
}

extension EnvironmentValues {
    /// The active theme's colours.
    @Entry var palette: Palette = AppTheme.tachiyomi.palette(dark: false)
}

/// Applies the user's theme: J2K's light theme, dark theme, night mode and AMOLED setting.
struct ThemedRoot: ViewModifier {
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.colorScheme) private var systemScheme

    func body(content: Content) -> some View {
        let dark = switch preferences.nightMode {
        case .system: systemScheme == .dark
        case .light: false
        case .dark: true
        }
        let theme = dark ? preferences.darkTheme : preferences.lightTheme
        let palette = theme.palette(dark: dark, amoled: preferences.amoledDark)
        content
            .environment(\.palette, palette)
            .tint(palette.primary)
            .preferredColorScheme(preferences.nightMode.colorScheme)
    }
}

extension View {
    func themedRoot() -> some View {
        modifier(ThemedRoot())
    }

    /// The theme's background behind a screen, as J2K's `?attr/background`.
    func themedBackground() -> some View {
        modifier(ThemedBackground())
    }
}

private struct ThemedBackground: ViewModifier {
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(palette.background.ignoresSafeArea())
    }
}
