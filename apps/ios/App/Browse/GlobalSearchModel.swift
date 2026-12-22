import ExtensionRuntime
import MangaCore
import MangaData
import MediaCore
import Observation
import SourceRuntime

/// J2K's global search: the query runs on every enabled source (or only pinned ones), a few at
/// a time, and each source's first page shows as a horizontal row.
@MainActor
@Observable
final class GlobalSearchModel {
    enum State: Equatable {
        case loading
        case results([BrowseItem])
        /// The error, and the site to open when it is a Cloudflare check.
        case failed(String, challenge: WebPage?)
    }

    struct Row: Identifiable, Equatable {
        let source: SourceItem
        var state: State
        /// Position in the search order, which ties keep when rows are ranked.
        var order = 0

        var id: Int64 {
            source.id
        }

        var isLoading: Bool {
            state == .loading
        }

        var hasResults: Bool {
            if case let .results(items) = state {
                return !items.isEmpty
            }
            return false
        }
    }

    /// Sources searched at once. J2K uses 5.
    static let concurrency = 5

    private(set) var rows: [Row] = []
    private(set) var query = ""
    private var task: Task<Void, Never>?

    /// How many sources have answered, for the progress bar.
    var finishedCount: Int {
        rows.count(where: { !$0.isLoading })
    }

    /// - Parameters:
    ///   - excluding: a source to leave out (migration searches every other source).
    ///   - only: the sources to search, in this order, instead of the usual selection
    ///     (migration's chosen sources).
    func search(
        _ query: String,
        app: AppModel,
        preferences: AppPreferences,
        excluding: Int64? = nil,
        only: [SourceItem]? = nil
    ) {
        // A new query drops the old one's searches, including those still waiting their turn.
        task?.cancel()
        self.query = query
        let sources = only ?? Self.searchableSources(
            app.sources.map(SourceItem.init).filter { $0.id != excluding },
            pinned: preferences.pinnedSources,
            hidden: preferences.hiddenSources,
            languages: preferences.enabledLanguages,
            onlyPinned: preferences.onlySearchPinned
        )
        rows = sources.enumerated().map { Row(source: $1, state: .loading, order: $0) }
        task = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                var pending = sources.makeIterator()
                for _ in 0 ..< Self.concurrency {
                    guard let next = pending.next() else { break }
                    group.addTask { await self?.searchOne(next, query: query, app: app) }
                }
                while await group.next() != nil {
                    guard !Task.isCancelled, let next = pending.next() else { continue }
                    group.addTask { await self?.searchOne(next, query: query, app: app) }
                }
            }
        }
    }

    /// Stops the searches still running, leaving the results so far.
    func cancel() {
        task?.cancel()
        task = nil
    }

    private func searchOne(_ item: SourceItem, query: String, app: AppModel) async {
        guard !Task.isCancelled, let source = app.catalog(id: item.id) else { return }
        let state: State
        do {
            let page = try await StremioClient.withTimeout(UnifiedSearch.sourceTimeout) {
                try await source.search(page: 1, query: query, filters: [])
            }
            var linked: [BrowseItem] = []
            for manga in page.mangas {
                try await linked.append(BrowseItem(manga: app.database.networkToLocalManga(manga, source: item.id)))
            }
            state = .results(linked)
        } catch {
            state = .failed(error.localizedDescription, challenge: WebPage.challenge(in: error))
        }
        guard !Task.isCancelled, query == self.query, let index = rows.firstIndex(where: { $0.id == item.id }) else {
            return
        }
        rows[index].state = state
        rows = Self.ranked(rows)
    }

    /// Searches one source again, after its Cloudflare check was passed in the WebView.
    func retry(_ sourceID: Int64, app: AppModel) {
        guard let index = rows.firstIndex(where: { $0.id == sourceID }) else { return }
        rows[index].state = .loading
        let item = rows[index].source
        let query = query
        Task { await searchOne(item, query: query, app: app) }
    }

    /// Marks a result as in or out of the library after it was added from the row.
    func setFavorite(_ mangaID: Int64, _ favorite: Bool) {
        for rowIndex in rows.indices {
            guard case var .results(items) = rows[rowIndex].state,
                  let index = items.firstIndex(where: { $0.id == mangaID }),
                  items[index].manga.favorite != favorite else { continue }
            items[index].manga.favorite = favorite
            rows[rowIndex].state = .results(items)
        }
    }

    /// Re-reads favourites after the details page may have changed them.
    func refreshLibraryState(app: AppModel) async {
        let ids = rows.flatMap { row -> [Int64] in
            if case let .results(items) = row.state {
                return items.map(\.id)
            }
            return []
        }
        for id in ids {
            if let fresh = try? await app.database.manga(id: id) {
                setFavorite(id, fresh.favorite)
            }
        }
    }

    // MARK: Ordering

    /// J2K moves sources with results above those still loading, then those without results,
    /// then failures; within each group the search order stays.
    nonisolated static func ranked(_ rows: [Row]) -> [Row] {
        rows.sorted { lhs, rhs in
            let left = rank(lhs.state)
            let right = rank(rhs.state)
            return left != right ? left < right : lhs.order < rhs.order
        }
    }

    /// The rows to show: all of them, or with `onlyWithResults` those with results and those
    /// still loading (which may yet have some).
    nonisolated static func visible(_ rows: [Row], onlyWithResults: Bool) -> [Row] {
        onlyWithResults ? rows.filter { $0.hasResults || $0.isLoading } : rows
    }

    private nonisolated static func rank(_ state: State) -> Int {
        switch state {
        case let .results(items): items.isEmpty ? 2 : 0
        case .loading: 1
        case .failed: 3
        }
    }

    /// The sources global search uses: enabled languages, not hidden, pinned ones first.
    nonisolated static func searchableSources(
        _ sources: [SourceItem],
        pinned: Set<String>,
        hidden: Set<String>,
        languages: Set<String>,
        onlyPinned: Bool
    ) -> [SourceItem] {
        let visible = sources.filter { !hidden.contains(String($0.id)) && $0.isVisible(languages: languages) }
        let candidates = onlyPinned ? visible.filter { pinned.contains(String($0.id)) } : visible
        return candidates.sorted { lhs, rhs in
            let lhsPinned = pinned.contains(String(lhs.id))
            let rhsPinned = pinned.contains(String(rhs.id))
            if lhsPinned != rhsPinned {
                return lhsPinned
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }
}
