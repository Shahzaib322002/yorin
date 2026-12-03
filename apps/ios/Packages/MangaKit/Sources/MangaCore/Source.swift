import Foundation

/// A catalogue of manga. Mirrors `Source` + `CatalogueSource` + the request side of `HttpSource`.
///
/// Method names follow the shape of upstream's `getPopularManga`, `getMangaDetails` and so on,
/// shortened, so that a ported source can be read side by side with its Kotlin original.
/// Every requirement is `async`, which keeps the door open for sources that run in a
/// JavaScript engine instead of being compiled in.
public protocol Source: Sendable {
    /// Unique, stable ID. Normally `SourceID.generate(name:lang:versionId:)`; some upstream
    /// sources hard-code it in `build.gradle.kts` instead.
    var id: Int64 { get }
    var name: String { get }
    /// ISO 639-1 code (`"en"`), a regional variant (`"pt-BR"`), or `"all"`.
    var lang: String { get }
    var supportsLatest: Bool { get }

    func popular(page: Int) async throws -> MangaPage
    func latest(page: Int) async throws -> MangaPage
    func search(page: Int, query: String, filters: [Filter]) async throws -> MangaPage
    /// Filters in their default state.
    func filterList() -> [Filter]

    /// Refreshes a manga's details, its chapters, or both. Mirrors lib 1.6's `getMangaUpdate`
    /// (`fetchMangaUpdate` in keiyoushi's `KeiSource`), which is what sources implement upstream,
    /// because some sites serve details and chapters on one page.
    ///
    /// Parts that were not asked for come back as passed in, unless the source gets them for free
    /// (MangaHere returns chapters even when only details were asked for, as upstream).
    /// Chapters are newest first.
    func mangaUpdate(
        _ manga: SManga,
        chapters: [SChapter],
        fetchDetails: Bool,
        fetchChapters: Bool
    ) async throws -> MangaUpdate
    func pages(_ chapter: SChapter) async throws -> [Page]

    /// Image URL for a page that only has a page URL. Mirrors `getImageUrl`.
    func imageURL(_ page: Page) async throws -> String
    /// Request that downloads a page's image, with whatever headers the site expects.
    func imageRequest(_ page: Page) async throws -> URLRequest
    /// Hook for sources that scramble their images. Default: returns `data` unchanged.
    func transformImage(_ data: Data, page: Page) async throws -> Data
    /// Downloads a page's image, ready to display: `imageRequest`, the download, then
    /// `transformImage`. Sources with their own HTTP client override it so cookies and rate
    /// limits apply to images too.
    func fetchImage(_ page: Page) async throws -> Data
}

public extension Source {
    /// Display name with the language, as upstream's `toString()`: `"MangaDex (EN)"`.
    var displayName: String {
        "\(name) (\(lang.uppercased()))"
    }

    /// Fills in the fields a listing leaves out.
    func details(_ manga: SManga) async throws -> SManga {
        let fetched = try await mangaUpdate(manga, chapters: [], fetchDetails: true, fetchChapters: false).manga
        var updated = manga.merging(fetched)
        updated.initialized = true
        return updated
    }

    /// Chapters, newest first.
    func chapters(_ manga: SManga) async throws -> [SChapter] {
        try await mangaUpdate(manga, chapters: [], fetchDetails: false, fetchChapters: true).chapters
    }

    func latest(page _: Int) async throws -> MangaPage {
        throw SourceError.unsupported("Latest updates")
    }

    func filterList() -> [Filter] {
        []
    }

    func imageURL(_ page: Page) async throws -> String {
        guard let imageURL = page.imageURL else { throw SourceError.missingImageURL(page: page.index) }
        return imageURL
    }

    func imageRequest(_ page: Page) async throws -> URLRequest {
        // Like the J2K reader, only ask the source to resolve the URL when the page lacks one.
        let string: String = if let known = page.imageURL {
            known
        } else {
            try await imageURL(page)
        }
        guard let url = URL(string: string) else { throw SourceError.invalidURL(string) }
        return URLRequest(url: url)
    }

    func transformImage(_ data: Data, page _: Page) async throws -> Data {
        data
    }

    func fetchImage(_ page: Page) async throws -> Data {
        let request = try await imageRequest(page)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw SourceError.imageDownload(status: http.statusCode, page: page.index)
        }
        return try await transformImage(data, page: page)
    }
}

/// Result of `Source.mangaUpdate`. Mirrors `SMangaUpdate`.
public struct MangaUpdate: Sendable, Hashable {
    public var manga: SManga
    public var chapters: [SChapter]

    public init(manga: SManga, chapters: [SChapter]) {
        self.manga = manga
        self.chapters = chapters
    }
}

/// Errors a source raises for reasons other than the network.
public enum SourceError: Error, Equatable, Sendable, LocalizedError {
    /// The source does not offer this operation.
    case unsupported(String)
    case invalidURL(String)
    case missingImageURL(page: Int)
    case imageDownload(status: Int, page: Int)
    /// The site's markup or JSON no longer matches what the parser expects.
    case parsing(String)

    public var errorDescription: String? {
        switch self {
        case let .unsupported(what): "\(what) is not supported by this source."
        case let .invalidURL(string): "Invalid URL: \(string)"
        case let .missingImageURL(page): "Page \(page + 1) has no image URL."
        case let .imageDownload(status, page): "Page \(page + 1) could not be downloaded (HTTP \(status))."
        case let .parsing(detail): "Could not read the site's response: \(detail)"
        }
    }
}
