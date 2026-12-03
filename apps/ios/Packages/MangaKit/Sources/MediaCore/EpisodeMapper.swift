import Foundation

/// One episode in ani.zip's `episodes` map, seen from the AniList/MAL entry, absolute numbering and TVDB.
public struct EpisodeMapping: Sendable, Hashable {
    /// The map key ("1", "S1").
    public var key: String
    /// Episode number within the AniList/MAL entry; nil for specials.
    public var entryEpisode: Int?
    public var absolute: Int?
    public var tvdbSeason: Int?
    public var tvdbEpisode: Int?
    public var isSpecial: Bool

    /// What trackers and AniSkip get: the entry-relative number. Specials are never sent.
    public var trackerEpisode: Int? {
        isSpecial ? nil : entryEpisode
    }
}

/// Converts between entry-relative, absolute and TVDB season numbering using ani.zip
/// (`https://api.ani.zip/mappings?anilist_id=…`), with a prequel-chain fallback when ani.zip has nothing.
public struct EpisodeMapper: Sendable {
    public let mappings: [EpisodeMapping]
    public let episodeCount: Int?

    public init(mappings: [EpisodeMapping], episodeCount: Int?) {
        self.mappings = mappings
        self.episodeCount = episodeCount
    }

    /// Parses an ani.zip response. Keys that are not plain numbers, or entries in TVDB season 0, are specials.
    public init(aniZipJSON data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EpisodeMapperError.invalidJSON
        }
        let episodes = root["episodes"] as? [String: Any] ?? [:]
        var result: [EpisodeMapping] = []
        for (key, value) in episodes {
            guard let item = value as? [String: Any] else { continue }
            let season = Self.int(item["seasonNumber"])
            let entry = key.allSatisfy { $0.isASCII && $0.isNumber } ? Int(key) : nil
            let special = entry == nil || season == 0
            result.append(EpisodeMapping(
                key: key,
                entryEpisode: special ? nil : entry,
                absolute: Self.int(item["absoluteEpisodeNumber"]),
                tvdbSeason: season,
                tvdbEpisode: Self.int(item["episodeNumber"]),
                isSpecial: special
            ))
        }
        mappings = result.sorted { lhs, rhs in
            if lhs.isSpecial != rhs.isSpecial {
                return !lhs.isSpecial
            }
            if let left = lhs.entryEpisode, let right = rhs.entryEpisode, left != right {
                return left < right
            }
            return lhs.key < rhs.key
        }
        episodeCount = Self.int(root["episodeCount"])
    }

    public func forEntry(_ episode: Int) -> EpisodeMapping? {
        mappings.first { !$0.isSpecial && $0.entryEpisode == episode }
    }

    public func forAbsolute(_ absolute: Int) -> EpisodeMapping? {
        mappings.first { !$0.isSpecial && $0.absolute == absolute }
    }

    public func forTvdb(season: Int, episode: Int) -> EpisodeMapping? {
        mappings.first { $0.tvdbSeason == season && $0.tvdbEpisode == episode }
    }

    public var specials: [EpisodeMapping] {
        mappings.filter(\.isSpecial)
    }

    /// The entry episode for a number a source shows: kept when it is within the entry, else read as absolute.
    public func resolveSourceNumber(_ number: Int) -> Int? {
        guard number >= 1 else { return nil }
        if number <= (episodeCount ?? Int.max), forEntry(number) != nil {
            return number
        }
        return forAbsolute(number)?.entryEpisode
    }

    /// Without ani.zip: a number within the entry's own count is already relative; otherwise subtract the episode
    /// counts of the prequel chain (oldest first). Nil when the result falls outside the entry.
    public static func entryFromAbsolute(_ number: Int, prequelCounts: [Int], entryCount: Int?) -> Int? {
        if let entryCount, number >= 1, number <= entryCount {
            return number
        }
        let relative = number - prequelCounts.reduce(0, +)
        guard relative >= 1, relative <= (entryCount ?? Int.max) else { return nil }
        return relative
    }

    private static func int(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: number.intValue
        case let text as String: Int(text)
        default: nil
        }
    }
}

public enum EpisodeMapperError: Error {
    case invalidJSON
}
