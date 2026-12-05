import Foundation
import MangaData
import MediaCore

/// A tracker entry with how well it matches a library series.
struct ScoredMedia: Hashable, Codable, Identifiable {
    let media: TrackerMedia
    /// 0–100, from `TitleSimilarity`.
    let score: Int

    var id: Int64 {
        media.id
    }

    var isStrong: Bool {
        score >= TitleSimilarity.strongThreshold
    }
}

/// What a tracker search found for one library series: its best results, best first.
struct LibraryMatch: Hashable, Codable {
    /// At most `LibraryMatch.limit` entries, best first.
    var results: [ScoredMedia]

    static let limit = 8

    var best: ScoredMedia? {
        results.first
    }

    /// Ranks entries against the series: by score, ties kept in the tracker's order (its
    /// relevance), the same entry only once.
    static func rank(_ media: [TrackerMedia], title: String, alternatives: [String] = []) -> LibraryMatch {
        var seen: Set<Int64> = []
        let scored = media.enumerated().compactMap { index, item -> (Int, ScoredMedia)? in
            guard seen.insert(item.id).inserted else { return nil }
            let score = TitleSimilarity.score(
                title: title,
                alternatives: alternatives,
                remoteTitle: item.title,
                remoteAlternatives: item.altTitles
            )
            return (index, ScoredMedia(media: item, score: score))
        }
        let ranked = scored.sorted { left, right in
            left.1.score != right.1.score ? left.1.score > right.1.score : left.0 < right.0
        }
        return LibraryMatch(results: Array(ranked.map(\.1).prefix(limit)))
    }
}

/// A library series to find on a tracker.
struct LibraryMatchItem: Hashable {
    let mangaID: Int64
    let title: String
    /// Other names we know it by: the source's alternative titles, then titles of its entries
    /// on other trackers.
    var alternatives: [String] = []

    /// At most this many alternative titles are searched or scored.
    static let alternativeLimit = 5

    var scoredAlternatives: [String] {
        Array(alternatives.prefix(Self.alternativeLimit))
    }

    /// What to search for, in order: the title, the title without its subtitle (searched,
    /// never scored), then the alternative titles. Each name once (by its normalised words).
    var queries: [String] {
        var seen: Set<[String]> = []
        let main = TitleSimilarity.searchableMainTitle(title)
        return ([title, main] + scoredAlternatives).filter { query in
            let words = TitleSimilarity.tokens(query)
            return !words.isEmpty && seen.insert(words).inserted
        }
    }
}

/// Spaces requests to one tracker and backs off when it says "too many requests". Times are in
/// seconds on whatever clock the caller uses, so tests drive it with a fake one.
struct RequestPacer: Equatable {
    /// The least time between two request starts.
    let interval: Double
    /// When the next request may start.
    private(set) var nextStart: Double = 0
    /// 429s in a row; each doubles the wait.
    private(set) var strikes = 0

    static let baseBackoff: Double = 30
    static let maxBackoff: Double = 300
    /// Linking makes a few requests (find the list entry, add it, send progress).
    static let bindSlots = 3

    /// AniList allows 90 a minute: ~80 a minute keeps headroom. MyAnimeList publishes no
    /// limit, so it gets a conservative one; the others one every 1.5 s.
    static func interval(for tracker: TrackerID) -> Double {
        switch tracker {
        case .aniList: 0.75
        case .myAnimeList: 2
        default: 1.5
        }
    }

    init(interval: Double) {
        self.interval = interval
    }

    init(tracker: TrackerID) {
        self.init(interval: Self.interval(for: tracker))
    }

    /// Books the next `slots` slots; returns how long to wait before starting.
    mutating func reserve(now: Double, slots: Int = 1) -> Double {
        let start = max(now, nextStart)
        nextStart = start + interval * Double(max(slots, 1))
        return start - now
    }

    /// The tracker answered 429: wait the time it asked for, or 30 s doubling per strike, ≤ 5 min.
    mutating func rateLimited(now: Double, retryAfter: Double?) {
        strikes += 1
        let backoff = min(Self.baseBackoff * pow(2, Double(strikes - 1)), Self.maxBackoff)
        nextStart = max(nextStart, now + max(retryAfter ?? 0, backoff))
    }

    mutating func succeeded() {
        strikes = 0
    }
}

/// The clock the matcher waits on; tests pass one that only pretends to sleep.
protocol MatchClock: Sendable {
    func now() -> Double
    func sleep(seconds: Double) async throws
}

struct ContinuousMatchClock: MatchClock {
    private let origin = ContinuousClock.now

    func now() -> Double {
        let elapsed = origin.duration(to: .now).components
        return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
    }

    func sleep(seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}

/// Finds a library series on one tracker: searches by title, then by other names while there's
/// no strong hit, every request paced. Searching itself is passed in (the tracker's existing
/// search, or a fake in tests).
@MainActor
final class LibraryMatcher {
    typealias Search = @MainActor (String) async throws -> [TrackerMedia]

    let tracker: TrackerID
    /// A 429 is retried this many times before the series is given up on for this run.
    static let maxRetries = 5
    /// At most this many searches per series.
    static let maxQueries = 3

    private(set) var pacer: RequestPacer
    private let clock: any MatchClock
    private let search: Search

    init(tracker: TrackerID, clock: any MatchClock = ContinuousMatchClock(), search: @escaping Search) {
        self.tracker = tracker
        self.clock = clock
        self.search = search
        pacer = RequestPacer(tracker: tracker)
    }

    func match(_ item: LibraryMatchItem) async throws -> LibraryMatch {
        var found: [TrackerMedia] = []
        var match = LibraryMatch(results: [])
        for query in item.queries.prefix(Self.maxQueries) {
            let results = try await paced { try await self.search(query) }
            found += results
            match = LibraryMatch.rank(found, title: item.title, alternatives: item.scoredAlternatives)
            if match.best?.isStrong == true {
                break
            }
        }
        return match
    }

    /// Runs one request in its slot, waiting out and retrying 429s.
    func paced<Result>(slots: Int = 1, _ request: @MainActor () async throws -> Result) async throws -> Result {
        var attempt = 0
        while true {
            let wait = pacer.reserve(now: clock.now(), slots: slots)
            if wait > 0 {
                try await clock.sleep(seconds: wait)
            }
            try Task.checkCancellation()
            do {
                let result = try await request()
                pacer.succeeded()
                return result
            } catch let TrackerError.rateLimited(_, retryAfter) where attempt < Self.maxRetries {
                attempt += 1
                pacer.rateLimited(now: clock.now(), retryAfter: retryAfter)
            }
        }
    }
}

/// Pure rules for the library tracking page, kept apart for tests.
enum LibraryTrackingRules {
    /// The series whose best match is strong, with that match: what "Confirm all strong
    /// matches" links. Skipped series are left out.
    nonisolated static func strongMatches(
        _ matches: [Int64: LibraryMatch],
        candidates: [Int64],
        skipped: Set<Int64>
    ) -> [(mangaID: Int64, media: TrackerMedia)] {
        candidates.compactMap { id in
            guard !skipped.contains(id), let best = matches[id]?.best, best.isStrong else { return nil }
            return (id, best.media)
        }
    }

    /// How far the series is read here: the highest read chapter number.
    nonisolated static func localProgress(_ chapters: [ChapterRecord]) -> Double {
        chapters.filter { $0.read && $0.chapterNumber > 0 }.map(\.chapterNumber).max() ?? 0
    }

    /// After linking: the entry with local progress sent, when it's ahead of the tracker's
    /// whole chapters (status moves as after reading in the app). Nil when the tracker is level
    /// or further: its progress is never lowered.
    nonisolated static func progressAfterLinking(_ track: TrackRecord, localProgress: Double) -> TrackRecord? {
        guard localProgress.rounded(.down) > track.lastChapterRead else { return nil }
        return TrackingManager.progressed(track, chapter: localProgress)
    }
}
