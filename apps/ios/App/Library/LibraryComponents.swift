import MangaData
import SwiftUI

// The Library tab's pieces, in the details page's visual language: cards in the theme's card
// colour, capsule pills, accents that stay readable on every theme.

/// J2K's category header: a collapse chevron, the name and a count pill, and the category's own
/// sort as a capsule menu that also offers updating the category.
struct LibraryCategoryHeader: View {
    let category: CategoryRecord
    let count: Int
    let showCount: Bool
    let collapsed: Bool
    /// Off in the one-category-at-a-time layouts: no chevron, and the count always shows.
    var collapsible = true
    let sort: LibraryLogic.SortMode
    let toggle: () -> Void
    let setSort: (LibrarySort) -> Void
    let update: () -> Void
    /// Set for smart categories, which are edited rather than updated.
    var editSmart: (() -> Void)?
    /// Starts a new smart category.
    var newSmart: (() -> Void)?
    /// Moves to the next (+1) or previous (-1) category, for VoiceOver's swipe up and down.
    var page: ((Int) -> Void)?

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        HStack(spacing: 10) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    if collapsible {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.secondary)
                            .rotationEffect(.degrees(collapsed ? -90 : 0))
                            .frame(width: 16)
                    }
                    Text(category.name)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Color.primary)
                        .adaptiveLineLimit(1)
                    if showCount || !collapsible {
                        Text("\(count)")
                            .numericTransition(count)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(palette.readableAccent(on: palette.background))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .liquidGlass(in: Capsule(), tint: palette.primary.opacity(0.25))
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(category.name)
            .accessibilityValue(collapsible ? "\(count) series, \(collapsed ? "collapsed" : "expanded")" :
                "\(count) series")
            .accessibilityHint(!collapsible ? "" : collapsed ? "Expands the category" : "Collapses the category")
            .accessibilityAddTraits(.isHeader)
            .accessibilityActions {
                if let page {
                    Button("Next category") { page(1) }
                    Button("Previous category") { page(-1) }
                }
            }
            .accessibilityAction(named: editSmart == nil ? "Update category" : "Edit smart category") {
                (editSmart ?? update)()
            }
            sortMenu(card: card)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .contextMenu { categoryActions }
    }

    @ViewBuilder
    private var categoryActions: some View {
        if let editSmart {
            Button("Edit smart category", systemImage: "sparkles", action: editSmart)
        } else {
            Button("Update category", systemImage: "arrow.clockwise", action: update)
        }
        if let newSmart {
            Button("New smart category", systemImage: "plus", action: newSmart)
        }
    }

    /// Picking the current sort again flips its direction, as J2K's.
    private func sortMenu(card: Color) -> some View {
        Menu {
            Section("Sort by") {
                ForEach(LibrarySort.allCases.filter { $0 != .dragAndDrop }) { option in
                    Button {
                        setSort(option)
                    } label: {
                        if option == sort.sort {
                            Label(option.title, systemImage: sort.ascending ? "arrow.up" : "arrow.down")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            }
            categoryActions
        } label: {
            HStack(spacing: 4) {
                Text(sort.sort.title)
                Image(systemName: sort.ascending ? "arrow.up" : "arrow.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.readableAccent(on: card))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .liquidGlass(in: Capsule(), interactive: true)
            .contentShape(Capsule())
        }
        .accessibilityLabel("Sort \(category.name)")
        .accessibilityValue("\(sort.sort.title), \(sort.ascending ? "ascending" : "descending")")
    }
}

/// One category at a time (J2K's "show all categories" off): a row of capsules, the chosen one
/// filled with the theme colour, sliding between tabs.
struct LibraryCategoryTabs: View {
    let groups: [LibraryLogic.Group]
    let selected: Int64?
    let showCounts: Bool
    let select: (Int64) -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var namespace

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                pills(card: palette.card(dark: colorScheme == .dark))
            }
            // A swipe on the series below can pick a pill that is out of view.
            .onChange(of: selected) { _, id in
                guard let id else { return }
                Motion.animate { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func pills(card _: Color) -> some View {
        LibraryGlassGroup {
            HStack(spacing: 8) {
                ForEach(groups) { group in
                    let active = group.id == selected
                    // `select` plays the haptic and animates the switch.
                    Button {
                        select(group.id)
                    } label: {
                        HStack(spacing: 6) {
                            Text(group.category.name).font(.subheadline.weight(.semibold))
                            if showCounts {
                                Text("\(group.items.count)")
                                    .numericTransition(group.items.count)
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .opacity(0.75)
                            }
                        }
                        .foregroundStyle(active ? palette.onPrimary : Color.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background {
                            if active {
                                Capsule().fill(palette.primary).matchedGeometryEffect(id: "tab", in: namespace)
                            }
                        }
                        .modifier(TabGlass(active: active))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .id(group.id)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }
}

/// An inactive category tab: glass; the chosen one is the theme-coloured capsule behind it instead.
private struct TabGlass: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content
        } else {
            content.liquidGlass(in: Capsule(), interactive: true)
        }
    }
}

/// Glass pieces that sit together share one container on iOS 26, so they blend and sample the same backdrop.
struct LibraryGlassGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 8) { content }
        } else {
            content
        }
    }
}

/// The top of the library, in the sections the user picked (Settings → Library → Library
/// sections): a summary line, the manga being read and new chapters of series read lately.
struct LibraryOverview: View {
    let items: [LibraryManga]
    let sections: [LibrarySection]
    let upNext: [UpNextEntry]
    /// While filtering, only the summary shows; the rows would push the results down.
    let narrowed: Bool
    let referer: (LibraryManga) -> String?

    @Environment(\.libraryOpener) private var opener
    @AppStorage(LibraryHomeSettings.arenaKey) private var showsArena = true
    @AppStorage(LibraryHomeSettings.cardsSectionKey) private var showsCards = true

    /// Started manga with chapters left, most recently read first.
    static func reading(_ items: [LibraryManga], excluding: Set<Int64> = [], limit: Int = 12) -> [LibraryManga] {
        Array(items.filter { $0.lastRead > 0 && $0.unread > 0 && !excluding.contains($0.id) }
            .sorted { $0.lastRead > $1.lastRead }
            .prefix(limit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(sections) { section in
                switch section {
                case .league:
                    if !narrowed, showsArena, let social = Social.features {
                        social.libraryLeagueCard()
                    }
                case .summary:
                    Text(Self.summary(items))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .numericTransition(items.reduce(0) { $0 + $1.unread })
                        .padding(.horizontal, 16)
                case .continueReading:
                    continueReading
                case .upNext:
                    if !narrowed, !upNext.isEmpty {
                        UpNextRow(entries: upNext) { referer($0.item) }
                    }
                case .queue:
                    if !narrowed {
                        BingeQueueRow(items: items, referer: referer)
                    }
                case .caughtUp, .newChapters, .untouched, .almostFinished:
                    if !narrowed, let shelf = section.shelf {
                        SmartShelfRow(shelf: shelf, items: items, referer: referer)
                    }
                }
            }
            if let row = Social.features?.libraryCardsRow(enabled: showsCards, narrowed: narrowed) {
                row
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var continueReading: some View {
        // Series already in up next stay there, so no cover shows twice.
        let shownInUpNext = sections.contains(.upNext) && !narrowed ? Set(upNext.map(\.id)) : []
        let reading = narrowed ? [] : Self.reading(items, excluding: shownInUpNext)
        if !reading.isEmpty {
            LibraryRowHeader(title: "Continue reading")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(reading) { item in
                        if let opener {
                            Button { opener.open(item.id) } label: {
                                ContinueReadingCard(item: item, referer: referer(item))
                            }
                            .buttonStyle(PressableStyle())
                        } else {
                            NavigationLink(value: Route.manga(id: item.id)) {
                                ContinueReadingCard(item: item, referer: referer(item))
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
        }
    }

    static func summary(_ items: [LibraryManga]) -> String {
        let unread = items.reduce(0) { $0 + $1.unread }
        let series = items.count == 1 ? "1 series" : "\(items.count) series"
        return unread == 0 ? "\(series) · all caught up" : "\(series) · \(unread) unread"
    }
}

/// The title above one of the library's horizontal rows.
struct LibraryRowHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.weight(.bold))
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A manga in the continue reading row: the cover with a progress bar along its bottom, the
/// title and how many chapters are left.
struct ContinueReadingCard: View {
    let item: LibraryManga
    let referer: String?
    /// Replaces "N chapters left" (the library's shelves say other things).
    var subtitle: String?

    @Environment(\.palette) private var palette
    /// Wider at large text sizes, so the title has room to wrap.
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 100

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: item.manga.coverURL, referer: referer, cornerRadius: 8)
                .overlay(alignment: .bottom) {
                    ReadingProgressBar(fraction: item.readFraction, fill: .white, track: .white.opacity(0.3))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(
                            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                        )
                        .clipShape(UnevenRoundedRectangle(
                            bottomLeadingRadius: 8,
                            bottomTrailingRadius: 8,
                            style: .continuous
                        ))
                }
                .coverFrame(cornerRadius: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.manga.displayTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2, reservesSpace: true)
                Text(subtitle ?? (item.unread == 1 ? "1 chapter left" : "\(item.unread) chapters left"))
                    .font(.caption2)
                    .foregroundStyle(Color.secondary)
                    .adaptiveLineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .frame(width: min(width, 180))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A thin rounded bar showing a fraction.
struct ReadingProgressBar: View {
    let fraction: Double
    let fill: Color
    let track: Color

    var body: some View {
        Capsule()
            .fill(track)
            .frame(height: 4)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    let clamped = min(max(fraction, 0), 1)
                    // Nothing read shows an empty track rather than a stub.
                    Capsule().fill(fill).frame(width: clamped > 0 ? max(4, proxy.size.width * clamped) : 0)
                }
            }
            .accessibilityHidden(true)
    }
}

extension LibraryManga {
    /// How much of the manga has been read, 0 to 1.
    var readFraction: Double {
        totalChapters > 0 ? Double(read) / Double(totalChapters) : 0
    }
}

/// A manga as a list layout row: the cover, title, author and source, and a reading progress bar
/// with the read count; the badges sit on the trailing side.
struct LibraryListRow: View {
    let item: LibraryManga
    let referer: String?
    let sourceName: String?
    let badges: CoverBadges
    /// The text and bar colour for accents on the row's card.
    let accent: Color

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: item.manga.coverURL, referer: referer, cornerRadius: 6)
                .frame(width: 48)
                .coverFrame(cornerRadius: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.manga.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .adaptiveLineLimit(2)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(Color.secondary).adaptiveLineLimit(1)
                }
                if item.totalChapters > 0 {
                    HStack(spacing: 8) {
                        ReadingProgressBar(
                            fraction: item.readFraction,
                            fill: accent,
                            track: palette.onSurface.opacity(0.1)
                        )
                        .frame(maxWidth: 90)
                        Text("\(item.read)/\(item.totalChapters)")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    }
                    .padding(.top, 2)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.read) of \(item.totalChapters) chapters read")
                }
            }
            Spacer(minLength: 4)
            if !badges.isEmpty {
                badges
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AccessibilityText.join([
            badges.spokenLabel(title: item.manga.displayTitle),
            subtitle,
            item.totalChapters > 0 ? "\(item.read) of \(item.totalChapters) chapters read" : nil,
        ]))
    }

    private var subtitle: String {
        [item.manga.author, sourceName]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .joined(separator: " · ")
    }
}

/// Shown while the library updates: a card with the progress, the series being checked, and
/// cancel.
struct LibraryUpdateBanner: View {
    let progress: LibraryUpdater.Progress
    let cancel: () -> Void

    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let card = palette.card(dark: colorScheme == .dark)
        let accent = palette.readableAccent(on: card)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.onPrimary)
                    .frame(width: 28, height: 28)
                    .background(palette.primary, in: Circle())
                    .symbolEffect(.pulse)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Updating library")
                        .font(.subheadline.weight(.semibold))
                    Text(progress.current.isEmpty ? "\(progress.done) of \(progress.total)" : progress.current)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .adaptiveLineLimit(1)
                }
                Spacer(minLength: 4)
                Text("\(progress.done)/\(progress.total)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.secondary)
                    .numericTransition(progress.done)
                    .accessibilityLabel("\(progress.done) of \(progress.total)")
                Button(action: cancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 26, height: 26)
                        .background(palette.onSurface.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel update")
            }
            ReadingProgressBar(
                fraction: Double(progress.done) / Double(max(progress.total, 1)),
                fill: accent,
                track: palette.onSurface.opacity(0.1)
            )
            .motionAnimation(.easeOut(duration: 0.3), value: progress.done)
        }
        .padding(12)
        .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.15), radius: 10, y: 4)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }
}

/// An empty category's placeholder, inside the list so the header keeps its place.
struct EmptyCategoryNote: View {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Label("Nothing in this category", systemImage: "tray")
            .font(.footnote)
            .foregroundStyle(Color.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(
                palette.card(dark: colorScheme == .dark),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
    }
}

/// What a category header sits on. Scrolling with the content it is solid, in the theme's background colour; once it
/// pins under the
/// navigation bar, one Liquid Glass slab (a material before iOS 26) rises behind the bar and the header together, so
/// the toolbar row and the category row read as a single bar with no seam between them.
private struct LibraryPinnedGlass: ViewModifier {
    @State private var pinned = false
    @Environment(\.palette) private var palette
    /// Where the navigation bar ends, measured outside the scroll view (inside it the safe area reads as zero).
    @Environment(\.libraryBarInset) private var barHeight

    func body(content: Content) -> some View {
        content
            .background(alignment: .bottom) {
                if pinned {
                    slab
                } else {
                    // Solid until it reaches the bar: the theme's own background, no blur.
                    palette.background
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).minY
            } action: { minY in
                let now = barHeight > 0 && minY <= barHeight + 1
                if now != pinned {
                    withAnimation(.easeInOut(duration: 0.15)) { pinned = now }
                }
            }
    }

    private var slab: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 22, bottomTrailingRadius: 22, style: .continuous)
        return Color.clear
            .liquidGlass(in: shape, fallback: .bar)
            .padding(.top, -barHeight)
            .allowsHitTesting(false)
    }
}

extension EnvironmentValues {
    /// The height of the navigation bar and status bar above the Library's scroll view.
    @Entry var libraryBarInset: CGFloat = 0
}

extension View {
    /// On the Library's scroll view: tells the pinned headers where the navigation bar ends.
    func libraryMeasuringBar() -> some View {
        modifier(LibraryMeasuringBar())
    }
}

private struct LibraryMeasuringBar: ViewModifier {
    @State private var inset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { inset = $0 }
            .environment(\.libraryBarInset, inset)
    }
}

extension View {
    /// On a pinned category header: merges it with the navigation bar into one glass bar while it is pinned.
    @ViewBuilder
    func libraryPinnedGlass(enabled: Bool = true) -> some View {
        if enabled {
            modifier(LibraryPinnedGlass())
        } else {
            self
        }
    }
}
