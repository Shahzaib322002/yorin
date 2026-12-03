import SwiftUI

/// The app's brand and which build this is. Both builds are called Yorin (formerly Shiori) on the
/// home screen; the name comes from the display name (`YORIN_DISPLAY_NAME` in project.yml), so the
/// friends build's "Yorin Friends" needs no flag.
enum Brand {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Yorin"

    /// The brand word itself, whatever the build's display name.
    static let brandName = "Yorin"
    static let tagline = "Your nights, in one ring."
    static let pronunciation = "夜輪 · YOH-rin"

    /// A community page that lists extension repositories. "Find repositories" only opens it in the
    /// browser; the app never adds a repository by itself, the user still pastes the URL.
    static let repositoryHub = URL(string: "https://github.com/harold0011/ext-index#repository-urls")!

    /// The build's name before Yorin (`SHIORI_LEGACY_NAME`): "Tachiyomi" or "Shiori". Anything keyed
    /// on the build reads this rather than the display name, so it stays as it was.
    static let legacyName = Bundle.main.object(forInfoDictionaryKey: "ShioriLegacyName") as? String ?? "Tachiyomi"

    /// The build that was called Shiori.
    static var isShiori: Bool {
        legacyName == "Shiori"
    }
}

/// The Crescent O palette (brand guide, palette.json) and the moonlit cream the mark is drawn in.
enum YorinColors {
    static let primary = Color(hex: 0x1E1F55)
    static let accent = Color(hex: 0xFFC27A)
    static let night = Color(hex: 0x0F1030)
    static let light = Color(hex: 0xF6F1E6)
    static let moon = Color(hex: 0xF3EAD3)
}

/// The Crescent O app icon, as an image with the home screen's rounded corners.
struct YorinIcon: View {
    var size: CGFloat = 84

    var body: some View {
        Image("YorinLogo")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The outlined "Yorin" wordmark: the O is the ring and the star dots the i, always in the accent.
struct YorinWordmark: View {
    var color: Color = .primary
    var height: CGFloat = 34

    var body: some View {
        ZStack {
            Image("YorinWordmarkLetters").resizable().foregroundStyle(color)
            Image("YorinWordmarkStar").resizable()
        }
        .aspectRatio(230.4 / 79, contentMode: .fit)
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(Brand.brandName)
    }
}
