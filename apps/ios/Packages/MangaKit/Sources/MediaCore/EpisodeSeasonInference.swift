import Foundation

/// Which season each episode of an anime source's flat list belongs to, so the title opens in the same seasons layout
/// as a Movies & TV show. A source that gives season numbers is trusted; otherwise "S2E5" / "Season 2" in the names,
/// then a restart in the numbering (12, 11 … 1, 12, 11 … 1). Nothing found, or a single season, gives `unset` for
/// every episode, so a plain list stays exactly as it is.
public enum EpisodeSeasonInference {
    /// The stored value of "no season" (`media_episode.season_number`).
    public static let unset: Double = -1

    public struct Entry: Sendable, Equatable {
        public var title: String?
        public var number: Double
        /// The season the source itself gave, if any.
        public var season: Double?

        public init(title: String?, number: Double, season: Double? = nil) {
            self.title = title
            self.number = number
            self.season = season
        }
    }

    /// One season number per entry, in the same order (`unset` when the list is one season).
    public static func seasons(_ entries: [Entry]) -> [Double] {
        let none = [Double](repeating: unset, count: entries.count)
        guard entries.count > 1 else { return none }
        let found = fromSource(entries) ?? fromNames(entries) ?? fromRestarts(entries)
        guard let found, Set(found).count > 1 else { return none }
        return found
    }

    private static func fromSource(_ entries: [Entry]) -> [Double]? {
        guard entries.contains(where: { ($0.season ?? -1) >= 0 }) else { return nil }
        return entries.map { ($0.season ?? -1) >= 0 ? $0.season ?? 1 : 1 }
    }

    private static let patterns: [NSRegularExpression] = [
        #"(?i)\bS(\d{1,2})\s*[ .·:-]?\s*E(?:P)?\s*\d"#,
        #"(?i)\bseason\s*(\d{1,2})\b"#,
        #"\b(\d{1,2})x\d{1,3}\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    static func season(named title: String) -> Double? {
        let range = NSRange(title.startIndex..., in: title)
        for pattern in patterns {
            if let match = pattern.firstMatch(in: title, range: range), let group = Range(
                   match.range(at: 1),
                   in: title
               ),
               let value = Double(title[group]) {
                return value
            }
        }
        return nil
    }

    /// Every episode must say its season, or follow one that does (the list's first must).
    private static func fromNames(_ entries: [Entry]) -> [Double]? {
        let named = entries.map { $0.title.flatMap(season(named:)) }
        guard named.first.flatMap(\.self) != nil || named.last.flatMap(\.self) != nil,
              named.compactMap(\.self).count * 2 >= entries.count else { return nil }
        var previous: Double?
        var result: [Double] = []
        for value in named {
            previous = value ?? previous
            result.append(previous ?? -1)
        }
        // Names that start late: the leading ones belong to the first season named.
        let first = named.compactMap(\.self).first ?? 1
        return result.map { $0 < 0 ? first : $0 }
    }

    /// A numbering that starts over. Lists run oldest or newest first; each run needs three episodes, and a list that
    /// has Sub and Dub copies of the same episodes is not seasons.
    private static func fromRestarts(_ entries: [Entry]) -> [Double]? {
        let numbers = entries.map(\.number)
        let titles = entries.compactMap(\.title).joined(separator: " ").lowercased()
        guard !titles.contains("dub"), !titles.contains("(sub") else { return nil }
        var up = 0
        var down = 0
        for pair in zip(numbers, numbers.dropFirst()) {
            if pair.1 > pair.0 {
                up += 1
            } else if pair.1 < pair.0 {
                down += 1
            }
        }
        let ascending = up >= down
        var runs = [[0]]
        for index in 1 ..< numbers.count {
            let restart = ascending ? numbers[index] <= numbers[index - 1] : numbers[index] >= numbers[index - 1]
            if restart {
                runs.append([index])
            } else {
                runs[runs.count - 1].append(index)
            }
        }
        guard runs.count > 1, runs.allSatisfy({ $0.count >= 3 }) else { return nil }
        var result = [Double](repeating: unset, count: entries.count)
        for (position, run) in runs.enumerated() {
            let season = Double(ascending ? position + 1 : runs.count - position)
            for index in run {
                result[index] = season
            }
        }
        return result
    }
}
