import Foundation
import MangaData
import MediaCore
import Observation

enum TVSearchScope: String, CaseIterable, Identifiable {
    case all, anime, movies, manga

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .all: "All"
        case .anime: "Anime"
        case .movies: "Movies & TV"
        case .manga: "Manga"
        }
    }
}

/// One manga source's results in the Manga scope.
struct TVSourceResults: Identifiable {
    let id: Int64
    let name: String
    var load = TVLoad<[TVItem]>.loading
}

/// Search across the library, AniList, the Stremio add-ons and (in the Manga scope) the installed manga sources.
/// Each scope loads on its own so one failing source leaves the others' results in place.
@MainActor
@Observable
final class TVSearchModel {
    var query = ""
    var scope = TVSearchScope.all
    private(set) var library = TVLoad<[TVItem]>.ready([])
    private(set) var anime = TVLoad<[TVItem]>.ready([])
    private(set) var movies = TVLoad<[TVItem]>.ready([])
    /// Manga in the library; and, in the Manga scope, each installed source's results.
    private(set) var mangaLibrary = TVLoad<[TVItem]>.ready([])
    private(set) var sourceResults: [TVSourceResults] = []
    private(set) var searched = ""
    private(set) var recents: [String]

    @ObservationIgnored private let service = TVCatalogService.shared
    @ObservationIgnored private let defaults = UserDefaults.standard
    static let recentsKey = "tv_recent_searches"

    init() {
        recents = UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? []
        #if DEBUG
            if TVSeed.enabled, let text = TVSeed.value("-tvQuery") {
                query = text
            }
        #endif
    }

    var trimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isEmptyQuery: Bool {
        trimmed.count < 2
    }

    var anyLoading: Bool {
        [library, anime, movies, mangaLibrary].contains { $0.isLoading } || sourceResults.contains { $0.load.isLoading }
    }

    var anyResults: Bool {
        [library, anime, movies, mangaLibrary].contains { !($0.value ?? []).isEmpty }
            || sourceResults.contains { !($0.load.value ?? []).isEmpty }
    }

    var anyFailed: Bool {
        ([anime, movies] + sourceResults.map(\.load)).contains {
            if case .failed = $0 {
                true
            } else {
                false
            }
        }
    }

    /// Runs the search for the current text, after a short pause so typing doesn't fire a request per letter.
    func run(app: TVModel) async {
        let database = app.database
        let text = trimmed
        guard text.count >= 2 else {
            searched = ""
            return
        }
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        searched = text
        let media = scope != .manga
        library = media ? .loading : .ready([])
        anime = media ? .loading : .ready([])
        movies = media ? .loading : .ready([])
        mangaLibrary = scope == .anime || scope == .movies ? .ready([]) : .loading
        sourceResults = []
        async let libraryResult: Void = loadLibrary(text, database: database)
        async let animeResult: Void = loadAnime(text)
        async let moviesResult: Void = loadMovies(text, database: database)
        async let mangaResult: Void = loadManga(text, app: app)
        _ = await (libraryResult, animeResult, moviesResult, mangaResult)
    }

    /// The manga library, and in the Manga scope every installed source too, each as its own row.
    private func loadManga(_ text: String, app: TVModel) async {
        guard scope != .anime, scope != .movies else { return }
        let all = await (try? app.database.library()) ?? []
        guard !Task.isCancelled else { return }
        mangaLibrary = .ready(all.filter { UnifiedSearch.libraryMatches(title: $0.manga.title, query: text) }
            .map { TVItem($0, referer: app.manga.referer(sourceID: $0.manga.source)) })
        guard scope == .manga else { return }
        await app.manga.start()
        let sources = Array(app.manga.sources.prefix(8))
        sourceResults = sources.map { TVSourceResults(id: $0.id, name: $0.name) }
        await withTaskGroup(of: (Int64, TVLoad<[TVItem]>).self) { group in
            for entry in sources {
                group.addTask { await (entry.id, Self.searchSource(entry, text: text, app: app)) }
            }
            for await (id, load) in group {
                guard !Task.isCancelled, let index = sourceResults.firstIndex(where: { $0.id == id }) else { continue }
                sourceResults[index].load = load
            }
        }
    }

    private static func searchSource(_ entry: TVMangaHub.Entry, text: String, app: TVModel) async -> TVLoad<[TVItem]> {
        do {
            #if DEBUG
                if TVSeed.enabled {
                    try await TVSeed.gate()
                }
            #endif
            let page = try await entry.source.search(page: 1, query: text, filters: entry.source.filterList())
            let referer = entry.baseURL.map { "\($0)/" }
            var items: [TVItem] = []
            for manga in page.mangas.prefix(20) {
                let record = try await app.database.networkToLocalManga(manga, source: entry.id)
                items.append(TVItem(manga: record, referer: referer))
            }
            return .ready(items)
        } catch {
            return .failed("\(entry.name) didn't answer.")
        }
    }

    private func loadLibrary(_ text: String, database: AppDatabase) async {
        guard scope != .manga else { return }
        let all = await (try? database.mediaLibrary()) ?? []
        guard !Task.isCancelled else { return }
        library = .ready(all.filter { UnifiedSearch.libraryMatches(title: $0.media.title, query: text) }
            .map { TVItem($0) })
    }

    private func loadAnime(_ text: String) async {
        guard scope != .manga else { return }
        do {
            let items = try await service.searchAnime(text)
            guard !Task.isCancelled else { return }
            anime = .ready(items.map { TVItem($0) })
        } catch is CancellationError {
            return
        } catch {
            anime = .failed("AniList didn't answer.")
        }
    }

    private func loadMovies(_ text: String, database: AppDatabase) async {
        guard scope != .manga else { return }
        let addons = await TVCatalogService.addons(database)
        let result = await service.searchMovies(text, addons: addons)
        guard !Task.isCancelled else { return }
        if result.items.isEmpty, result.failed {
            movies = .failed("Your add-ons didn't answer.")
        } else {
            movies = .ready(result.items.map { TVItem($0) })
        }
    }

    // MARK: Recents

    func remember(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2 else { return }
        recents = ([value] + recents.filter { $0.caseInsensitiveCompare(value) != .orderedSame }).prefix(10).map(\.self)
        defaults.set(recents, forKey: Self.recentsKey)
    }

    func clearRecents() {
        recents = []
        defaults.removeObject(forKey: Self.recentsKey)
    }
}
