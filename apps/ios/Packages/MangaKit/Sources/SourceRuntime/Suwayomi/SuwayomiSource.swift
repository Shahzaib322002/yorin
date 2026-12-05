import Foundation
import MangaCore

/// One source installed on a Suwayomi server, as a normal Yorin manga source: browsing, details, chapters and pages
/// all go to the user's server, which runs the Android extension. `SManga.url` is the server's manga id and
/// `SChapter.url` its chapter id (both as text), so library titles and read chapters key on them.
public struct SuwayomiSource: InstalledSource {
    public let serverID: Int64
    public let serverName: String
    public let info: SuwayomiSourceInfo
    public let client: SuwayomiClient

    public init(serverID: Int64, serverName: String, info: SuwayomiSourceInfo, client: SuwayomiClient) {
        self.serverID = serverID
        self.serverName = serverName
        self.info = info
        self.client = client
    }

    public var id: Int64 {
        SuwayomiRules.sourceID(serverID: serverID, remoteSourceID: info.id)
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
        client.base
    }

    public var iconURL: URL? {
        SuwayomiRules.absolute(info.iconURL, base: client.base).flatMap(URL.init(string:))
    }

    public var preferences: SourcePreferences {
        SourcePreferences(sourceID: id, defaults: .standard)
    }

    public var isNSFW: Bool {
        info.isNSFW
    }

    public var runtimeName: String {
        "Suwayomi"
    }

    /// Source settings and filters live on the server (its web UI); none are offered here.
    public var preferenceDefinitions: [SourcePreference] {
        []
    }

    public func loadFilterList() async throws -> [Filter] {
        []
    }

    public func popular(page: Int) async throws -> MangaPage {
        try await client.browse(source: info.id, type: .popular, page: page)
    }

    public func latest(page: Int) async throws -> MangaPage {
        try await client.browse(source: info.id, type: .latest, page: page)
    }

    public func search(page: Int, query: String, filters _: [Filter]) async throws -> MangaPage {
        try await client.browse(source: info.id, type: .search, page: page, query: query)
    }

    public func mangaUpdate(
        _ manga: SManga,
        chapters: [SChapter],
        fetchDetails: Bool,
        fetchChapters: Bool
    ) async throws -> MangaUpdate {
        guard let mangaID = Int(manga.url) else { throw SourceError.parsing("Not a Suwayomi manga id: \(manga.url)") }
        var details = manga
        var list = chapters
        if fetchDetails {
            details = manga.merging(try await client.manga(id: mangaID))
            details.initialized = true
        }
        if fetchChapters {
            list = try await client.chapters(mangaID: mangaID)
        }
        return MangaUpdate(manga: details, chapters: list)
    }

    public func pages(_ chapter: SChapter) async throws -> [Page] {
        guard let chapterID = Int(chapter.url) else {
            throw SourceError.parsing("Not a Suwayomi chapter id: \(chapter.url)")
        }
        return try await client.pages(chapterID: chapterID).enumerated().map { index, url in
            Page(index: index, url: url, imageURL: url)
        }
    }

    /// Page images come from the server, with its Basic auth header when it has one.
    public func imageRequest(_ page: Page) async throws -> URLRequest {
        guard let string = page.imageURL, let url = URL(string: string) else {
            throw SourceError.missingImageURL(page: page.index)
        }
        var request = URLRequest(url: url)
        for (name, value) in client.headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    public func fetchImage(_ page: Page) async throws -> Data {
        let (status, data) = try await client.transport.send(imageRequest(page))
        guard (200 ..< 300).contains(status) else { throw SourceError.imageDownload(status: status, page: page.index) }
        return data
    }
}
