import MangaData
import MediaCore
import SwiftUI

/// A 16:9 still or backdrop, with a soft gradient placeholder (tinted by the title) when there is none.
struct MediaStill: View {
    let url: String?
    var seed = ""
    var cornerRadius: CGFloat = 10

    @State private var image: UIImage?

    var body: some View {
        MediaPlaceholder(seed: seed)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: url) { image = await MediaImages.load(url) }
    }
}

/// A gradient picked from the title, with a play glyph, for stills and covers that haven't loaded.
struct MediaPlaceholder: View {
    var seed: String
    var systemImage = "play.fill"

    var body: some View {
        let mixed = seed.unicodeScalars.reduce(UInt64(1_469_598_103)) { ($0 ^ UInt64($1.value)) &* 1_099_511_628_211 }
        let hue = Double(mixed % 10007) / 10007
        LinearGradient(
            colors: [
                Color(hue: hue, saturation: 0.55, brightness: 0.55),
                Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.3),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            if !systemImage.isEmpty {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.35))
            }
        }
    }
}

enum MediaImages {
    @MainActor
    static func load(_ url: String?) async -> UIImage? {
        guard let url, !url.isEmpty else { return nil }
        if let cached = await ImageLoader.shared.cachedImage(for: url) {
            return cached
        }
        return try? await ImageLoader.shared.image(for: url, referer: nil)
    }
}

/// A thin progress bar laid along a card's bottom edge.
struct MediaProgressBar: View {
    let value: Double
    var tint: Color = .accentColor
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(tint).frame(width: proxy.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("\(Int((value * 100).rounded())) percent watched")
    }
}

/// A Continue watching card: the episode's 16:9 still, its progress, the title and "S1·E5 · 12m left".
struct ContinueWatchingCard: View {
    let item: MediaHistoryItem
    /// nil fills the width (the Recents hero).
    var width: CGFloat? = 260
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MediaStill(url: stillURL, seed: item.media.title)
                .overlay(alignment: .bottom) {
                    MediaProgressBar(value: progress, tint: palette.primary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                }
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .glassBackground(.ultraThinMaterial, solid: .black.opacity(0.6), in: Circle())
                }
                .coverFrame(cornerRadius: 10)
            Text(item.media.displayTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.media.displayTitle), \(caption)")
        .accessibilityAddTraits(.isButton)
    }

    private var stillURL: String? {
        item.episode.previewURL ?? item.media.backgroundURL ?? item.media.thumbnailURL
    }

    private var progress: Double {
        item.episode.durationMs > 0 ? Double(item.episode.positionMs) / Double(item.episode.durationMs) : 0
    }

    private var caption: String {
        MediaTimeText.caption(
            kind: item.media.kind,
            number: item.episode.episodeNumber,
            season: item.episode.seasonNumber,
            remainingMs: item.remainingMs
        )
    }
}

/// A poster in the library grid: the cover, a progress bar of episodes seen, and the new-episode badge.
struct MediaPosterCell: View {
    let title: String
    let coverURL: String?
    var progress: Double = 0
    var newEpisodes = 0
    var subtitle: String?
    var inLibrary = false
    /// The tracker status dot, when it's drawn.
    var trackBadge: MediaTrackBadge?
    /// The kind of server a library title comes from (a small corner badge); nil for sources and add-ons.
    var serverBadge: LibraryServerKind?
    /// While the library is selecting: whether this poster is picked.
    var selected: Bool?
    /// The library's grid kind: the title under the cover (comfortable), over it (compact) or left out (cover only).
    var layout: MediaLibraryLayout = .comfortableGrid
    /// Whether the new-episode count shows on the cover (Display > Badges).
    var showsNewBadge = true
    /// Downloaded episodes of the title; 0 draws no badge.
    var downloaded = 0
    var language: String?

    @Environment(\.palette) private var palette
    private static let radius: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MediaPoster(
                title: title,
                coverURL: coverURL,
                cornerRadius: Self.radius,
                showsTitle: layout == .comfortableGrid
            )
            .overlay(alignment: .topLeading) {
                CoverBadges(
                    unread: showsNewBadge ? newEpisodes : 0,
                    showUnread: .count,
                    downloaded: downloaded,
                    inLibrary: inLibrary,
                    language: language
                )
            }
            .overlay(alignment: .bottomLeading) {
                if layout == .compactGrid {
                    CompactCoverTitle(title: title, radius: Self.radius)
                        .padding(.bottom, progress > 0 ? 3 : 0)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let trackBadge, trackBadge.isShown {
                    MediaTrackBadgeView(badge: trackBadge).padding(6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let serverBadge {
                    LibraryServerBadge(kind: serverBadge)
                        .padding(.trailing, 6)
                        .padding(.bottom, progress > 0 ? 14 : 6)
                }
            }
            .overlay(alignment: .bottom) {
                if progress > 0 {
                    MediaProgressBar(value: progress, tint: palette.primary, height: 3)
                        .padding(.horizontal, layout == .compactGrid ? 0 : 6)
                        .padding(.bottom, layout == .compactGrid ? 0 : 6)
                }
            }
            .overlay(alignment: .topLeading) {
                if selected == true {
                    RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                        .fill(palette.primary.opacity(0.28))
                        .overlay(alignment: .topLeading) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(palette.onPrimary, palette.primary)
                                .padding(6)
                        }
                }
            }
            .coverFrame(cornerRadius: Self.radius)
            if layout == .comfortableGrid {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(2, reservesSpace: true)
                    .padding(.horizontal, 2)
                if let subtitle {
                    Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 2)
                }
            }
        }
        .contentShape(Rectangle())
        .cardHoverEffect(cornerRadius: Self.radius)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(.isButton)
    }

    private var spokenLabel: String {
        AccessibilityText.join([
            title,
            newEpisodes > 0 ? "\(newEpisodes) new episode\(newEpisodes == 1 ? "" : "s")" : nil,
            progress > 0 ? "\(Int((progress * 100).rounded())) percent watched" : nil,
            inLibrary ? "In library" : nil,
            downloaded > 0 ? "\(downloaded) downloaded" : nil,
            language.map { "Language \($0)" },
            serverBadge.map { "From \($0.name)" },
            subtitle,
            selected == true ? "Selected" : nil,
        ])
    }
}

/// A title as a library list row: the cover, title and watched count with a progress bar, badges on the trailing side.
struct MediaListRow: View {
    let title: String
    let coverURL: String?
    var progress: Double = 0
    var subtitle: String?
    var badges = CoverBadges()
    var trackBadge: MediaTrackBadge?
    var serverBadge: LibraryServerKind?
    /// While the library is selecting: whether this row is picked.
    var selected: Bool?

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            MediaPoster(title: title, coverURL: coverURL, cornerRadius: 6, showsTitle: false)
                .frame(width: 48)
                .coverFrame(cornerRadius: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).adaptiveLineLimit(2)
                if let subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).adaptiveLineLimit(1)
                }
                if progress > 0 {
                    MediaProgressBar(value: progress, tint: palette.primary, height: 3).frame(maxWidth: 90)
                }
            }
            Spacer(minLength: 4)
            if let trackBadge, trackBadge.isShown {
                MediaTrackBadgeView(badge: trackBadge)
            }
            if let serverBadge {
                LibraryServerBadge(kind: serverBadge)
            }
            badges
            if let selected {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? AnyShapeStyle(palette.primary) : AnyShapeStyle(.secondary))
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected == true ? palette.primary.opacity(0.16) : Color.primary.opacity(0.05))
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccessibilityText.join([
            badges.spokenLabel(title: title),
            subtitle,
            progress > 0 ? "\(Int((progress * 100).rounded())) percent watched" : nil,
            selected == true ? "Selected" : nil,
        ]))
        .accessibilityAddTraits(.isButton)
    }
}

/// Horizontally scrolling capsule tabs (library categories, Shows / Movies).
struct CapsuleTabs<ID: Hashable>: View {
    struct Item: Identifiable {
        let id: ID
        let title: String
        var count: Int?
    }

    let items: [Item]
    @Binding var selection: ID

    @Environment(\.palette) private var palette
    @Namespace private var namespace

    var body: some View {
        ScrollViewReader { proxy in
            scroller
                // The chosen capsule is always in view, also when it opens past the right edge.
                .task { proxy.scrollTo(selection, anchor: .center) }
        }
    }

    private var scroller: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { item in
                    let selected = item.id == selection
                    Button {
                        Motion.animate(.snappy(duration: 0.25)) { selection = item.id }
                        Haptics.play(.selection)
                    } label: {
                        HStack(spacing: 5) {
                            Text(item.title)
                            if let count = item.count, count > 0 {
                                Text("\(count)").monospacedDigit().opacity(0.7)
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(selected ? palette.onPrimary : Color.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background {
                            if selected {
                                Capsule().fill(palette.primary).matchedGeometryEffect(id: "tab", in: namespace)
                            } else {
                                Capsule().fill(.primary.opacity(0.07))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                    .accessibilityLabel(item.count.map { "\(item.title), \($0)" } ?? item.title)
                    .id(item.id)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

/// A list section's title row with an optional trailing action.
struct MediaSectionHeader<Trailing: View>: View {
    let title: String
    var systemImage: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(.secondary)
            }
            Text(title).font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 16)
    }
}

extension MediaSectionHeader where Trailing == EmptyView {
    init(title: String, systemImage: String? = nil) {
        self.init(title: title, systemImage: systemImage) { EmptyView() }
    }
}

/// A 2:3 poster: the cover, or a titled gradient when there is none.
struct MediaPoster: View {
    let title: String
    let coverURL: String?
    var cornerRadius: CGFloat = 8
    /// Whether the titled gradient prints the title (not on cover-only and compact posters, which handle it).
    var showsTitle = true

    var body: some View {
        if coverURL == nil {
            MediaPlaceholder(seed: title)
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    if showsTitle {
                        Text(title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(3)
                            .padding(8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            CoverImage(url: coverURL, cornerRadius: cornerRadius)
        }
    }
}
