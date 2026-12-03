import MediaRuntime
import SwiftUI

/// The Search tab in a media mode: AniList's results first (the Catalog row, opening AniList-backed pages), then
/// one carousel per installed source of the mode. Runs on submit and, debounced, as you type. With scopes, All adds
/// the manga sources' carousels under the anime ones.
struct MediaSearchView: View {
    let mode: MediaMode
    var scopes: SearchScopeState?

    @Environment(AppModel.self) private var app
    @Environment(AppPreferences.self) private var preferences
    @Environment(\.navigate) private var navigate
    @State private var ownQuery = ""
    @State private var results: [SourceResult] = []
    @State private var searchedText = ""
    @State private var searchTask: Task<Void, Never>?
    /// AniList's results for the "Catalog" row; nil while loading.
    @State private var catalog: [CatalogMedia]?
    @State private var manga = GlobalSearchModel()

    struct SourceResult: Identifiable {
        let id: Int64
        let name: String
        var items: [MediaItem] = []
        var error: String?
        var done = false
    }

    static let debounce: Duration = .milliseconds(600)

    private var isAll: Bool {
        scopes?.scope == .all
    }

    private var query: String {
        scopes?.query ?? ownQuery
    }

    private var queryBinding: Binding<String> {
        if let scopes {
            return Binding { scopes.query } set: { scopes.query = $0 }
        }
        return $ownQuery
    }

    var body: some View {
        ScrollView {
            if let scopes {
                SearchScopeChips(state: scopes).padding(.top, 4)
            }
            if mode == .moviesTV {
                TVSearchResults(query: query)
            } else if results.isEmpty, manga.rows.isEmpty {
                emptyState.padding(.top, 80)
            } else {
                LazyVStack(alignment: .leading, spacing: 22) {
                    if catalog == nil || catalog?.isEmpty == false {
                        catalogRow
                    } else if let top = MediaSearchRanking.topMatch(results, query: searchedText) {
                        topMatch(top)
                    }
                    ForEach(results) { result in
                        resultRow(result)
                    }
                    if isAll {
                        ForEach(manga.rows) { row in
                            GlobalSearchRow(
                                row: row,
                                query: manga.query,
                                openChallenge: { navigate(.webView($0.url)) },
                                toggleFavorite: toggleFavorite
                            )
                        }
                    }
                    if results.allSatisfy(\.done), results.allSatisfy(\.items.isEmpty), catalog?.isEmpty == true,
                       !isAll || manga.rows.allSatisfy({ !$0.isLoading && !$0.hasResults }) {
                        ContentUnavailableView.search(text: searchedText)
                    }
                }
                .padding(.vertical, 12)
            }
        }
        .themedBackground()
        .navigationTitle("Search")
        .searchable(
            text: queryBinding,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: isAll ? "Search manga and anime"
                : mode == .moviesTV ? "Search movies and shows" : "Search \(mode.title.lowercased())"
        )
        .onSubmit(of: .search) { start(query) }
        .task(id: query) {
            let text = query.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                searchTask?.cancel()
                results = []
                catalog = nil
                searchedText = ""
                return
            }
            guard text.count >= 2 else { return }
            if text == searchedText, !results.isEmpty {
                return
            }
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled, text != searchedText || results.isEmpty else { return }
            start(text)
        }
        .onChange(of: isAll) { _, all in
            // Anime → All keeps the anime results and adds the manga sources.
            if all, !searchedText.isEmpty, manga.query != searchedText {
                manga.search(searchedText, app: app, preferences: preferences)
            }
        }
        .task { await app.media.start() }
    }

    private var emptyState: some View {
        let count = app.media.sources(for: mode).count
        return ContentUnavailableView(
            count == 0 ? "No anime sources yet" : (isAll ? "Search everything" : "Search all anime sources"),
            systemImage: "magnifyingglass",
            description: Text(count == 0
                ? "Install a source from Browse → Extensions & Add-ons."
                : (isAll ? "Search manga and anime sources at once."
                    : "Type a title to search \(count) sources at once."))
        )
    }

    private func toggleFavorite(_ item: BrowseItem) {
        let favorite = !item.manga.favorite
        Task {
            try? await app.database.setFavorite(mangaID: item.id, favorite)
            manga.setFavorite(item.id, favorite)
            Haptics.play(favorite ? .success : .toggle)
        }
    }

    private func topMatch(_ top: MediaSearchRanking.Match) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MediaSectionHeader(title: "Top match", systemImage: "star.fill")
            NavigationLink(value: Route.mediaDetail(MediaTarget.from(top.item, sourceID: top.sourceID))) {
                HStack(spacing: 14) {
                    MediaPosterCell(title: "", coverURL: top.item.cover)
                        .frame(width: 92)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(top.item.title).font(.headline).lineLimit(3).multilineTextAlignment(.leading)
                        if let caption = MediaItemCaption.text(top.item) {
                            Text(caption).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text("on \(top.sourceName)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .accessibilityIdentifier("media.search.top")
    }

    private func resultRow(_ result: SourceResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MediaSectionHeader(title: isAll ? "\(result.name) · Anime" : result.name) {
                if !result.done {
                    ProgressView().controlSize(.small)
                } else if !result.items.isEmpty {
                    Text("\(result.items.count)").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let error = result.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16)
            } else if result.done, result.items.isEmpty {
                Text("No results").font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(result.items) { item in
                            NavigationLink(value: Route.mediaDetail(MediaTarget.from(item, sourceID: result.id))) {
                                MediaPosterCell(
                                    title: item.title,
                                    coverURL: item.cover,
                                    subtitle: MediaItemCaption.text(item)
                                )
                                .frame(width: 118)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    /// Starts a search for `text`, cancelling the one in flight.
    private func start(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searchTask?.cancel()
        searchedText = text
        catalog = nil
        if isAll {
            manga.search(text, app: app, preferences: preferences)
        }
        searchTask = Task {
            async let catalog: Void = searchCatalog(text)
            await search(text)
            await catalog
        }
    }

    /// AniList's results for the Catalog row; empty when AniList has nothing (or is unreachable).
    private func searchCatalog(_ text: String) async {
        let adult = DiscoverPreferences.shared.adult
        let found = await (try? AniListCatalogClient.shared.search(text, adult: adult)) ?? []
        guard !Task.isCancelled, searchedText == text else { return }
        catalog = found.filter { adult || !$0.isAdult }
    }

    /// AniList's results first: opening one gives its AniList-backed page, whose streams come from the Stremio
    /// add-ons on for anime and every anime source that has the title.
    private var catalogRow: some View {
        let english = TitleAliases.shared.englishOn
        return VStack(alignment: .leading, spacing: 10) {
            MediaSectionHeader(title: "Catalog", systemImage: "sparkles.tv") {
                if catalog == nil {
                    ProgressView().controlSize(.small)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(catalog ?? []) { media in
                        NavigationLink(value: Route.mediaDetail(AniListTitle.target(media, english: english))) {
                            MediaPosterCell(
                                title: AniListTitle.displayTitle(media, english: english),
                                coverURL: media.cover,
                                subtitle: media.factsLine(withSeason: false)
                            )
                            .frame(width: 118)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .accessibilityIdentifier("media.search.catalog")
    }

    private func search(_ text: String) async {
        await app.media.start()
        let sources = app.media.sources(for: mode)
        results = sources.map { SourceResult(id: $0.id, name: $0.name) }
        await withTaskGroup(of: (Int64, Result<[MediaItem], Error>).self) { group in
            for source in sources {
                guard let host = await app.media.host(for: source.id) else {
                    if let index = results.firstIndex(where: { $0.id == source.id }) {
                        results[index].error = "Not loaded"
                        results[index].done = true
                    }
                    continue
                }
                group.addTask {
                    do {
                        return try await (source.id, .success(host.search(query: text, page: 1)))
                    } catch {
                        return (source.id, .failure(error))
                    }
                }
            }
            for await (id, outcome) in group {
                guard !Task.isCancelled, searchedText == text,
                      let index = results.firstIndex(where: { $0.id == id }) else { continue }
                switch outcome {
                case let .success(items): results[index].items = items
                case let .failure(error): results[index].error = error.localizedDescription
                }
                results[index].done = true
            }
        }
        guard !Task.isCancelled, searchedText == text else { return }
        results.sort { !$0.items.isEmpty && $1.items.isEmpty }
    }
}

/// The closest title across sources, for the "Top match" card.
enum MediaSearchRanking {
    struct Match {
        let sourceID: Int64
        let sourceName: String
        let item: MediaItem
        let score: Int
    }

    /// The best-scoring item at or above 60 (of 100); ties go to the earlier source and position.
    static func topMatch(_ results: [MediaSearchView.SourceResult], query: String) -> Match? {
        guard !query.isEmpty else { return nil }
        var best: Match?
        for result in results {
            for item in result.items.prefix(10) {
                let score = TitleSimilarity.score(query, item.title)
                if score >= 60, score > (best?.score ?? -1) {
                    best = Match(sourceID: result.id, sourceName: result.name, item: item, score: score)
                }
            }
        }
        return best
    }
}
