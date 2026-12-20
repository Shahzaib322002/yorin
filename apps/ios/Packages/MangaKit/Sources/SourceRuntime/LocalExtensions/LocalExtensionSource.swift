import Foundation
import MangaCore

/// A source of a Mihon extension that runs on this device (docs/ios-on-device-extensions.md), as a normal Yorin
/// manga source: every call goes to the extension host in the app's Java VM. Ids are Mihon's, so library entries
/// and backups match Android's.
public struct LocalExtensionSource: InstalledSource {
    public let info: LocalSourceInfo
    public let host: any LocalExtensionHost

    /// The extension's icon from its repository's index.
    public let iconURL: URL?

    public init(info: LocalSourceInfo, host: any LocalExtensionHost, iconURL: URL? = nil) {
        self.info = info
        self.host = host
        self.iconURL = iconURL
    }

    public var id: Int64 {
        Int64(info.id) ?? 0
    }

    public var name: String {
        info.name
    }

    public var lang: String {
        info.lang
    }

    public var supportsLatest: Bool {
        info.supportsLatest
    }

    public var baseURL: String {
        var base = info.baseUrl ?? ""
        while base.hasSuffix("/") {
            base.removeLast()
        }
        return base
    }

    public var preferences: SourcePreferences {
        SourcePreferences(sourceID: id, defaults: .standard)
    }

    public var runtimeName: String {
        "Mihon on this iPhone"
    }

    /// Empty: a Mihon source builds its settings screen when it is opened, so the app reads it with
    /// `loadPreferences()` (LocalSourcePreferences.swift) and shows it in LocalSourceSettingsView.
    public var preferenceDefinitions: [SourcePreference] {
        []
    }

    public func loadFilterList() async throws -> [Filter] {
        let data = try await host.call("filters", json: Self.json(["source": info.id]))
        return try LocalExtensionFilters.decode(data)
    }

    public func popular(page: Int) async throws -> MangaPage {
        try await mangas("popular", ["source": info.id, "page": page])
    }

    public func latest(page: Int) async throws -> MangaPage {
        try await mangas("latest", ["source": info.id, "page": page])
    }

    public func search(page: Int, query: String, filters: [Filter]) async throws -> MangaPage {
        var args: [String: Any] = ["source": info.id, "page": page, "query": query]
        if !filters.isEmpty {
            args["filters"] = LocalExtensionFilters.encode(filters)
        }
        return try await mangas("search", args)
    }

    public func mangaUpdate(
        _ manga: SManga,
        chapters: [SChapter],
        fetchDetails: Bool,
        fetchChapters: Bool
    ) async throws -> MangaUpdate {
        var details = manga
        var list = chapters
        let object = LocalMangaJSON(manga).object
        if fetchDetails {
            let data = try await host.call("details", json: Self.json(["source": info.id, "manga": object]))
            details = try manga.merging(JSONDecoder().decode(LocalMangaJSON.self, from: data).manga(fallback: manga))
            details.initialized = true
        }
        if fetchChapters {
            let data = try await host.call("chapters", json: Self.json(["source": info.id, "manga": object]))
            list = try JSONDecoder().decode([LocalChapterJSON].self, from: data).map(\.chapter)
        }
        return MangaUpdate(manga: details, chapters: list)
    }

    public func pages(_ chapter: SChapter) async throws -> [Page] {
        let data = try await host.call(
            "pages", json: Self.json(["source": info.id, "chapter": LocalChapterJSON.object(chapter)])
        )
        return try JSONDecoder().decode([LocalPageJSON].self, from: data).map {
            Page(index: $0.index, url: $0.url ?? "", imageURL: $0.imageUrl)
        }
    }

    /// A page without an image address stays without one: the host resolves it (the extension's `imageUrlParse`) in
    /// `fetchImage`, so the reader's "resolve first" step must not take the page address for the image.
    public func imageURL(_ page: Page) async throws -> String {
        page.imageURL ?? ""
    }

    /// A cover as Mihon loads it: a plain GET through the extension's client (its headers, cookies and
    /// interceptors), by the host's `cover` method. Not the page path, which may read a page's own address.
    public func fetchCover(_ url: URL) async throws -> Data {
        let data = try await host.call("cover", json: Self.json(["source": info.id, "url": url.absoluteString]))
        let image = try JSONDecoder().decode(LocalImageJSON.self, from: data)
        guard let bytes = Data(base64Encoded: image.data) else {
            throw SourceError.imageDownload(status: 0, page: 0)
        }
        return bytes
    }

    /// Images through the extension's own client: its headers, cookies and interceptors (descrambling, rate limits).
    public func fetchImage(_ page: Page) async throws -> Data {
        var object: [String: Any] = ["index": page.index, "url": page.url]
        if let imageURL = page.imageURL, !imageURL.isEmpty {
            object["imageUrl"] = imageURL
        }
        let data = try await host.call("image", json: Self.json(["source": info.id, "page": object]))
        let image = try JSONDecoder().decode(LocalImageJSON.self, from: data)
        guard let bytes = Data(base64Encoded: image.data) else {
            throw SourceError.imageDownload(status: 0, page: page.index)
        }
        return bytes
    }

    private func mangas(_ method: String, _ args: [String: Any]) async throws -> MangaPage {
        let data = try await host.call(method, json: Self.json(args))
        let page = try JSONDecoder().decode(LocalMangasPageJSON.self, from: data)
        return MangaPage(mangas: page.mangas.map { $0.manga() }, hasNextPage: page.hasNextPage)
    }

    static func json(_ args: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: args)
    }
}
