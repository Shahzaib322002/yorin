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

    @Environment(\.palette) private var palette
    @Environment(\.navigate) private var navigate
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
            if let other = TitleAliases.shared.otherName(manga.title, kind: .manga) {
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

    /// The buttons in a row, or two by two at accessibility text sizes so their captions fit.
    private var actions: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(GridRowsLayout(columns: 2, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            actionButtons
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        favoriteButton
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
        if let url = webURL {
            Button { navigate(.webView(url)) } label: {
                ActionLabel(title: "WebView", filled: false) { Image(systemName: "globe").font(.title3) }
            }
            .buttonStyle(.plain)
        }
        // The plain link as before, and a generated card with the cover and details.
        Menu {
            if let url = webURL {
                ShareLink(item: url) { Label("Share link", systemImage: "link") }
            }
            Button("Share as image", systemImage: "photo.on.rectangle.angled", action: shareImage)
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

/// The description, as J2K's: a few lines fading out with "More", growing smoothly to the full
/// text. Both heights are measured, and only the clipping frame animates, so the text never
/// reflows mid-animation and the list row resizes once per tap.
private struct MangaDescription: View {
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
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                .frame(height: expandable && !expanded ? collapsedHeight : nil, alignment: .top)
                .clipped()
                .animation(.easeInOut(duration: 0.25), value: expanded)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: expandable && !expanded ? 0.45 : 1),
                            .init(color: .black.opacity(expandable && !expanded ? 0 : 1), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .background(alignment: .topLeading) {
                    // Three lines of the same font, to size the collapsed preview.
                    Text("A\nA\nA")
                        .font(.subheadline)
                        .fixedSize()
                        .hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { collapsedHeight = $0 }
                }
            if expandable {
                Button(expanded ? "Less" : "More") { expanded.toggle() }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            }
        }
    }
}

/// J2K's header buttons: an icon with a small caption underneath on a rounded card, as the
/// Contacts app's action buttons; filled with the theme colour when checked.
private struct ActionLabel<Icon: View>: View {
    let title: String
    let filled: Bool
    @ViewBuilder let icon: Icon

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        VStack(spacing: 3) {
            icon
                .frame(height: 24)
                .foregroundStyle(filled ? palette.onPrimary : palette.readableAccent(on: card))
            Text(title)
                .font(.caption2.weight(.medium))
                .adaptiveLineLimit(1)
                .multilineTextAlignment(.center)
                .foregroundStyle(filled ? palette.onPrimary : Color.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(
            filled ? palette.primary : card,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 12, style: .continuous))
        .hoverEffect(.highlight)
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
