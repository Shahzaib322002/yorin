import SwiftUI

/// The art behind a show page's header (media-detail-v2 "Page frame").
enum ShowHero: Hashable {
    /// A wide picture drawn sharp behind the header: AniList's banner (anime), the backdrop (TV).
    case banner(String?)
    /// The poster blurred behind the header: the manga page's look, when there is no wide art.
    case blurred(String?)
    /// The movie page's letterboxed backdrop at full width, poster and title overlapping its foot.
    case movie(String?)

    /// The movie hero's height for a width: 0.72 × width.
    static func movieHeight(width: CGFloat) -> CGFloat {
        (width * 0.72).rounded()
    }
}

/// What a header needs to line up with the hero: the page width and the top bar's bottom.
struct ShowLayout: Hashable {
    let width: CGFloat
    let topInset: CGFloat

    /// Where the movie page's poster starts below the header's top: 96 above the hero's foot.
    var moviePosterTop: CGFloat {
        max(16, ShowHero.movieHeight(width: width) - topInset - 96)
    }
}

/// The frame every show page shares (a source's title and the AniList info page), on the manga page's skeleton: the
/// theme background, the list starting at the very top so the hero runs behind the status bar and the top bar, a
/// system top bar that is clear at rest and fills once the list moves (its title fades in once the header is gone,
/// the ••• menu on the right), and text tabs that scroll with the list and pin under the bar.
struct ShowScaffold<Header: View, TabContent: View, Overlay: View, MenuItems: View>: View {
    let title: String
    let hero: ShowHero
    let tabs: [ShowTab]
    @Binding var selected: ShowTab
    @ViewBuilder let header: (ShowLayout) -> Header
    @ViewBuilder let content: (ShowTab) -> TabContent
    @ViewBuilder let overlay: () -> Overlay
    @ViewBuilder let menu: () -> MenuItems
    /// Share next to ⋯ and the colour of the top right's icons (the title page layout), when the page has them.
    var topShare: AnyView?
    var topTint: Color?

    /// Puts `share` in one capsule with ⋯ at the top right, the icons in `tint` (the theme's when nil).
    func topRight(share: AnyView?, tint: Color?) -> Self {
        var copy = self
        copy.topShare = share
        copy.topTint = tint
        return copy
    }

    @Environment(\.palette) private var palette
    @State private var baseline: CGFloat?
    @State private var offset: CGFloat = 0
    @State private var tabsTop: CGFloat = .greatestFiniteMagnitude
    @State private var headerHeight: CGFloat = 300

    /// The tab bar is pinned under the top bar once the content above it has scrolled away.
    private var stuck: Bool {
        offset >= tabsTop - 0.5
    }

    var body: some View {
        GeometryReader { outer in
            let topInset = outer.safeAreaInsets.top
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        header(ShowLayout(width: outer.size.width, topInset: topInset))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
                            .background(alignment: .top) {
                                ShowHeroArt(hero: hero, width: outer.size.width, topInset: topInset)
                                    .offset(y: -topInset)
                            }
                        Color.clear.frame(height: 16)
                        Color.clear.frame(height: 0).id(ShowAnchor.tabs)
                            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(showContentSpace)).maxY
                            } action: {
                                tabsTop = $0
                            }
                        Section {
                            content(tabs.contains(selected) ? selected : tabs.first ?? .details)
                                .padding(.bottom, 120)
                        } header: {
                            if tabs.count > 1 {
                                ShowTabBar(
                                    tabs: tabs,
                                    selected: selected,
                                    background: stuck ? palette.background : .clear
                                ) {
                                    pick($0, proxy: proxy)
                                }
                            }
                        }
                    }
                    .coordinateSpace(name: showContentSpace)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(showScrollSpace)).minY
                    } action: { value in
                        if baseline == nil {
                            baseline = value
                        }
                        offset = max(0, (baseline ?? value) - value)
                    }
                }
                .coordinateSpace(name: showScrollSpace)
            }
        }
        .background(palette.background.ignoresSafeArea())
        .overlay(alignment: .bottom) { overlay() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                    .opacity(offset > headerHeight - 80 ? 1 : 0)
                    .animation(.easeInOut(duration: 0.2), value: offset > headerHeight - 80)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if let topShare {
                    topShare.tint(topTint)
                }
                Menu {
                    menu()
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .tint(topTint)
                .accessibilityLabel("More")
            }
        }
    }

    /// Picking a tab while the bar is stuck brings the new tab's top under the bar.
    private func pick(_ tab: ShowTab, proxy: ScrollViewProxy) {
        guard tab != selected else { return }
        Haptics.play(.selection)
        let wasStuck = stuck
        selected = tab
        if wasStuck {
            proxy.scrollTo(ShowAnchor.tabs, anchor: .top)
        }
    }
}

private let showScrollSpace = "showScroll"
private let showContentSpace = "showContent"

private enum ShowAnchor: Hashable {
    case tabs
}

/// The hero, from the very top of the screen: sharp wide art (or the blurred poster) behind the header, or the movie
/// page's letterboxed backdrop. A black scrim keeps the clock and the back button readable; the theme background
/// washes over the art towards its foot so the page below is plain, as on the manga page.
struct ShowHeroArt: View {
    let hero: ShowHero
    let width: CGFloat
    let topInset: CGFloat

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: UIImage?

    private var dark: Bool {
        colorScheme == .dark
    }

    private var art: String? {
        switch hero {
        case let .banner(url), let .blurred(url), let .movie(url): url
        }
    }

    private var height: CGFloat {
        switch hero {
        case .movie: ShowHero.movieHeight(width: width)
        case .banner, .blurred: topInset + 270
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let image {
                picture(image).transition(.opacity)
            }
            scrim
            wash
        }
        .frame(width: width, height: height)
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: image == nil)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: art) {
            guard let loaded = await MediaImages.load(art) else { return }
            if case .blurred = hero {
                // A ~96 px copy is already soft, so the blur stays cheap.
                image = await Task.detached(priority: .utility) { loaded.showThumbnail(side: 96) }.value
            } else {
                image = loaded
            }
        }
    }

    @ViewBuilder
    private func picture(_ image: UIImage) -> some View {
        switch hero {
        case .banner:
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
                .opacity(dark ? 0.7 : 0.6)
        case .blurred:
            Image(uiImage: image)
                .resizable()
                .interpolation(.low)
                .scaledToFill()
                .frame(width: width + 120, height: height + 120)
                .blur(radius: 18)
                .frame(width: width, height: height)
                .clipped()
                .opacity(dark ? 0.5 : 0.45)
        case .movie:
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipped()
        }
    }

    /// Black over the top 30 %: 0.35 behind the header art, the movie's letterbox band at 0.55.
    private var scrim: some View {
        let top = if case .movie = hero {
            0.55
        } else {
            0.35
        }
        return LinearGradient(
            stops: [.init(color: .black.opacity(top), location: 0), .init(color: .clear, location: 0.3)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var wash: some View {
        let background = palette.background
        let stops: [Gradient.Stop] = switch hero {
        case .banner:
            [
                .init(color: background.opacity(0), location: 0),
                .init(color: background.opacity(0.45), location: 0.55),
                .init(color: background, location: 1),
            ]
        case .blurred:
            [
                .init(color: background.opacity(0.15), location: 0),
                .init(color: background.opacity(0.35), location: 0.55),
                .init(color: background, location: 1),
            ]
        case .movie:
            [
                .init(color: background.opacity(0), location: 0.35),
                .init(color: background.opacity(0.75), location: 0.75),
                .init(color: background, location: 1),
            ]
        }
        return LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
    }
}

extension UIImage {
    /// A copy whose longer side is `side` px.
    nonisolated func showThumbnail(side: CGFloat) -> UIImage {
        let scale = side / max(size.width, size.height, 1)
        guard scale < 1 else { return self }
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

/// Text tabs of equal width: the selected one semibold with a short rounded underline in the accent, a hairline
/// under the bar.
struct ShowTabBar: View {
    let tabs: [ShowTab]
    let selected: ShowTab
    let background: Color
    let pick: (ShowTab) -> Void

    @Environment(\.palette) private var palette
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                let isSelected = tab == selected
                Button {
                    Motion.animate(.snappy(duration: 0.25)) { pick(tab) }
                } label: {
                    VStack(spacing: 7) {
                        Text(tab.rawValue)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        ZStack {
                            if isSelected {
                                Capsule()
                                    .fill(palette.primary)
                                    .frame(width: 22, height: 2.5)
                                    .matchedGeometryEffect(id: "underline", in: namespace)
                            }
                        }
                        .frame(height: 2.5)
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isSelected, .isHeader] : [])
            }
        }
        .padding(.horizontal, 8)
        .background(background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.primary.opacity(0.1)).frame(height: 0.5)
        }
    }
}
