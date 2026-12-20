import Foundation
import MangaCore

/// A Suwayomi-Server's GraphQL API (`POST <base>/api/graphql`), the calls Yorin needs: who the server is, its
/// installed sources, browse and search, manga details, chapters, page images and its extensions. Every request
/// carries the Basic auth header when the server has an account (`AUTH_MODE=basic_auth`).
///
/// Field and argument names follow Suwayomi-Server's GraphQL schema (see `SuwayomiQueries` for the files they were
/// checked against).
public struct SuwayomiClient: Sendable {
    public let base: String
    public let headers: [String: String]
    public let transport: any SuwayomiTransport

    public init(base: String, user: String, password: String, transport: any SuwayomiTransport) {
        self.base = base
        headers = SuwayomiRules.headers(user: user, password: password)
        self.transport = transport
    }

    public var graphQLURL: String {
        base + "/api/graphql"
    }

    /// The server's name and version (also what Test connection shows).
    public func about() async throws -> SuwayomiAbout {
        try SuwayomiParse.about(await run(SuwayomiQueries.about))
    }

    /// Installed sources, without the Local source, sorted by name then language.
    public func sources() async throws -> [SuwayomiSourceInfo] {
        try SuwayomiParse.sources(await run(SuwayomiQueries.sources))
    }

    public func browse(source: String, type: SuwayomiBrowseType, page: Int, query: String? = nil) async throws
        -> MangaPage {
        var variables: [String: Any] = ["source": source, "type": type.rawValue, "page": page]
        if let query {
            variables["query"] = query
        }
        return try SuwayomiParse.browse(await run(SuwayomiQueries.browse, variables), base: base)
    }

    /// The manga's details, refreshed from the source by the server.
    public func manga(id: Int) async throws -> SManga {
        try SuwayomiParse.manga(await run(SuwayomiQueries.manga, ["id": id]), base: base)
    }

    /// The chapter list, refreshed from the source by the server; newest first.
    public func chapters(mangaID: Int) async throws -> [SChapter] {
        try SuwayomiParse.chapters(await run(SuwayomiQueries.chapters, ["mangaId": mangaID]))
    }

    /// Absolute image URLs of a chapter's pages, in order.
    public func pages(chapterID: Int) async throws -> [String] {
        try SuwayomiParse.pages(await run(SuwayomiQueries.pages, ["chapterId": chapterID]), base: base)
    }

    /// The server's extension list; `refresh` asks the server to re-read its extension repositories first.
    public func extensions(refresh: Bool) async throws -> [SuwayomiExtension] {
        if refresh {
            return try SuwayomiParse.extensions(await run(SuwayomiQueries.fetchExtensions), base: base)
        }
        return try SuwayomiParse.extensions(await run(SuwayomiQueries.extensions), base: base)
    }

    /// Installs, updates or uninstalls an extension on the server.
    public func setExtension(_ pkgName: String, _ action: SuwayomiExtensionAction) async throws {
        _ = try await run(SuwayomiQueries.updateExtension, ["id": pkgName, action.rawValue: true])
    }

    /// The extension repositories (Mihon repository links) the server reads.
    public func extensionRepos() async throws -> [String] {
        SuwayomiParse.extensionRepos(try await run(SuwayomiQueries.extensionRepos))
    }

    /// Adds a repository link (kept once) and returns the server's list. Ask for `extensions(refresh: true)` after.
    @discardableResult
    public func addExtensionRepo(_ url: String) async throws -> [String] {
        var repos = try await extensionRepos()
        let link = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !repos.contains(link) { repos.append(link) }
        return SuwayomiParse.extensionRepos(try await run(SuwayomiQueries.setExtensionRepos, ["repos": repos]))
    }

    /// One GraphQL call; returns `data`. HTTP 401 means wrong or missing credentials; `errors` become their message.
    func run(_ query: String, _ variables: [String: Any] = [:]) async throws -> [String: Any] {
        guard let url = URL(string: graphQLURL) else { throw SuwayomiError.invalidAddress }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
        let (status, body) = try await transport.send(request)
        return try SuwayomiParse.response(status: status, body: body)
    }
}

public enum SuwayomiBrowseType: String, Sendable {
    case popular = "POPULAR"
    case latest = "LATEST"
    case search = "SEARCH"
}

public enum SuwayomiExtensionAction: String, Sendable {
    case install
    case update
    case uninstall
}

public struct SuwayomiAbout: Sendable, Hashable {
    public var name: String
    public var version: String
}

/// An installed source on the server. Stored with the server record so its titles keep a source offline.
public struct SuwayomiSourceInfo: Sendable, Hashable, Codable {
    /// The source's id on the server (a Tachiyomi source id, as text).
    public var id: String
    public var name: String
    public var lang: String
    public var displayName: String
    /// Server path of the icon (`/api/v1/extension/icon/…`).
    public var iconURL: String?
    public var isNSFW: Bool
    public var supportsLatest: Bool

    public init(
        id: String,
        name: String,
        lang: String,
        displayName: String,
        iconURL: String?,
        isNSFW: Bool,
        supportsLatest: Bool
    ) {
        self.id = id
        self.name = name
        self.lang = lang
        self.displayName = displayName
        self.iconURL = iconURL
        self.isNSFW = isNSFW
        self.supportsLatest = supportsLatest
    }
}

public struct SuwayomiExtension: Sendable, Hashable, Identifiable {
    public var pkgName: String
    public var name: String
    public var lang: String
    public var versionName: String
    public var iconURL: String?
    public var isInstalled: Bool
    public var hasUpdate: Bool
    public var isObsolete: Bool
    public var isNSFW: Bool

    public var id: String {
        pkgName
    }
}

public enum SuwayomiError: Error, Equatable, LocalizedError {
    case invalidAddress
    case unauthorized
    case notSuwayomi(status: Int)
    case server(String)
    case removed

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: "That doesn't look like a server address."
        case .unauthorized: "Wrong username or password (or the server needs them)."
        case let .notSuwayomi(status): "No Suwayomi server answered at this address (HTTP \(status))."
        case let .server(message): "The Suwayomi server said: \(message)"
        case .removed: "This Suwayomi server was removed. Add it again in Sources › Your servers & folders."
        }
    }
}
