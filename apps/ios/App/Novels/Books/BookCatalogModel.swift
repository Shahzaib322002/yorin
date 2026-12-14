import Foundation
import NovelCore
import Observation

/// Where a catalog's pages and downloads come from: a saved OPDS server, or Project Gutenberg.
struct BookCatalogContext: Sendable {
    let sourceID: Int64
    let name: String
    let client: BookCatalogClient
    let isGutenberg: Bool

    static let gutenberg = BookCatalogContext(
        sourceID: NovelIDs.gutenbergSourceID,
        name: "Project Gutenberg",
        client: BookCatalogClient(startURL: Gutenberg.catalog, pacer: GentleRequestPacer()),
        isGutenberg: true
    )

    var startURL: String {
        isGutenberg ? Gutenberg.popularURL : client.startURL
    }
}

/// One book in a catalog list. A Gutenberg list entry has no download links yet (`publication` is nil until its own
/// page is read).
struct BookEntry: Identifiable, Hashable, Sendable {
    /// The library url: the OPDS id, or the Gutenberg ebook number.
    var id: String
    var title: String
    var authors: [String]
    var summary: String?
    var cover: String?
    var thumbnail: String?
    var publication: Opds.Publication?
    var gutenbergNumber: Int?

    init(publication: Opds.Publication) {
        id = publication.libraryURL ?? publication.title
        title = publication.title
        authors = publication.authors
        summary = publication.summary
        cover = publication.cover
        thumbnail = publication.thumbnail
        self.publication = publication
    }

    init(gutenberg entry: Gutenberg.Entry) {
        id = String(entry.number)
        title = entry.title
        authors = entry.author.map { [$0] } ?? []
        cover = Gutenberg.coverURL(number: entry.number)
        thumbnail = Gutenberg.thumbnailURL(number: entry.number)
        gutenbergNumber = entry.number
    }

    var authorLine: String {
        authors.joined(separator: ", ")
    }
}

/// A pushed catalog page.
struct BookFeedPage: Hashable {
    let url: String
    let title: String
}

/// A titled shelf of a catalog page.
struct BookSection: Identifiable {
    let id: Int
    var title: String?
    var href: String?
    var navigation: [Opds.NavLink]
    var entries: [BookEntry]
}

@MainActor
@Observable
final class BookCatalogModel {
    enum Phase: Equatable {
        case loading
        case loaded
        case failed(BookCatalogError)
    }

    let context: BookCatalogContext
    let startURL: String
    private(set) var title: String
    private(set) var sections: [BookSection] = []
    private(set) var phase = Phase.loading
    private(set) var loadingMore = false
    private(set) var hasSearch = false
    /// What the list shows now: nil for the page itself, else the search terms.
    private(set) var searched: String?
    var query = ""

    @ObservationIgnored private var next: String?
    @ObservationIgnored private var search: Opds.Search?
    @ObservationIgnored private var rootFeed: Opds.Feed?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadedOnce = false

    init(context: BookCatalogContext, startURL: String, title: String) {
        self.context = context
        self.startURL = startURL
        self.title = title
    }

    var isEmpty: Bool {
        sections.allSatisfy { $0.navigation.isEmpty && $0.entries.isEmpty }
    }

    var canSearch: Bool {
        context.isGutenberg || hasSearch
    }

    func loadIfNeeded() async {
        guard !loadedOnce else { return }
        await reload()
    }

    func reload() async {
        loadedOnce = true
        generation += 1
        let mine = generation
        phase = .loading
        sections = []
        next = nil
        do {
            let url: String = if let terms = searched {
                try await searchAddress(terms)
            } else {
                startURL
            }
            let feed = try await context.client.feed(url)
            guard mine == generation else { return }
            if searched == nil {
                search = feed.search
                hasSearch = feed.search != nil
                if title.isEmpty {
                    title = feed.title
                }
            }
            apply(feed, appending: false)
            phase = .loaded
        } catch {
            guard mine == generation else { return }
            phase = .failed(BookCatalogError.from(error))
        }
    }

    func loadMore() async {
        guard let url = next, !loadingMore, phase == .loaded else { return }
        loadingMore = true
        let mine = generation
        defer { loadingMore = false }
        do {
            let feed = try await context.client.feed(url)
            guard mine == generation else { return }
            apply(feed, appending: true)
        } catch {
            guard mine == generation else { return }
            // A failed next page keeps what is shown; the footer offers to try again.
            next = url
        }
    }

    func submitSearch() async {
        let terms = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !terms.isEmpty else {
            await clearSearch()
            return
        }
        searched = terms
        await reload()
    }

    func clearSearch() async {
        guard searched != nil else { return }
        searched = nil
        await reload()
    }

    private func searchAddress(_ terms: String) async throws -> String {
        if context.isGutenberg {
            return Gutenberg.searchURL(terms)
        }
        guard let url = try await context.client.searchURL(search, terms: terms) else {
            throw BookCatalogError.message("This catalog has no search.")
        }
        return url
    }

    private func apply(_ feed: Opds.Feed, appending: Bool) {
        next = feed.next
        var entries: [BookEntry]
        var navigation = feed.navigation
        if context.isGutenberg {
            entries = Gutenberg.entries(feed).map(BookEntry.init(gutenberg:))
            // Gutenberg's other links (subjects, authors, "next") are not books; only the books are listed.
            navigation = []
        } else {
            entries = feed.publications.map(BookEntry.init(publication:))
        }
        if appending, let index = sections.firstIndex(where: { $0.id == -1 }) {
            let known = Set(sections[index].entries.map(\.id))
            sections[index].entries += entries.filter { !known.contains($0.id) }
            sections[index].navigation += navigation
            return
        }
        var built: [BookSection] = []
        for group in feed.groups {
            built.append(BookSection(
                id: built.count,
                title: group.title,
                href: group.href,
                navigation: group.navigation,
                entries: group.publications.map(BookEntry.init(publication:))
            ))
        }
        entries = entries.reduce(into: []) { list, entry in
            if !list.contains(where: { $0.id == entry.id }) {
                list.append(entry)
            }
        }
        if !navigation.isEmpty || !entries.isEmpty || built.isEmpty {
            built.insert(BookSection(id: -1, title: nil, href: nil, navigation: navigation, entries: entries), at: 0)
        }
        sections = built
    }
}
