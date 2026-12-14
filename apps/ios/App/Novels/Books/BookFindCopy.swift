import Foundation
import MangaData
import NovelCore
import NovelRuntime
import Observation

/// Where a copy can be looked for.
struct CopyPlace: Identifiable, Hashable {
    enum Kind: String {
        case gutenberg, opds, plugin
    }

    let kind: Kind
    let sourceID: Int64
    let name: String

    var id: String {
        "\(kind.rawValue):\(sourceID)"
    }

    var symbol: String {
        switch kind {
        case .gutenberg: "text.book.closed.fill"
        case .opds: "server.rack"
        case .plugin: "puzzlepiece.extension.fill"
        }
    }
}

/// One result of a place that is the book looked for.
struct BookCopy: Identifiable {
    let place: CopyPlace
    /// Gutenberg: the ebook number; a server: the entry's library url; a plugin: the novel's path.
    let key: String
    let title: String
    let authors: [String]
    let cover: String?
    /// "EPUB" or "PDF" for a catalog book.
    let format: String?
    let canAdd: Bool
    /// The library entry, when the copy is in the library already.
    var novelID: Int64?
    var entry: BookEntry?
    var item: NovelItem?

    var id: String {
        "\(place.id)/\(key)"
    }
}

private extension [BookCopy] {
    var asFound: BookFindCopyModel.PlaceState {
        .found(self)
    }
}

/// "Find a copy" of a catalogue book: Project Gutenberg, each book server and each installed plugin are asked one
/// place at a time (so the sheet fills in as they answer), results are matched with `BookCatalogs.isCopy`, and a copy
/// is added with that place's own add, then the book's ids are saved on the novel.
@MainActor
@Observable
final class BookFindCopyModel {
    enum PlaceState {
        case searching
        case found([BookCopy])
        case failed(String)
        /// The site refused with its own block page: Try again, or open it in Safari.
        case blocked(String, URL?)
        /// A browser check: "Pass the check" opens the in-app browser at the address, then the place is asked again.
        case check(String, URL)
    }

    let book: CatalogBook
    private(set) var places: [CopyPlace] = []
    private(set) var states: [String: PlaceState] = [:]
    /// The copy being added.
    private(set) var adding: String?
    private(set) var addError: String?
    @ObservationIgnored private var started = false

    init(book: CatalogBook) {
        self.book = book
    }

    /// Project Gutenberg, every book server and every installed plugin, in that order.
    static func places(app: AppModel) -> [CopyPlace] {
        var list = [CopyPlace(kind: .gutenberg, sourceID: NovelIDs.gutenbergSourceID, name: "Project Gutenberg")]
        list += app.novels.servers.servers.map { CopyPlace(kind: .opds, sourceID: $0.sourceID, name: $0.name) }
        list += app.novels.installed.map { CopyPlace(kind: .plugin, sourceID: $0.id, name: $0.name) }
        return list
    }

    func start(app: AppModel) async {
        guard !started else { return }
        started = true
        await app.novels.refresh()
        places = Self.places(app: app)
        for place in places {
            states[place.id] = .searching
        }
        let tasks = places.map { place in
            Task { @MainActor in
                let state: PlaceState
                do {
                    state = try await find(place, app: app).asFound
                } catch {
                    state = Self.failure(error, place: place, app: app)
                }
                states[place.id] = state
            }
        }
        for task in tasks {
            await task.value
        }
    }

    /// Asks one place again (after a refusal or a failure).
    func retry(_ place: CopyPlace, app: AppModel) async {
        guard states[place.id] != nil else { return }
        states[place.id] = .searching
        do {
            states[place.id] = try await find(place, app: app).asFound
        } catch {
            states[place.id] = Self.failure(error, place: place, app: app)
        }
    }

    static func failure(_ error: Error, place: CopyPlace? = nil, app: AppModel? = nil) -> PlaceState {
        if case NovelRuntimeError.challenge = error {
            let site = place.flatMap { app?.novels.effectiveSite(sourceID: $0.sourceID) }
            if let url = NovelFailure(error, site: site).challenge {
                return .check(error.localizedDescription, url)
            }
        }
        if case let NovelRuntimeError.blocked(message, url) = error {
            return .blocked(message, url.flatMap(URL.init(string:)))
        }
        return .failed(BookCatalogError.from(error).localizedDescription)
    }

    var finished: Bool {
        !places.isEmpty && !states.values.contains {
            if case .searching = $0 {
                true
            } else {
                false
            }
        }
    }

    var copies: [BookCopy] {
        places.flatMap { place -> [BookCopy] in
            if case let .found(list)? = states[place.id] {
                list
            } else {
                []
            }
        }
    }

    // MARK: Searching

    private func find(_ place: CopyPlace, app: AppModel) async throws -> [BookCopy] {
        switch place.kind {
        case .gutenberg: try await findGutenberg(place, app: app)
        case .opds: try await findServer(place, app: app)
        case .plugin: try await findPlugin(place, app: app)
        }
    }

    private func findGutenberg(_ place: CopyPlace, app: AppModel) async throws -> [BookCopy] {
        let query = BookCatalogs.copyQuery(book, withAuthor: true)
        let feed = try await BookCatalogContext.gutenberg.client.feed(Gutenberg.searchURL(query))
        var copies: [BookCopy] = []
        for found in Gutenberg.entries(feed)
            where BookCatalogs.isCopy(book, title: found.title, authors: found.author.map { [$0] } ?? []) {
            let entry = BookEntry(gutenberg: found)
            await copies.append(BookCopy(
                place: place,
                key: entry.id,
                title: found.title,
                authors: entry.authors,
                cover: entry.thumbnail,
                format: nil,
                canAdd: true,
                novelID: try? app.database.novel(sourceID: place.sourceID, url: entry.id)?.id,
                entry: entry
            ))
        }
        return copies
    }

    private func findServer(_ place: CopyPlace, app: AppModel) async throws -> [BookCopy] {
        guard let server = app.novels.servers.server(place.sourceID) else {
            throw BookCatalogError.message("This server was removed.")
        }
        let client = app.novels.servers.client(for: server)
        let root = try await client.feed(client.startURL)
        let query = BookCatalogs.copyQuery(book, withAuthor: false)
        guard let url = try await client.searchURL(root.search, terms: query) else {
            throw BookCatalogError.message("This server has no search.")
        }
        let feed = try await client.feed(url)
        let found = feed.publications + feed.groups.flatMap(\.publications)
        var copies: [BookCopy] = []
        for publication in found where BookCatalogs.isCopy(
            book,
            title: publication.title,
            authors: publication.authors
        ) {
            let entry = BookEntry(publication: publication)
            let choice = Opds.pickAcquisition(publication.acquisitions)
            await copies.append(BookCopy(
                place: place,
                key: entry.id,
                title: publication.title,
                authors: publication.authors,
                cover: nil,
                format: choice.map { $0.format == .epub ? "EPUB" : "PDF" },
                canAdd: choice != nil,
                novelID: try? app.database.novel(sourceID: place.sourceID, url: entry.id)?.id,
                entry: entry
            ))
        }
        return copies
    }

    private func findPlugin(_ place: CopyPlace, app: AppModel) async throws -> [BookCopy] {
        let plugin = try await app.novels.plugin(sourceID: place.sourceID)
        let items = try await plugin.searchNovels(BookCatalogs.copyQuery(book, withAuthor: false), page: 1)
        var copies: [BookCopy] = []
        for item in items where BookCatalogs.isCopy(book, title: item.name, authors: []) {
            let stored = try? await app.database.novel(sourceID: place.sourceID, url: item.path)
            copies.append(BookCopy(
                place: place,
                key: item.path,
                title: item.name,
                authors: [],
                cover: item.cover.flatMap { $0.isEmpty ? nil : $0 },
                format: nil,
                canAdd: true,
                novelID: stored?.favorite == true ? stored?.id : nil,
                item: item
            ))
        }
        return copies
    }

    // MARK: Adding

    /// Adds `copy` from its place and saves the book's ids on the novel; answers the novel's id.
    func add(_ copy: BookCopy, app: AppModel) async -> Int64? {
        guard adding == nil else { return nil }
        adding = copy.id
        addError = nil
        defer { adding = nil }
        do {
            let id = try await addFromPlace(copy, app: app)
            // The ids are a nicety: the book is in the library either way.
            try? await attach(novelID: id, book: book, database: app.database)
            markInLibrary(copy, novelID: id)
            MediaModeStore.shared.libraryChanged()
            return id
        } catch {
            addError = BookCatalogError.from(error).localizedDescription
            return nil
        }
    }

    private func addFromPlace(_ copy: BookCopy, app: AppModel) async throws -> Int64 {
        switch copy.place.kind {
        case .gutenberg:
            guard var entry = copy.entry, let number = entry.gutenbergNumber else {
                throw BookCatalogError.message("This book has no file to add.")
            }
            let context = BookCatalogContext.gutenberg
            let feed = try await context.client.feed(Gutenberg.detailURL(number: number))
            guard let publication = feed.publications.first else {
                throw BookCatalogError.message("Project Gutenberg has no downloadable file for this book.")
            }
            entry.publication = publication
            entry.summary = publication.summary.flatMap(Gutenberg.summary(of:)) ?? entry.summary
            return try await importEntry(entry, context: context, app: app)
        case .opds:
            guard let entry = copy.entry, let server = app.novels.servers.server(copy.place.sourceID) else {
                throw BookCatalogError.message("This server was removed.")
            }
            let context = BookCatalogContext(
                sourceID: server.sourceID,
                name: server.name,
                client: app.novels.servers.client(for: server),
                isGutenberg: false
            )
            return try await importEntry(entry, context: context, app: app)
        case .plugin:
            guard let item = copy.item,
                  let id = await NovelOpener.open(item, sourceID: copy.place.sourceID, app: app) else {
                throw BookCatalogError.message("This novel could not be opened.")
            }
            try await app.database.setNovelFavorite(novelID: id, true)
            if let stored = try await app.database.novel(id: id) {
                // The chapter list is a nicety too: the title page fetches it when it opens.
                _ = try? await NovelRefresher.refresh(stored, app: app)
            }
            return id
        }
    }

    private func importEntry(_ entry: BookEntry, context: BookCatalogContext, app: AppModel) async throws -> Int64 {
        guard let publication = entry.publication, let choice = Opds.pickAcquisition(publication.acquisitions) else {
            throw BookCatalogError.message("There is no EPUB or PDF to download.")
        }
        return try await BookImport.add(entry: entry, choice: choice, context: context, app: app).novelID
    }

    /// Saves what the catalogues know about `book` on the novel: its ids, and the light novel tag on a web novel.
    private func attach(novelID: Int64, book: CatalogBook, database: AppDatabase) async throws {
        let known = await (try? database.novelExternalIDs(novelID: novelID)) ?? [:]
        try await database.setNovelExternalIDs(novelID: novelID, known.merging(book.externalIDs) { _, new in new })
        if book.lightNovel, var novel = try await database.novel(id: novelID), novel.kind == .web {
            novel.kind = .light
            _ = try await database.save(novel)
        }
    }

    private func markInLibrary(_ copy: BookCopy, novelID: Int64) {
        guard case let .found(list)? = states[copy.place.id] else { return }
        states[copy.place.id] = .found(list.map {
            var mine = $0
            if mine.id == copy.id {
                mine.novelID = novelID
            }
            return mine
        })
    }
}
