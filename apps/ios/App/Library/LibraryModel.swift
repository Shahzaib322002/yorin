import Foundation
import MangaCore
import MangaData
import Observation
import SwiftUI

/// J2K's library rules (`LibraryPresenter`): filters, sorting and grouping by category.
enum LibraryLogic {
    struct Group: Identifiable, Equatable {
        let category: CategoryRecord
        let items: [LibraryManga]

        var id: Int64 {
            category.id ?? CategoryRecord.defaultID
        }
    }

    /// J2K's default category, which is not stored.
    static let defaultCategory: CategoryRecord = {
        var category = CategoryRecord(name: "Default", order: -1)
        category.id = CategoryRecord.defaultID
        return category
    }()

    /// Filter values as J2K stores them: 0 off, 1 include, 2 exclude. `unread` also takes J2K's
    /// read-progress values, 3 not started and 4 in progress; `mangaType` is a `SeriesType` raw value.
    struct Filters: Equatable {
        var unread = 0
        var completed = 0
        var tracked = 0
        var downloaded = 0
        var bookmarked = 0
        var mangaType = 0
        /// Only stalled series (see `isStalled`).
        var stalled = false
        var query = ""

        /// How many filters are on, for the toolbar badge (the search query is not one).
        var activeCount: Int {
            [unread, completed, tracked, downloaded, bookmarked, mangaType].count(where: { $0 != 0 })
                + (stalled ? 1 : 0)
        }
    }

    /// What the library knows besides the manga rows: tracked and downloaded manga, source
    /// names for series types, tracker entries (statuses and titles), and the stalled rule.
    struct Context: Equatable {
        var trackedIDs: Set<Int64> = []
        var downloadedIDs: Set<Int64> = []
        var sourceNames: [Int64: String] = [:]
        var tracks: [Int64: [LibraryTrack]] = [:]
        /// Cached English titles by manga ID (whatever the "English titles" switch), so search finds either name.
        var englishTitles: [Int64: String] = [:]
        /// Days unread that make a series stalled; nil while stalled series are off.
        var stalledDays: Int?
        var now: Millis = 0
    }

    /// J2K's `Manga.TYPE_*`.
    enum SeriesType: Int, CaseIterable {
        case manga = 1, manhwa, manhua, comic, webtoon

        var title: String {
            switch self {
            case .manga: "Manga"
            case .manhwa: "Manhwa"
            case .manhua: "Manhua"
            case .comic: "Comic"
            case .webtoon: "Webtoon"
            }
        }
    }

    /// J2K's `Manga.seriesType`: from the genre tags first, then hints in the source name.
    static func seriesType(genre: String?, sourceName: String) -> SeriesType {
        let tags = (genre ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        let source = sourceName.lowercased()
        func isManhua(_ tag: String) -> Bool {
            ["manhua", "маньхуа", "cn", "hk", "zh-hans", "zh-hant"].contains(tag) || tag.hasPrefix("chinese")
        }
        func isManhwa(_ tag: String) -> Bool {
            ["long strip", "manhwa", "манхва", "kr"].contains(tag) || tag.hasPrefix("korean")
        }
        let comicSources = [
            "gunnerkrigg", "dilbert", "cyanide", "xkcd", "tapas", "comicextra", "read comics online", "readcomiconline",
        ]
        if tags.contains(where: { ["manga", "манга", "jp"].contains($0) || $0.hasPrefix("japanese") }) {
            return .manga
        }
        if tags.contains(where: { ["comic", "комикс", "en", "gb"].contains($0) || $0.hasPrefix("english") })
            || comicSources.contains(where: source.contains) {
            return .comic
        }
        if tags.contains(where: { $0.hasPrefix("webtoon") })
            || (source.contains("webtoon") && !tags.contains(where: isManhua) && !tags.contains(where: isManhwa)) {
            return .webtoon
        }
        if tags.contains(where: isManhua) || source.contains("manhua") {
            return .manhua
        }
        if tags.contains(where: isManhwa) || ["webtoon", "manhwa", "toonily"].contains(where: source.contains) {
            return .manhwa
        }
        return .manga
    }

    static func seriesType(of item: LibraryManga, _ context: Context) -> SeriesType {
        seriesType(genre: item.manga.genre, sourceName: context.sourceNames[item.manga.source] ?? "")
    }

    /// J2K's `LibraryPresenter.matchesFilters`.
    static func filter(_ items: [LibraryManga], _ filters: Filters, context: Context = Context()) -> [LibraryManga] {
        items.filter { matches($0, filters, context: context) }
    }

    static func matches(_ item: LibraryManga, _ filters: Filters, context: Context) -> Bool {
        switch filters.unread {
        case 1 where item.unread == 0: return false
        case 2 where item.unread > 0: return false
        case 3 where !(item.unread > 0 && item.read == 0): return false
        case 4 where !(item.unread > 0 && item.read > 0): return false
        default: break
        }
        if !tri(filters.bookmarked, item.bookmarks > 0) {
            return false
        }
        if let wanted = SeriesType(rawValue: filters.mangaType) {
            let type = seriesType(of: item, context)
            // Webtoons count as manhwa, as in J2K.
            let accepted: [SeriesType] = wanted == .manhwa ? [.manhwa, .webtoon] : [wanted]
            if !accepted.contains(type) {
                return false
            }
        }
        let completed = item.manga.status == 2 || item.manga.status == 4
        if !tri(filters.completed, completed) || !tri(filters.tracked, context.trackedIDs.contains(item.id)) {
            return false
        }
        // Local manga are always on the device.
        let downloaded = item.manga.source == LocalSource.sourceID || context.downloadedIDs.contains(item.id)
        if !tri(filters.downloaded, downloaded) {
            return false
        }
        return matchesStalledAndQuery(item, filters, context: context)
    }

    /// A tri-state filter: off passes everything, include needs the property, exclude needs its absence.
    private static func tri(_ state: Int, _ value: Bool) -> Bool {
        switch state {
        case 1: value
        case 2: !value
        default: true
        }
    }

    /// `scores` holds personal scores by manga ID, for the "Your score" sort (unscored last).
    static func sort(
        _ items: [LibraryManga],
        by sort: LibrarySort,
        ascending: Bool,
        scores: [Int64: Int] = [:],
        titles: [Int64: String] = [:]
    ) -> [LibraryManga] {
        // By the title shown: the English one where "English titles" puts it.
        let titleOrder: (LibraryManga, LibraryManga) -> Bool = {
            (titles[$0.id] ?? $0.manga.title).localizedCaseInsensitiveCompare(titles[$1.id] ?? $1.manga.title)
                == .orderedAscending
        }
        func by(_ key: @escaping (LibraryManga) -> some Comparable) -> (LibraryManga, LibraryManga) -> Bool {
            { lhs, rhs in key(lhs) == key(rhs) ? titleOrder(lhs, rhs) : key(lhs) < key(rhs) }
        }
        let increasing: (LibraryManga, LibraryManga) -> Bool = switch sort {
        case .title, .dragAndDrop: titleOrder
        case .lastRead: by(\.lastRead)
        case .latestChapter: by(\.manga.lastUpdate)
        case .unread: by(\.unread)
        case .totalChapters: by(\.totalChapters)
        case .dateAdded: by(\.manga.dateAdded)
        case .dateFetched: by(\.latestFetch)
        case .personalScore: by { scores[$0.id] ?? 0 }
        }
        let sorted = items.sorted(by: increasing)
        // Date sorts are "inverted" in J2K: ascending means newest (largest) first.
        let largestFirst = sort.hasInvertedSort ? ascending : !ascending
        return largestFirst ? sorted.reversed() : sorted
    }

    /// A sort and its direction, as the library sort or one category's own.
    struct SortMode: Equatable {
        var sort: LibrarySort
        var ascending: Bool
    }

    /// J2K's `LibrarySort.catValue`: the index behind each sort's category code letter.
    private static func categoryIndex(_ sort: LibrarySort) -> Int {
        switch sort {
        case .lastRead: 3
        case .latestChapter: 1
        case .unread: 2
        default: sort.rawValue
        }
    }

    /// J2K's one-letter category sort code (`categoryValue` / `categoryValueDescending`):
    /// 'a' + 2 × index, plus one when descending; drag and drop is "D".
    static func categorySortCode(_ mode: SortMode) -> String {
        guard mode.sort != .dragAndDrop else { return "D" }
        let scalar = UnicodeScalar(UInt8(97 + categoryIndex(mode.sort) * 2 + (mode.ascending ? 0 : 1)))
        return String(Character(scalar))
    }

    /// The sort a category's `manga_order` names, or nil when it holds a manual order or nothing.
    static func categorySort(_ code: String) -> SortMode? {
        guard code.count == 1, let scalar = code.unicodeScalars.first else { return nil }
        if code == "D" {
            return SortMode(sort: .dragAndDrop, ascending: true)
        }
        let value = Int(scalar.value) - 97
        guard value >= 0, let sort = LibrarySort.allCases.first(where: { categoryIndex($0) == value / 2 }),
              sort != .dragAndDrop else { return nil }
        return SortMode(sort: sort, ascending: value % 2 == 0)
    }

    /// Each group's manga in the category's own sort, or `fallback` (the library sort) when it
    /// has none. `defaultCode` is the default category's code, which J2K keeps in preferences.
    static func sorted(
        _ groups: [Group],
        fallback: SortMode,
        defaultCode: String,
        scores: [Int64: Int] = [:],
        titles: [Int64: String] = [:]
    ) -> [Group] {
        groups.map { group in
            let mode = sortMode(of: group.category, fallback: fallback, defaultCode: defaultCode)
            let items = sort(group.items, by: mode.sort, ascending: mode.ascending, scores: scores, titles: titles)
            return Group(category: group.category, items: items)
        }
    }

    static func sortMode(of category: CategoryRecord, fallback: SortMode, defaultCode: String) -> SortMode {
        let code = category.id == CategoryRecord.defaultID ? defaultCode : category.mangaOrder
        return categorySort(code) ?? fallback
    }

    /// One group per category in order, plus Default for manga without a category. Empty
    /// categories still show, as in J2K; Default only shows when it has manga or no categories exist.
    static func group(_ items: [LibraryManga], categories: [CategoryRecord]) -> [Group] {
        var groups: [Group] = []
        let uncategorized = items.filter(\.categoryIDs.isEmpty)
        if !uncategorized.isEmpty || categories.isEmpty {
            groups.append(Group(category: defaultCategory, items: uncategorized))
        }
        for category in categories {
            guard let id = category.id else { continue }
            groups.append(Group(category: category, items: items.filter { $0.categoryIDs.contains(id) }))
        }
        return groups
    }
}

/// State of J2K's Library tab, kept current by database observation.
@MainActor
@Observable
final class LibraryModel {
    private(set) var items: [LibraryManga] = []
    private(set) var categories: [CategoryRecord] = []
    private(set) var loaded = false
    /// Tracked and downloaded manga and source names, refreshed with the library.
    private(set) var context = LibraryLogic.Context()
    /// New chapters of series being read, when the up next section is on.
    private(set) var upNext: [UpNextEntry] = []
    private var tasks: [Task<Void, Never>] = []
    private var refreshTask: Task<Void, Never>?

    func start(app: AppModel) {
        guard tasks.isEmpty else {
            refresh(app: app)
            return
        }
        let library = app.database.observeLibrary()
        let categories = app.database.observeCategories()
        tasks.append(Task { [weak self] in
            for await items in library.replacingErrors() {
                self?.items = items
                self?.loaded = true
                self?.refresh(app: app)
            }
        })
        tasks.append(Task { [weak self] in
            for await categories in categories.replacingErrors() {
                self?.categories = categories
            }
        })
    }

    /// Reloads tracked manga, which manga have chapters on disk and source names. Tracks are not
    /// part of the library observation, so this also runs when the tab appears.
    func refresh(app: AppModel) {
        refreshTask?.cancel()
        let items = items
        let sections = LibrarySectionsStore.shared
        let upNextDays = sections.isOn(.upNext) ? sections.upNextDays : nil
        refreshTask = Task { [weak self] in
            let upNext = await Self.loadUpNext(items, days: upNextDays, app: app)
            if !Task.isCancelled, self?.upNext != upNext {
                self?.upNext = upNext
            }
            var names: [Int64: String] = [:]
            for id in Set(items.map(\.manga.source)) {
                names[id] = await app.sourceName(id: id)
            }
            let tracked = await (try? app.database.trackedMangaIDs()) ?? []
            let tracks = await (try? app.database.libraryTracks()) ?? [:]
            let root = DownloadPaths.root()
            let folders = items.compactMap { item in
                names[item.manga.source].map {
                    (item.id, DownloadPaths.mangaDirectory(sourceName: $0, manga: item.manga, root: root))
                }
            }
            let downloaded = await Task.detached { LibraryDownloads.downloadedIDs(folders) }.value
            guard !Task.isCancelled else { return }
            let context = LibraryLogic.Context(
                trackedIDs: tracked,
                downloadedIDs: downloaded,
                sourceNames: names,
                tracks: tracks
            )
            if self?.context != context {
                self?.context = context
            }
        }
    }

    private static func loadUpNext(_ items: [LibraryManga], days: Int?, app: AppModel) async -> [UpNextEntry] {
        guard let days else { return [] }
        let now = Millis.now
        let candidates = UpNextLogic.candidates(items, now: now, days: days)
        guard !candidates.isEmpty else { return [] }
        let chapters = await (try? app.database.chapters(mangaIDs: candidates.map(\.id))) ?? [:]
        return UpNextLogic.entries(candidates, chapters: chapters, now: now, days: days)
    }

    /// The series types present in the library besides manga, for J2K's series type filter.
    var seriesTypes: [LibraryLogic.SeriesType] {
        let present = Set(items.map { item -> LibraryLogic.SeriesType in
            let type = LibraryLogic.seriesType(of: item, context)
            return type == .webtoon ? .manhwa : type
        })
        return [.manhwa, .manhua, .comic].filter(present.contains)
    }

    /// `defaultSort` is the default category's own sort code (J2K's `default_manga_order`).
    /// - Parameter hidingCategories: drops the categories switched off under "Show in library"; off for the
    ///   iPad sidebar's own category rows.
    func groups(
        preferences: AppPreferences,
        query: String,
        defaultSort: String,
        hidingCategories: Bool = true
    ) -> [LibraryLogic.Group] {
        let context = currentContext()
        let visible = LibraryLogic.filter(items, preferences.libraryFilters(query: query), context: context)
        let store = SmartCategoryStore.shared
        let smartCategories = store.visible
        let smart = SmartCategoryLogic.groups(visible, smart: smartCategories, context: smartContext(context))
        let stored = SmartCategoryLogic.droppingCoveredDefault(
            LibraryLogic.group(visible, categories: categories),
            smart: zip(smartCategories, smart).filter { !$0.0.rules.isEmpty }.map(\.1),
            enabled: store.hideCoveredDefault
        )
        // Categories switched off under "Show in library" (all of them showing if every one is off).
        let all = stored + smart
        let shownIDs = Set(LibraryCategoryPaging.visible(all.map(\.id), hidden: hidingCategories ? store.hiddenCategoryIDs : []))
        let sorted = LibraryLogic.sorted(
            all.filter { shownIDs.contains($0.id) },
            fallback: preferences.librarySortMode,
            defaultCode: defaultSort,
            scores: PersonalStore.shared.scores(for: visible),
            titles: displayTitles(visible)
        )
        return query.isEmpty ? sorted : LibraryLogic.ranked(sorted, query: query, context: context)
    }

    /// What smart category rules are checked against.
    func smartContext(_ context: LibraryLogic.Context) -> SmartRuleContext {
        let names = categories.compactMap { category in category.id.map { ($0, category.name) } }
        return SmartRuleContext(library: context, categoryNames: Dictionary(names) { $1 })
    }

    /// The titles shown where they differ from the library title ("English titles"), by manga ID.
    func displayTitles(_ items: [LibraryManga], aliases: TitleAliases = .shared) -> [Int64: String] {
        guard aliases.englishOn else { return [:] }
        var titles: [Int64: String] = [:]
        for item in items {
            let shown = aliases.display(item.manga.title)
            if shown != item.manga.title { titles[item.id] = shown }
        }
        return titles
    }

    /// The context with the stalled rule as of now.
    func currentContext(settings: LibraryInsightsSettings = .shared, aliases: TitleAliases = .shared) -> LibraryLogic.Context {
        var context = context
        if !aliases.english.isEmpty {
            for item in items {
                if let english = aliases.englishTitle(item.manga.title, kind: .manga) { context.englishTitles[item.id] = english }
            }
        }
        context.stalledDays = settings.activeStalledDays
        context.now = .now
        return context
    }

    /// J2K's header sort menu: picking the current sort flips its direction. The default
    /// category's code is not stored in the database, so it goes to `defaultSort`.
    func setSort(
        _ sort: LibrarySort,
        of category: CategoryRecord,
        preferences: AppPreferences,
        defaultSort: Binding<String>,
        app: AppModel
    ) {
        let current = LibraryLogic.sortMode(
            of: category,
            fallback: preferences.librarySortMode,
            defaultCode: defaultSort.wrappedValue
        )
        let mode = LibraryLogic.SortMode(sort: sort, ascending: current.sort == sort ? !current.ascending : true)
        let code = LibraryLogic.categorySortCode(mode)
        guard let id = category.id else { return }
        if id < 0 {
            SmartCategoryStore.shared.setSort(code, groupID: id)
        } else if id == CategoryRecord.defaultID {
            defaultSort.wrappedValue = code
        } else {
            if let index = categories.firstIndex(where: { $0.id == id }) {
                categories[index].mangaOrder = code
            }
            Task { try? await app.database.setCategorySort(id: id, code: code) }
        }
    }

    /// The library sort applies to every category again (J2K sorting "all" categories).
    func resetCategorySorts(defaultSort: Binding<String>, app: AppModel) {
        defaultSort.wrappedValue = ""
        for smart in SmartCategoryStore.shared.categories where !smart.sort.isEmpty {
            SmartCategoryStore.shared.setSort("", groupID: smart.groupID)
        }
        for index in categories.indices where LibraryLogic.categorySort(categories[index].mangaOrder) != nil {
            categories[index].mangaOrder = ""
        }
        Task { try? await app.database.clearCategorySorts() }
    }
}

/// Which library manga have chapters on disk, as J2K's download cache answers `getDownloadCount`.
enum LibraryDownloads {
    /// `folders` pairs each manga ID with its download folder.
    static func downloadedIDs(_ folders: [(Int64, URL)]) -> Set<Int64> {
        Set(folders.filter { DownloadPaths.hasChapters(in: $0.1) }.map(\.0))
    }
}

extension AppPreferences {
    func libraryFilters(query: String = "") -> LibraryLogic.Filters {
        LibraryLogic.Filters(
            unread: filterUnread,
            completed: filterCompleted,
            tracked: filterTracked,
            downloaded: filterDownloaded,
            bookmarked: filterBookmarked,
            mangaType: filterMangaType,
            stalled: LibraryInsightsSettings.shared.stalledFilterActive,
            query: query
        )
    }

    var librarySortMode: LibraryLogic.SortMode {
        LibraryLogic.SortMode(sort: librarySort, ascending: librarySortAscending)
    }

    /// J2K's "Clear filters".
    func clearLibraryFilters() {
        filterUnread = 0
        filterDownloaded = 0
        filterCompleted = 0
        filterTracked = 0
        filterBookmarked = 0
        filterMangaType = 0
        LibraryInsightsSettings.shared.stalledFilter = false
    }
}

extension AsyncSequence where Self: Sendable {
    /// Ends quietly on error; observation errors only happen when the database is closing.
    func replacingErrors() -> AsyncStream<Element> where Element: Sendable {
        AsyncStream { continuation in
            let task = Task {
                do {
                    for try await element in self {
                        continuation.yield(element)
                    }
                } catch {}
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
