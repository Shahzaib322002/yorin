import AixRuntime
import Foundation
import MangaCore
import MangaData
import Observation

/// One manga in a source listing, linked to its database row so the library badge and the
/// details page work. Mirrors J2K's `BrowseSourceItem`.
struct BrowseItem: Identifiable, Hashable {
    var manga: MangaRecord

    var id: Int64 {
        manga.id ?? 0
    }
}

/// A source's listing: popular, latest, or search with filters, loaded page by page.
/// Mirrors J2K's `BrowseSourcePresenter` with its `Pager`.
@MainActor
@Observable
final class BrowseSourceModel {
    enum Listing: Hashable {
        case popular, latest
        case search(String)
        /// One of an Aidoku source's own listings, by ID.
        case listing(String)
    }

    let sourceID: Int64
    private(set) var listing: Listing
    private(set) var items: [BrowseItem] = []
    private(set) var hasNextPage = true
    private(set) var loading = false
    private(set) var error: String?
    /// The page showing a Cloudflare check when that is why loading failed; the user passes it
    /// in the in-app browser.
    private(set) var challengeURL: URL?
    /// The source's filters with the user's current states.
    var filters: [Filter] = []
    private(set) var defaultFilters: [Filter] = []
    /// An Aidoku source's own listings ("Hot", "Completed"…), offered besides popular and latest.
    private(set) var listings: [AixListing] = []

    private var page = 1
    private var generation = 0

    init(sourceID: Int64, listing: Listing) {
        self.sourceID = sourceID
        self.listing = listing
    }

    /// Starts again from page 1 with a different listing (for example after a search).
    func show(_ listing: Listing, app: AppModel) async {
        self.listing = listing
        await reload(app: app)
    }

    func reload(app: AppModel) async {
        generation += 1
        // A load still running belongs to the old generation and is discarded when it ends.
        loading = false
        items = []
        page = 1
        hasNextPage = true
        error = nil
        challengeURL = nil
        await loadNextPage(app: app)
    }

    func loadFilters(app: AppModel) async {
        guard defaultFilters.isEmpty, let source = app.source(id: sourceID) else { return }
        defaultFilters = await (try? source.loadFilterList()) ?? []
        if filters.isEmpty {
            filters = defaultFilters
        }
    }

    func loadListings(app: AppModel) async {
        guard listings.isEmpty, let source = app.source(id: sourceID) as? AixSource else { return }
        listings = await (try? source.listings()) ?? []
    }

    /// The name of the listing showing, when it is one of the source's own.
    var listingName: String? {
        guard case let .listing(id) = listing else { return nil }
        return listings.first { $0.id == id }?.name
    }

    func resetFilters() {
        filters = defaultFilters
    }

    /// Loads the next page if there is one and nothing is loading.
    func loadNextPage(app: AppModel) async {
        guard hasNextPage, !loading, let source = app.catalog(id: sourceID) else {
            if app.catalog(id: sourceID) == nil {
                error = "This source's extension is not installed."
            }
            return
        }
        loading = true
        let current = generation
        defer {
            if current == generation {
                loading = false
            }
        }
        do {
            let result: MangaPage
            do {
                result = try await fetch(source, page: page, app: app)
                app.health.record(sourceID, .browse)
            } catch {
                app.health.record(sourceID, .browse, error: error)
                throw error
            }
            var linked: [BrowseItem] = []
            for manga in result.mangas {
                let record = try await app.database.networkToLocalManga(manga, source: sourceID)
                linked.append(BrowseItem(manga: record))
            }
            guard current == generation else { return }
            // Sources sometimes repeat entries across pages; keep the first, as J2K's adapter does.
            let known = Set(items.map(\.id))
            items += linked.filter { !known.contains($0.id) }
            hasNextPage = result.hasNextPage && !result.mangas.isEmpty
            page += 1
        } catch {
            guard current == generation else { return }
            self.error = error.localizedDescription
            challengeURL = WebPage.challenge(in: error)?.url
            hasNextPage = false
        }
    }

    private func fetch(_ source: any Source, page: Int, app: AppModel) async throws -> MangaPage {
        switch listing {
        case .popular: try await source.popular(page: page)
        case .latest: try await source.latest(page: page)
        case let .search(query): try await source.search(page: page, query: query, filters: filters)
        case let .listing(id): try await aidokuListing(id, page: page, app: app)
        }
    }

    private func aidokuListing(_ id: String, page: Int, app: AppModel) async throws -> MangaPage {
        guard let source = app.source(id: sourceID) as? AixSource else {
            throw SourceError.unsupported("Listings")
        }
        await loadListings(app: app)
        guard let listing = listings.first(where: { $0.id == id }) else {
            throw SourceError.unsupported("This listing")
        }
        return try await source.mangaList(listing, page: page)
    }

    /// Re-reads favourites after the details page may have changed them.
    func refreshLibraryState(app: AppModel) async {
        for index in items.indices {
            if let fresh = try? await app.database.manga(id: items[index].id) {
                items[index].manga = fresh
            }
        }
    }

    /// Adds to or removes from the library from a long press, as J2K's browse screen does.
    func toggleFavorite(_ item: BrowseItem, app: AppModel) async {
        guard let index = items.firstIndex(of: item) else { return }
        let favorite = !item.manga.favorite
        Haptics.play(.success)
        try? await app.database.setFavorite(mangaID: item.id, favorite)
        items[index].manga.favorite = favorite
    }
}
