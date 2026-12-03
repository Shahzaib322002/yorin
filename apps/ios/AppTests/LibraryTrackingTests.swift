import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

/// "Track your library": search pacing on a fake clock, the matcher's fallbacks, skips, bulk
/// confirm and the progress sent after linking. Trackers are fakes (no network).
@MainActor
struct LibraryTrackingTests {
    private func media(_ id: Int64, _ title: String, alt: [String] = []) -> TrackerMedia {
        TrackerMedia(
            tracker: .aniList, id: id, title: title, cover: nil, format: "Manga", status: nil, chapters: nil,
            summary: nil, url: "https://anilist.co/manga/\(id)", altTitles: alt
        )
    }

    private func defaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "LibraryTrackingTests-\(UUID().uuidString)"))
    }

    // MARK: Pacing

    @Test func requestsAreSpacedPerTracker() async throws {
        let clock = FakeClock()
        let fake = FakeSearchTracker(clock: clock)
        fake.results = ["Alpha": [media(1, "Alpha")], "Beta": [media(2, "Beta")], "Gamma": [media(3, "Gamma")]]
        let matcher = LibraryMatcher(tracker: .aniList, clock: clock, search: fake.search)
        for title in ["Alpha", "Beta", "Gamma"] {
            _ = try await matcher.match(LibraryMatchItem(mangaID: 1, title: title))
        }
        #expect(fake.requestTimes == [0, 0.75, 1.5])
        let mal = LibraryMatcher(tracker: .myAnimeList, clock: clock, search: fake.search)
        let start = clock.now()
        _ = try await mal.match(LibraryMatchItem(mangaID: 1, title: "Alpha"))
        _ = try await mal.match(LibraryMatchItem(mangaID: 1, title: "Beta"))
        #expect(fake.requestTimes.suffix(2) == [start, start + 2])
        let kitsu = LibraryMatcher(tracker: .kitsu, clock: clock, search: fake.search)
        let kitsuStart = clock.now()
        _ = try await kitsu.match(LibraryMatchItem(mangaID: 1, title: "Alpha"))
        _ = try await kitsu.match(LibraryMatchItem(mangaID: 1, title: "Beta"))
        #expect(fake.requestTimes.suffix(2) == [kitsuStart, kitsuStart + 1.5])
    }

    @Test func aBindTakesThreeSlots() async throws {
        let clock = FakeClock()
        let fake = FakeSearchTracker(clock: clock)
        fake.results = ["Alpha": [media(1, "Alpha")]]
        let matcher = LibraryMatcher(tracker: .aniList, clock: clock, search: fake.search)
        _ = try await matcher.paced(slots: RequestPacer.bindSlots) { 0 }
        _ = try await matcher.match(LibraryMatchItem(mangaID: 1, title: "Alpha"))
        #expect(fake.requestTimes == [2.25])
    }

    @Test func aRateLimitBacksOffAndRetries() async throws {
        let clock = FakeClock()
        let fake = FakeSearchTracker(clock: clock)
        fake.results = ["Alpha": [media(1, "Alpha")]]
        fake.rateLimitsLeft = 2
        let matcher = LibraryMatcher(tracker: .aniList, clock: clock, search: fake.search)
        let match = try await matcher.match(LibraryMatchItem(mangaID: 1, title: "Alpha"))
        #expect(match.best?.score == 100)
        // 30 s after the first 429, then 60 s after the second.
        #expect(fake.requestTimes == [0, 30, 90])
        #expect(matcher.pacer.strikes == 0)
    }

    @Test func retryAfterIsHonoured() {
        var pacer = RequestPacer(interval: 0.75)
        #expect(pacer.reserve(now: 0) == 0)
        pacer.rateLimited(now: 1, retryAfter: 42)
        #expect(pacer.reserve(now: 1) == 42)
        // Without Retry-After: 30 s doubling, at most five minutes.
        var fresh = RequestPacer(interval: 0.75)
        fresh.rateLimited(now: 0, retryAfter: nil)
        #expect(fresh.reserve(now: 0) == 30)
        for _ in 0 ..< 10 {
            fresh.rateLimited(now: 1000, retryAfter: nil)
        }
        #expect(fresh.reserve(now: 1000) == RequestPacer.maxBackoff)
    }

    @Test func aRateLimitThatNeverEndsGivesUp() async {
        let clock = FakeClock()
        let fake = FakeSearchTracker(clock: clock)
        fake.rateLimitsLeft = 100
        let matcher = LibraryMatcher(tracker: .aniList, clock: clock, search: fake.search)
        await #expect(throws: TrackerError.self) {
            try await matcher.match(LibraryMatchItem(mangaID: 1, title: "Alpha"))
        }
        #expect(fake.requestTimes.count == LibraryMatcher.maxRetries + 1)
    }

    // MARK: Matching

    @Test func otherNamesAreSearchedOnlyWithoutAStrongHit() async throws {
        let clock = FakeClock()
        let fake = FakeSearchTracker(clock: clock)
        fake.results = [
            "Frieren": [media(1, "Frieren no Mahou")],
            "Sousou no Frieren": [media(2, "Sousou no Frieren"), media(1, "Frieren no Mahou")],
        ]
        let matcher = LibraryMatcher(tracker: .aniList, clock: clock, search: fake.search)
        let item = LibraryMatchItem(mangaID: 1, title: "Frieren", alternatives: ["Sousou no Frieren"])
        let match = try await matcher.match(item)
        #expect(fake.queries == ["Frieren", "Sousou no Frieren"])
        #expect(match.best?.media.id == 2 && match.best?.score == 100)
        #expect(match.results.map(\.id) == [2, 1])

        fake.queries = []
        _ = try await matcher.match(LibraryMatchItem(mangaID: 2, title: "Sousou no Frieren", alternatives: ["X"]))
        #expect(fake.queries == ["Sousou no Frieren"])
    }

    @Test func atMostThreeQueriesPerSeries() async throws {
        let clock = FakeClock()
        let fake = FakeSearchTracker(clock: clock)
        let matcher = LibraryMatcher(tracker: .aniList, clock: clock, search: fake.search)
        let item = LibraryMatchItem(mangaID: 1, title: "Alpha: Beta", alternatives: ["Gamma", "Delta", "Epsilon"])
        _ = try await matcher.match(item)
        #expect(fake.queries == ["Alpha: Beta", "Alpha", "Gamma"])
    }

    @Test func rankingKeepsTheTopEightBestFirst() {
        let results = (1 ... 12).map { media(Int64($0), $0 == 7 ? "Exact" : "Other \($0)") } + [media(7, "Exact")]
        let match = LibraryMatch.rank(results, title: "Exact")
        #expect(match.results.count == LibraryMatch.limit)
        #expect(match.best?.id == 7)
        #expect(Set(match.results.map(\.id)).count == match.results.count)
    }

    // MARK: Bulk confirm and skips

    @Test func bulkConfirmTakesOnlyStrongUnskippedMatches() {
        let strong = LibraryMatch(results: [ScoredMedia(media: media(1, "A"), score: 95)])
        let exact = LibraryMatch(results: [ScoredMedia(media: media(2, "B"), score: 100)])
        let weak = LibraryMatch(results: [ScoredMedia(media: media(3, "C"), score: 89)])
        let empty = LibraryMatch(results: [])
        let picked = LibraryTrackingRules.strongMatches(
            [10: strong, 11: exact, 12: weak, 13: empty, 14: strong],
            candidates: [10, 11, 12, 13, 14, 15],
            skipped: [14]
        )
        #expect(picked.map(\.mangaID) == [10, 11])
        #expect(picked.map(\.media.id) == [1, 2])
    }

    @Test func skipsAreRememberedPerSeriesAndTracker() throws {
        let defaults = try defaults()
        let skips = LibraryTrackingSkips(defaults: defaults)
        skips.set(true, mangaID: 5, tracker: .aniList)
        skips.set(true, mangaID: 6, tracker: .myAnimeList)
        let reloaded = LibraryTrackingSkips(defaults: defaults)
        #expect(reloaded.skipped(.aniList) == [5])
        #expect(reloaded.skipped(.myAnimeList) == [6])
        reloaded.set(false, mangaID: 5, tracker: .aniList)
        #expect(LibraryTrackingSkips(defaults: defaults).skipped(.aniList).isEmpty)
    }

    @Test func theStoreSearchesSkipsAndConfirmsAllStrongMatches() async throws {
        let defaults = try defaults()
        let clock = FakeClock()
        let fake = FakeSearchTracker(clock: clock)
        fake.results = [
            "Solo Leveling": [media(1, "Solo Leveling")],
            "Monster": [media(2, "Monster Musume")],
            "Oshi no Ko": [media(3, "[Oshi no Ko]")],
        ]
        let store = LibraryTrackingStore(defaults: defaults, cacheURL: nil, clock: clock)
        store.service = fake.service(series: [
            LibraryTrackingSeries(id: 1, title: "Solo Leveling", cover: nil),
            LibraryTrackingSeries(id: 2, title: "Monster", cover: nil),
            LibraryTrackingSeries(id: 3, title: "Oshi no Ko", cover: nil),
            LibraryTrackingSeries(
                id: 4, title: "Spy x Family", cover: nil,
                tracks: [.aniList: LibraryTrack(syncID: 2, status: 1, title: "SPY×FAMILY")]
            ),
        ])
        await store.select(.aniList)
        try await waitUntil { !store.isSearching }
        #expect(store.trackedSeries.map(\.id) == [4])
        #expect(store.untrackedSeries.map(\.id) == [1, 2, 3])
        // Spy x Family is already tracked, so it's never searched.
        #expect(!fake.queries.contains("Spy x Family"))

        store.setSkipped(true, mangaID: 3)
        #expect(store.untrackedSeries.map(\.id) == [1, 2])
        store.showSkipped = true
        #expect(store.untrackedSeries.map(\.id) == [1, 2, 3])
        #expect(store.strongMatches.map(\.mangaID) == [1])

        store.confirmAllStrong()
        try await waitUntil { store.bulkProgress == nil }
        #expect(fake.linked.map(\.mangaID) == [1])
        #expect(store.trackedSeries.map(\.id) == [1, 4])

        // A new store (the next launch) remembers the skip.
        let next = LibraryTrackingStore(defaults: defaults, cacheURL: nil, clock: clock)
        next.service = store.service
        await next.select(.aniList)
        #expect(next.skipped == [3])
        next.stopSearching()
    }

    @Test func foundMatchesResumeFromTheCacheWithoutSearchingAgain() async throws {
        let defaults = try defaults()
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("library-tracking-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }
        let clock = FakeClock()
        let fake = FakeSearchTracker(clock: clock)
        fake.results = ["Solo Leveling": [media(1, "Solo Leveling")]]
        let series = [LibraryTrackingSeries(id: 1, title: "Solo Leveling", cover: nil)]
        let store = LibraryTrackingStore(defaults: defaults, cacheURL: cacheURL, clock: clock)
        store.service = fake.service(series: series)
        await store.select(.aniList)
        try await waitUntil { !store.isSearching }
        #expect(fake.queries == ["Solo Leveling"])

        let next = LibraryTrackingStore(defaults: defaults, cacheURL: cacheURL, clock: clock)
        next.service = fake.service(series: series)
        await next.select(.aniList)
        #expect(next.match(for: 1)?.best?.score == 100)
        #expect(!next.isSearching)
        #expect(fake.queries == ["Solo Leveling"])
    }

    @Test func stoppingLeavesTheRestQueued() async throws {
        let clock = FakeClock()
        let fake = FakeSearchTracker(clock: clock)
        fake.delay = true
        let store = try LibraryTrackingStore(defaults: defaults(), cacheURL: nil, clock: clock)
        store.service = fake
            .service(series: (1 ... 5).map { LibraryTrackingSeries(id: $0, title: "S\($0)", cover: nil) })
        await store.select(.aniList)
        store.stopSearching()
        try await waitUntil { !store.isSearching }
        let queued = store.states.values.filter { $0 == .queued }.count
        #expect(queued >= 4)
        #expect(!store.states.values.contains(.searching))
    }

    // MARK: Progress after linking

    private func track(progress: Double, total: Int = 0, status: Int = AniListStatus.reading.rawValue) -> TrackRecord {
        TrackRecord(
            mangaID: 1, syncID: TrackerID.aniList.rawValue, mediaID: 9, title: "T", lastChapterRead: progress,
            totalChapters: total, status: status
        )
    }

    @Test func linkingSendsLocalProgressWhenItsAhead() throws {
        let updated = try #require(LibraryTrackingRules.progressAfterLinking(track(progress: 10), localProgress: 15))
        #expect(updated.lastChapterRead == 15)
        #expect(updated.status == AniListStatus.reading.rawValue)
        let planned = track(progress: 0, status: AniListStatus.planToRead.rawValue)
        #expect(LibraryTrackingRules.progressAfterLinking(planned, localProgress: 3)?.status
            == AniListStatus.reading.rawValue)
        let finished = try #require(LibraryTrackingRules.progressAfterLinking(
            track(progress: 2, total: 20),
            localProgress: 20
        ))
        #expect(finished.status == AniListStatus.completed.rawValue)
    }

    @Test func linkingNeverLowersTrackerProgress() {
        #expect(LibraryTrackingRules.progressAfterLinking(track(progress: 20), localProgress: 15) == nil)
        #expect(LibraryTrackingRules.progressAfterLinking(track(progress: 15), localProgress: 15) == nil)
        // A half chapter isn't a whole one ahead.
        #expect(LibraryTrackingRules.progressAfterLinking(track(progress: 15), localProgress: 15.5) == nil)
        #expect(LibraryTrackingRules.progressAfterLinking(track(progress: 3), localProgress: 0) == nil)
    }

    @Test func localProgressIsTheHighestReadChapter() {
        func chapter(_ number: Double, read: Bool) -> ChapterRecord {
            var record = ChapterRecord(
                mangaID: 1,
                chapter: SChapter(url: "/\(number)", name: "\(number)", chapterNumber: Float(number)),
                sourceOrder: 0
            )
            record.read = read
            return record
        }
        let chapters = [
            chapter(1, read: true),
            chapter(7, read: true),
            chapter(9, read: false),
            chapter(-1, read: true),
        ]
        #expect(LibraryTrackingRules.localProgress(chapters) == 7)
        #expect(LibraryTrackingRules.localProgress([]) == 0)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 2000 where !condition() {
            await Task.yield()
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(condition())
    }
}

/// A clock that jumps forward instead of sleeping.
final class FakeClock: MatchClock, @unchecked Sendable {
    private let lock = NSLock()
    private var time: Double = 0

    func now() -> Double {
        lock.withLock { time }
    }

    func sleep(seconds: Double) async throws {
        lock.withLock { time += seconds }
        await Task.yield()
    }
}

/// A tracker whose search answers from a table and records when each request came in.
@MainActor
final class FakeSearchTracker {
    var results: [String: [TrackerMedia]] = [:]
    var rateLimitsLeft = 0
    /// Each search waits a real moment, so a test can stop the queue mid-way.
    var delay = false
    var queries: [String] = []
    private(set) var requestTimes: [Double] = []
    private(set) var linked: [(mangaID: Int64, media: TrackerMedia)] = []
    let clock: FakeClock

    init(clock: FakeClock) {
        self.clock = clock
    }

    var search: LibraryMatcher.Search {
        { [unowned self] query in
            requestTimes.append(clock.now())
            if rateLimitsLeft > 0 {
                rateLimitsLeft -= 1
                throw TrackerError.rateLimited(.aniList, retryAfter: nil)
            }
            if delay {
                try await Task.sleep(for: .milliseconds(50))
            }
            queries.append(query)
            return results[query] ?? []
        }
    }

    func service(series: [LibraryTrackingSeries]) -> LibraryTrackingService {
        let search = search
        return LibraryTrackingService(
            loggedInTrackers: { [.aniList] },
            library: { series },
            search: { query, _ in try await search(query) },
            link: { [unowned self] media, mangaID in
                linked.append((mangaID, media))
                return TrackRecord(
                    mangaID: mangaID, syncID: media.tracker.rawValue, mediaID: media.id, title: media.title
                )
            },
            unlink: { _, _ in }
        )
    }
}
