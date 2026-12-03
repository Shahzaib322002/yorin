import Foundation

/// One AniList entry as the season walk sees it. `edges` is nil while the entry's relations are unknown (a leaf of
/// a nested response), empty when AniList says it has none.
public struct AnimeFranchiseNode: Codable, Hashable, Sendable {
    public struct Edge: Codable, Hashable, Sendable {
        public var relation: String
        public var target: Int64
    }

    public var id: Int64
    public var malID: Int64?
    public var type: String?
    public var format: String?
    public var status: String?
    public var episodes: Int?
    public var year: Int?
    public var startYear: Int?
    public var startMonth: Int?
    public var startDay: Int?
    public var romaji: String?
    public var english: String?
    public var synonyms: [String] = []
    public var cover: String?
    public var edges: [Edge]?

    public var title: String {
        romaji ?? english ?? "#\(id)"
    }
}

/// The franchise graph built up over the walk's rounds (docs/anime-seasons.md, section 1).
public struct AnimeFranchiseGraph: Sendable {
    public static let maxHops = 12
    public static let maxRounds = 6

    public private(set) var nodes: [Int64: AnimeFranchiseNode] = [:]

    public init() {}

    /// The GraphQL query: the asked entries with their relations two levels deep (AniList returns a third level
    /// empty, so it isn't asked for).
    public static let query = """
    query ($ids: [Int]) {
      Page(perPage: 50) {
        media(id_in: $ids, type: ANIME) {
          ...F
          relations { edges { relationType(version: 2) node { ...F
            relations { edges { relationType(version: 2) node { ...F } } }
          } } }
        }
      }
    }
    fragment F on Media { id idMal type format status episodes seasonYear startDate { year month day } \
    title { romaji english } synonyms coverImage { large } }
    """

    /// The request body for one round.
    public static func body(ids: [Int64]) -> Data {
        let payload: [String: Any] = ["query": query, "variables": ["ids": ids.map { Int($0) }]]
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }

    /// Adds one round's response. False when it isn't a usable answer (GraphQL errors, no `Page`).
    @discardableResult
    public mutating func merge(response data: Data) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = (root["data"] as? [String: Any])?["Page"] as? [String: Any],
              let media = page["media"] as? [Any] else { return false }
        for case let item as [String: Any] in media {
            visit(item)
        }
        return true
    }

    private mutating func visit(_ item: [String: Any]) {
        guard let id = Self.int64(item["id"]) else { return }
        let relations = item["relations"] as? [String: Any]
        let edgeItems = (relations?["edges"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        if relations != nil {
            if nodes[id]?.edges == nil {
                var node = Self.node(item, id: id)
                node.edges = edgeItems.compactMap { edge in
                    guard let target = (edge["node"] as? [String: Any]).flatMap({ Self.int64($0["id"]) })
                    else { return nil }
                    return AnimeFranchiseNode.Edge(
                        relation: edge["relationType"] as? String ?? "OTHER",
                        target: target
                    )
                }
                nodes[id] = node
            }
            for edge in edgeItems {
                if let child = edge["node"] as? [String: Any] {
                    visit(child)
                }
            }
        } else if nodes[id] == nil {
            nodes[id] = Self.node(item, id: id)
        }
    }

    private static func node(_ item: [String: Any], id: Int64) -> AnimeFranchiseNode {
        let title = item["title"] as? [String: Any] ?? [:]
        let start = item["startDate"] as? [String: Any] ?? [:]
        return AnimeFranchiseNode(
            id: id,
            malID: int64(item["idMal"]),
            type: text(item["type"]),
            format: text(item["format"]),
            status: text(item["status"]),
            episodes: int(item["episodes"]),
            year: int(item["seasonYear"]),
            startYear: int(start["year"]),
            startMonth: int(start["month"]),
            startDay: int(start["day"]),
            romaji: text(title["romaji"]),
            english: text(title["english"]),
            synonyms: (item["synonyms"] as? [Any] ?? []).compactMap(text),
            cover: text((item["coverImage"] as? [String: Any])?["large"]),
            edges: nil
        )
    }

    /// Every entry reachable from `current` over PREQUEL/SEQUEL edges (both ways, anime only, `maxHops` at most),
    /// with its signed position (+1 per sequel step, −1 per prequel step).
    public func walk(from current: Int64, maxHops: Int = maxHops) -> [Int64: Int] {
        guard nodes[current] != nil else { return [:] }
        var position: [Int64: Int] = [current: 0]
        var hops: [Int64: Int] = [current: 0]
        var queue = [current]
        var index = 0
        while index < queue.count {
            let id = queue[index]
            index += 1
            guard let edges = nodes[id]?.edges, let hop = hops[id], hop < maxHops else { continue }
            for edge in edges {
                let step: Int
                switch edge.relation {
                case "SEQUEL": step = 1
                case "PREQUEL": step = -1
                default: continue
                }
                guard hops[edge.target] == nil, let target = nodes[edge.target],
                      target.type == nil || target.type == "ANIME" else { continue }
                hops[edge.target] = hop + 1
                position[edge.target] = (position[id] ?? 0) + step
                queue.append(edge.target)
            }
        }
        return position
    }

    /// The ids the next round asks for: reached entries whose relations are still unknown.
    public func frontier(from current: Int64) -> [Int64] {
        guard let node = nodes[current] else { return [current] }
        if node.edges == nil {
            return [current]
        }
        return walk(from: current).keys.filter { nodes[$0]?.edges == nil }.sorted()
    }

    static func int64(_ value: Any?) -> Int64? {
        int(value).map(Int64.init)
    }

    static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let text as String: Int(text)
        default: nil
        }
    }

    static func text(_ value: Any?) -> String? {
        guard let value = value as? String, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }
}

/// One chip of the season row.
public struct AnimeSeason: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case main, movie, special, ova, ona
    }

    public var id: Int64
    public var malID: Int64?
    public var kind: Kind
    /// "S1", "S3 P2", "Movie 2".
    public var label: String
    /// The season number (main seasons only).
    public var number: Int?
    /// The part, 2 or more, when this continues the previous main season.
    public var part: Int?
    public var format: String?
    public var title: String
    public var englishTitle: String?
    public var synonyms: [String]
    public var episodes: Int?
    public var year: Int?
    public var cover: String?

    public var isMain: Bool {
        kind == .main
    }

    /// Every title to search a source with, romaji first.
    public var searchTitles: [String] {
        var seen = Set<String>()
        return ([title, englishTitle].compactMap(\.self) + synonyms).filter { seen.insert($0.lowercased()).inserted }
    }
}

/// A franchise's season row: main seasons in order, then the extras.
public struct AnimeSeasonList: Codable, Hashable, Sendable {
    public var seasons: [AnimeSeason]
    public var extras: [AnimeSeason]

    public init(seasons: [AnimeSeason], extras: [AnimeSeason]) {
        self.seasons = seasons
        self.extras = extras
    }

    public var all: [AnimeSeason] {
        seasons + extras
    }

    public var memberIDs: [Int64] {
        all.map(\.id)
    }

    /// The smallest AniList id among the main seasons: the franchise's key in the library.
    public var key: Int64? {
        (seasons.isEmpty ? extras : seasons).map(\.id).min()
    }

    public func season(_ id: Int64) -> AnimeSeason? {
        all.first { $0.id == id }
    }

    /// Whether the page shows the row for `current`: two main seasons, or one plus extras when an extra is open.
    public func isShown(current: Int64) -> Bool {
        guard season(current) != nil else { return false }
        if seasons.count >= 2 {
            return true
        }
        return !seasons.isEmpty && extras.contains { $0.id == current }
    }

    /// "Season 2 of 3", "Season 3 of 4 · Part 2"; nil for extras.
    public func headerText(for id: Int64) -> String? {
        guard let season = seasons.first(where: { $0.id == id }), let number = season.number else { return nil }
        let total = seasons.compactMap(\.number).max() ?? number
        let text = "Season \(number) of \(total)"
        return season.part.map { "\(text) · Part \($0)" } ?? text
    }

    /// The summed AniList episode counts of the main seasons before `id`; nil when one is unknown or `id` isn't a
    /// main season.
    public func priorEpisodes(before id: Int64) -> Int? {
        guard let index = seasons.firstIndex(where: { $0.id == id }) else { return nil }
        var total = 0
        for season in seasons[..<index] {
            guard let count = season.episodes else { return nil }
            total += count
        }
        return total
    }
}

/// Builds the season row from the walk (docs/anime-seasons.md, section 2).
public enum AnimeSeasons {
    static let mainFormats: Set<String> = ["TV", "TV_SHORT", "ONA"]
    static let extraFormats: [String: AnimeSeason.Kind] = [
        "MOVIE": .movie, "SPECIAL": .special, "OVA": .ova, "ONA": .ona,
    ]

    public static func build(_ graph: AnimeFranchiseGraph, current: Int64) -> AnimeSeasonList {
        var seasons: [AnimeSeason] = []
        var extras: [(AnimeFranchiseNode, AnimeSeason.Kind)] = []
        var last = 0
        for node in ordered(graph, current: current) {
            let format = node.format ?? "TV"
            let shortONA = format == "ONA" && (node.episodes.map { (1 ... 3).contains($0) } ?? false)
            if mainFormats.contains(format), !shortONA {
                let parsed = parse(node.english).merged(with: parse(node.romaji))
                var number = last + 1
                var part: Int?
                if let explicit = parsed.season, explicit > last {
                    number = explicit
                }
                if let piece = parsed.part, piece >= 2, last > 0, parsed.season == nil || parsed.season == last {
                    number = last
                    part = piece
                }
                last = number
                let label = part.map { "S\(number) P\($0)" } ?? "S\(number)"
                seasons.append(season(node, kind: .main, label: label, number: number, part: part))
            } else if let kind = extraFormats[format] {
                extras.append((node, kind))
            }
        }
        return AnimeSeasonList(seasons: seasons, extras: labelled(extras))
    }

    /// The walk's released entries by start date, then position in the chain, then id.
    private static func ordered(_ graph: AnimeFranchiseGraph, current: Int64) -> [AnimeFranchiseNode] {
        let positions = graph.walk(from: current)
        return positions.keys.compactMap { graph.nodes[$0] }
            .filter { $0.status != "NOT_YET_RELEASED" && $0.format != "MUSIC" }
            .sorted { lhs, rhs in
                let left = dateKey(lhs)
                let right = dateKey(rhs)
                if left != right {
                    return left.lexicographicallyPrecedes(right)
                }
                let leftPosition = positions[lhs.id] ?? 0
                let rightPosition = positions[rhs.id] ?? 0
                if leftPosition != rightPosition {
                    return leftPosition < rightPosition
                }
                return lhs.id < rhs.id
            }
    }

    /// "Movie", or "Movie 1", "Movie 2" when the kind has more than one.
    private static func labelled(_ extras: [(AnimeFranchiseNode, AnimeSeason.Kind)]) -> [AnimeSeason] {
        let counts = Dictionary(grouping: extras.map(\.1), by: \.self).mapValues(\.count)
        var seen: [AnimeSeason.Kind: Int] = [:]
        return extras.map { node, kind in
            seen[kind, default: 0] += 1
            let name = switch kind {
            case .movie: "Movie"
            case .special: "Special"
            case .ova: "OVA"
            case .ona: "ONA"
            case .main: "Season"
            }
            let label = (counts[kind] ?? 0) > 1 ? "\(name) \(seen[kind] ?? 1)" : name
            return season(node, kind: kind, label: label, number: nil, part: nil)
        }
    }

    private static func season(
        _ node: AnimeFranchiseNode,
        kind: AnimeSeason.Kind,
        label: String,
        number: Int?,
        part: Int?
    ) -> AnimeSeason {
        AnimeSeason(
            id: node.id,
            malID: node.malID,
            kind: kind,
            label: label,
            number: number,
            part: part,
            format: node.format,
            title: node.title,
            englishTitle: node.english == node.romaji ? nil : node.english,
            synonyms: node.synonyms,
            episodes: node.episodes,
            year: node.year ?? node.startYear,
            cover: node.cover
        )
    }

    /// Missing parts sort after known ones.
    private static func dateKey(_ node: AnimeFranchiseNode) -> [Int] {
        [node.startYear ?? 99999, node.startMonth ?? 99, node.startDay ?? 99]
    }

    // MARK: Titles

    public struct TitleNumbers: Equatable, Sendable {
        public var season: Int?
        public var part: Int?

        func merged(with other: TitleNumbers) -> TitleNumbers {
            TitleNumbers(season: season ?? other.season, part: part ?? other.part)
        }
    }

    private static let ordinals = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
        "ninth": 9, "tenth": 10,
    ]

    private static let romans = ["i": 1, "ii": 2, "iii": 3, "iv": 4]

    /// The season and part a title states: "Season 3", "2nd Season", "Third Season"; "Part 2", "2nd Cour",
    /// "Cour 2", romaji "Kouhen"/"Chuuhen" (part 2).
    public static func parse(_ title: String?) -> TitleNumbers {
        guard let title else { return TitleNumbers() }
        let text = title.lowercased()
        var result = TitleNumbers()
        if let value = capture(text, #"\bseason\s*(\d+)\b"#) ?? capture(text, #"\b(\d+)(?:st|nd|rd|th)\s+season\b"#) {
            result.season = Int(value)
        } else if let word = capture(text, #"\b([a-z]+)\s+season\b"#), let value = ordinals[word] {
            result.season = value
        }
        if let value = capture(text, #"\bpart\s*(\d+|iv|i{1,3})\b"#) {
            result.part = Int(value) ?? romans[value]
        } else if let value = capture(text, #"\b(\d+)(?:st|nd|rd|th)\s+(?:cour|part)\b"#)
            ?? capture(text, #"\bcour\s*(\d+)\b"#) {
            result.part = Int(value)
        } else if capture(text, #"\b(kouhen|chuuhen)\b"#) != nil {
            result.part = 2
        }
        return result
    }

    private static func capture(_ text: String, _ pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    // MARK: Episode numbers

    /// What to subtract from a source's episode numbers so a continuously numbered season starts at 1
    /// (docs/anime-seasons.md, "Episode numbers").
    public static func episodeOffset(numbers: [Double], count: Int?, prior: Int?) -> Int {
        let whole = numbers.filter { $0 >= 1 && $0.rounded() == $0 }.map { Int($0) }
        guard let low = whole.min(), let high = whole.max(), low > 1 else { return 0 }
        if let prior, prior > 0, low == prior + 1 {
            return prior
        }
        if let count, count > 0, high > count, high - low < count {
            return low - 1
        }
        return 0
    }
}
