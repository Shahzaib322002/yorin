import MangaData
import MediaCore
import MediaRuntime
import NovelCore
import OSLog
import SwiftUI

private let searchLog = Logger(subsystem: "app.yorin", category: "search")

/// Search split by type like Stremio: "In your library" first, then Movies, TV shows (the add-ons' search catalogs),
/// Anime (AniList's catalog, then your anime sources) and Manga (every enabled manga source), each a row of posters
/// with "Show all". Only the scope's types show: a section's own search (Movies & TV, Anime) keeps to its types, the
/// library row too. Before a search it shows the recent searches as chips (tap to search again, ✕ to remove one,
/// Clear), then the scope's popular movies, TV shows and anime.
struct UnifiedSearchView: View {
    let scopes: SearchScopeState

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @State private var searched = ""
    @State private var library: [UnifiedSearchHit] = []
    @State private var movies: [UnifiedSearchHit]?
    @State private var shows: [UnifiedSearchHit]?
    @State private var anime: [UnifiedSearchHit]?
    /// The installed anime sources' results, after AniList's under Anime.
    @State private var animeSources: [UnifiedSearchHit]?
    @State private var manga = GlobalSearchModel()

    static let debounce: Duration = .milliseconds(600)

    /// Books of the catalogues are searched only while Novels is on.
    @State private var books: [UnifiedSearchHit]?

    private var sections: Set<UnifiedSearch.Section> {
        scopes.scope.sections.subtracting(SearchScope.hiddenSections(modes: MediaModeStore.shared.visibleModes))
    }

    var body: some View {
        ScrollView {
            SearchScopeChips(state: scopes).padding(.top, 4)
            if searched.isEmpty {
                SearchHistoryChips(history: preferences.searchHistory) { query in
                    scopes.query = query
                    start(query)
                } remove: { query in
                    preferences.searchHistory = SearchHistory.removing(query, from: preferences.searchHistory)
                } clear: {
                    preferences.searchHistory = []
                }
                .padding(.top, 12)
                SearchPopularRows(sections: sections).padding(.top, preferences.searchHistory.isEmpty ? 4 : 20)
            } else {
                results
            }
        }
        .themedBackground()
        .navigationTitle("Search")
        .searchable(
            text: Binding { scopes.query } set: { scopes.query = $0 },
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: prompt
        )
        .searchHistorySuggestions(text: scopes.query, preferences: preferences)
        .onSubmit(of: .search) { start(scopes.query) }
        .task(id: scopes.query) {
            let text = scopes.query.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                searched = ""
                return
            }
            guard text.count >= 2, text != searched else { return }
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            start(text, record: false)
        }
    }

    private var prompt: String {
        switch scopes.scope {
        case .moviesTV: "Search movies and shows"
        case .anime: "Search anime"
        case .manga: "Search manga"
        case .all: "Movies, shows, anime and manga"
        case .novels: "Search books"
        }
    }

    private var rows: [UnifiedSearch.Row<UnifiedSearchHit>] {
        let hits: [UnifiedSearch.Section: [UnifiedSearchHit]] = [
            .library: library,
            .movies: movies ?? [],
            .shows: shows ?? [],
            .anime: (anime ?? []) + (animeSources ?? []),
            .manga: mangaHits,
            .books: books ?? [],
        ]
        return UnifiedSearch.group(UnifiedSearch.scoped(hits, to: sections) { $0.kind }, key: \.key)
    }

    /// Every manga source's results, first page each, in source order.
    private var mangaHits: [UnifiedSearchHit] {
        manga.rows.flatMap { row -> [UnifiedSearchHit] in
            guard case let .results(items) = row.state else { return [] }
            return items.map { UnifiedSearchHit(manga: $0, sourceID: row.source.id) }
        }
    }

    private var loading: Set<UnifiedSearch.Section> {
        var loading: Set<UnifiedSearch.Section> = []
        if movies == nil {
            loading.insert(.movies)
        }
        if shows == nil {
            loading.insert(.shows)
        }
        if anime == nil || animeSources == nil {
            loading.insert(.anime)
        }
        if manga.rows.contains(where: \.isLoading) {
            loading.insert(.manga)
        }
        if books == nil {
            loading.insert(.books)
        }
        return loading.intersection(sections)
    }

    private var results: some View {
        let rows = rows
        let loading = loading
        // One child per section (its row, or its placeholder while it still asks), so no ID repeats.
        return VStack(alignment: .leading, spacing: 24) {
            ForEach(UnifiedSearch.slots(rows: rows, loading: loading)) { slot in
                switch slot {
                case let .row(row):
                    UnifiedSearchRow(row: row, query: searched)
                case let .loading(section):
                    VStack(alignment: .leading, spacing: 10) {
                        MediaSectionHeader(title: section.title) { ProgressView().controlSize(.small) }
                        PosterRowSkeleton()
                    }
                }
            }
            if rows.isEmpty, loading.isEmpty {
                ContentUnavailableView.search(text: searched)
            }
        }
        .padding(.vertical, 12)
    }

    private func start(_ raw: String, record: Bool = true) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if record {
            preferences.recordSearch(text)
        }
        searched = text
        searchLog.info("Search start \(text, privacy: .private) scope \(scopes.scope.rawValue, privacy: .public)")
        let sections = sections
        let video = !sections.isDisjoint(with: [.movies, .shows, .anime])
        movies = video ? nil : []
        shows = video ? nil : []
        anime = sections.contains(.anime) ? nil : []
        animeSources = sections.contains(.anime) ? nil : []
        books = sections.contains(.books) ? nil : []
        if sections.contains(.manga) {
            manga.search(text, app: app, preferences: preferences)
        }
        if sections.contains(.books) {
            Task { await searchBooks(text) }
        }
        Task { await searchLibrary(text) }
        if video {
            Task { await searchCatalogs(text) }
        }
        if sections.contains(.anime) {
            Task { await searchAnime(text) }
            Task { await searchAnimeSources(text) }
        }
    }

    /// Open Library, Google Books and AniList's light novels, merged; none answering leaves the row out.
    private func searchBooks(_ text: String) async {
        let found = await (try? BookMetadataClient.shared.search(text))?.books ?? []
        guard searched == text else { return }
        books = found.map(UnifiedSearchHit.init(book:))
    }

    private func searchLibrary(_ text: String) async {
        let titles = await (try? app.database.library()) ?? []
        let media = await (try? app.database.mediaLibrary()) ?? []
        guard searched == text else { return }
        let mangaHits = titles.filter { UnifiedSearch.libraryMatches(title: $0.manga.title, query: text) }
            .map { UnifiedSearchHit(libraryManga: $0.manga) }
        let mediaHits = media.map(MediaLibraryItem.init)
            .filter { UnifiedSearch.libraryMatches(title: $0.title, query: text) }
            .map(UnifiedSearchHit.init(libraryMedia:))
        library = mediaHits + mangaHits
    }

    /// Every add-on catalog with search, split by the catalog's type (movie, series, anime).
    private func searchCatalogs(_ text: String) async {
        let hub = app.media.stremio
        await hub.start()
        let catalogs = StremioSelection.searchCatalogs(hub.refs)
        var found: [UnifiedSearch.Section: [UnifiedSearchHit]] = [:]
        var checked: [StremioMetaPreview] = []
        await withTaskGroup(of: (UnifiedSearch.Section?, [StremioMetaPreview]).self) { group in
            for pair in catalogs {
                group.addTask {
                    let extras = [(name: "search", value: text)]
                    let began = Date()
                    let items = await (try? hub.catalog(pair.addon, pair.catalog, extras: extras))
                    let ms = Int(Date().timeIntervalSince(began) * 1000)
                    searchLog.info(
                        "Search \(pair.catalog.id, privacy: .public)/\(pair.catalog.type, privacy: .public): \(items?.count ?? -1) in \(ms) ms"
                    )
                    return (UnifiedSearch.section(forCatalogType: pair.catalog.type), items ?? [])
                }
            }
            for await (section, items) in group {
                guard let section else { continue }
                if section != .anime {
                    checked += items
                }
                for item in items {
                    // A Stremio show or movie known to be anime goes under Anime (`docs/stremio-anime-detect.md`).
                    let anime = section != .anime && AnimeDetectStore.shared.isAnime(item.id)
                    found[anime ? .anime : section, default: []].append(UnifiedSearchHit(stremio: item))
                }
            }
        }
        guard searched == text else { return }
        movies = found[.movies] ?? []
        shows = found[.shows] ?? []
        if let extra = found[.anime], !extra.isEmpty, sections.contains(.anime) {
            anime = (anime ?? []) + extra
        }
        await moveDetectedAnime(checked, text: text)
    }

    /// The movie and show cards checked in the background (`AnimeDetectStore.detectCards`: cached, one at a time,
    /// the first 20 with an animation genre); the ones found to be anime move under Anime with the label.
    private func moveDetectedAnime(_ items: [StremioMetaPreview], text: String) async {
        await AnimeDetectStore.shared.detectCards(items)
        guard searched == text, !Task.isCancelled else { return }
        let found = items.filter { AnimeDetectStore.shared.isAnime($0.id) }
        guard !found.isEmpty else { return }
        let ids = Set(found.map { UnifiedSearchHit(stremio: $0).id })
        movies = movies?.filter { !ids.contains($0.id) }
        shows = shows?.filter { !ids.contains($0.id) }
        guard sections.contains(.anime) else { return }
        let known = Set((anime ?? []).map(\.id))
        anime = (anime ?? []) + found.map(UnifiedSearchHit.init(stremio:)).filter { !known.contains($0.id) }
    }

    private func searchAnime(_ text: String) async {
        let adult = DiscoverPreferences.shared.adult
        let english = TitleAliases.shared.englishOn
        let found = await (try? AniListCatalogClient.shared.search(text, adult: adult)) ?? []
        guard searched == text else { return }
        let hits = found.filter { adult || !$0.isAdult }.map { UnifiedSearchHit(anilist: $0, english: english) }
        anime = hits + (anime ?? [])
    }

    /// Every installed anime source's first page, in source order, after AniList's under Anime.
    private func searchAnimeSources(_ text: String) async {
        await app.media.start()
        let sources = app.media.sources(for: .anime)
        var found: [Int64: [MediaItem]] = [:]
        await withTaskGroup(of: (Int64, [MediaItem]).self) { group in
            for source in sources {
                guard let host = await app.media.host(for: source.id) else { continue }
                group.addTask {
                    let items = await (try? host.search(query: text, page: 1)) ?? []
                    return (source.id, items)
                }
            }
            for await (id, items) in group {
                found[id] = items
            }
        }
        guard searched == text else { return }
        animeSources = sources.flatMap { source in
            (found[source.id] ?? []).map { UnifiedSearchHit(source: $0, sourceID: source.id, sourceName: source.name) }
        }
    }
}

/// One result anywhere in Search.
struct UnifiedSearchHit: Identifiable, Hashable {
    let id: String
    let title: String
    let cover: String?
    let subtitle: String?
    let destination: Route
    /// The manga source, for the cover's referer.
    var mangaSourceID: Int64?
    var inLibrary = false
    /// Kind and title, so the same title from two catalogs shows once.
    var key: String
    /// The title's own type, which decides whether a library hit shows in a scoped search.
    var kind: UnifiedSearch.Section?
    /// A catalogue book: it opens its sheet (Find a copy) instead of a page.
    var book: CatalogBook?

    @MainActor init(libraryManga manga: MangaRecord) {
        id = "lib-manga-\(manga.id ?? 0)"
        title = manga.title
        cover = manga.coverURL
        subtitle = "Manga"
        destination = .manga(id: manga.id ?? 0)
        mangaSourceID = manga.source
        inLibrary = true
        key = "manga|\(manga.title)"
        kind = .manga
    }

    @MainActor init(libraryMedia item: MediaLibraryItem) {
        id = "lib-media-\(item.id)"
        title = item.title
        cover = item.coverURL
        subtitle = switch item.kind {
        case .anime: "Anime"
        case .movie: "Movie"
        case .tv: "TV show"
        case .other: nil
        }
        kind = switch item.kind {
        case .anime: .anime
        case .movie: .movies
        case .tv: .shows
        case .other: nil
        }
        destination = .mediaDetail(item.target)
        inLibrary = true
        key = "\(item.kind == .anime ? "anime" : "video")|\(item.title)"
    }

    @MainActor init(stremio item: StremioMetaPreview) {
        id = "stremio-\(item.type)-\(item.id)"
        title = item.name
        cover = item.poster
        let rating = item.imdbRating.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil }
        let anime = item.type == "anime" || AnimeDetectStore.shared.isAnime(item.id)
        subtitle = [anime && item.type != "anime" ? "Anime" : nil, item.year.map(String.init), rating]
            .compactMap(\.self).joined(separator: " · ")
        destination = .mediaDetail(TVDiscoverModel.target(item))
        key = "\(anime ? "anime" : "video")|\(item.name)"
        kind = anime ? .anime : UnifiedSearch.section(forCatalogType: item.type)
    }

    @MainActor init(anilist media: CatalogMedia, english: Bool) {
        let name = AniListTitle.displayTitle(media, english: english)
        id = "anilist-\(media.id)"
        title = name
        cover = media.cover
        subtitle = media.factsLine(withSeason: false)
        destination = .mediaDetail(AniListTitle.target(media, english: english))
        key = "anime|\(name)"
        kind = .anime
    }

    /// An anime source's result: "2023 · on AllAnime".
    @MainActor init(source item: MediaItem, sourceID: Int64, sourceName: String) {
        id = "source-\(sourceID)-\(item.id)"
        title = item.title
        cover = item.cover
        subtitle = [MediaItemCaption.text(item), "on \(sourceName)"].compactMap(\.self).joined(separator: " · ")
        destination = .mediaDetail(MediaTarget.from(item, sourceID: sourceID))
        key = "anime|\(item.title)"
        kind = .anime
    }

    @MainActor init(book: CatalogBook) {
        id = "book-\(book.id)"
        title = book.title
        cover = book.coverURL
        subtitle = [book.authors.first, book.year.map(String.init)].compactMap(\.self).joined(separator: " · ")
        // Never followed: a book opens its sheet (see `UnifiedSearchPoster`).
        destination = .novelSources
        key = "book|\(book.title)"
        kind = .books
        self.book = book
    }

    @MainActor init(manga item: BrowseItem, sourceID: Int64) {
        id = "manga-\(item.id)"
        title = item.manga.title
        cover = item.manga.coverURL
        subtitle = nil
        destination = .manga(id: item.id)
        mangaSourceID = sourceID
        inLibrary = item.manga.favorite
        key = "manga|\(item.manga.title)"
        kind = .manga
    }
}

/// A section's row: its title with the count and "Show all", then posters.
struct UnifiedSearchRow: View {
    let row: UnifiedSearch.Row<UnifiedSearchHit>
    let query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MediaSectionHeader(title: row.section.title) {
                NavigationLink {
                    UnifiedSearchSeeAll(title: row.section.title, query: query, hits: row.items)
                } label: {
                    Text(row.hasMore ? "Show all \(row.items.count)" : "Show all")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityIdentifier("search.showAll.\(row.section.rawValue)")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(row.preview) { hit in
                        UnifiedSearchPoster(hit: hit).frame(width: 112)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .accessibilityIdentifier("search.section.\(row.section.rawValue)")
    }
}

/// One poster that opens its page.
struct UnifiedSearchPoster: View {
    let hit: UnifiedSearchHit

    @Environment(AppModel.self) private var app
    @State private var openBook: CatalogBook?

    var body: some View {
        if let book = hit.book {
            Button { openBook = book } label: {
                MediaPosterCell(title: hit.title, coverURL: hit.cover, subtitle: hit.subtitle, inLibrary: false)
            }
            .buttonStyle(.plain)
            .sheet(item: $openBook) { BookSheet(book: $0) }
        } else {
            link
        }
    }

    private var link: some View {
        NavigationLink(value: hit.destination) {
            if let source = hit.mangaSourceID {
                MangaGridCell(
                    title: hit.title,
                    coverURL: hit.cover,
                    referer: app.referer(sourceID: source),
                    badges: CoverBadges(inLibrary: hit.inLibrary),
                    dimmed: false
                )
            } else {
                MediaPosterCell(title: hit.title, coverURL: hit.cover, subtitle: hit.subtitle, inLibrary: hit.inLibrary)
            }
        }
        .buttonStyle(.plain)
    }
}

/// "Show all": the section's results as a grid.
struct UnifiedSearchSeeAll: View {
    let title: String
    let query: String
    let hits: [UnifiedSearchHit]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 16) {
                ForEach(hits) { hit in
                    UnifiedSearchPoster(hit: hit)
                }
            }
            .padding(16)
        }
        .themedBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Recent searches as chips: tap to search again, ✕ to remove one, Clear for all.
struct SearchHistoryChips: View {
    let history: [String]
    let search: (String) -> Void
    let remove: (String) -> Void
    let clear: () -> Void

    @Environment(\.palette) private var palette

    var body: some View {
        if !history.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent searches").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Clear", role: .destructive, action: clear).font(.subheadline)
                }
                .padding(.horizontal, 16)
                ChipFlow(spacing: 8, maxRows: 4) {
                    ForEach(history.prefix(SearchHistory.limit), id: \.self) { query in
                        chip(query)
                    }
                }
                .padding(.horizontal, 16)
            }
            .accessibilityIdentifier("search.history")
        }
    }

    private func chip(_ query: String) -> some View {
        HStack(spacing: 6) {
            Button {
                Haptics.play(.selection)
                search(query)
            } label: {
                Label(query, systemImage: "clock.arrow.circlepath")
                    .font(.subheadline)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            Button {
                Haptics.play(.toggle)
                remove(query)
            } label: {
                Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(query) from recent searches")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(palette.primary.opacity(0.1), in: Capsule())
    }
}
