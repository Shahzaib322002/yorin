import Foundation
import Observation

/// Which Browse the user picked: Traditional is the source list (manga) and the Discover · Sources segment (media),
/// Modern the editorial page of shelves. Stored under `pref_browse_style`; Traditional unless the user changes it.
enum BrowseStyle: String, CaseIterable, Identifiable, Sendable {
    case traditional
    case modern

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .traditional: "Traditional"
        case .modern: "Modern"
        }
    }

    var summary: String {
        switch self {
        case .traditional: "Your sources in a list, grouped by language."
        case .modern: "Shelves of covers from your sources, a featured carousel and search up top."
        }
    }
}

/// How big the covers on Modern's shelves are.
enum BrowseCoverSize: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact, regular, large

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .compact: "Compact"
        case .regular: "Regular"
        case .large: "Large"
        }
    }

    /// Width of a 2:3 cover on a shelf.
    var posterWidth: CGFloat {
        switch self {
        case .compact: 96
        case .regular: 118
        case .large: 148
        }
    }

    /// Width of a wide (16:10) card.
    var wideWidth: CGFloat {
        switch self {
        case .compact: 220
        case .regular: 264
        case .large: 312
        }
    }
}

/// What a shelf item looks like: the cover alone, the cover with its title under it, or a wide card with the art
/// behind the title.
enum BrowseCardStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case cover
    case coverTitle = "cover_title"
    case wide

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .cover: "Cover"
        case .coverTitle: "Cover + title"
        case .wide: "Wide"
        }
    }

    var systemImage: String {
        switch self {
        case .cover: "rectangle.portrait"
        case .coverTitle: "rectangle.portrait.bottomhalf.inset.filled"
        case .wide: "rectangle.inset.filled"
        }
    }
}

/// Section ids of Modern Browse. Fixed sections are listed here; every mode adds its own shelves (a manga source's
/// `source:<id>`, an anime source's `source:<id>`, an add-on catalog's id) at the `shelves` slot. Ids line up with
/// Android's (docs/browse-modern.md).
enum BrowseSection {
    /// The search field: always first, not a section the user moves or hides. Older layouts that list it are migrated.
    static let search = "search"
    /// Anime: what airs today, then the rest of the week (replaces Discover's Airing today in Modern).
    static let schedule = "schedule"
    static let continueReading = "continue"
    /// The quick strip of pinned (or last used) sources.
    static let pinnedSources = "pinned_sources"
    /// Where the mode's dynamic shelves go when the user hasn't placed them.
    static let shelves = "*shelves*"
    /// The compact grid of every source, with language chips.
    static let allSources = "all_sources"
    static let sourcePrefix = "source:"

    static func sourceShelf(_ sourceID: Int64) -> String {
        "\(sourcePrefix)\(sourceID)"
    }

    static func sourceID(of id: String) -> Int64? {
        guard id.hasPrefix(sourcePrefix) else { return nil }
        return Int64(id.dropFirst(sourcePrefix.count))
    }

    /// The mode's sections under the search field and the hero, top to bottom by default; `shelves` marks where
    /// dynamic shelves go. Anime and Movies & TV list their Discover rows (DiscoverRow / TvDiscoverRows ids) as fixed
    /// sections.
    static func defaultOrder(for mode: MediaMode) -> [String] {
        switch mode {
        case .manga:
            [continueReading, pinnedSources, shelves, allSources]
        case .anime:
            [
                continueReading, pinnedSources, "trending", schedule, "season", "because", "popular", "top_rated",
                "genres", shelves, allSources,
            ]
        case .moviesTV:
            [continueReading, pinnedSources, "recommended", shelves, "genres", allSources]
        case .novels:
            [continueReading, pinnedSources, allSources]
        }
    }

    /// Ids older layouts stored that mean something else now: `airing_today` became the Schedule shelf.
    static let renamed: [String: String] = ["airing_today": schedule]

    /// The fixed section ids of a mode (no placeholder).
    static func fixed(for mode: MediaMode) -> [String] {
        defaultOrder(for: mode).filter { $0 != shelves }
    }
}

/// One mode's Modern Browse settings: section order and visibility, cover size, card style and the hero. Stored as
/// JSON under `pref_browse_layout_<mode>`; unknown keys and values fall back to the defaults so older and newer
/// builds can read each other's layouts.
struct BrowseLayout: Codable, Equatable, Sendable {
    /// Section ids in the user's order; empty means the default order. Ids that no longer exist are ignored.
    var order: [String] = []
    /// Sections the user switched on or off; a section without an entry uses its default.
    var visibility: [String: Bool] = [:]
    var coverSize: BrowseCoverSize = .regular
    var cardStyle: BrowseCardStyle = .coverTitle
    /// The featured carousel at the top.
    var showsHero = true
    /// Source shelves that show Latest instead of Popular (manga).
    var latestShelves: Set<String> = []
    /// Pinned sources of a media mode, as ids, in pin order (manga keeps using Browse's own pins).
    var pinned: [String] = []

    static let `default` = BrowseLayout()

    private enum CodingKeys: String, CodingKey {
        case order, visibility, coverSize = "cover_size", cardStyle = "card_style", showsHero = "hero"
        case latestShelves = "latest_shelves", pinned
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        order = (try? container.decodeIfPresent([String].self, forKey: .order)) ?? []
        visibility = (try? container.decodeIfPresent([String: Bool].self, forKey: .visibility)) ?? [:]
        // An unknown size or style (from a newer build) falls back to the default instead of failing the layout.
        coverSize = (try? container.decodeIfPresent(String.self, forKey: .coverSize))
            .flatMap(BrowseCoverSize.init(rawValue:)) ?? .regular
        cardStyle = (try? container.decodeIfPresent(String.self, forKey: .cardStyle))
            .flatMap(BrowseCardStyle.init(rawValue:)) ?? .coverTitle
        showsHero = (try? container.decodeIfPresent(Bool.self, forKey: .showsHero)) ?? true
        latestShelves = Set((try? container.decodeIfPresent([String].self, forKey: .latestShelves)) ?? [])
        pinned = (try? container.decodeIfPresent([String].self, forKey: .pinned)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(order, forKey: .order)
        try container.encode(visibility, forKey: .visibility)
        try container.encode(coverSize.rawValue, forKey: .coverSize)
        try container.encode(cardStyle.rawValue, forKey: .cardStyle)
        try container.encode(showsHero, forKey: .showsHero)
        try container.encode(latestShelves.sorted(), forKey: .latestShelves)
        try container.encode(pinned, forKey: .pinned)
    }
}

/// The pure rules behind Modern Browse's sections, kept apart from SwiftUI so they're unit tested.
enum BrowseLayoutLogic {
    /// Every available section in the user's order. Sections the user never placed (a new source, a section added in
    /// an update) go right after their closest predecessor in the default order: dynamic shelves at the `shelves`
    /// slot, in the order given. Stored ids that aren't available drop out.
    static func ordered(stored: [String], available: [String], defaults: [String]) -> [String] {
        var result: [String] = []
        for id in stored where available.contains(id) && !result.contains(id) {
            result.append(id)
        }
        let slot = Double(defaults.firstIndex(of: BrowseSection.shelves) ?? defaults.count)
        func rank(_ id: String) -> Double {
            if let index = defaults.firstIndex(of: id) {
                return Double(index)
            }
            // Dynamic ids sit at the shelves slot, after each other in `available` order.
            let position = Double(available.firstIndex(of: id) ?? 0)
            return slot + position / Double(max(available.count, 1) + 1)
        }
        for id in available where !result.contains(id) {
            let own = rank(id)
            // Right after its closest predecessor in the default order, wherever the user moved that one.
            let previous = result.indices.filter { rank(result[$0]) < own }.max { rank(result[$0]) < rank(result[$1]) }
            result.insert(id, at: previous.map { $0 + 1 } ?? 0)
        }
        return result
    }

    /// Whether a section shows: the user's choice, else its default.
    static func isVisible(_ id: String, layout: BrowseLayout, defaultVisible: (String) -> Bool) -> Bool {
        layout.visibility[id] ?? defaultVisible(id)
    }

    /// What the page shows, top to bottom.
    static func visible(
        layout: BrowseLayout,
        available: [String],
        defaults: [String],
        defaultVisible: (String) -> Bool
    ) -> [String] {
        ordered(stored: layout.order, available: available, defaults: defaults)
            .filter { isVisible($0, layout: layout, defaultVisible: defaultVisible) }
    }

    /// Manga sources that get a shelf until the user picks: pinned ones, then the last used, at most three; with
    /// neither, the first two.
    static func defaultMangaShelves(sources: [Int64], pinned: Set<String>, lastUsed: Int64) -> [Int64] {
        var picked = sources.filter { pinned.contains(String($0)) }
        if sources.contains(lastUsed), !picked.contains(lastUsed) {
            picked.append(lastUsed)
        }
        if picked.isEmpty {
            picked = Array(sources.prefix(2))
        }
        return Array(picked.prefix(3))
    }

    /// The layout after a drag in Customize: `ids` is the list as shown, which becomes the stored order.
    static func move(_ ids: [String], from source: IndexSet, to destination: Int) -> [String] {
        var result = ids
        result.move(fromOffsets: source, toOffset: destination)
        return result
    }

    /// Drops ids that no longer exist from a stored layout (an uninstalled source, a section removed in an update),
    /// so the stored JSON doesn't grow forever. Pins and latest choices of unknown sources go too.
    static func pruned(_ layout: BrowseLayout, known: Set<String>) -> BrowseLayout {
        var result = layout
        result.order = layout.order.filter { known.contains($0) }
        result.visibility = layout.visibility.filter { known.contains($0.key) }
        result.latestShelves = layout.latestShelves.filter { known.contains($0) }
        result.pinned = layout.pinned.filter { known.contains($0) }
        return result
    }

    /// A stored layout in today's terms: the search field is no longer a section (it's always first), and renamed
    /// ids take their new names, keeping their place and visibility. Running it again changes nothing.
    static func migrated(_ layout: BrowseLayout) -> BrowseLayout {
        var result = layout
        func rename(_ id: String) -> String {
            BrowseSection.renamed[id] ?? id
        }
        var order: [String] = []
        for id in layout.order.map(rename) where id != BrowseSection.search && !order.contains(id) {
            order.append(id)
        }
        result.order = order
        var visibility: [String: Bool] = [:]
        for (id, shown) in layout.visibility where id != BrowseSection.search {
            visibility[rename(id)] = shown
        }
        result.visibility = visibility
        return result
    }

    /// The Try Modern hint: on Traditional, from the third launch with a Browse visit, never in the first day after
    /// installing, and only during one visit (`shownAtVisit` is the visit it first showed in, 0 before).
    static func showsHint( // swiftlint:disable:this function_parameter_count
        style: BrowseStyle,
        dismissed: Bool,
        visits: Int,
        shownAtVisit: Int,
        installedAt: Date?,
        now: Date
    ) -> Bool {
        guard style == .traditional, !dismissed, visits >= 3,
              shownAtVisit == 0 || shownAtVisit == visits else { return false }
        if let installedAt, now.timeIntervalSince(installedAt) < 24 * 3600 {
            return false
        }
        return true
    }

    /// A small language badge for sources whose name another one in the list shares ("Pepper&Carrot" in English and
    /// French); nil for the rest.
    static func languageBadges(_ sources: [SourceTileItem]) -> [String: String] {
        let counts = Dictionary(grouping: sources) { $0.name.lowercased() }.mapValues(\.count)
        var badges: [String: String] = [:]
        for source in sources where (counts[source.name.lowercased()] ?? 0) > 1 {
            if let lang = source.lang, !lang.isEmpty {
                badges[source.id] = lang == "all" ? "MULTI" : lang.uppercased()
            }
        }
        return badges
    }

    /// Pins or unpins a media source, keeping pin order.
    static func togglePin(_ id: String, in pinned: [String]) -> [String] {
        pinned.contains(id) ? pinned.filter { $0 != id } : pinned + [id]
    }
}

/// The Browse style and each mode's Modern layout, in the user defaults.
@MainActor
@Observable
final class BrowseStyleStore {
    static let shared = BrowseStyleStore()

    enum Keys {
        static let style = "pref_browse_style"
        static let hintDismissed = "pref_browse_modern_hint_dismissed"
        static let visits = "pref_browse_visits"
        static let hintShownAtVisit = "pref_browse_hint_shown_at"

        static func layout(_ mode: MediaMode) -> String {
            "pref_browse_layout_\(mode.rawValue)"
        }
    }

    var style: BrowseStyle {
        didSet {
            defaults.set(style.rawValue, forKey: Keys.style)
            if style == .modern {
                hintDismissed = true
            }
        }
    }

    /// The one-time "Try Modern" hint on Traditional was answered.
    var hintDismissed: Bool {
        didSet { defaults.set(hintDismissed, forKey: Keys.hintDismissed) }
    }

    /// Launches in which Browse was opened (counted once per launch, up to 100).
    private(set) var visits: Int {
        didSet { defaults.set(visits, forKey: Keys.visits) }
    }

    /// The visit the hint first showed in; 0 before it has.
    private(set) var hintShownAtVisit: Int {
        didSet { defaults.set(hintShownAtVisit, forKey: Keys.hintShownAtVisit) }
    }

    private(set) var layouts: [MediaMode: BrowseLayout]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var countedThisLaunch = false
    /// When the app was installed (its Documents folder's creation date); nil when unknown.
    @ObservationIgnored var installedAt: Date? = BrowseStyleStore.appInstallDate()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        style = defaults.string(forKey: Keys.style).flatMap(BrowseStyle.init(rawValue:)) ?? .traditional
        hintDismissed = defaults.bool(forKey: Keys.hintDismissed)
        visits = defaults.integer(forKey: Keys.visits)
        hintShownAtVisit = defaults.integer(forKey: Keys.hintShownAtVisit)
        var layouts: [MediaMode: BrowseLayout] = [:]
        for mode in MediaMode.allCases {
            if let data = defaults.data(forKey: Keys.layout(mode)),
               let layout = try? JSONDecoder().decode(BrowseLayout.self, from: data) {
                layouts[mode] = BrowseLayoutLogic.migrated(layout)
            }
        }
        self.layouts = layouts
    }

    /// Counts a Browse visit, once per launch. The launch after the hint showed ends it.
    func recordVisit() {
        guard !countedThisLaunch else { return }
        countedThisLaunch = true
        if hintShownAtVisit > 0, hintShownAtVisit < visits + 1 {
            hintDismissed = true
        }
        visits = min(visits + 1, 100)
    }

    var showsHint: Bool {
        BrowseLayoutLogic.showsHint(
            style: style,
            dismissed: hintDismissed,
            visits: visits,
            shownAtVisit: hintShownAtVisit,
            installedAt: installedAt,
            now: Date()
        )
    }

    /// The hint is on screen: it shows during this visit only.
    func hintShown() {
        if hintShownAtVisit == 0 {
            hintShownAtVisit = visits
        }
    }

    nonisolated static func appInstallDate() -> Date? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        return (try? FileManager.default.attributesOfItem(atPath: documents.path))?[.creationDate] as? Date
    }

    /// Debug: the hint as on a third visit, past the first day.
    func forceHintForDebug() {
        hintDismissed = false
        visits = max(visits, 3)
        hintShownAtVisit = 0
        installedAt = .distantPast
    }

    func layout(for mode: MediaMode) -> BrowseLayout {
        layouts[mode] ?? .default
    }

    func update(_ mode: MediaMode, _ change: (inout BrowseLayout) -> Void) {
        var layout = layout(for: mode)
        change(&layout)
        guard layout != layouts[mode] else { return }
        layouts[mode] = layout
        if let data = try? JSONEncoder().encode(layout) {
            defaults.set(data, forKey: Keys.layout(mode))
        }
    }

    /// Back to the default sections and look for one mode.
    func reset(_ mode: MediaMode) {
        layouts[mode] = nil
        defaults.removeObject(forKey: Keys.layout(mode))
    }
}
