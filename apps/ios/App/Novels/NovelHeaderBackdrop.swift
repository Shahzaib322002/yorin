import MangaData
import NovelCore
import SwiftUI

/// The manga page's header backdrop for a novel: the cover, blurred and faint over the page
/// background, reaching up behind the status bar and the top bar, fading into the page.
struct NovelHeaderBackdrop: View {
    let novel: NovelRecord
    let fallbackURL: String?
    let headerTop: CGFloat

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    private static let overhang: CGFloat = 240
    private static let height: CGFloat = overhang + 300
    private static let blurBleed: CGFloat = 60

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .top) {
                palette.background
                NovelCoverView(novel: novel, cornerRadius: 0, fallbackURL: fallbackURL)
                    .aspectRatio(2 / 3, contentMode: .fill)
                    .frame(width: width + 2 * Self.blurBleed, height: Self.height + 2 * Self.blurBleed)
                    .clipped()
                    .blur(radius: 18)
                    .frame(width: width, height: Self.height)
                    .clipped()
                    .opacity(colorScheme == .dark ? 0.45 : 0.4)
                LinearGradient(
                    stops: [
                        .init(color: palette.background.opacity(0.15), location: 0),
                        .init(color: palette.background.opacity(0.35), location: 0.55),
                        .init(color: palette.background, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: width, height: Self.height)
            .offset(y: headerTop - proxy.frame(in: .global).minY - Self.overhang)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
