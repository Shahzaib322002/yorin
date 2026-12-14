import Foundation
import NovelCore

/// The answer of a book search: the merged books, and the catalogues that did not answer.
struct BookSearchResults: Sendable {
    var books: [CatalogBook]
    var failed: [String]
}

/// A Discover row of book metadata.
enum BookDiscoverRow: String, Sendable {
    case aniList, openLibrary
}

/// Makes the calls of `BookCatalogs`: Open Library, Google Books and AniList's light novels (through the tracker's
/// request builder, no login). Requests carry a generic User-Agent and nothing about the user. A catalogue that fails
/// is listed in `BookSearchResults.failed`, never fatal while another answered (Google Books often answers 429
/// without a key).
struct BookMetadataClient: Sendable {
    static let shared = BookMetadataClient()

    private static let limit = 20
    private static let maxResults = 40
    private static let discover = 24

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        return URLSession(configuration: config)
    }()

    enum Failure: LocalizedError {
        case http(host: String, code: Int)
        case unexpected(String)

        var errorDescription: String? {
            switch self {
            case let .http(host, code): "\(host) answered HTTP \(code)."
            case let .unexpected(host): "\(host) sent something unexpected."
            }
        }
    }

    private func json(_ request: URLRequest) async throws -> Any {
        var request = request
        request.setValue(BookCatalogs.userAgent, forHTTPHeaderField: "User-Agent")
        let host = request.url?.host ?? "The server"
        let (data, response) = try await Self.session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw Failure.http(host: host, code: http.statusCode)
        }
        guard let value = try? JSONSerialization.jsonObject(with: data) else { throw Failure.unexpected(host) }
        return value
    }

    private func get(_ url: String) async throws -> Any {
        guard let target = URL(string: url) else { throw Failure.unexpected(url) }
        var request = URLRequest(url: target)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await json(request)
    }

    private func aniList(_ query: String, _ variables: [String: Any]) async throws -> [CatalogBook] {
        let request = try AniListAPI.request(query, variables: variables, token: "")
        let answer = try await json(request) as? [String: Any]
        guard let data = answer?["data"] else { throw Failure.unexpected("AniList") }
        return AniListLightNovels.parse(data: data)
    }

    func search(_ query: String) async throws -> BookSearchResults {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return BookSearchResults(books: [], failed: []) }
        async let openLibrary = attempt {
            try await BookCatalogs.parseOpenLibrary(get(BookCatalogs.openLibrarySearchURL(text, limit: Self.limit)))
        }
        async let google = attempt {
            try await BookCatalogs.parseGoogleBooks(get(BookCatalogs.googleBooksURL(text, limit: Self.limit)))
        }
        async let aniList = attempt {
            try await self.aniList(AniListLightNovels.search, ["search": text, "perPage": Self.limit])
        }
        let answers = await [("Open Library", openLibrary), ("Google Books", google), ("AniList", aniList)]
        let failed = answers.filter { $0.1 == nil }.map(\.0)
        let lists = answers.compactMap(\.1)
        if lists.isEmpty {
            throw Failure.unexpected("No book catalogue")
        }
        return BookSearchResults(books: BookCatalogs.merge(lists, limit: Self.maxResults), failed: failed)
    }

    func discover(_ row: BookDiscoverRow) async throws -> [CatalogBook] {
        switch row {
        case .aniList:
            try await aniList(AniListLightNovels.trending, ["sort": ["TRENDING_DESC"], "perPage": Self.discover])
        case .openLibrary:
            try await BookCatalogs.parseOpenLibrary(get(BookCatalogs.openLibraryTrendingURL(limit: Self.discover)))
        }
    }

    private func attempt(_ work: () async throws -> [CatalogBook]) async -> [CatalogBook]? {
        try? await work()
    }
}
