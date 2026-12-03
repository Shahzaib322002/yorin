import Foundation
import MangaCore
import SourceRuntime

/// A source that lives in a JavaScript extension. To the rest of the app it is an ordinary
/// `Source`; every call goes to the script through its `ExtensionContext`.
public struct JSSource: ConfigurableSource {
    public let id: Int64
    public let name: String
    public let lang: String
    public let baseURL: String
    public let supportsLatest: Bool
    public let preferenceDefinitions: [SourcePreference]
    /// The script unscrambles this source's images.
    let hasImageTransform: Bool
    /// Package of the extension this source comes from.
    public let pkg: String
    /// The extension's icon: the copy saved on install, else the repository's, else nil.
    public private(set) var iconURL: URL?

    let context: ExtensionContext
    let index: Int

    init(context: ExtensionContext, source: ExtensionContext.LoadedSource, pkg: String, iconURL: URL? = nil) {
        self.context = context
        index = source.index
        id = source.id
        name = source.info.name
        lang = source.info.lang
        baseURL = source.info.baseUrl
        supportsLatest = source.info.supportsLatest
        preferenceDefinitions = source.info.preferences.compactMap(\.model)
        hasImageTransform = source.info.hasImageTransform ?? false
        self.pkg = pkg
        self.iconURL = iconURL
    }

    /// Every source an extension context defines.
    public static func sources(in context: ExtensionContext, pkg: String, iconURL: URL? = nil) -> [JSSource] {
        context.sources.map { JSSource(context: context, source: $0, pkg: pkg, iconURL: iconURL) }
    }

    /// The same source with a different icon, after the icon was downloaded.
    func withIcon(_ url: URL?) -> JSSource {
        var copy = self
        copy.iconURL = url
        return copy
    }

    public var preferences: SourcePreferences {
        context.environment.preferences(for: id)
    }

    // MARK: Source

    public func popular(page: Int) async throws -> MangaPage {
        try await context.invoke("getPopularManga", source: index, arguments: [page], as: JSMangasPage.self).model
    }

    public func latest(page: Int) async throws -> MangaPage {
        guard supportsLatest else { throw SourceError.unsupported("Latest updates") }
        return try await context.invoke("getLatestUpdates", source: index, arguments: [page], as: JSMangasPage.self)
            .model
    }

    public func search(page: Int, query: String, filters: [Filter]) async throws -> MangaPage {
        try await context.invoke(
            "getSearchManga",
            source: index,
            arguments: [page, query, filters.map(JSFilter.init)],
            as: JSMangasPage.self
        ).model
    }

    /// Reads the filters synchronously from the script's description of itself would need a
    /// round trip; the browse screen uses `loadFilterList()` instead.
    public func filterList() -> [Filter] {
        []
    }

    /// The source's filters in their default state.
    public func loadFilterList() async throws -> [Filter] {
        try await context.invoke("getFilterList", source: index, arguments: [], as: [JSFilter].self).compactMap(\.model)
    }

    public func mangaUpdate(
        _ manga: SManga,
        chapters: [SChapter],
        fetchDetails: Bool,
        fetchChapters: Bool
    ) async throws -> MangaUpdate {
        let update = try await context.invoke(
            "getMangaUpdate",
            source: index,
            arguments: [JSManga(manga), chapters.map(JSChapter.init), fetchDetails, fetchChapters],
            as: JSMangaUpdate.self
        )
        return MangaUpdate(manga: update.manga.model, chapters: update.chapters.map(\.model))
    }

    public func pages(_ chapter: SChapter) async throws -> [Page] {
        try await context.invoke("getPageList", source: index, arguments: [JSChapter(chapter)], as: [JSPage].self)
            .map(\.model)
    }

    public func imageURL(_ page: Page) async throws -> String {
        try await context.invoke("getImageUrl", source: index, arguments: [JSPage(page)], as: String.self)
    }

    public func imageRequest(_ page: Page) async throws -> URLRequest {
        var page = page
        if page.imageURL == nil {
            page.imageURL = try await imageURL(page)
        }
        let spec = try await context.invoke(
            "getImageRequest",
            source: index,
            arguments: [JSPage(page)],
            as: JSImageRequest.self
        )
        guard let url = URL(string: spec.url) else { throw SourceError.invalidURL(spec.url) }
        var request = URLRequest(url: url)
        for (name, value) in spec.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    public func fetchImage(_ page: Page) async throws -> Data {
        let request = try await imageRequest(page)
        guard let url = request.url else { throw SourceError.invalidURL("") }
        let source = context.sources[index]
        let rule = await context.rateLimitRule(source: index, url: url)
        let limiter = rule.flatMap { source.rateLimiters.indices.contains($0) ? source.rateLimiters[$0] : nil }
        let cookies = await context.cookies(source: index, url: url).compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
        let response = try await source.client.send(request, fetch: .image, cookies: cookies, rateLimit: limiter)
        return try await transformImage(response.data, page: page)
    }

    /// Unscrambles an image when the extension says how: it is asked for tile moves given the
    /// image's size, and the app draws them. Images it leaves alone come back unchanged.
    public func transformImage(_ data: Data, page: Page) async throws -> Data {
        guard hasImageTransform, let size = ImageTools.size(of: data) else { return data }
        let transform = try await context.invoke(
            "getImageTransform",
            source: index,
            arguments: [JSPage(page), size.width, size.height],
            as: ImageTransform?.self
        )
        guard let transform else { return data }
        return try ImageTools.apply(transform, to: data)
    }
}

extension JSSource: InstalledSource {
    public var runtimeName: String {
        "JavaScript"
    }
}
