import Foundation
import MangaData
import MediaRuntime
import Testing
@testable import Tachiyomi

@MainActor
struct MediaUpdateTests {
    static func detail(episodes count: Int, anilist: Int? = nil) throws -> MediaDetail {
        let episodes = (1 ... count).map { #"{"number": \#($0), "url": "/e/\#($0)", "title": "Episode \#($0)"}"# }
        let anilistField = anilist.map { #", "anilistId": \#($0)"# } ?? ""
        let list = episodes.joined(separator: ",")
        let json = #"{"title": "Show", "url": "/show", "episodes": [\#(list)]\#(anilistField)}"#
        return try MediaDetail(json: JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    func makeService() -> (MediaUpdateService, AppPreferences) {
        let suite = "media-update-tests-\(UUID().uuidString)"
        let preferences = AppPreferences(defaults: UserDefaults(suiteName: suite)!)
        preferences.libraryUpdateInterval = 0
        return (MediaUpdateService(defaults: UserDefaults(suiteName: suite)!), preferences)
    }

    // MARK: Diffing

    @Test func firstSyncIsNeverNew() {
        #expect(MediaUpdateDiff.newEpisodeURLs(stored: [], incoming: ["/e/1", "/e/2"]).isEmpty)
        #expect(MediaUpdateDiff.newEpisodeURLs(stored: ["/e/1"], incoming: ["/e/1", "/e/2", "/e/2", "/e/3"])
            == ["/e/2", "/e/3"])
    }

    @Test func automaticRefreshWaitsForTheInterval() {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(MediaUpdateDiff.isDue(last: 0, interval: 3600, now: now))
        #expect(!MediaUpdateDiff.isDue(last: 100_000 - 1800, interval: 3600, now: now))
        #expect(MediaUpdateDiff.isDue(last: 100_000 - 3600, interval: 3600, now: now))
    }

    @Test func notificationsNeedAnAutomaticRunAndTheToggle() {
        let (_, preferences) = makeService()
        preferences.libraryUpdateInterval = 24
        preferences.mediaUpdateNotifications = true
        #expect(MediaUpdateService.shouldPostNotifications(trigger: .background, preferences: preferences))
        #expect(MediaUpdateService.shouldPostNotifications(trigger: .launch, preferences: preferences))
        #expect(!MediaUpdateService.shouldPostNotifications(trigger: .manual, preferences: preferences))
        preferences.mediaUpdateNotifications = false
        #expect(!MediaUpdateService.shouldPostNotifications(trigger: .background, preferences: preferences))
        preferences.mediaUpdateNotifications = true
        preferences.libraryUpdateInterval = 0
        #expect(!MediaUpdateService.shouldPostNotifications(trigger: .background, preferences: preferences))
    }

    @Test func serviceStoresNewEpisodesButNotTheFirstSync() async throws {
        let app = AppModel.preview()
        let database = app.database
        var record = MediaRecord(kind: .anime, sourceID: 7, url: "/show", title: "Show")
        record = try await database.networkToLocalMedia(record)
        let id = try #require(record.id)
        try await database.setMediaFavorite(mediaID: id, true, now: 1)
        let (service, preferences) = makeService()

        let count = EpisodeCount()
        let fetcher: MediaUpdateService.Fetcher = { _ in
            let detail = try Self.detail(episodes: count.value, anilist: 21)
            return (detail, detail.episodes)
        }
        let first = await service.refresh(app: app, preferences: preferences, trigger: .manual, fetcher: fetcher)
        #expect(first.isEmpty)
        #expect(try await database.episodes(mediaID: id).count == 10)
        #expect(try await database.mediaLibrary().first?.newEpisodes == 0)
        #expect(try await database.externalIDs(mediaID: id)[MediaExternalProvider.anilist] == "21")

        count.value = 12
        let second = await service.refresh(app: app, preferences: preferences, trigger: .manual, fetcher: fetcher)
        #expect(second.count == 1)
        #expect(second.first?.episodes.map(\.number) == [12, 11])
        #expect(try MediaUpdateNotificationText.body(#require(second.first)) == "E12 · and 1 more")
        #expect(try await database.mediaLibrary().first?.newEpisodes == 2)
        let updates = try await database.mediaEpisodeUpdates(since: 0)
        #expect(updates.map(\.episode.episodeNumber).sorted() == [11, 12])
        #expect(service.lastRun > 0)
    }

    @Test func badgeCountsOnlyEpisodesFetchedAfterTheLastWatch() async throws {
        let database = try AppDatabase.inMemory()
        var record = MediaRecord(kind: .anime, sourceID: 7, url: "/show", title: "Show")
        record = try await database.networkToLocalMedia(record)
        let id = try #require(record.id)
        try await database.setMediaFavorite(mediaID: id, true, now: 10)
        let list = (1 ... 4).map { MediaEpisodeRecord(mediaID: id, url: "/e/\($0)", name: "E\($0)") }
        try await database.syncEpisodes(Array(list.prefix(2)), mediaID: id, now: 50)
        try await database.syncEpisodes(Array(list.prefix(3)), mediaID: id, now: 100)
        // Watched E1 after E3 arrived: E3 no longer counts as new.
        let first = try #require(try await database.episodes(mediaID: id).first?.id)
        try await database.saveProgress(episodeID: first, MediaProgress(positionMs: 1, durationMs: 2), at: 150)
        try await database.syncEpisodes(list, mediaID: id, now: 200)
        let row = try #require(try await database.mediaLibrary().first)
        #expect(row.unseen == 4)
        #expect(row.newEpisodes == 1)
        #expect(MediaLibraryItem(row).newEpisodes == 1)
    }

    // MARK: Grouping

    @Test func updatesGroupByDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_700_000_000) // a Tuesday afternoon, UTC
        func item(_ id: Int64, hoursAgo: Double) -> MediaUpdateItem {
            var episode = MediaEpisodeRecord(mediaID: 1, url: "/e/\(id)", name: "E\(id)", episodeNumber: Double(id))
            episode.id = id
            episode.dateFetch = Millis((now.timeIntervalSince1970 - hoursAgo * 3600) * 1000)
            return MediaUpdateItem(
                media: MediaRecord(kind: .anime, sourceID: 1, url: "/m", title: "M"),
                episode: episode
            )
        }
        let groups = MediaUpdateDays.group(
            [
                item(1, hoursAgo: 1),
                item(2, hoursAgo: 30),
                item(3, hoursAgo: 80),
                item(4, hoursAgo: 240),
                item(5, hoursAgo: 2),
            ],
            now: now,
            calendar: calendar
        )
        #expect(groups.map(\.section) == [.today, .yesterday, .thisWeek, .earlier])
        #expect(groups[0].items.map(\.id) == [1, 5])
    }

    // MARK: Upcoming

    @Test func countdownFormatting() {
        let now = Date(timeIntervalSince1970: 0)
        func text(_ seconds: Double, _ episode: Int = 12) -> String {
            MediaCountdown.text(episode: episode, airingAt: now.addingTimeInterval(seconds), now: now)
        }
        #expect(text(2 * 86400 + 4 * 3600 + 59) == "E12 in 2d 4h")
        #expect(text(3 * 86400 + 30) == "E12 in 3d")
        #expect(text(5 * 3600 + 12 * 60, 3) == "E3 in 5h 12m")
        #expect(text(2 * 3600) == "E12 in 2h")
        #expect(text(12 * 60 + 5, 3) == "E3 in 12m")
        #expect(text(20) == "E12 in 1m")
        #expect(text(0) == "E12 airing now")
        #expect(text(-600) == "E12 airing now")
    }

    @Test func aniListScheduleParsing() {
        let json = #"""
        {"data": {"Page": {"media": [
          {"id": 21, "nextAiringEpisode": {"episode": 1100, "airingAt": 1700000000}},
          {"id": 5, "nextAiringEpisode": null}
        ]}}}
        """#
        let parsed = AniListAiringClient.parse(Data(json.utf8))
        #expect(parsed.count == 1)
        #expect(parsed[21]?.episode == 1100)
        #expect(parsed[21]?.airingAt == Date(timeIntervalSince1970: 1_700_000_000))
    }

    @Test func notificationSummary() {
        let one = UpdatedMedia(mediaID: 1, title: "A", episodes: [.init(id: 1, number: 13, name: "E13")])
        let two = UpdatedMedia(mediaID: 2, title: "B", episodes: [
            .init(id: 3, number: 5, name: "E5"), .init(id: 2, number: 4, name: "E4"),
        ])
        let summary = MediaUpdateNotificationText.summary([one, two])
        #expect(summary?.title == "3 new episodes")
        #expect(summary?.body == "A (1), B (2)")
        #expect(MediaUpdateNotificationText.body(one) == "E13")
        #expect(MediaUpdateNotificationText.summary([]) == nil)
    }
}

@MainActor
private final class EpisodeCount {
    var value = 10
}
