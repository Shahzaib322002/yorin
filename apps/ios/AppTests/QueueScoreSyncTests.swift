import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

struct TrackerScoreScaleTests {
    @Test func plainScalesKeepTheNumber() {
        for scale in [TrackerScoreScale.myAnimeList, .kitsu, .mangaUpdates] {
            #expect(scale.trackerScore(7) == 7)
            #expect(scale.trackerScore(nil) == 0)
            #expect(scale.personalScore(7) == 7)
            #expect(scale.personalScore(0) == nil)
        }
    }

    @Test func kitsuHalvesAndMangaUpdatesDecimalsRound() {
        // Kitsu's ratingTwenty 15 is stored as 7.5; MangaUpdates allows 8.3.
        #expect(TrackerScoreScale.kitsu.personalScore(7.5) == 8)
        #expect(TrackerScoreScale.kitsu.personalScore(1) == 1)
        #expect(TrackerScoreScale.mangaUpdates.personalScore(8.3) == 8)
        #expect(TrackerScoreScale.mangaUpdates.personalScore(9.9) == 10)
    }

    @Test func outOfRangeScoresAreClamped() {
        #expect(TrackerScoreScale.myAnimeList.trackerScore(12) == 10)
        #expect(TrackerScoreScale.myAnimeList.trackerScore(0) == 1)
        #expect(TrackerScoreScale.mangaUpdates.personalScore(0.4) == 1)
    }

    @Test func aniListTenAndHundredPointFormats() {
        for format in [AniListScoreFormat.point10, .point100, .point10Decimal] {
            let scale = TrackerScoreScale.aniList(format)
            #expect(scale.trackerScore(8) == 80)
            #expect(scale.personalScore(80) == 8)
        }
        #expect(TrackerScoreScale.aniList(.point100).personalScore(84) == 8)
        #expect(TrackerScoreScale.aniList(.point100).personalScore(85) == 9)
    }

    @Test func aniListStarsSnapToTheNearestStar() {
        let scale = TrackerScoreScale.aniList(.point5)
        #expect(scale.trackerScore(10) == 90)
        #expect(scale.trackerScore(1) == 10)
        #expect(scale.trackerScore(5) == 50)
        #expect(scale.personalScore(90) == 9)
        #expect(scale.personalScore(10) == 1)
    }

    @Test func aniListSmileysNeverBecomeNoScore() {
        let scale = TrackerScoreScale.aniList(.point3)
        #expect(scale.trackerScore(1) == 35)
        #expect(scale.trackerScore(6) == 60)
        #expect(scale.trackerScore(10) == 85)
        #expect(scale.personalScore(35) == 4)
        #expect(scale.personalScore(85) == 9)
    }

    @Test func lossyScalesStillMatchWhatWasSent() {
        // 8 on a five-star list goes out as 70 and must not look out of step afterwards.
        let scale = TrackerScoreScale.aniList(.point5)
        let sent = scale.trackerScore(8)
        #expect(scale.matches(personal: 8, trackerScore: sent))
        #expect(!scale.matches(personal: 9, trackerScore: sent))
        #expect(scale.matches(personal: nil, trackerScore: 0))
    }

    @Test func scaleForEachTracker() {
        #expect(TrackerScoreScale(.aniList, aniListFormat: .point5) == .aniList(.point5))
        #expect(TrackerScoreScale(.myAnimeList, aniListFormat: .point5) == .myAnimeList)
        #expect(TrackerScoreScale(.kitsu, aniListFormat: .point5) == .kitsu)
        #expect(TrackerScoreScale(.mangaUpdates, aniListFormat: .point5) == .mangaUpdates)
        #expect(TrackerScoreScale(.komga, aniListFormat: .point5) == nil)
    }
}

struct ScoreSyncConflictTests {
    private let scale = TrackerScoreScale.myAnimeList

    private func decide(
        personal: Int?,
        changed: Millis?,
        tracker: Double,
        seen: ScoreSyncLedger.Seen?
    ) -> ScoreSyncDecision {
        ScoreSyncLogic.decide(
            personal: personal,
            localChangedAt: changed,
            trackerScore: tracker,
            seen: seen,
            scale: scale
        )
    }

    @Test func equalScoresAreInSync() {
        #expect(decide(personal: 7, changed: 500, tracker: 7, seen: nil) == .inSync)
        #expect(decide(personal: nil, changed: nil, tracker: 0, seen: nil) == .inSync)
    }

    @Test func noPersonalScoreTakesTheTrackers() {
        #expect(decide(personal: nil, changed: nil, tracker: 6, seen: nil) == .takeTracker(6))
        #expect(decide(personal: nil, changed: 900, tracker: 6, seen: .init(score: 6, at: 100)) == .takeTracker(6))
    }

    @Test func newerTrackerChangeWins() {
        let seen = ScoreSyncLedger.Seen(score: 7, at: 1000)
        #expect(decide(personal: 7, changed: 500, tracker: 9, seen: seen) == .takeTracker(9))
        #expect(decide(personal: 7, changed: 1000, tracker: 9, seen: seen) == .takeTracker(9))
        #expect(decide(personal: 7, changed: nil, tracker: 9, seen: seen) == .takeTracker(9))
    }

    @Test func newerLocalChangeIsSent() {
        let seen = ScoreSyncLedger.Seen(score: 7, at: 1000)
        // Changed here after the last sync, tracker unchanged: the earlier send failed.
        #expect(decide(personal: 8, changed: 2000, tracker: 7, seen: seen) == .pushLocal)
        // Both changed since the last sync: the personal change counts as newer.
        #expect(decide(personal: 8, changed: 2000, tracker: 9, seen: seen) == .pushLocal)
        // Linked after the change was made: nothing seen yet, the change is known.
        #expect(decide(personal: 8, changed: 2000, tracker: 5, seen: nil) == .pushLocal)
    }

    @Test func unknownHistoryIsLeftAlone() {
        #expect(decide(personal: 8, changed: nil, tracker: 5, seen: nil) == .keep)
        #expect(decide(personal: 8, changed: 500, tracker: 5, seen: .init(score: 5, at: 1000)) == .keep)
    }

    @Test func trackerClearingItsScoreKeepsThePersonalOne() {
        #expect(decide(personal: 8, changed: 500, tracker: 0, seen: .init(score: 8, at: 1000)) == .keep)
    }
}

struct QueueDownloadLogicTests {
    private func chapter(_ id: Int64, order: Int, read: Bool = false) -> ChapterRecord {
        var chapter = ChapterRecord(
            mangaID: 1,
            chapter: SChapter(url: "/c/\(id)", name: "Ch. \(id)"),
            sourceOrder: order
        )
        chapter.id = id
        chapter.read = read
        return chapter
    }

    /// Newest first, as the database returns them: chapter 1 is the oldest.
    private func series(readUpTo: Int64, total: Int64 = 8) -> [ChapterRecord] {
        (1 ... total).reversed().map { chapter($0, order: Int(total - $0), read: $0 <= readUpTo) }
    }

    @Test func takesTheNextUnreadChaptersInReadingOrder() {
        let picked = QueueDownloadLogic.selection(series(readUpTo: 3), count: 2) { _ in false }
        #expect(picked.compactMap(\.id) == [4, 5])
    }

    @Test func downloadedChaptersCountButAreNotDownloadedAgain() {
        let picked = QueueDownloadLogic.selection(series(readUpTo: 3), count: 3) { $0.id == 4 }
        #expect(picked.compactMap(\.id) == [5, 6])
    }

    @Test func neverPicksReadChapters() {
        var chapters = series(readUpTo: 2)
        // Chapter 5 was read out of order.
        if let index = chapters.firstIndex(where: { $0.id == 5 }) {
            chapters[index].read = true
        }
        let picked = QueueDownloadLogic.selection(chapters, count: 5) { _ in false }
        #expect(picked.compactMap(\.id) == [6, 7, 8])
        #expect(picked.allSatisfy { !$0.read })
    }

    @Test func nothingWhenCaughtUpOrOff() {
        #expect(QueueDownloadLogic.selection(series(readUpTo: 8), count: 5) { _ in false }.isEmpty)
        #expect(QueueDownloadLogic.selection(series(readUpTo: 2), count: 0) { _ in false }.isEmpty)
    }

    @Test func chargingRule() {
        #expect(QueueDownloadLogic.allowed(enabled: true, onlyWhileCharging: false, charging: false))
        #expect(QueueDownloadLogic.allowed(enabled: true, onlyWhileCharging: true, charging: true))
        #expect(!QueueDownloadLogic.allowed(enabled: true, onlyWhileCharging: true, charging: false))
        #expect(!QueueDownloadLogic.allowed(enabled: false, onlyWhileCharging: false, charging: true))
    }
}
