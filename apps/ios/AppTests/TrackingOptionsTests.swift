import Foundation
import MangaCore
import MangaData
import Testing
@testable import Tachiyomi

@MainActor
struct TrackingOptionsTests {
    private func chapter(_ number: Double, manga: Int64 = 1, read: Bool = false, id: Int64? = nil) -> ChapterRecord {
        var record = ChapterRecord(
            mangaID: manga,
            chapter: SChapter(url: "/c/\(number)", name: "Ch.\(number)", chapterNumber: Float(number)),
            sourceOrder: 0
        )
        record.id = id ?? Int64(number * 10)
        record.read = read
        return record
    }

    private func track(_ progress: Double, sync: Int = 2) -> TrackRecord {
        TrackRecord(mangaID: 1, syncID: sync, mediaID: 1, title: "T", lastChapterRead: progress)
    }

    @Test func defaultsMatchJ2KAndUseItsKeys() throws {
        let defaults = try #require(UserDefaults(suiteName: "TrackingOptionsTests-\(UUID().uuidString)"))
        let options = TrackingOptions(defaults: defaults)
        #expect(options.autoUpdateTrack)
        #expect(!options.trackMarkedAsRead)
        #expect(options.readSyncMode == .ask)
        #expect(!options.refreshOnLibraryUpdate)
        options.autoUpdateTrack = false
        options.trackMarkedAsRead = true
        #expect(defaults.object(forKey: "pref_auto_update_manga_sync_key") as? Bool == false)
        #expect(defaults.object(forKey: "track_marked_as_read") as? Bool == true)
        let reloaded = TrackingOptions(defaults: defaults)
        #expect(!reloaded.autoUpdateTrack && reloaded.trackMarkedAsRead)
    }

    @Test func markedReadSendsHighestNumberPerManga() {
        let chapters = [
            chapter(3), chapter(7), chapter(5),
            chapter(2, manga: 9), chapter(-1, manga: 9), chapter(0, manga: 4),
        ]
        #expect(TrackingOptions.highestMarkedRead(chapters) == [1: 7, 9: 2])
        #expect(TrackingOptions.highestMarkedRead([]).isEmpty)
    }

    @Test func readBehindListsUnreadChaptersUpToTheFurthestTracker() throws {
        let chapters = [
            chapter(1, read: true), chapter(2), chapter(2.5), chapter(3), chapter(4), chapter(-1),
        ]
        let behind = try #require(TrackingOptions.readBehind(chapters: chapters, tracks: [track(2), track(3, sync: 1)]))
        #expect(behind.progress == 3)
        #expect(Set(behind.chapterIDs) == [20, 25, 30])
    }

    @Test func readBehindIsNilWhenNothingToMark() {
        let chapters = [chapter(1, read: true), chapter(2, read: true), chapter(3)]
        #expect(TrackingOptions.readBehind(chapters: chapters, tracks: [track(2)]) == nil)
        #expect(TrackingOptions.readBehind(chapters: chapters, tracks: [track(0)]) == nil)
        #expect(TrackingOptions.readBehind(chapters: chapters, tracks: []) == nil)
    }

    @Test func progressedUsesEachTrackersStatuses() throws {
        var planned = TrackRecord(mangaID: 1, syncID: 3, mediaID: 1, title: "K", totalChapters: 10, status: 5)
        let kitsu = try #require(TrackingManager.progressed(planned, chapter: 10))
        #expect(kitsu.status == KitsuStatus.completed.rawValue)
        planned = TrackRecord(mangaID: 1, syncID: 7, mediaID: 1, title: "M", status: 1)
        let mangaUpdates = try #require(TrackingManager.progressed(planned, chapter: 4))
        #expect(mangaUpdates.status == MangaUpdatesStatus.reading.rawValue)
        #expect(mangaUpdates.lastChapterRead == 4)
    }

    @Test func networkErrorsNameTheStep() {
        let timeout = TrackerHTTP.describe(URLError(.timedOut), step: "Exchanging the code", host: "myanimelist.net")
        #expect(timeout.localizedDescription.hasPrefix("Exchanging the code timed out: myanimelist.net didn't answer"))
        let offline = TrackerHTTP.describe(URLError(.notConnectedToInternet), step: "Searching Kitsu", host: nil)
        #expect(offline.localizedDescription == "Searching Kitsu failed: you're offline.")
        #expect(TrackerHTTP.describe(URLError(.cancelled), step: "x", host: nil) is CancellationError)
        #expect(TrackerHTTP.session.configuration.timeoutIntervalForRequest == TrackerHTTP.requestTimeout)
        #expect(TrackerHTTP.session.configuration.httpShouldSetCookies == false)
    }
}
