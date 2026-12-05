import Foundation

/// What kind of personal server a library source is: its icon on the Library strip and the poster badge.
public enum LibraryServerKind: String, Sendable, Codable, Hashable, CaseIterable {
    case jellyfin
    case emby
    case webdav
    case smb

    public init(_ kind: JellyfinServerKind) {
        switch kind {
        case .jellyfin: self = .jellyfin
        case .emby: self = .emby
        }
    }

    public init(_ kind: ShareKind) {
        switch kind {
        case .webdav: self = .webdav
        case .smb: self = .smb
        }
    }

    public var name: String {
        switch self {
        case .jellyfin: "Jellyfin"
        case .emby: "Emby"
        case .webdav: "WebDAV"
        case .smb: "SMB"
        }
    }

    /// A shared folder rather than a media server (opens its folder view, has no counts).
    public var isShare: Bool {
        self == .webdav || self == .smb
    }
}

/// One server or share as Library sees it.
public struct LibraryServer: Sendable, Hashable, Identifiable {
    public var sourceID: Int64
    public var kind: LibraryServerKind
    public var name: String

    public var id: Int64 {
        sourceID
    }

    public init(sourceID: Int64, kind: LibraryServerKind, name: String) {
        self.sourceID = sourceID
        self.kind = kind
        self.name = name
    }
}

/// A server's line on the Library strip.
public enum LibraryServerStatus: Sendable, Hashable {
    /// Counts are nil when the server didn't tell them (or it is a share).
    case signedIn(movies: Int?, shows: Int?)
    case signedOut
    /// The last request to it failed.
    case unreachable

    /// "Signed in · 1,240 movies · 86 shows", "Signed in", "Signed out — sign in again", "Can't reach".
    public func text(locale: Locale = .current) -> String {
        switch self {
        case let .signedIn(movies, shows):
            var parts = ["Signed in"]
            if let movies, movies > 0 {
                parts.append(Self.count(movies, "movie", "movies", locale))
            }
            if let shows, shows > 0 {
                parts.append(Self.count(shows, "show", "shows", locale))
            }
            return parts.joined(separator: " · ")
        case .signedOut:
            return "Signed out — sign in again"
        case .unreachable:
            return "Can't reach"
        }
    }

    /// Shown in a warning colour.
    public var isProblem: Bool {
        !isSignedIn
    }

    public var isSignedIn: Bool {
        if case .signedIn = self {
            return true
        }
        return false
    }

    /// The status from what the app knows: signed out wins, then a failed last request, then the counts.
    public static func resolve(
        signedIn: Bool,
        lastRequestFailed: Bool,
        counts: JellyfinCounts?
    ) -> LibraryServerStatus {
        guard signedIn else { return .signedOut }
        if lastRequestFailed {
            return .unreachable
        }
        return .signedIn(movies: counts?.movies, shows: counts?.shows)
    }

    private static func count(_ n: Int, _ one: String, _ many: String, _ locale: Locale) -> String {
        "\(n.formatted(.number.locale(locale))) \(n == 1 ? one : many)"
    }
}

/// Library's Source filter: everything, everything not from a server ("Sources & add-ons"), or one server.
public enum LibrarySourceFilter: Sendable, Hashable {
    case all
    case addons
    case server(Int64)

    /// Stored in preferences: "all", "addons", "server:<sourceID>".
    public var rawValue: String {
        switch self {
        case .all: "all"
        case .addons: "addons"
        case let .server(id): "server:\(id)"
        }
    }

    public init(rawValue: String) {
        if rawValue == "addons" {
            self = .addons
        } else if rawValue.hasPrefix("server:"), let id = Int64(rawValue.dropFirst("server:".count)) {
            self = .server(id)
        } else {
            self = .all
        }
    }

    /// A stored filter naming a server that is gone (or with no servers left) falls back to All.
    public func resolved(servers: [LibraryServer]) -> LibrarySourceFilter {
        switch self {
        case .all: .all
        case .addons: servers.isEmpty ? .all : .addons
        case let .server(id): servers.contains { $0.sourceID == id } ? self : .all
        }
    }

    public func includes(sourceID: Int64, servers: Set<Int64>) -> Bool {
        switch self {
        case .all: true
        case .addons: !servers.contains(sourceID)
        case let .server(id): sourceID == id
        }
    }

    /// The chips in order: All, Sources & add-ons, then each server by name. Empty without servers (no filter shown).
    public static func options(servers: [LibraryServer]) -> [(filter: LibrarySourceFilter, title: String)] {
        guard !servers.isEmpty else { return [] }
        return [(.all, "All"), (.addons, "Sources & add-ons")] + servers.map { (.server($0.sourceID), $0.name) }
    }
}

public enum LibraryServers {
    /// The titles the filter keeps, in their order.
    public static func filter<T>(
        _ items: [T],
        _ filter: LibrarySourceFilter,
        servers: [LibraryServer],
        sourceID: (T) -> Int64
    ) -> [T] {
        let resolved = filter.resolved(servers: servers)
        guard resolved != .all else { return items }
        let ids = Set(servers.map(\.sourceID))
        return items.filter { resolved.includes(sourceID: sourceID($0), servers: ids) }
    }

    /// The server whose own library a chip shows instead of the saved titles: a Jellyfin or Emby server picked in the
    /// Source filter. Shared folders (no movie or show catalogue) keep showing the titles saved from them.
    public static func libraryServer(_ filter: LibrarySourceFilter, servers: [LibraryServer]) -> LibraryServer? {
        guard case let .server(id) = filter.resolved(servers: servers) else { return nil }
        return servers.first { $0.sourceID == id && !$0.kind.isShare }
    }

    /// The poster badge for a title: the kind of the server it comes from, nil for sources and add-ons.
    public static func badge(sourceID: Int64, servers: [LibraryServer]) -> LibraryServerKind? {
        servers.first { $0.sourceID == sourceID }?.kind
    }
}

/// `GET /Items/Counts?UserId=…`: how many movies and shows a server account can see (one cheap call).
public struct JellyfinCounts: Sendable, Hashable {
    public var movies: Int
    public var shows: Int

    public init(movies: Int, shows: Int) {
        self.movies = movies
        self.shows = shows
    }

    public init?(json: Any) {
        guard let object = json as? [String: Any] else { return nil }
        let movies = JellyfinJSON.int(object, "MovieCount")
        let shows = JellyfinJSON.int(object, "SeriesCount")
        guard movies != nil || shows != nil else { return nil }
        self.movies = Int(movies ?? 0)
        self.shows = Int(shows ?? 0)
    }
}

extension JellyfinPaths {
    public static func counts(user: String) -> String {
        "/Items/Counts?UserId=\(user)"
    }
}
