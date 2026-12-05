import Foundation

/// Settings › Library › "Import from trackers": the pure parts (status mapping, title matching, dedupe, progress).
public enum TrackerImport {
    /// What an imported entry becomes.
    public enum Kind: String, CaseIterable, Sendable, Hashable, Codable {
        case manga
        case anime
        case movie
        case show

        public var title: String {
            switch self {
            case .manga: "Manga"
            case .anime: "Anime"
            case .movie: "Movies"
            case .show: "TV shows"
            }
        }
    }

    /// A tracker list, across trackers. Repeating is folded into current.
    public enum Status: Int, CaseIterable, Sendable, Hashable, Codable, Comparable {
        case current
        case planning
        case completed
        case paused
        case dropped

        /// AniList's `MediaListStatus` (`CURRENT`, `PLANNING`, `COMPLETED`, `PAUSED`, `DROPPED`, `REPEATING`).
        public init?(aniList name: String) {
            switch name.uppercased() {
            case "CURRENT", "REPEATING": self = .current
            case "PLANNING": self = .planning
            case "COMPLETED": self = .completed
            case "PAUSED": self = .paused
            case "DROPPED": self = .dropped
            default: return nil
            }
        }

        /// MyAnimeList's `list_status.status` (`reading`/`watching`, `plan_to_read`/`plan_to_watch`, …).
        public init?(myAnimeList name: String) {
            switch name.lowercased() {
            case "reading", "watching": self = .current
            case "plan_to_read", "plan_to_watch": self = .planning
            case "completed": self = .completed
            case "on_hold": self = .paused
            case "dropped": self = .dropped
            default: return nil
            }
        }

        /// The library category an entry of this kind goes into.
        public func category(for kind: Kind) -> String {
            switch (self, kind) {
            case (.current, .manga): "Reading"
            case (.current, _): "Watching"
            case (.planning, .manga): "Plan to read"
            case (.planning, _): "Plan to watch"
            case (.completed, _): "Completed"
            case (.paused, .manga): "Paused"
            case (.paused, _): "On hold"
            case (.dropped, _): "Dropped"
            }
        }

        public static func < (lhs: Status, rhs: Status) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// One entry from a tracker list.
    public struct Entry: Hashable, Sendable, Identifiable {
        public var tracker: Int
        public var kind: Kind
        public var remoteID: Int64
        public var title: String
        public var altTitles: [String]
        public var status: Status
        /// Chapters read or episodes watched.
        public var progress: Int
        public var year: Int?

        public var id: String {
            "\(tracker)-\(kind.rawValue)-\(remoteID)"
        }

        public init(
            tracker: Int, kind: Kind, remoteID: Int64, title: String, altTitles: [String] = [], status: Status,
            progress: Int = 0, year: Int? = nil
        ) {
            self.tracker = tracker
            self.kind = kind
            self.remoteID = remoteID
            self.title = title
            self.altTitles = altTitles
            self.status = status
            self.progress = progress
            self.year = year
        }

        /// Every name it goes by.
        public var titles: [String] {
            [title] + altTitles
        }
    }

    /// A search result from one source, `sourceIndex` being its place in the user's source order.
    public struct Candidate: Hashable, Sendable {
        public var sourceIndex: Int
        public var title: String
        public var altTitles: [String]
        public var key: String

        public init(sourceIndex: Int, title: String, altTitles: [String] = [], key: String) {
            self.sourceIndex = sourceIndex
            self.title = title
            self.altTitles = altTitles
            self.key = key
        }
    }

    /// A result has to score at least this to be added without asking.
    public static let threshold = TitleSimilarity.strongThreshold

    /// The entry's score against a title (its English, romaji, native names and synonyms all count).
    public static func score(_ entry: Entry, title: String, altTitles: [String] = []) -> Int {
        TitleSimilarity.score(
            title: entry.title, alternatives: entry.altTitles, remoteTitle: title, remoteAlternatives: altTitles
        )
    }

    /// The result to add: from the first source (in order) with a result scoring at least `threshold`, that
    /// source's best result. Nil when no source has one.
    public static func bestMatch(for entry: Entry, among candidates: [Candidate]) -> Candidate? {
        let scored = candidates.map { ($0, score(entry, title: $0.title, altTitles: $0.altTitles)) }
            .filter { $0.1 >= threshold }
        guard let source = scored.map(\.0.sourceIndex).min() else { return nil }
        // Stable: the source's own order breaks ties.
        return scored.filter { $0.0.sourceIndex == source }.max { $0.1 < $1.1 }?.0
    }

    /// Whether a library title is the entry (exact words, or a strong score).
    public static func matchesLibraryTitle(_ entry: Entry, title: String, altTitles: [String] = []) -> Bool {
        score(entry, title: title, altTitles: altTitles) >= threshold
    }

    /// One entry per title and kind, the first tracker's winning (callers list AniList first); entries of
    /// statuses not chosen are dropped. Order is kept.
    public static func deduplicated(_ entries: [Entry], statuses: Set<Status>? = nil) -> [Entry] {
        var seenIDs: Set<String> = []
        var seenTitles: Set<String> = []
        return entries.filter { entry in
            if let statuses, !statuses.contains(entry.status) {
                return false
            }
            guard seenIDs.insert(entry.id).inserted else { return false }
            let words = TitleSimilarity.tokens(entry.title).joined(separator: " ")
            guard !words.isEmpty else { return true }
            return seenTitles.insert("\(entry.kind.rawValue)|\(words)").inserted
        }
    }

    /// Entries per kind and status, for the preview.
    public static func counts(_ entries: [Entry]) -> [Kind: [Status: Int]] {
        var counts: [Kind: [Status: Int]] = [:]
        for entry in entries {
            counts[entry.kind, default: [:]][entry.status, default: 0] += 1
        }
        return counts
    }

    /// The unread chapters to mark read for tracker progress: numbered chapters at or below it. Progress is never
    /// lowered, so nothing is ever marked unread.
    public static func chaptersToMarkRead(
        _ chapters: [(id: Int64, number: Double, read: Bool)],
        progress: Int
    ) -> [Int64] {
        guard progress > 0 else { return [] }
        return chapters.filter { !$0.read && $0.number > 0 && $0.number <= Double(progress) }.map(\.id)
    }

    /// The progress to keep when an entry is already tracked: the higher one.
    public static func mergedProgress(local: Double, remote: Int) -> Double {
        max(local, Double(remote))
    }
}
