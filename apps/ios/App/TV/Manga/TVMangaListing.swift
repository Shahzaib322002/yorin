import Foundation
import MangaCore
import MangaData
import Observation
import SwiftUI

/// One source's listing: Popular, Latest or a search, a page at a time. Every entry is stored in the database as it
/// arrives (as the iOS Browse does), so a card opens the title page by its row ID.
@MainActor
@Observable
final class TVMangaListingModel {
    enum Kind: String, CaseIterable, Identifiable {
        case popular, latest, search

        var id: String {
            rawValue
        }

        var title: String {
            switch self {
            case .popular: "Popular"
            case .latest: "Latest"
            case .search: "Search"
            }
        }
    }

    let sourceID: Int64
    var kind = Kind.popular
    var query = ""
    private(set) var items: [TVItem] = []
    private(set) var phase = TVLoad<Void>.loading
    private(set) var loadingMore = false
    private(set) var hasNext = false
    @ObservationIgnored private var page = 1
    @ObservationIgnored private var generation = 0

    init(sourceID: Int64) {
        self.sourceID = sourceID
        #if DEBUG
            if TVSeed.enabled, let name = TVSeed.value("-tvMangaKind"), let seeded = Kind(rawValue: name) {
                kind = seeded
                query = TVSeed.value("-tvQuery") ?? ""
            }
        #endif
    }

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Starts the listing over for the current kind and query.
    func reload(app: TVModel) async {
        generation += 1
        let mine = generation
        items = []
        page = 1
        hasNext = false
        if kind == .search, trimmedQuery.isEmpty {
            phase = .ready(())
            return
        }
        phase = .loading
        do {
            let result = try await fetch(page: 1, app: app)
            guard mine == generation else { return }
            items = try await build(result.mangas, app: app)
            hasNext = result.hasNextPage
            phase = .ready(())
        } catch is CancellationError {
            return
        } catch {
            guard mine == generation else { return }
            phase = .failed(TVPlayerModel.text(error))
        }
    }

    /// The next page, when the last cards are on screen.
    func more(app: TVModel) async {
        guard hasNext, !loadingMore, case .ready = phase else { return }
        loadingMore = true
        defer { loadingMore = false }
        let mine = generation
        do {
            let result = try await fetch(page: page + 1, app: app)
            guard mine == generation else { return }
            page += 1
            let known = Set(items.map(\.id))
            items += try await build(result.mangas, app: app).filter { !known.contains($0.id) }
            hasNext = result.hasNextPage
        } catch {
            hasNext = false
        }
    }

    private func fetch(page: Int, app: TVModel) async throws -> MangaPage {
        #if DEBUG
            if TVSeed.enabled {
                try await TVSeed.gate()
                if TVSeed.state == "nothing" {
                    return MangaPage(mangas: [], hasNextPage: false)
                }
            }
        #endif
        guard let source = app.manga.source(id: sourceID) else {
            throw SourceError.unsupported("This source is no longer installed.")
        }
        switch kind {
        case .popular: return try await source.popular(page: page)
        case .latest: return try await source.latest(page: page)
        case .search: return try await source.search(page: page, query: trimmedQuery, filters: source.filterList())
        }
    }

    private func build(_ mangas: [SManga], app: TVModel) async throws -> [TVItem] {
        let referer = app.manga.referer(sourceID: sourceID)
        var result: [TVItem] = []
        for manga in mangas {
            let record = try await app.database.networkToLocalManga(manga, source: sourceID)
            result.append(TVItem(manga: record, referer: referer))
        }
        return result
    }
}

/// A source's listing page: chips for Popular, Latest and Search, the search field when searching, and the poster
/// grid. States: skeleton rows while loading, an error with Try again, "nothing here" with a way out.
struct TVMangaSourceView: View {
    let sourceID: Int64
    @Environment(TVModel.self) private var app
    @State private var model: TVMangaListingModel

    private let columns = Array(
        repeating: GridItem(.fixed(TVTheme.posterWidth), spacing: TVTheme.cardGap, alignment: .top),
        count: TVTheme.gridColumns
    )

    init(sourceID: Int64) {
        self.sourceID = sourceID
        _model = State(initialValue: TVMangaListingModel(sourceID: sourceID))
    }

    private var source: TVMangaHub.Entry? {
        app.manga.entry(id: sourceID)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: TVTheme.space2) {
                TVHeader(title: source?.name ?? "Source", subtitle: source?.detail)
                    .padding(.leading, TVTheme.safeSide)
                chips
                if model.kind == .search {
                    field
                }
                content
            }
            .padding(.vertical, TVTheme.safeVertical)
        }
        .environment(\.tvInset, TVTheme.safeSide)
        .background(TVTheme.background.ignoresSafeArea())
        .task(id: "\(model.kind.rawValue)") {
            await app.manga.start()
            if model.kind != .search {
                await model.reload(app: app)
            } else if model.trimmedQuery.isEmpty {
                await model.reload(app: app)
            }
        }
        .task(id: model.trimmedQuery) {
            guard model.kind == .search, !model.trimmedQuery.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            await model.reload(app: app)
        }
    }

    private var kinds: [TVMangaListingModel.Kind] {
        TVMangaListingModel.Kind.allCases.filter { $0 != .latest || source?.supportsLatest != false }
    }

    private var chips: some View {
        HStack(spacing: TVTheme.space2) {
            ForEach(kinds) { kind in
                TVChip(title: kind.title, selected: model.kind == kind, id: "mangalist.\(kind.rawValue)") {
                    model.kind = kind
                }
            }
        }
        .padding(.leading, TVTheme.safeSide)
        .padding(.vertical, TVTheme.unit)
        .focusSection()
    }

    private var field: some View {
        HStack(spacing: TVTheme.space2) {
            Image(systemName: "magnifyingglass").font(.system(size: 36, weight: .semibold))
                .foregroundStyle(TVTheme.secondary)
            TextField("Search \(source?.name ?? "this source")", text: $model.query)
                .font(TVTheme.Fonts.bodyMedium)
                .submitLabel(.search)
        }
        .padding(.leading, TVTheme.safeSide)
        .padding(.trailing, TVTheme.safeSide)
        .padding(.vertical, TVTheme.unit)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            TVSkeletonRow()
            TVSkeletonRow()
        case let .failed(message):
            TVErrorState(what: "Couldn't load this source", detail: message) { Task { await model.reload(app: app) } }
        case .ready:
            if model.items.isEmpty {
                if model.kind == .search, model.trimmedQuery.isEmpty {
                    TVNote(
                        text: "Type a title above, or dictate it with the Siri button.",
                        systemImage: "magnifyingglass"
                    )
                    .padding(.leading, TVTheme.safeSide).padding(.top, TVTheme.space3)
                } else {
                    TVEmptyState(
                        systemImage: "tray",
                        title: model.kind == .search ? "No results for “\(model.trimmedQuery)”" : "Nothing here",
                        detail: "Try another list or another source.",
                        actionTitle: "Try again"
                    ) { Task { await model.reload(app: app) } }
                }
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: TVTheme.space3) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        TVPosterCard(item: item, rowKey: "mangalist.grid")
                            .onAppear {
                                if index >= model.items.count - 10 {
                                    Task { await model.more(app: app) }
                                }
                            }
                    }
                }
                .padding(.leading, TVTheme.safeSide)
                .focusSection()
                if model.loadingMore {
                    ProgressView().frame(maxWidth: .infinity).padding(TVTheme.space3)
                }
            }
        }
    }
}
