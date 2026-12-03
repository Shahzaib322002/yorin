import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

/// Two-way tracking: how a tracker's entry merges into the local one, when chapters get marked
/// read, and the refresher run against fake trackers (no network).
@MainActor
struct TrackerRefreshTests {
    private func track(
        _ progress: Double,
        sync: Int = TrackerID.aniList.rawValue,
        manga: Int64 = 1,
        status: Int = AniListStatus.reading.rawValue,
        score: Double = 0,
        start: Millis = 0
    ) -> TrackRecord {
        var record = TrackRecord(
            mangaID: manga, syncID: sync, mediaID: 10, title: "T", lastChapterRead: progress,
            totalChapters: 0, status: status, score: score, trackingURL: "https://t/10"
        )
        record.startDate = start
        return record
    }

    private func chapter(_ number: Double, read: Bool = false) -> ChapterRecord {
        var record = ChapterRecord(
            mangaID: 1,
            chapter: SChapter(url: "/c/\(number)", name: "Ch.\(number)", chapterNumber: Float(number)),
            sourceOrder: 0
        )
        record.id = Int64(number * 10)
        record.read = read
        return record
    }

    // MARK: Merge

    @Test func remoteStatusScoreAndDatesWinAndLocalIDsStay() {
        var local = track(5, start: 100)
        local.id = 42
        local.libraryID = 7
        var remote = track(8, manga: 0, status: AniListStatus.paused.rawValue, score: 85, start: 0)
        remote.finishDate = 900
        remote.title = ""
        remote.totalChapters = 120
        let result = TrackMerge.merge(local: local, remote: remote)
        #expect(result.push == nil)
        #expect(result.merged.id == 42 && result.merged.mangaID == 1 && result.merged.libraryID == 7)
        #expect(result.merged.lastChapterRead == 8)
        #expect(result.merged.status == AniListStatus.paused.rawValue)
        #expect(result.merged.score == 85)
        #expect(result.merged.totalChapters == 120)
        // A date the tracker doesn't have keeps the local one; one it has wins.
        #expect(result.merged.startDate == 100 && result.merged.finishDate == 900)
        #expect(result.merged.title == "T")
        #expect(result.changes(local))
    }

    @Test func nothingIsSentBackUnlessLocalProgressIsAhead() {
        let same = TrackMerge.merge(local: track(5, score: 70), remote: track(5, score: 70))
        #expect(same.push == nil)
        #expect(!same.changes(track(5, score: 70)))
        let remoteAhead = TrackMerge.merge(local: track(3), remote: track(9))
        #expect(remoteAhead.push == nil)
        #expect(remoteAhead.merged.lastChapterRead == 9)
    }

    @Test func localProgressAheadIsKeptAndSent() throws {
        let local = track(12)
        let remote = track(10, status: AniListStatus.planToRead.rawValue, score: 60)
        let result = TrackMerge.merge(local: local, remote: remote)
        let push = try #require(result.push)
        #expect(push.lastChapterRead == 12)
        // The tracker's score stays; planning becomes reading, as after reading in the app.
        #expect(push.score == 60)
        #expect(push.status == AniListStatus.reading.rawValue)
        #expect(result.merged == push)
    }

    // MARK: Mark-read decision

    @Test func askAlwaysAndNever() {
        let chapters = [chapter(1, read: true), chapter(2), chapter(3), chapter(4)]
        let tracks = [track(3)]
        #expect(TrackerReadDecision.decide(
            mode: .always, chapters: chapters, tracks: tracks, dismissedProgress: nil, interactive: false
        ) == .markRead(progress: 3, chapterIDs: [20, 30]))
        #expect(TrackerReadDecision.decide(
            mode: .ask, chapters: chapters, tracks: tracks, dismissedProgress: nil, interactive: true
        ) == .ask(progress: 3, count: 2))
        #expect(TrackerReadDecision.decide(
            mode: .never, chapters: chapters, tracks: tracks, dismissedProgress: nil, interactive: true
        ) == .nothing)
    }

    @Test func askNeverPromptsDuringLibraryUpdates() {
        let decision = TrackerReadDecision.decide(
            mode: .ask, chapters: [chapter(1), chapter(2)], tracks: [track(2)], dismissedProgress: nil,
            interactive: false
        )
        #expect(decision == .nothing)
    }

    @Test func aDismissedPromptReturnsOnlyWhenTheTrackerMovesOn() {
        let chapters = [chapter(1), chapter(2), chapter(3)]
        #expect(TrackerReadDecision.decide(
            mode: .ask, chapters: chapters, tracks: [track(2)], dismissedProgress: 2, interactive: true
        ) == .nothing)
        #expect(TrackerReadDecision.decide(
            mode: .ask, chapters: chapters, tracks: [track(3)], dismissedProgress: 2, interactive: true
        ) == .ask(progress: 3, count: 3))
    }

    @Test func nothingWhenLocalIsUpToDate() {
        let decision = TrackerReadDecision.decide(
            mode: .always, chapters: [chapter(1, read: true), chapter(2, read: true)], tracks: [track(2)],
            dismissedProgress: nil, interactive: true
        )
        #expect(decision == .nothing)
        #expect(TrackerReadDecision.leader([track(2), track(5, sync: 1)]) == .myAnimeList)
    }

    @Test func optionsCarryTheOldSwitchOver() throws {
        let defaults = try #require(UserDefaults(suiteName: "TrackerRefreshTests-\(UUID().uuidString)"))
        defaults.set(true, forKey: TrackingOptions.Keys.syncReadFromTrackers)
        #expect(TrackingOptions(defaults: defaults).readSyncMode == .always)
        let options = TrackingOptions(defaults: defaults)
        options.readSyncMode = .never
        options.refreshOnLibraryUpdate = true
        let reloaded = TrackingOptions(defaults: defaults)
        #expect(reloaded.readSyncMode == .never && reloaded.refreshOnLibraryUpdate)
    }

    @Test func aniListRecognisesARejectedToken() {
        #expect(AniListAPI.isUnauthorized(status: 401, messages: []))
        #expect(AniListAPI.isUnauthorized(status: 400, messages: ["Invalid token"]))
        #expect(!AniListAPI.isUnauthorized(status: 404, messages: ["Not Found."]))
    }

    // MARK: Refresher against fakes

    @Test func refresherSavesChangesAndPushesOnlyWhatsAhead() async {
        let fake = FakeTracker()
        fake.remote = [1: track(10, manga: 0, score: 90), 2: track(4, manga: 0)]
        let refresher = fake.refresher()
        let report = await refresher.refresh([track(6, manga: 1), track(8, manga: 2)])
        #expect(report.changed == 2)
        #expect(report.pushed == [.aniList])
        #expect(fake.pushed.map(\.mangaID) == [2])
        #expect(fake.pushed.first?.lastChapterRead == 8)
        #expect(Set(fake.saved.map(\.mangaID)) == [1, 2])
        #expect(fake.saved.first { $0.mangaID == 1 }?.score == 90)
    }

    @Test func entriesGoneFromTheTrackerAreLeftAlone() async {
        let fake = FakeTracker()
        let report = await fake.refresher().refresh([track(3)])
        #expect(report.changed == 0 && fake.saved.isEmpty && fake.pushed.isEmpty)
    }

    @Test func anExpiredLoginStopsFurtherRequestsToThatTracker() async {
        let fake = FakeTracker()
        fake.error = TrackerError.loginExpired(.aniList)
        let limiter = TrackerRequestLimiter(maxConcurrent: 1, spacing: .zero)
        let report = await fake.refresher(limiter: limiter).refresh((1 ... 5).map { track(1, manga: $0) })
        #expect(report.expired == [.aniList])
        #expect(fake.fetches == 1)
        #expect(report.tracks.count == 5)
    }

    @Test func repeatedFailuresSkipTheRestOfTheRun() async {
        let fake = FakeTracker()
        fake.error = TrackerError.api("down")
        let limiter = TrackerRequestLimiter(maxConcurrent: 1, spacing: .zero)
        let report = await fake.refresher(limiter: limiter).refresh((1 ... 6).map { track(1, manga: $0) })
        #expect(fake.fetches == TrackRefresher.failureLimit)
        #expect(report.failed == [.aniList])
    }

    @Test func loggedOutTrackersAreNotAsked() async {
        let fake = FakeTracker()
        fake.loggedIn = []
        _ = await fake.refresher().refresh([track(1)])
        #expect(fake.fetches == 0)
    }

    @Test func limiterCapsConcurrentRequestsPerTracker() async {
        let limiter = TrackerRequestLimiter(maxConcurrent: 2, spacing: .zero)
        let gauge = Gauge()
        await withTaskGroup(of: Void.self) { group in
            for index in 0 ..< 8 {
                group.addTask {
                    let key = index.isMultiple(of: 2) ? 1 : 2
                    await limiter.acquire(key)
                    await gauge.enter(key)
                    try? await Task.sleep(for: .milliseconds(15))
                    await gauge.leave(key)
                    await limiter.release(key)
                }
            }
        }
        #expect(await gauge.peak[1] == 2)
        #expect(await gauge.peak[2] == 2)
    }
}

/// A tracker that answers from a dictionary instead of the network.
@MainActor
private final class FakeTracker {
    var remote: [Int64: TrackRecord] = [:]
    var error: Error?
    var loggedIn: Set<TrackerID> = [.aniList]
    private(set) var fetches = 0
    private(set) var pushed: [TrackRecord] = []
    private(set) var saved: [TrackRecord] = []

    func refresher(limiter: TrackerRequestLimiter = TrackerRequestLimiter(spacing: .zero)) -> TrackRefresher {
        TrackRefresher(
            limiter: limiter,
            isAvailable: { [unowned self] in loggedIn.contains($0) },
            fetch: { [unowned self] track in
                fetches += 1
                if let error {
                    throw error
                }
                return remote[track.mangaID]
            },
            push: { [unowned self] in pushed.append($0) },
            save: { [unowned self] in saved.append($0) }
        )
    }
}

/// Counts tasks inside a section per key, remembering the most at once.
private actor Gauge {
    private var current: [Int: Int] = [:]
    private(set) var peak: [Int: Int] = [:]

    func enter(_ key: Int) {
        current[key, default: 0] += 1
        peak[key] = max(peak[key] ?? 0, current[key] ?? 0)
    }

    func leave(_ key: Int) {
        current[key, default: 0] -= 1
    }
}
