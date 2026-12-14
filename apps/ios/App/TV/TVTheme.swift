import SwiftUI

/// The Yorin TV look, from `docs/design/apple-tv-screens.md`. Sizes are tvOS points (1920 × 1080). Views read these
/// tokens and never hard-code a colour, size or font.
enum TVTheme {
    // MARK: Colour

    static let background = Color(tvHex: 0x0C0C10)
    static let surface = Color(tvHex: 0x17171D)
    static let raised = Color(tvHex: 0x2A2A33)
    static let text = Color(tvHex: 0xF2F2F5)
    static let secondary = Color(tvHex: 0xB9B9C6)
    /// The app accent (Home, Search, Library and the rest).
    static let accent = YorinColors.accent
    /// The scrim colour the backdrops fade into.
    static let scrim = background

    // MARK: Layout

    /// Apple's safe margins: 80 pt at the sides, 60 pt top and bottom.
    static let safeSide: CGFloat = 80
    static let safeVertical: CGFloat = 60
    /// Kept for the setup screens.
    static let margin = safeSide

    static let posterWidth: CGFloat = 300
    static let posterHeight: CGFloat = 450
    static let stillWidth: CGFloat = 512
    static let stillHeight: CGFloat = 288
    static let castSize: CGFloat = 180
    static let cardGap: CGFloat = 40
    static let heroHeight: CGFloat = 576
    static let gridColumns = 5

    /// The 8 pt grid.
    static let unit: CGFloat = 8
    static let space2: CGFloat = 16
    static let space3: CGFloat = 24
    static let space4: CGFloat = 32
    static let space5: CGFloat = 40
    static let space6: CGFloat = 48

    /// The side menu is a slim panel 24 pt from the left edge; its icons sit 48 pt in (24 + panel padding 8 + pill
    /// padding 16), like the system sidebar, so the menu takes as little of the screen as it can.
    static let railLeading: CGFloat = 24
    static let railPanelPadding: CGFloat = 8
    static let railPillPadding: CGFloat = 16
    static let railIcon: CGFloat = 56
    static let railCollapsed: CGFloat = railPanelPadding * 2 + railPillPadding * 2 + railIcon
    static let railExpanded: CGFloat = 420
    static let railRow: CGFloat = 80
    /// Content starts just right of the collapsed panel (24 + 104 = 128, plus 8). A 5-column grid of 300 pt posters
    /// with 40 pt gaps (1,660 pt) still ends inside the 80 pt right margin.
    static let contentInset: CGFloat = 136

    static let cornerRadius: CGFloat = 20
    static let chipRadius: CGFloat = 40

    // MARK: Type

    enum Fonts {
        static let title = Font.system(size: 76, weight: .bold)
        static let headline = Font.system(size: 48, weight: .semibold)
        static let rowTitle = Font.system(size: 38, weight: .semibold)
        static let body = Font.system(size: 29, weight: .regular)
        static let bodyMedium = Font.system(size: 29, weight: .medium)
        static let caption = Font.system(size: 25, weight: .regular)
        static let captionMedium = Font.system(size: 25, weight: .medium)
        static let button = Font.system(size: 29, weight: .semibold)
        static let brand = Font.system(size: 38, weight: .bold)
    }

    // MARK: Motion

    static let railSpring = Animation.spring(response: 0.38, dampingFraction: 0.86)
    static let fade = Animation.easeInOut(duration: 0.35)
}

/// The accent a screen or title carries: Anime and Movies & TV keep their mode's colour (`MediaMode.tint` on iOS).
enum TVMode: String, Hashable, Sendable {
    case home, anime, movies

    var accent: Color {
        switch self {
        case .home: TVTheme.accent
        case .anime: .pink
        case .movies: .purple
        }
    }
}

extension Color {
    init(tvHex hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

extension EnvironmentValues {
    /// The accent of the screen being shown (focus rings, progress bars, chips).
    @Entry var tvAccent: Color = TVTheme.accent
}

/// A screen title and one line under it.
struct TVHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: TVTheme.unit) {
            Text(title).font(TVTheme.Fonts.headline).foregroundStyle(TVTheme.text)
            if let subtitle {
                Text(subtitle).font(TVTheme.Fonts.body).foregroundStyle(TVTheme.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
