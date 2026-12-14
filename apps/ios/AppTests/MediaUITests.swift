import Foundation
import MangaData
import MediaCore
import MediaRuntime
import SwiftUI
import Testing
@testable import Tachiyomi

@MainActor
struct MediaModeStoreTests {
    private func makeStore() throws -> (MediaModeStore, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: "MediaModeStoreTests-\(UUID().uuidString)"))
        return (MediaModeStore(defaults: defaults), defaults)
    }

    @Test func onByDefaultAndOffMeansMangaWhateverWasPicked() throws {
        let (store, defaults) = try makeStore()
        // On by default (never set by the user).
        #expect(store.featureEnabled)
        store.featureEnabled = false
        #expect(store.mode == .manga)
        #expect(!store.select(.anime))
        #expect(store.mode == .manga)
        store.featureEnabled = true
        #expect(store.select(.anime))
        #expect(store.mode == .anime)
        store.featureEnabled = false
        #expect(store.mode == .manga)
        #expect(defaults.bool(forKey: MediaModeStore.enabledKey) == false)
        // The pick is remembered for when it's on again.
        store.featureEnabled = true
        #expect(store.mode == .anime)
    }

    @Test func modeAndSwitchAreRemembered() throws {
        let (store, defaults) = try makeStore()
        store.featureEnabled = true
        store.select(.moviesTV)
        let again = MediaModeStore(defaults: defaults)
        #expect(again.featureEnabled)
        #expect(again.mode == .moviesTV)
    }

    @Test func hiddenModesLeaveTheChipAndFallBackToManga() throws {
        let (store, defaults) = try makeStore()
        store.featureEnabled = true
        store.select(.moviesTV)
        store.setHidden(.moviesTV, true)
        #expect(store.visibleModes == [.manga, .anime])
        #expect(store.mode == .manga)
        #expect(!store.select(.moviesTV))
        #expect(MediaModeStore(defaults: defaults).hiddenModes == [.moviesTV])
        // Manga can be turned off too (Settings › Modes); the mode falls back to the first one that is on.
        store.setHidden(.manga, true)
        #expect(store.visibleModes == [.anime])
        #expect(store.mode == .anime)
        #expect(!store.chipEnabled)
    }

    @Test func modesKeepAnimeApartFromMoviesAndTV() {
        #expect(MediaMode.anime.kinds == [.anime])
        #expect(MediaMode.moviesTV.kinds == [.tv, .movie])
        #expect(MediaMode.manga.kinds.isEmpty)
        #expect(RootView.Tab.library.systemImage(mode: .anime) == "play.rectangle.on.rectangle.fill")
        #expect(RootView.Tab.recents.systemImage(mode: .anime) == RootView.Tab.recents.systemImage)
    }

    @Test func eachTabKeepsAStackPerMode() {
        var store = ModePathStore()
        var manga: [RootView.Tab: NavigationPath] = [
            .library: NavigationPath([Route.stats]),
            .settings: NavigationPath([Route.librarySettings]),
        ]
        let anime = store.swap(manga, from: .manga, to: .anime)
        #expect(anime[.library] == nil)
        #expect(anime[.settings]?.count == 1)
        var animePaths = anime
        animePaths[.library] = NavigationPath([Route.mediaSource(id: 1), Route.mediaSourceSettings(id: 1)])
        manga = store.swap(animePaths, from: .anime, to: .manga)
        #expect(manga[.library]?.count == 1)
        let back = store.swap(manga, from: .manga, to: .anime)
        #expect(back[.library]?.count == 2)
    }
}

struct MediaLibraryGroupingTests {
    private func category(_ id: Int64, _ name: String, order: Int) -> MediaCategoryRecord {
        var record = MediaCategoryRecord(name: name, order: order)
        record.id = id
        return record
    }

    private var categories: [MediaCategoryRecord] {
        MediaStatus.allCases.enumerated().map { category(Int64($0.offset + 1), $0.element.rawValue, order: $0.offset) }
            + [category(10, "Rewatch", order: 5)]
    }

    @Test func uncategorisedEntriesGoWhereTheirProgressSays() {
        let items = [
            MediaLibraryItem(id: 1, title: "Started", seen: 3, total: 12, lastSeen: 5),
            MediaLibraryItem(id: 2, title: "Untouched", total: 12),
            MediaLibraryItem(id: 3, title: "Done", seen: 12, total: 12, lastSeen: 2),
            MediaLibraryItem(id: 4, title: "Paused", seen: 1, total: 12, categoryIDs: [4]),
            MediaLibraryItem(id: 5, title: "Again", seen: 12, total: 12, categoryIDs: [10]),
        ]
        let tabs = MediaLibraryGrouping.tabs(categories: categories, items: items)
        let byName = Dictionary(uniqueKeysWithValues: tabs.map { ($0.name, $0.items.map(\.id)) })
        #expect(tabs.map(\.name) == ["Watching", "Plan to watch", "Completed", "On hold", "Dropped", "Rewatch"])
        #expect(byName["Watching"] == [1])
        #expect(byName["Plan to watch"] == [2])
        #expect(byName["Completed"] == [3])
        #expect(byName["On hold"] == [4])
        #expect(byName["Dropped"] == [])
        #expect(byName["Rewatch"] == [5])
    }

    @Test func missingDefaultsAndSorting() {
        #expect(MediaLibraryGrouping.missingDefaults(in: []) == MediaStatus.allCases)
        #expect(MediaLibraryGrouping.missingDefaults(in: categories).isEmpty)
        let sorted = MediaLibraryGrouping.sorted([
            MediaLibraryItem(id: 1, title: "B"),
            MediaLibraryItem(id: 2, title: "A"),
            MediaLibraryItem(id: 3, title: "C", lastSeen: 9),
        ])
        #expect(sorted.map(\.id) == [3, 2, 1])
    }

    @Test func shelvesSplitShowsFromMovies() {
        #expect(MediaShelf.shows.includes(.tv) && !MediaShelf.shows.includes(.movie))
        #expect(MediaShelf.movies.includes(.movie) && !MediaShelf.movies.includes(.tv))
        #expect(MediaShelf.all.includes(.tv) && MediaShelf.all.includes(.movie))
    }

    @Test func captionsReadLikeTheDesign() {
        #expect(MediaTimeText.caption(kind: .anime, number: 5, season: 1, remainingMs: 720_000) == "S1·E5 · 12m left")
        #expect(MediaTimeText.caption(kind: .anime, number: 5, season: -1, remainingMs: 0) == "E5")
        #expect(MediaTimeText.caption(kind: .movie, number: 1, season: nil, remainingMs: 3_720_000)
            == "Movie · 1h 2m left")
        #expect(MediaTimeText.duration(40000) == "40s")
    }
}

struct MediaPlaybackMappingTests {
    private func episode(_ id: Int64, _ number: Double, season: Double = 0, seen: Bool = false, at: Int64 = 0)
        -> MediaEpisodeRecord {
        var record = MediaEpisodeRecord(
            mediaID: 7,
            url: "/ep/\(id)",
            name: "Episode \(Int(number))",
            episodeNumber: number
        )
        record.id = id
        record.seasonNumber = season
        record.seen = seen
        record.positionMs = at
        record.durationMs = 1_440_000
        record.filler = number == 3
        return record
    }

    private var media: MediaRecord {
        var record = MediaRecord(kind: .anime, sourceID: 42, url: "/show", title: "Show")
        record.id = 7
        return record
    }

    @Test func episodesMapInWatchingOrder() {
        let mapped = MediaPlaybackBuilder.playerEpisodes([episode(3, 2), episode(1, 1, season: 1), episode(2, 3)])
        #expect(mapped.map(\.id) == [3, 2, 1])
        #expect(mapped.last?.shortLabel == "S1·E1")
        #expect(mapped[1].filler)
        #expect(mapped[0].durationMs == 1_440_000)
    }

    @Test func resumePicksTheUnfinishedOrNextEpisode() {
        let list = MediaPlaybackBuilder.playerEpisodes([
            episode(1, 1, seen: true), episode(2, 2, at: 300_000), episode(3, 3),
        ])
        #expect(MediaPlaybackBuilder.resumeEpisode(list, lastWatchedID: 2)?.id == 2)
        let after = MediaPlaybackBuilder.playerEpisodes([episode(1, 1, seen: true), episode(2, 2), episode(3, 3)])
        #expect(MediaPlaybackBuilder.resumeEpisode(after, lastWatchedID: 1)?.id == 2)
        #expect(MediaPlaybackBuilder.resumeEpisode(after, lastWatchedID: nil)?.id == 2)
    }

    @Test func detailBuildsASessionThatResolvesThroughTheSource() async throws {
        let calls = CallRecorder()
        let options = MediaPlaybackBuilder.Options(
            startEpisodeID: nil,
            lastWatchedID: 2,
            malID: 52991,
            preferredKind: .dub
        )
        let session = try MediaPlaybackBuilder.session(
            media: media,
            episodes: [episode(1, 1, seen: true), episode(2, 2, at: 60000), episode(3, 3)],
            options: options,
            store: nil
        ) { url, category in
            await calls.record("\(url)|\(category ?? "")")
            return [MediaStream(url: "https://cdn.test/\(url).m3u8", kind: .dub)]
        }
        #expect(session.mediaID == 7)
        #expect(session.title == "Show")
        #expect(session.startEpisodeID == 2)
        #expect(session.malID == 52991)
        #expect(session.preferredKind == .dub)
        #expect(session.episodes.count == 3)
        let streams = try await session.resolve(session.episodes[2])
        #expect(streams.first?.kind == .dub)
        #expect(await calls.values == ["/ep/3|dub"])
    }

    @Test func incognitoDropsTheStore() throws {
        let options = MediaPlaybackBuilder.Options(startEpisodeID: 1, incognito: true)
        let session = try MediaPlaybackBuilder.session(
            media: media,
            episodes: [episode(1, 1)],
            options: options,
            store: RecordingStore()
        ) { _, _ in [] }
        #expect(session.store == nil)
        #expect(session.incognito)
        #expect(throws: MediaPlaybackError.self) {
            try MediaPlaybackBuilder.session(media: media, episodes: [], options: options, store: nil) { _, _ in [] }
        }
    }

    private actor CallRecorder {
        var values: [String] = []
        func record(_ value: String) {
            values.append(value)
        }
    }

    private struct RecordingStore: PlaybackStore {
        func saveProgress(episodeID _: Int64, _: MediaProgress) async throws {}
    }
}

struct MediaRepoScreenTests {
    @Test func pastedAddressesAreNormalised() {
        #expect(MediaRepoInput.normalize("  repo.example.com/media.json ")?.absoluteString
            == "https://repo.example.com/media.json")
        #expect(MediaRepoInput.normalize("http://x.dev/index.json")?.scheme == "http")
        #expect(MediaRepoInput.normalize("ftp://x.dev/index.json") == nil)
        #expect(MediaRepoInput.normalize("not a url") == nil)
        #expect(MediaRepoInput.normalize("localhost") == nil)
    }

    @Test func validationNamesTheProblem() {
        let existing = ["https://repo.example.com/media.json/"]
        #expect(MediaRepoInput.validate(" ", existing: existing) == .failure(.empty))
        #expect(MediaRepoInput.validate("nope nope", existing: existing) == .failure(.invalid))
        #expect(MediaRepoInput
            .validate("http://REPO.example.com/media.json", existing: existing) == .failure(.duplicate))
        #expect((try? MediaRepoInput.validate("other.example.com/i.json", existing: existing).get())?.host
            == "other.example.com")
        #expect(MediaRepoInput.formatLabel("zangetsu").contains("unverified"))
    }

    @Test func extensionRowsGroupByLanguageAndFilterByType() throws {
        let data = Data("""
        [{"kind":"media","id":"a","name":"Beta","lang":"en","type":"anime","file":"a.js","sha256":"aa","versionCode":1},
         {"kind":"media","id":"b","name":"Alpha","lang":"en","type":["anime","movie"],"file":"b.js","sha256":"bb"},
         {"kind":"media","id":"c","name":"Gamma","lang":"ja","type":"anime","file":"c.js","sha256":"cc"}]
        """.utf8)
        let index = try MediaRepoParser.parse(data, repository: #require(URL(string: "https://r.test/media.json")))
        let rows = index.entries.map { MediaExtensionsModel.Row(entry: $0, installed: false, hasUpdate: false) }
        let sections = MediaExtensionsModel.sections(rows)
        #expect(sections.map(\.lang) == ["en", "ja"])
        #expect(sections[0].rows.map(\.entry.name) == ["Alpha", "Beta"])
        #expect(MediaExtensionsModel.filter(rows, type: "movie").map(\.entry.name) == ["Alpha"])
        #expect(MediaExtensionsModel.filter(rows, type: "all").count == 3)
    }

    @Test func settingFieldsFollowTheDefinition() throws {
        let defs = try (JSONValue.parse("""
        [{"key":"a","type":"text","default":3},{"key":"b","type":"secret"},{"key":"c","type":"bool"},
         {"key":"d","type":"enum","options":[{"value":"x"}]},{"key":"e","type":"text","secret":true},{"key":"f"}]
        """).array ?? []).map(MediaSettingDef.init(json:))
        #expect(defs.map(MediaSettingField.kind(of:)) == [.number, .secret, .toggle, .choice, .secret, .text])
        #expect(MediaSettingField.numberText(.number(3)) == "3")
        #expect(MediaSettingField.numberText(.number(2.5)) == "2.5")
    }
}

@MainActor
struct MediaWhatsNewTests {
    @Test func theMediaShowcaseLeadsWithItsSwitch() throws {
        let notes = try #require(ReleaseNotes.all.first { $0.id == "2026-11-media" })
        #expect(notes.showcase == .media)
        #expect(notes.switches == [.media])
        #expect(FeatureSwitch.media.title == "Anime, Movies & TV")
        #expect(MediaShowcaseView.Page.allCases.first == .hero)
        #expect(MediaShowcaseView.Page.allCases.count >= 5)
        #expect(
            ReleaseNotes.all.filter { $0.showcase != nil }.map(\.id) == ["2026-12-accounts", "2026-11-yorin", "2026-11-media"]
        )
    }
}
