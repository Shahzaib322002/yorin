import Foundation
import MangaData
import NovelCore

/// What the title page shows for the catalog details (docs/NOVELS_PLAN.md, "Details from catalogs").
enum NovelDetailsStatus {
    case linked(NovelCatalogDetails, manual: Bool, stale: Bool)
    /// Nothing matched well enough: "Find details".
    case none
    /// The user unlinked: no auto-match again.
    case unlinked
    /// A catalog did not answer: a quiet retry.
    case error(String)
}

struct NovelDetailsResults {
    /// The likeliest first.
    var results: [NovelCatalogDetails]
    var failed: [String]
}

enum NovelDetailsFailure: LocalizedError {
    case noCatalogAnswered
    case gone

    var errorDescription: String? {
        switch self {
        case .noCatalogAnswered: "No catalog answered. Check your connection."
        case .gone: "The catalog has no such entry any more."
        }
    }
}

/// The requests: normal guarded HTTP with the generic user agent, no cookies, never a plugin's session or headers.
struct NovelDetailsClient: Sendable {
    static let shared = NovelDetailsClient()

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    private func json(_ request: URLRequest) async throws -> Any {
        var request = request
        request.setValue(BookCatalogs.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await Self.session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    private func get(_ url: String) async throws -> Any {
        guard let target = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: target)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await json(request)
    }

    private func aniList(_ query: String, _ variables: [String: Any]) async throws -> Any {
        try await json(AniListAPI.request(query, variables: variables, token: ""))
    }

    /// Searches the given catalogs; a catalog that fails is named, the rest still count.
    func search(
        catalogs: [DetailsCatalog],
        title: String,
        author: String?
    ) async throws -> (found: [NovelCatalogDetails], failed: [String]) {
        var lists: [[NovelCatalogDetails]] = []
        var failed: [String] = []
        async let openLibrary: Any? = catalogs.contains(.openLibrary)
            ? try? get(NovelDetailsRequests.openLibrarySearch(title: title, author: author, limit: 10)) : nil
        async let google: Any? = catalogs.contains(.googleBooks)
            ? try? get(NovelDetailsRequests.googleBooksSearch(title: title, author: author, limit: 10)) : nil
        async let anime: Any? = catalogs.contains(.aniList)
            ? try? aniList(NovelDetailsRequests.aniListSearch, ["search": title]) : nil
        let (ol, gb, al) = await (openLibrary, google, anime)
        for (catalog, answer, parse) in [
            (DetailsCatalog.openLibrary, ol, NovelDetailsParser.openLibrary),
            (.googleBooks, gb, NovelDetailsParser.googleBooks),
            (.aniList, al, NovelDetailsParser.aniList),
        ] where catalogs.contains(catalog) {
            if let answer {
                lists.append(parse(answer))
            } else {
                failed.append(catalog.label)
            }
        }
        guard !lists.isEmpty else { throw NovelDetailsFailure.noCatalogAnswered }
        // Interleave so both book catalogs show their best first.
        var out: [NovelCatalogDetails] = []
        for index in 0 ..< (lists.map(\.count).max() ?? 0) {
            for list in lists where index < list.count {
                out.append(list[index])
            }
        }
        return (out, failed)
    }

    /// One work by id, complete (Open Library's description is a second request).
    func fetch(_ catalog: DetailsCatalog, id: String) async throws -> NovelCatalogDetails {
        switch catalog {
        case .openLibrary:
            let answer = try await get(NovelDetailsRequests.openLibraryByID(id))
            guard var found = NovelDetailsParser.openLibrary(answer).first(where: { $0.id == id }) else {
                throw NovelDetailsFailure.gone
            }
            await enrich(&found)
            return found
        case .googleBooks:
            guard let found = try await NovelDetailsParser
                .googleVolumeDetails(get(NovelDetailsRequests.googleBooksVolume(id)))
            else { throw NovelDetailsFailure.gone }
            return found
        case .aniList:
            guard let number = Int(id),
                  let found = try await NovelDetailsParser.aniListSingle(aniList(
                      NovelDetailsRequests.aniListMedia,
                      ["id": number]
                  ))
            else { throw NovelDetailsFailure.gone }
            return found
        }
    }

    /// Open Library's search has no description: read the work's own page (best effort).
    func enrich(_ details: inout NovelCatalogDetails) async {
        guard details.catalog == .openLibrary, details.description == nil,
              let answer = try? await get(NovelDetailsRequests.openLibraryWork(details.id)) else { return }
        details.description = NovelDetailsParser.openLibraryWork(answer)
    }
}

/// The link (in `novel_external_id`), the file caches (app caches, never in a backup) and the per-source Covers
/// setting (local, not in backups or sync). Rules: `NovelCore/NovelDetails.swift`, pinned by
/// `contracts/fixtures/novels/details/`.
@MainActor
final class NovelDetailsService {
    private let database: AppDatabase
    private let client = NovelDetailsClient.shared
    /// Whether a source's `describe()` has `bookFiles` (a catalogue of books, whatever the user's kind tag says).
    private let offersBookFiles: (Int64) async -> Bool

    init(app: AppModel) {
        database = app.database
        offersBookFiles = { sourceID in
            guard app.novels.source(id: sourceID) != nil,
                  let plugin = try? await app.novels.plugin(sourceID: sourceID) else { return false }
            return plugin.description.bookFiles
        }
    }

    /// The catalogs tried first: the book catalogs for books and for novels of book-file sources, AniList for the
    /// rest. The others are tried when these give no confident match.
    private func groups(sourceID: Int64, kind: NovelKind?, url: String) async -> [[DetailsCatalog]] {
        var book = kind == .book || url.hasPrefix("sha256:")
        if !book {
            book = await offersBookFiles(sourceID)
        }
        let books = DetailsCatalog.searched(book: true)
        let lists = DetailsCatalog.searched(book: false)
        return book ? [books, lists] : [lists, books]
    }

    /// The best confident match in the first catalogs, then in the others, and whether every catalog asked answered
    /// (only then may "no match" be remembered). Throws when no catalog answered at all.
    private func bestInGroups(
        _ groups: [[DetailsCatalog]],
        _ query: NovelDetailsQuery
    ) async throws -> (best: NovelCatalogDetails?, complete: Bool) {
        var complete = true
        var answered = false
        for group in groups {
            guard let (found, failed) = try? await client.search(
                catalogs: group,
                title: query.title,
                author: query.author
            ) else {
                complete = false
                continue
            }
            answered = true
            complete = complete && failed.isEmpty
            if let best = NovelDetailsMatch.best(query, in: found)?.details {
                return (best, complete)
            }
        }
        guard answered else { throw NovelDetailsFailure.noCatalogAnswered }
        return (nil, complete)
    }

    // MARK: Files

    private static var cacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("novels")
    }

    private static func now() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private static func cacheFile(_ novelID: Int64) -> URL {
        cacheRoot.appendingPathComponent("details/\(novelID).json")
    }

    private static func readCache(_ novelID: Int64) -> NovelDetailsCacheEntry? {
        (try? Data(contentsOf: cacheFile(novelID))).flatMap { try? JSONDecoder().decode(
            NovelDetailsCacheEntry.self,
            from: $0
        ) }
    }

    private static func writeCache(_ novelID: Int64, _ details: NovelCatalogDetails?) {
        let file = cacheFile(novelID)
        try? FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let entry = NovelDetailsCacheEntry(fetchedAt: now(), details: details)
        try? JSONEncoder().encode(entry).write(to: file, options: .atomic)
    }

    // MARK: The link

    private func link(_ novelID: Int64) async -> NovelDetailsLink.State {
        let ids = await (try? database.novelExternalIDs(novelID: novelID)) ?? [:]
        return NovelDetailsLink.parse(ids[NovelDetailsLink.provider])
    }

    private func write(_ state: NovelDetailsLink.State, novelID: Int64) async {
        try? await database.setNovelExternalIDs(
            novelID: novelID,
            [NovelDetailsLink.provider: NovelDetailsLink.format(state)]
        )
    }

    static func query(_ novel: NovelRecord) -> NovelDetailsQuery {
        let author = novel.author?.trimmingCharacters(in: .whitespacesAndNewlines)
        return NovelDetailsQuery(title: novel.title, author: author?.isEmpty == false ? author : nil)
    }

    // MARK: The page

    /// The details for a title page: from the cache when fresh; otherwise the linked entry is fetched, or, when nothing
    /// was ever linked, the entry is matched automatically (only a good match is linked). `force` fetches even when
    /// the cache is fresh and never changes a manual link.
    func view(_ novel: NovelRecord, force: Bool) async -> NovelDetailsStatus {
        guard let id = novel.id else { return .none }
        let state = await link(id)
        let cache = Self.readCache(id)
        let freshness = NovelDetailsCache.freshness(cache, link: state, now: Self.now())
        switch state {
        case .unlinked:
            return .unlinked
        case let .linked(linked):
            let cached = cache?.details.flatMap { $0.catalog == linked.catalog && $0.id == linked.id ? $0 : nil }
            if !force, freshness == .fresh, let cached {
                return .linked(cached, manual: linked.manual, stale: false)
            }
            if !force, freshness == .stale, let cached {
                return .linked(cached, manual: linked.manual, stale: true)
            }
            do {
                let details = try await client.fetch(linked.catalog, id: linked.id)
                Self.writeCache(id, details)
                return .linked(details, manual: linked.manual, stale: false)
            } catch {
                // A failed refresh keeps showing what was cached.
                if let cached {
                    return .linked(cached, manual: linked.manual, stale: false)
                }
                return .error(error.localizedDescription)
            }
        case .unset:
            if !force, freshness == .fresh {
                return .none
            }
            do {
                return try await autoMatch(novel, id: id)
            } catch {
                return .error(error.localizedDescription)
            }
        }
    }

    private func autoMatch(_ novel: NovelRecord, id: Int64) async throws -> NovelDetailsStatus {
        let query = Self.query(novel)
        let first = await groups(sourceID: novel.sourceID, kind: novel.kind, url: novel.url)
        let (match, complete) = try await bestInGroups(first, query)
        guard var best = match else {
            // Only a complete "no match" is remembered; a catalog that failed is asked again next time.
            if complete {
                Self.writeCache(id, nil)
            }
            return .none
        }
        let chosen = NovelDetailsLink.Link(catalog: best.catalog, id: best.id, manual: false)
        // The user may have chosen while the search ran: the stored link is read again before writing.
        guard let next = await NovelDetailsLink.afterAuto(link(id), found: chosen) else { return .none }
        await client.enrich(&best)
        await write(next, novelID: id)
        Self.writeCache(id, best)
        return .linked(best, manual: false, stale: false)
    }

    /// The "Change match" search: results of this kind of entry's catalogs, the likeliest first.
    func search(_ novel: NovelRecord, text: String) async throws -> NovelDetailsResults {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return NovelDetailsResults(results: [], failed: []) }
        var query = Self.query(novel)
        // The entry's author narrows the book catalogs only while the search is still the entry's own title.
        if !NovelDetailsMatch.sameTitle(wanted, query.title) {
            query = NovelDetailsQuery(title: wanted)
        }
        // "Find details" asks all three catalogs: the user names what they look for.
        let (found, failed) = try await client.search(
            catalogs: DetailsCatalog.allCases,
            title: query.title,
            author: query.author
        )
        let scored = found.enumerated().map { ($0.offset, NovelDetailsMatch.score(query, $0.element), $0.element) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        return NovelDetailsResults(results: scored.map(\.2), failed: failed)
    }

    /// Links the chosen catalog entry by hand (never overridden by auto-match) and returns its details.
    func choose(
        _ novel: NovelRecord,
        catalog: DetailsCatalog,
        id catalogID: String
    ) async throws -> NovelDetailsStatus {
        guard let novelID = novel.id else { return .none }
        let details = try await client.fetch(catalog, id: catalogID)
        let chosen = NovelDetailsLink.Link(catalog: catalog, id: catalogID, manual: true)
        await write(NovelDetailsLink.afterManual(chosen), novelID: novelID)
        Self.writeCache(novelID, details)
        return .linked(details, manual: true, stale: false)
    }

    /// Forgets the link and the cached details; the page does not auto-match again.
    func unlink(_ novel: NovelRecord) async {
        guard let novelID = novel.id else { return }
        await write(NovelDetailsLink.afterUnlink, novelID: novelID)
        try? FileManager.default.removeItem(at: Self.cacheFile(novelID))
    }

    // MARK: Covers: "Catalog first" per source

    private static let modesKey = "novel_catalog_first_sources"

    static func catalogFirstSources() -> Set<Int64> {
        Set((UserDefaults.standard.array(forKey: modesKey) as? [NSNumber] ?? []).map(\.int64Value))
    }

    static func setCatalogFirst(_ on: Bool, sourceID: Int64) {
        var all = catalogFirstSources()
        if on {
            all.insert(sourceID)
        } else {
            all.remove(sourceID)
        }
        UserDefaults.standard.set(all.sorted().map { NSNumber(value: $0) }, forKey: modesKey)
    }

    private static var coversFile: URL {
        cacheRoot.appendingPathComponent("covers.json")
    }

    private static func readCovers() -> [String: NovelDetailsCache.CoverEntry] {
        (try? Data(contentsOf: coversFile)).flatMap { try? JSONDecoder().decode(
            [String: NovelDetailsCache.CoverEntry].self,
            from: $0
        ) } ?? [:]
    }

    private static func rememberCover(_ key: String, _ cover: String?) {
        var all = readCovers()
        all[key] = NovelDetailsCache.CoverEntry(fetchedAt: now(), cover: cover)
        try? FileManager.default.createDirectory(at: cacheRoot, withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: coversFile, options: .atomic)
    }

    /// The matched catalog cover of a novel of a "Catalog first" source, or nil: no match, or the user unlinked. Uses
    /// the
    /// linked details' cache when there is one; otherwise one lookup (the auto-match rules), remembered per
    /// `<source id>|<url>` including "no match". A failed lookup throws (not remembered).
    func catalogCover(
        sourceID: Int64,
        url: String,
        title: String,
        author: String?,
        kind: NovelKind?
    ) async throws -> String? {
        guard Self.catalogFirstSources().contains(sourceID) else { return nil }
        if let novel = try? await database.novel(sourceID: sourceID, url: url), let id = novel.id {
            switch await link(id) {
            case .unlinked: return nil
            case let .linked(linked):
                if let cached = Self.readCache(id)?.details, cached.catalog == linked.catalog, cached.id == linked.id,
                   let cover = cached.coverUrl {
                    return cover
                }
            case .unset: break
            }
        }
        let key = "\(sourceID)|\(url)"
        if let entry = Self.readCovers()[key], NovelDetailsCache.coverFresh(entry, now: Self.now()) {
            return entry.cover
        }
        let query = NovelDetailsQuery(title: title, author: author?.isEmpty == false ? author : nil)
        let first = await groups(sourceID: sourceID, kind: kind, url: url)
        let (match, complete) = try await bestInGroups(first, query)
        let cover = match?.coverUrl
        // A miss is remembered only when every catalog answered.
        if cover != nil || complete {
            Self.rememberCover(key, cover)
        }
        return cover
    }
}
