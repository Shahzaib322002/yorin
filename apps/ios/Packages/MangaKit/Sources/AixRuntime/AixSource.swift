import Foundation
import MangaCore
import os
import SourceRuntime

/// An Aidoku source (`.aix` package) as an ordinary `Source`. Every call runs the package's
/// WebAssembly through its `AixRuntime`.
///
/// Aidoku identifies manga and chapters by keys rather than URLs. A manga's key becomes
/// `SManga.url`. A chapter's page list needs its manga's key too, so `SChapter.url` holds both,
/// joined by a tab (`AixChapterKey`).
public struct AixSource: InstalledSource {
    public let id: Int64
    public let name: String
    public let lang: String
    public let baseURL: String
    public let supportsLatest: Bool
    public let preferenceDefinitions: [SourcePreference]
    public let iconURL: URL?
    public let isNSFW: Bool
    /// The package's ID, such as `multi.mangadex`.
    public let sourceID: String
    public let version: Int
    public let languages: [String]
    public let config: AixSourceConfig
    public let preferences: SourcePreferences

    let runtime: AixRuntime
    let network: AixNetwork
    let exports: Set<String>
    let staticListings: [AixListing]
    let staticFilters: [AixFilter]
    /// Chapters and manga exactly as the source last returned them, for `get_page_list`.
    let cache = AixSourceCache()

    public var runtimeName: String {
        "Aidoku"
    }

    /// The ID the app uses for an Aidoku source: derived from the package ID only, so it survives
    /// updates and never collides with a JavaScript source.
    public static func appID(for sourceID: String) -> Int64 {
        SourceID.generate(name: "aidoku/\(sourceID)", lang: "all")
    }

    // MARK: Listings

    /// The listings the source offers: `source.json`'s, then `get_listings`'s.
    public func listings() async throws -> [AixListing] {
        guard exports.contains("get_listings") else { return staticListings }
        let dynamic = try await runtime.run { try $0.listings() }
        return staticListings + dynamic.filter { listing in !staticListings.contains { $0.id == listing.id } }
    }

    /// One page of a listing.
    public func mangaList(_ listing: AixListing, page: Int) async throws -> MangaPage {
        let result = try await runtime.run { try $0.mangaList(listing: listing, page: page) }
        return MangaPage(mangas: result.entries.map(\.sManga), hasNextPage: result.hasNextPage)
    }

    static let popularWords = ["popular", "hot", "top", "trending", "most", "rank", "views"]
    static let latestWords = ["latest", "update", "recent", "new", "release"]

    static func listing(in listings: [AixListing], matching words: [String]) -> AixListing? {
        listings.first { listing in
            let text = "\(listing.id) \(listing.name)".lowercased()
            return words.contains { text.contains($0) }
        }
    }

    /// The listing behind "Popular": one named like it, else the first. Nil means a plain search.
    func popularListing(_ listings: [AixListing]) -> AixListing? {
        Self.listing(in: listings, matching: Self.popularWords) ?? listings.first
    }

    func latestListing(_ listings: [AixListing]) -> AixListing? {
        let popular = popularListing(listings)
        return Self.listing(in: listings.filter { $0 != popular }, matching: Self.latestWords)
    }

    // MARK: Source

    public func popular(page: Int) async throws -> MangaPage {
        if exports.contains("get_manga_list"), let listing = try await popularListing(listings()) {
            return try await mangaList(listing, page: page)
        }
        return try await search(page: page, query: "", filters: [])
    }

    public func latest(page: Int) async throws -> MangaPage {
        guard exports.contains("get_manga_list"), let listing = try await latestListing(listings()) else {
            throw SourceError.unsupported("Latest updates")
        }
        return try await mangaList(listing, page: page)
    }

    public func search(page: Int, query: String, filters: [Filter]) async throws -> MangaPage {
        let definitions = try await filterDefinitions()
        let values = definitions.values(for: filters)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = try await runtime.run { instance in
            try instance.searchMangaList(query: trimmed.isEmpty ? nil : trimmed, page: page, filters: values)
        }
        return MangaPage(mangas: result.entries.map(\.sManga), hasNextPage: result.hasNextPage)
    }

    /// `filters.json`'s filters, then `get_filters`'s.
    func filterDefinitions() async throws -> [AixFilter] {
        guard exports.contains("get_filters") else { return staticFilters }
        let dynamic = await (try? runtime.run { try $0.dynamicFilters() }) ?? []
        return staticFilters + dynamic
    }

    public func loadFilterList() async throws -> [Filter] {
        try await filterDefinitions().map(\.appFilter)
    }

    public func mangaUpdate(
        _ manga: SManga,
        chapters: [SChapter],
        fetchDetails: Bool,
        fetchChapters: Bool
    ) async throws -> MangaUpdate {
        let input = AixManga(manga)
        let output = try await runtime.run { instance in
            try instance.mangaUpdate(input, details: fetchDetails, chapters: fetchChapters)
        }
        var updated = fetchDetails ? manga.merging(output.sManga) : manga
        if fetchDetails {
            updated.initialized = true
        }
        let mangaKey = output.key.isEmpty ? manga.url : output.key
        cache.store(output, key: mangaKey)
        let newChapters = fetchChapters
            ? (output.chapters ?? []).map { $0.sChapter(mangaKey: mangaKey, multiLanguage: languages.count > 1) }
            : chapters
        return MangaUpdate(manga: updated, chapters: newChapters)
    }

    public func pages(_ chapter: SChapter) async throws -> [Page] {
        let (manga, input) = try await pageListInput(chapter)
        let pages = try await runtime.run { instance -> [Page] in
            try instance.pageList(manga: manga, chapter: input).enumerated().compactMap { index, page in
                page.appPage(index: index, takeImage: instance.takeImage)
            }
        }
        return pages.enumerated().map { Page(index: $0.offset, url: $0.element.url, imageURL: $0.element.imageURL) }
    }

    /// The manga and chapter as the source returned them. The app only keeps the keys, so after a
    /// relaunch the chapter list is fetched once more: some sources need a chapter's `url`.
    private func pageListInput(_ chapter: SChapter) async throws -> (AixManga, AixChapter) {
        let key = AixChapterKey(chapter.url)
        if cache.manga(key.manga) == nil, !key.manga.isEmpty {
            _ = try? await mangaUpdate(
                SManga(url: key.manga, title: ""),
                chapters: [],
                fetchDetails: false,
                fetchChapters: true
            )
        }
        var manga = cache.manga(key.manga) ?? AixManga(key: key.manga, title: "")
        let known = manga.chapters?.first { $0.key == key.chapter }
        manga.chapters = nil
        var input = known ?? AixChapter(key: key.chapter)
        if known == nil {
            input.title = chapter.name
            input.chapterNumber = chapter.chapterNumber >= 0 ? chapter.chapterNumber : nil
        }
        return (manga, input)
    }
}

/// A chapter's `SChapter.url`: its manga's key and its own, joined by a tab.
struct AixChapterKey: Hashable {
    let manga: String
    let chapter: String

    init(manga: String, chapter: String) {
        self.manga = manga
        self.chapter = chapter
    }

    init(_ url: String) {
        if let tab = url.firstIndex(of: "\t") {
            manga = String(url[..<tab])
            chapter = String(url[url.index(after: tab)...])
        } else {
            manga = ""
            chapter = url
        }
    }

    var url: String {
        "\(manga)\t\(chapter)"
    }
}

/// The last manga (with chapters) each key returned, in memory.
final class AixSourceCache: Sendable {
    private let entries = OSAllocatedUnfairLock<[String: AixManga]>(initialState: [:])

    func store(_ manga: AixManga, key: String) {
        entries.withLock { entries in
            var merged = manga
            if merged.chapters == nil {
                merged.chapters = entries[key]?.chapters
            }
            entries[key] = merged
        }
    }

    func manga(_ key: String) -> AixManga? {
        entries.withLock { $0[key] }
    }
}
