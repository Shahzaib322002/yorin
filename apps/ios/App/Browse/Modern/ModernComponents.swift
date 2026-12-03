import SwiftUI

// The building blocks of Modern Browse, shared by Manga, Anime and Movies & TV: the search field, section headers,
// shelves of covers in three card styles, the hero carousel over a blurred backdrop, the pinned sources strip and the
// sources grid.

/// One title on a shelf or in the hero.
struct ShelfItem: Identifiable, Hashable {
    let id: String
    let title: String
    var subtitle: String?
    /// The 2:3 cover.
    var cover: String?
    /// Wide art (a banner or background), for the hero and wide cards; the blurred cover stands in without it.
    var art: String?
    var referer: String?
    var inLibrary = false
    /// Progress through the title (Continue), 0 to 1.
    var progress: Double = 0
    /// A time on the cover (Schedule): "in 2h 14m", "Tomorrow 18:30", "LIVE".
    var badge: String?
    var badgeIsLive = false
}

/// Spacing and radii of Modern Browse.
enum ModernMetrics {
    static let gutter: CGFloat = 16
    static let sectionSpacing: CGFloat = 30
    static let coverRadius: CGFloat = 10
    static let cardRadius: CGFloat = 16
    static let heroRadius: CGFloat = 22
}

// MARK: Images

/// An image from the cover loader (cached in memory and on disk) with a tinted placeholder while it loads.
struct ShelfImage: View {
    let url: String?
    var referer: String?
    /// Seeds the placeholder's colour.
    var seed: String

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            MediaPlaceholder(seed: seed, systemImage: "")
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            if let cached = await ImageLoader.shared.cachedImage(for: url) {
                image = cached
                return
            }
            let loaded = try? await ImageLoader.shared.image(for: url, referer: referer)
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
        .accessibilityHidden(true)
    }
}

/// The top of the page: the current hero title's art, blurred and faded into the background.
struct ModernBackdrop: View {
    let url: String?
    var referer: String?

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ShelfImage(url: url, referer: referer, seed: url ?? "")
            .blur(radius: 60, opaque: true)
            .saturation(1.3)
            .opacity(colorScheme == .dark ? 0.55 : 0.45)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: 0.35),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .id(url)
            .transition(.opacity)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

// MARK: Search

/// The big search field at the top, with recent searches as capsules under it.
struct ModernSearchField: View {
    let prompt: String
    let history: [String]
    let submit: (String) -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(focused ? palette.primary : .secondary)
                TextField(prompt, text: $text)
                    .focused($focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit(send)
                    .accessibilityIdentifier("browse.modern.search")
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(focused ? palette.primary.opacity(0.6) : Color.primary.opacity(0.06), lineWidth: 1)
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.05), radius: 8, y: 2)
            .padding(.horizontal, ModernMetrics.gutter)
            if !history.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(history.prefix(8), id: \.self) { query in
                            Button {
                                submit(query)
                            } label: {
                                Label(query, systemImage: "clock.arrow.circlepath")
                                    .font(.footnote.weight(.medium))
                                    .lineLimit(1)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(.primary.opacity(0.06), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Search again for \(query)")
                        }
                    }
                    .padding(.horizontal, ModernMetrics.gutter)
                }
            }
        }
    }

    private func send() {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return }
        submit(query)
        text = ""
        focused = false
    }
}

// MARK: Headers

/// A section header: an optional icon, the title and a caption, then See all or a menu.
struct ModernSectionHeader<Icon: View, MenuItems: View>: View {
    let title: String
    var caption: String?
    var seeAll: (() -> Void)?
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var menu: () -> MenuItems

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            icon()
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let caption {
                    Text(caption).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if MenuItems.self != EmptyView.self {
                Menu(content: menu) {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("\(title) options")
            }
            if let seeAll {
                Button(action: seeAll) {
                    HStack(spacing: 2) {
                        Text("See all")
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("See all \(title)")
            }
        }
        .padding(.horizontal, ModernMetrics.gutter)
    }
}

extension ModernSectionHeader where Icon == EmptyView, MenuItems == EmptyView {
    init(title: String, caption: String? = nil, seeAll: (() -> Void)? = nil) {
        self.init(title: title, caption: caption, seeAll: seeAll, icon: { EmptyView() }, menu: { EmptyView() })
    }
}

extension ModernSectionHeader where MenuItems == EmptyView {
    init(title: String, caption: String? = nil, seeAll: (() -> Void)? = nil, @ViewBuilder icon: @escaping () -> Icon) {
        self.init(title: title, caption: caption, seeAll: seeAll, icon: icon, menu: { EmptyView() })
    }
}

// MARK: Cards

/// One title in the chosen card style and size.
struct ShelfCard: View {
    let item: ShelfItem
    let style: BrowseCardStyle
    let size: BrowseCoverSize

    @Environment(\.palette) private var palette

    var body: some View {
        Group {
            switch style {
            case .cover: poster
            case .coverTitle: posterWithTitle
            case .wide: WideShelfCard(item: item, width: size.wideWidth)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccessibilityText.join([
            item.title,
            item.subtitle,
            item.badge,
            item.inLibrary ? "In library" : nil,
            item.progress > 0 ? "\(Int((item.progress * 100).rounded())) percent" : nil,
        ]))
        .accessibilityAddTraits(.isButton)
    }

    private var poster: some View {
        ShelfImage(url: item.cover, referer: item.referer, seed: item.title)
            .frame(width: size.posterWidth, height: size.posterWidth * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: ModernMetrics.coverRadius, style: .continuous))
            .overlay(alignment: .topLeading) { CoverBadges(inLibrary: item.inLibrary) }
            .overlay(alignment: .bottomLeading) {
                if let badge = item.badge {
                    ShelfTimeBadge(text: badge, live: item.badgeIsLive)
                }
            }
            .overlay(alignment: .bottom) {
                if item.progress > 0 {
                    MediaProgressBar(value: item.progress, tint: palette.primary, height: 3)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 8)
                }
            }
            .coverFrame(cornerRadius: ModernMetrics.coverRadius)
            .cardHoverEffect(cornerRadius: ModernMetrics.coverRadius)
    }

    private var posterWithTitle: some View {
        VStack(alignment: .leading, spacing: 6) {
            poster
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(width: size.posterWidth, alignment: .leading)
    }
}

/// A 16:10 card: the art (or the blurred cover with the cover beside it) under the title.
struct WideShelfCard: View {
    let item: ShelfItem
    let width: CGFloat

    var body: some View {
        let height = width / 1.6
        ZStack(alignment: .bottomLeading) {
            if item.art != nil {
                ShelfImage(url: item.art, referer: item.referer, seed: item.title)
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                ShelfImage(url: item.cover, referer: item.referer, seed: item.title)
                    .frame(width: width, height: height)
                    .blur(radius: 22, opaque: true)
                    .clipped()
                    .overlay(alignment: .trailing) {
                        ShelfImage(url: item.cover, referer: item.referer, seed: item.title)
                            .frame(width: height * 0.82 / 1.5, height: height * 0.82)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                            .padding(.trailing, 14)
                    }
            }
            LinearGradient(
                stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.75), location: 1)],
                startPoint: .top,
                endPoint: .bottom
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let subtitle = item.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
            }
            .padding(12)
            .frame(maxWidth: item.art == nil ? width - height * 0.82 / 1.5 - 24 : width, alignment: .leading)
        }
        .frame(width: width, height: height)
        .overlay(alignment: .topLeading) { CoverBadges(inLibrary: item.inLibrary) }
        .overlay(alignment: .topTrailing) {
            if let badge = item.badge {
                ShelfTimeBadge(text: badge, live: item.badgeIsLive)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: ModernMetrics.cardRadius, style: .continuous))
        .coverFrame(cornerRadius: ModernMetrics.cardRadius)
        .cardHoverEffect(cornerRadius: ModernMetrics.cardRadius)
    }
}

// MARK: Shelves

/// A shelf: the header, then the items in a horizontal row, pulsing placeholders while it loads, or one quiet line
/// with Retry when it fails. An empty shelf leaves itself out.
struct ModernShelf<Header: View, ItemMenu: View>: View {
    let title: String
    let state: Loadable<[ShelfItem]>
    let style: BrowseCardStyle
    let size: BrowseCoverSize
    var emptyText: String?
    let retry: () -> Void
    let open: (ShelfItem) -> Void
    @ViewBuilder var header: () -> Header
    @ViewBuilder var itemMenu: (ShelfItem) -> ItemMenu

    var body: some View {
        switch state {
        case let .ready(items) where items.isEmpty:
            if let emptyText {
                VStack(alignment: .leading, spacing: 12) {
                    header()
                    Text(emptyText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, ModernMetrics.gutter)
                }
            }
        case let .ready(items):
            VStack(alignment: .leading, spacing: 12) {
                header()
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: style == .wide ? 12 : 14) {
                        ForEach(items) { item in
                            Button {
                                open(item)
                            } label: {
                                ShelfCard(item: item, style: style, size: size)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { itemMenu(item) }
                        }
                    }
                    .padding(.horizontal, ModernMetrics.gutter)
                    .padding(.vertical, 4)
                }
                .scrollClipDisabled()
            }
        case .loading:
            VStack(alignment: .leading, spacing: 12) {
                header()
                ShelfSkeleton(style: style, size: size)
            }
        case let .failed(message):
            VStack(alignment: .leading, spacing: 12) {
                header()
                ShelfFailedCard(title: title, message: message, retry: retry)
            }
        }
    }
}

/// Placeholders shaped like the shelf's cards while it loads.
struct ShelfSkeleton: View {
    let style: BrowseCardStyle
    let size: BrowseCoverSize

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(0 ..< 5, id: \.self) { _ in
                if style == .wide {
                    SkeletonShape(cornerRadius: ModernMetrics.cardRadius)
                        .frame(width: size.wideWidth, height: size.wideWidth / 1.6)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        SkeletonShape(cornerRadius: ModernMetrics.coverRadius)
                            .frame(width: size.posterWidth, height: size.posterWidth * 1.5)
                        if style == .coverTitle {
                            SkeletonShape(cornerRadius: 4).frame(width: size.posterWidth * 0.8, height: 10)
                            SkeletonShape(cornerRadius: 4).frame(width: size.posterWidth * 0.5, height: 8)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, ModernMetrics.gutter)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// A shelf that couldn't load: why, and Retry, in a quiet card that keeps the rest of the page.
struct ShelfFailedCard: View {
    let title: String
    let message: String
    let retry: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Couldn't load \(title)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Retry", action: retry)
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .padding(14)
        .background(
            palette.card(dark: colorScheme == .dark),
            in: RoundedRectangle(cornerRadius: ModernMetrics.cardRadius, style: .continuous)
        )
        .padding(.horizontal, ModernMetrics.gutter)
        .accessibilityElement(children: .combine)
    }
}

/// The Customize Browse button at the bottom of the page.
struct CustomizeBrowseFooter: View {
    let action: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        Button(action: action) {
            Label("Customize Browse", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.readableAccent(on: palette.background))
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(palette.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .accessibilityIdentifier("browse.modern.customize")
    }
}
