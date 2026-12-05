import Foundation

/// What a Library server chip shows: the server's own titles for the Library section, paged like the server page.
public enum ServerLibrarySection: String, Sendable, Hashable, CaseIterable {
    /// Movies & TV with the All shelf: movies and shows.
    case moviesAndShows
    /// Movies & TV with the Movies shelf.
    case movies
    /// Movies & TV with the Shows shelf.
    case shows
    /// Anime: shows (series) from the server's anime libraries when it has any.
    case anime

    /// Jellyfin item types asked for (`IncludeItemTypes`).
    public var itemTypes: [String] {
        switch self {
        case .moviesAndShows: ["Movie", "Series"]
        case .movies: ["Movie"]
        case .shows, .anime: ["Series"]
        }
    }

    /// "movies and shows", "movies", "shows", "anime": the empty state's words.
    public var noun: String {
        switch self {
        case .moviesAndShows: "movies or shows"
        case .movies: "movies"
        case .shows: "shows"
        case .anime: "anime"
        }
    }
}

public enum ServerLibraryBrowse {
    /// A library looks like anime by its name ("Anime", "アニメ", "Animes").
    public static func isAnime(_ library: JellyfinLibrary) -> Bool {
        let name = library.name.lowercased()
        return name.contains("anime") || name.contains("アニメ")
    }

    /// The libraries to page through, in the server's order. Anime: its anime libraries, else every show library.
    /// Movies & TV: the libraries that hold that kind, leaving anime libraries out when there are others.
    public static func parents(_ libraries: [JellyfinLibrary], section: ServerLibrarySection) -> [String] {
        func holds(_ library: JellyfinLibrary, _ kinds: Set<String>) -> Bool {
            library.collectionType.map { kinds.contains($0) } ?? true
        }
        switch section {
        case .anime:
            let anime = libraries.filter(isAnime)
            if !anime.isEmpty {
                return anime.map(\.id)
            }
            return libraries.filter { holds($0, ["tvshows", "mixed"]) }.map(\.id)
        case .moviesAndShows, .movies, .shows:
            let kinds: Set<String> = switch section {
            case .movies: ["movies", "mixed", "homevideos"]
            case .shows: ["tvshows", "mixed"]
            default: ["movies", "tvshows", "mixed", "homevideos"]
            }
            let matching = libraries.filter { holds($0, kinds) }
            let notAnime = matching.filter { !isAnime($0) }
            return (notAnime.isEmpty ? matching : notAnime).map(\.id)
        }
    }

    /// Which section a Library page shows: Anime is anime; Movies & TV follows its shelf.
    public static func section(anime: Bool, shelf: String) -> ServerLibrarySection {
        if anime {
            return .anime
        }
        switch shelf {
        case "Movies": return .movies
        case "Shows": return .shows
        default: return .moviesAndShows
        }
    }
}

/// Pages through several libraries one after another: asks for the next page of the current library until it has
/// all of them, then moves to the next. Titles already shown (by URL) are skipped.
public struct ServerLibraryPager: Sendable, Hashable {
    public private(set) var parents: [String]
    public private(set) var cards: [JellyfinCard] = []
    private var index = 0
    private var loadedInParent = 0
    private var totalInParent = Int.max

    public init(parents: [String]) {
        self.parents = parents
    }

    /// Nothing more to load.
    public var isComplete: Bool {
        index >= parents.count
    }

    /// The next request: a library and how many of it were already asked for; nil when done.
    public var next: (parent: String, start: Int)? {
        guard !isComplete else { return nil }
        return (parents[index], loadedInParent)
    }

    /// A page arrived for the current library. An empty page or the last one moves on to the next library.
    public mutating func receive(_ page: [JellyfinCard], total: Int) {
        guard !isComplete else { return }
        loadedInParent += page.count
        totalInParent = total
        for card in page where !cards.contains(where: { $0.url == card.url }) {
            cards.append(card)
        }
        if page.isEmpty || loadedInParent >= totalInParent {
            index += 1
            loadedInParent = 0
            totalInParent = Int.max
        }
    }

    /// A request failed: stop paging (what was loaded stays).
    public mutating func stop() {
        index = parents.count
    }
}

extension JellyfinPaths {
    /// One page of a library with only these item types, by name.
    public static func items(user: String, parent: String, types: [String], start: Int) -> String {
        "/Users/\(user)/Items?ParentId=\(parent)&IncludeItemTypes=\(types.joined(separator: ","))&Recursive=true"
            + "&SortBy=SortName&SortOrder=Ascending&Fields=ProductionYear&StartIndex=\(start)&Limit=\(pageSize)"
    }
}
