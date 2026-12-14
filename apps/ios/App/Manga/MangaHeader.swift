import MangaCore
import MangaData
import SwiftUI

/// The top of the details page, as J2K's `MangaHeaderHolder`: the cover blurred and faded
/// into the page background as a backdrop reaching under the navigation bar, the sharp cover
/// with title, author, status and source, the favourite / tracking / WebView / share buttons,
/// then the description and genres.
struct MangaHeader: View {
    let manga: MangaRecord
    let sourceName: String
    let referer: String?
    let categoryNames: [String]
    let trackedBy: [TrackerID]
    let addToLibrary: () -> Void
    let removeFromLibrary: () -> Void
    let editCategories: () -> Void
    let openTracking: () -> Void
    let webURL: URL?
    /// Opens the share card sheet ("Share as image").
    let shareImage: () -> Void
    /// The bar actions this title can show (a title without a web page has no WebView, a source title no Edit).
    let available: Set<TitleAction>
    /// The page's own button for a bar action the header doesn't know (Download, Select, Edit).
    let extraButton: (TitleAction) -> AnyView?

    private let titleLayout = TitleLayout(.manga)

    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // At accessibility text sizes the details go under the cover, at full width.
            AdaptiveStack(verticalAlignment: .top, spacing: 14) {
                CoverImage(url: manga.coverURL, referer: referer, cornerRadius: 8)
                    .frame(width: 118)
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                    .accessibilityHidden(true)
                info
                Spacer(minLength: 0)
            }

            actions

            if let description = manga.description, !description.isEmpty {
                MangaDescription(text: description)
            }
            genres
        }
        // The list's section margins give the sides, so the header lines up with the chapters.
        // Little top padding: the cover sits just under the navigation bar.
        .padding(.top, 2)
        .padding(.bottom, 12)
    }

    // MARK: Pieces

    private var info: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(manga.displayTitle)
                .font(.title3.weight(.bold))
                .adaptiveLineLimit(4)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)
            // "English titles": the other name stays visible under the one shown.
            if let other = TitlePageLayout.otherTitle(
                shown: manga.displayTitle,
                other: TitleAliases.shared.otherName(manga.title, kind: .manga),
                enabled: titleLayout.value.showOtherTitle
            ) {
                Text(other)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .adaptiveLineLimit(2)
                    .textSelection(.enabled)
            }
            if let author = manga.author, !author.isEmpty {
                Label(author, systemImage: "person").font(.subheadline)
            }
            if let artist = manga.artist, !artist.isEmpty, artist != manga.author {
                Label(artist, systemImage: "paintbrush").font(.subheadline)
            }
            Label(status.title, systemImage: status.systemImage).font(.subheadline).foregroundStyle(.secondary)
            Label(sourceName, systemImage: "safari").font(.subheadline).foregroundStyle(.secondary)
        }
        .labelStyle(HeaderLabelStyle())
    }

    /// The bar's buttons in the layout's style; two by two at accessibility text sizes so their captions fit.
    private var actions: some View {
        TitleActionBar(layout: titleLayout.value, available: available) { action in
            switch action {
            case .library: AnyView(favoriteButton)
            case .tracking: AnyView(trackingButton)
            case .webView: webURL.map { url in AnyView(webViewButton(url)) }
            case .share: AnyView(shareButton)
            default: extraButton(action)
            }
        }
    }

    private var trackingButton: some View {
        Button(action: openTracking) {
            ActionLabel(
                title: trackedBy.isEmpty ? "Tracking" : "Tracked",
                filled: !trackedBy.isEmpty
            ) {
                if let tracker = trackedBy.first {
                    TrackerLogo(tracker: tracker, size: 24)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.title3)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(trackedBy
            .isEmpty ? "Tracking" : "Tracked on \(trackedBy.map(\.name).joined(separator: ", "))")
    }

    private func webViewButton(_ url: URL) -> some View {
        Button { navigate(.webView(url)) } label: {
            ActionLabel(title: "WebView", filled: false) { Image(systemName: "globe").font(.title3) }
        }
        .buttonStyle(.plain)
    }

    /// The plain link as before, and a generated card with the cover and details.
    private var shareButton: some View {
        Menu {
            MangaShareItems(url: webURL, shareImage: shareImage)
        } label: {
            ActionLabel(title: "Share", filled: false) {
                Image(systemName: "square.and.arrow.up").font(.title3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Share")
    }

    /// J2K's favourite button: adds on tap (long press picks categories first); once in the
    /// library it shows the category and a menu to remove it or edit its categories.
    @ViewBuilder
    private var favoriteButton: some View {
        if manga.favorite {
            Menu {
                Button("Remove from library", systemImage: "heart.slash", role: .destructive, action: removeFromLibrary)
                // Always offered: the sheet can also create the first category.
                Button("Edit categories", systemImage: "folder", action: editCategories)
            } label: {
                ActionLabel(title: libraryTitle, filled: true) { Image(systemName: "heart.fill").font(.title3) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(libraryTitle)
        } else {
            ActionLabel(title: "Add to library", filled: false) { Image(systemName: "heart").font(.title3) }
                .contentShape(Rectangle())
                .onTapGesture(perform: addToLibrary)
                .onLongPressGesture {
                    Haptics.play(.press)
                    editCategories()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Add to library")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, addToLibrary)
                .accessibilityAction(named: Text("Choose categories"), editCategories)
        }
    }

    /// "In library", or the manga's category as J2K's button shows it.
    private var libraryTitle: String {
        switch categoryNames.count {
        case 0: "In library"
        case 1: categoryNames[0]
        default: "\(categoryNames[0]) +\(categoryNames.count - 1)"
        }
    }

    @ViewBuilder
    private var genres: some View {
        let genres = manga.sManga.genres
        if !genres.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(genres, id: \.self) { genre in
                        Text(genre)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.primary.opacity(0.12), in: Capsule())
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Genres")
            .accessibilityValue(genres.joined(separator: ", "))
        }
    }

    private var status: MangaStatus {
        MangaStatus(rawValue: manga.status) ?? .unknown
    }
}

/// The share menu's entries: the link, and a generated card with the cover and details.
struct MangaShareItems: View {
    let url: URL?
    let shareImage: () -> Void

    var body: some View {
        if let url {
            ShareLink(item: url) { Label("Share link", systemImage: "link") }
        }
        Button("Share as image", systemImage: "photo.on.rectangle.angled", action: shareImage)
    }
}

/// J2K's header backdrop: the cover, blurred and faint, over the page background, reaching up
/// under the navigation bar and fading into the background towards the bottom so the
/// description and chapters sit on the plain page. Drawn behind the list, aligned to the header.
struct MangaHeaderBackdrop: View {
    let url: String?
    let referer: String?
    /// The header's top in global coordinates; the backdrop lines up with it.
    let headerTop: CGFloat

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    /// How far the backdrop reaches above the header, under the navigation bar and status bar.
    private static let overhang: CGFloat = 240
    private static let height: CGFloat = overhang + 300
    private static let blurBleed: CGFloat = 60

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .top) {
                palette.background
                // Blurred larger than the visible area and clipped after, so the blur's soft
                // edges stay off screen.
                // `CoverImage` fits a 2:3 box; asking it to fill makes it at least as wide as the
                // bleed area, so the sides never show the plain background.
                CoverImage(url: url, referer: referer, cornerRadius: 0)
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

/// The description, as J2K's: three lines with "More", growing to the full text. The text clamps with a line limit,
/// so no line is cut through; the full height is measured against three lines to know whether "More" is needed.
struct MangaDescription: View {
    let text: String

    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    /// The height of three lines of the description's font, measured with the same spacing.
    @State private var collapsedHeight: CGFloat = 0

    /// Short descriptions show whole, without a button.
    private var expandable: Bool {
        collapsedHeight > 0 && fullHeight > collapsedHeight + 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.subheadline)
                .lineLimit(expanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .background(alignment: .topLeading) {
                    // The whole text, unclamped and invisible, to know if it is longer than three lines.
                    Text(text)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                }
                .background(alignment: .topLeading) {
                    // Three lines of the same font, to compare with.
                    Text("A\nA\nA")
                        .font(.subheadline)
                        .fixedSize()
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { collapsedHeight = $0 }
                }
            if expandable {
                Button(expanded ? "Less" : "More") { withAnimation(.easeInOut(duration: 0.25)) { expanded.toggle() } }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            }
        }
    }
}

/// J2K's header buttons: an icon with a small caption underneath on a rounded card, as the
/// Contacts app's action buttons; filled with the theme colour when checked. In a Connected or
/// Compact bar (`TitleActionBar`) it draws the bar's segment or round button instead.
struct ActionLabel<Icon: View>: View {
    let title: String
    let filled: Bool
    /// A mode's own colours (Novels' gold) instead of the theme's, as a fill and the colour on it.
    var accent: (fill: Color, onFill: Color, text: Color)?
    @ViewBuilder let icon: Icon

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.titleBar) private var bar

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        switch bar.style {
        case .tiles: tile(card: card)
        case .connected: connected(card: card)
        case .compact: compact(card: card)
        }
    }

    /// Every glyph takes the chosen colour: the accent with Theme, the text colour with White. A button that is on
    /// shows it with its filled symbol (and, with Theme, a filled tile), never with a colour of its own.
    private func iconColor(on card: Color) -> Color {
        bar.iconColor == .white ? .primary : accent?.text ?? palette.readableAccent(on: card)
    }

    /// Tiles and round buttons fill with the accent while on, with Theme only: White keeps every button alike.
    private var showsFill: Bool {
        filled && bar.iconColor == .theme
    }

    private func tile(card: Color) -> some View {
        VStack(spacing: 3) {
            icon
                .frame(height: 24)
                .foregroundStyle(showsFill ? (accent?.onFill ?? palette.onPrimary) : iconColor(on: card))
            Text(title)
                .font(.caption2.weight(.medium))
                .adaptiveLineLimit(1)
                .multilineTextAlignment(.center)
                .foregroundStyle(showsFill ? (accent?.onFill ?? palette.onPrimary) : Color.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(
            showsFill ? (accent?.fill ?? palette.primary) : card,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 12, style: .continuous))
        .hoverEffect(.highlight)
    }

    /// A segment of the glass bar: a button that is on shows the accent on its icon and its label in the text colour.
    private func connected(card: Color) -> some View {
        let labelColor: Color = bar.iconColor == .white || filled ? .primary : .secondary
        let content = Group {
            if bar.labelBeside {
                HStack(spacing: 6) { iconView(card: card); label(.subheadline.weight(.semibold), labelColor) }
            } else {
                VStack(spacing: 3) { iconView(card: card); label(.caption2.weight(.medium), labelColor) }
            }
        }
        return content
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: TitleActionBar.height)
            .contentShape(Rectangle())
            .hoverEffect(.highlight)
    }

    private func compact(card: Color) -> some View {
        VStack(spacing: 4) {
            icon
                .frame(width: TitleActionBar.height, height: TitleActionBar.height)
                .foregroundStyle(showsFill ? (accent?.onFill ?? palette.onPrimary) : iconColor(on: card))
                .background(showsFill ? (accent?.fill ?? palette.primary) : card, in: Circle())
                .contentShape(Circle())
            label(.caption2, .secondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func iconView(card: Color) -> some View {
        icon.foregroundStyle(iconColor(on: card))
    }

    private func label(_ font: Font, _ color: Color) -> some View {
        Text(title)
            .font(font)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(color)
    }
}

/// Header detail rows: a narrow fixed-width icon column so the texts line up.
private struct HeaderLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.frame(width: 18)
            configuration.title
        }
    }
}
