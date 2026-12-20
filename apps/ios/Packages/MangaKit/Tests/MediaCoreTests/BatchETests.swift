import Foundation
@testable import MediaCore
import Testing

/// Batch E: the episodes each "Download…" choice queues, and the player's full screen orientation.
struct EpisodeBulkDownloadTests {
    private typealias Entry = EpisodeBulkDownload.Entry

    /// 1–12, 1–3 watched.
    private static let started: [Entry] = (1 ... 12).map { Entry(id: Int64($0), seen: $0 <= 3) }

    @Test func nextFiveStartsAfterTheLastWatched() {
        #expect(EpisodeBulkDownload.next5.episodes(Self.started) == [4, 5, 6, 7, 8])
        #expect(EpisodeBulkDownload.next10.episodes(Self.started) == [4, 5, 6, 7, 8, 9, 10, 11, 12])
    }

    @Test func nextFromTheStartWhenNothingIsWatched() {
        let fresh = (1 ... 7).map { Entry(id: Int64($0), seen: false) }
        #expect(EpisodeBulkDownload.next5.episodes(fresh) == [1, 2, 3, 4, 5])
    }

    @Test func nextSkipsEpisodesSkippedBeforeTheLastWatched() {
        // 2 was skipped, 4 watched: next starts at 5.
        let entries = [Entry(id: 1, seen: true), Entry(id: 2, seen: false), Entry(id: 3, seen: true),
                       Entry(id: 4, seen: true), Entry(id: 5, seen: false), Entry(id: 6, seen: false)]
        #expect(EpisodeBulkDownload.next5.episodes(entries) == [5, 6])
        #expect(EpisodeBulkDownload.unwatched.episodes(entries) == [2, 5, 6])
    }

    @Test func downloadedCountTowardNextButAreNotQueuedAgain() {
        var entries = Self.started
        entries[3].downloaded = true // 4
        entries[5].downloaded = true // 6
        #expect(EpisodeBulkDownload.next5.episodes(entries) == [5, 7, 8])
        #expect(EpisodeBulkDownload.all.episodes(entries).count == 10)
    }

    @Test func allAndAllWatchedShow() {
        let watched = (1 ... 4).map { Entry(id: Int64($0), seen: true) }
        #expect(EpisodeBulkDownload.next5.episodes(watched).isEmpty)
        #expect(EpisodeBulkDownload.unwatched.episodes(watched).isEmpty)
        #expect(EpisodeBulkDownload.all.episodes(watched) == [1, 2, 3, 4])
    }

    @Test func selectedKeepsWatchingOrder() {
        var entries = Self.started
        entries[8].downloaded = true // 9
        #expect(EpisodeBulkDownload.selected([11, 2, 9, 7], from: entries) == [2, 7, 11])
        #expect(EpisodeBulkDownload.selected([], from: entries).isEmpty)
    }

    @Test func titles() {
        #expect(EpisodeBulkDownload.allCases.map(\.title) == ["Next 5", "Next 10", "All unwatched", "All"])
    }
}

struct PlayerFullScreenPolicyTests {
    @Test func startInFullScreenOffAlwaysOpensTheWatchPage() {
        for phone in [true, false] {
            for landscape in [true, false] {
                #expect(PlayerFullScreenPolicy.opening(
                    startInFullScreen: false, phone: phone, windowIsLandscape: landscape
                ) == .watchPage)
            }
        }
    }

    @Test func startInFullScreenTurnsAPhoneAndFillsAnIPadWindow() {
        #expect(PlayerFullScreenPolicy
            .opening(startInFullScreen: true, phone: true, windowIsLandscape: false) == .rotate)
        #expect(PlayerFullScreenPolicy
            .opening(startInFullScreen: true, phone: false, windowIsLandscape: false) == .fillWindow)
        // Already wide: nothing to do, the player lays out full screen.
        #expect(PlayerFullScreenPolicy
            .opening(startInFullScreen: true, phone: true, windowIsLandscape: true) == .watchPage)
        #expect(PlayerFullScreenPolicy
            .opening(startInFullScreen: true, phone: false, windowIsLandscape: true) == .watchPage)
    }

    @Test func entersLandscapeAndLeavesToPortrait() {
        #expect(PlayerFullScreenPolicy.target(enteringFullScreen: true) == .landscape)
        #expect(PlayerFullScreenPolicy.target(enteringFullScreen: false) == .portrait)
    }

    @Test func rotationLockKeepsFullScreen() {
        // With the rotation lock on the device keeps saying portrait: landscape never lets go.
        #expect(!PlayerFullScreenPolicy.releases(target: .landscape, device: .portrait))
        #expect(!PlayerFullScreenPolicy.releases(target: .landscape, device: .flat))
        #expect(PlayerFullScreenPolicy.releases(target: .landscape, device: .landscape))
        #expect(PlayerFullScreenPolicy.releases(target: .portrait, device: .portrait))
        #expect(!PlayerFullScreenPolicy.releases(target: .portrait, device: .landscape))
        #expect(!PlayerFullScreenPolicy.releases(target: .portrait, device: .portraitUpsideDown))
    }

    @Test func refusedRotationFillsThePortraitWindow() {
        #expect(PlayerFullScreenPolicy.fillsWindow(rotationRefused: true, windowIsLandscape: false))
        #expect(!PlayerFullScreenPolicy.fillsWindow(rotationRefused: true, windowIsLandscape: true))
        #expect(!PlayerFullScreenPolicy.fillsWindow(rotationRefused: false, windowIsLandscape: false))
        #expect(PlayerFullScreenPolicy.isFullScreen(width: 390, height: 844, forced: true))
        #expect(PlayerFullScreenPolicy.isFullScreen(width: 844, height: 390, forced: false))
        #expect(!PlayerFullScreenPolicy.isFullScreen(width: 390, height: 844, forced: false))
    }

    @Test func backLeavesFullScreenFirst() {
        // A phone in full screen: back returns to the portrait watch page.
        #expect(PlayerFullScreenPolicy.backExitsFullScreen(fullScreen: true, phone: true, fillsWindow: false))
        // A window filled by full screen (an iPad that couldn't turn) shrinks back too.
        #expect(PlayerFullScreenPolicy.backExitsFullScreen(fullScreen: true, phone: false, fillsWindow: true))
        // Portrait closes the player; an iPad held in landscape has no portrait page to go back to.
        #expect(!PlayerFullScreenPolicy.backExitsFullScreen(fullScreen: false, phone: true, fillsWindow: false))
        #expect(!PlayerFullScreenPolicy.backExitsFullScreen(fullScreen: true, phone: false, fillsWindow: false))
    }
}

struct AnimeFormatAndAddTests {
    @Test func seriesFormats() {
        for format in ["TV", "TV_SHORT", "ONA", "ona"] {
            #expect(AnimeDetect.formatFits(isMovie: false, format: format, episodes: 12), "\(format)")
        }
        // Overgeared: ONA, count unknown while airing.
        #expect(AnimeDetect.formatFits(isMovie: false, format: "ONA", episodes: nil))
        #expect(AnimeDetect.formatFits(isMovie: false, format: "OVA", episodes: 6))
        #expect(AnimeDetect.formatFits(isMovie: false, format: "OVA", episodes: nil))
        #expect(!AnimeDetect.formatFits(isMovie: false, format: "OVA", episodes: 1))
        #expect(!AnimeDetect.formatFits(isMovie: false, format: "MOVIE", episodes: 1))
        #expect(!AnimeDetect.formatFits(isMovie: false, format: "SPECIAL", episodes: 3))
        #expect(AnimeDetect.formatFits(isMovie: false, format: nil, episodes: nil))
    }

    @Test func movieFormats() {
        #expect(AnimeDetect.formatFits(isMovie: true, format: "MOVIE", episodes: nil))
        for format in ["ONA", "OVA", "SPECIAL"] {
            #expect(AnimeDetect.formatFits(isMovie: true, format: format, episodes: 1), "\(format)")
            #expect(AnimeDetect.formatFits(isMovie: true, format: format, episodes: nil), "\(format)")
            #expect(!AnimeDetect.formatFits(isMovie: true, format: format, episodes: 12), "\(format)")
        }
        #expect(!AnimeDetect.formatFits(isMovie: true, format: "TV", episodes: 1))
    }

    @Test func addingPlansFromTheDetection() {
        let ids = AnimeDetect.IDs(anilistID: 212_888, malID: 64340, kitsuID: nil, via: .anilist, score: 100)
        #expect(AnimeOnAdd.plan(.anime(ids)) == .saveAsAnime(ids))
        #expect(AnimeOnAdd.plan(.notAnime) == .saveAsIs)
        #expect(AnimeOnAdd.plan(.unknown) == .saveAsIs)
        #expect(AnimeOnAdd.plan(nil) == .saveAndRecheck)
    }

    @Test func addingWaitsAtMostTheTimeout() async {
        let quick = await AnimeOnAdd.awaitAtMost(.seconds(2)) { 7 }
        #expect(quick == 7)
        let clock = ContinuousClock()
        let start = clock.now
        let slow: Int? = await AnimeOnAdd.awaitAtMost(.milliseconds(100)) {
            try? await Task.sleep(for: .seconds(5))
            return 1
        }
        #expect(slow == nil)
        #expect(clock.now - start < .seconds(2))
    }
}

struct PlayPressTests {
    @Test func continuesWithLastSourceByDefault() {
        #expect(PlayPressBehavior.default == .lastSource)
        // Never touched: the key is missing (read with `object(forKey:)`), so the new default.
        #expect(PlayPressBehavior(stored: nil) == .lastSource)
        // An explicit "Ask where to watch" stays Always ask, an explicit best stays best.
        #expect(PlayPressBehavior(stored: 0) == .ask)
        #expect(PlayPressBehavior(stored: 1) == .best)
        #expect(PlayPressBehavior(stored: 2) == .lastSource)
        #expect(PlayPressBehavior(stored: 7) == .lastSource)
        #expect(PlayPressBehavior.allCases.map(\.title)
            == ["Continue with last source", "Always ask", "Play the best stream"])
    }

    @Test func decidesWhatPlayDoes() {
        #expect(PlayPress.decide(.lastSource, remembered: "Seeder") == .playFrom("Seeder"))
        #expect(PlayPress.decide(.lastSource, remembered: nil) == .ask(note: nil))
        #expect(PlayPress.decide(.lastSource, remembered: "") == .ask(note: nil))
        #expect(PlayPress.decide(.ask, remembered: "Seeder") == .ask(note: nil))
        #expect(PlayPress.decide(.best, remembered: "Seeder") == .playBest)
        // The long press always asks.
        #expect(PlayPress.decide(.lastSource, remembered: "Seeder", secondary: true) == .ask(note: nil))
        #expect(PlayPress.decide(.best, remembered: nil, secondary: true) == .ask(note: nil))
    }

    @Test func playsOnlyFromTheRememberedSource() {
        let a1 = Self.stream("A", "1080p")
        let b = Self.stream("B", "2160p")
        let a2 = Self.stream("A", "720p")
        #expect(PlayPress.resolve([b, a1, a2], source: "A") == .play([a1, a2]))
        #expect(PlayPress.resolve([b], source: "A") == .ask(note: "A doesn't have this episode"))
        #expect(PlayPress.resolve([], source: "A") == .ask(note: "A doesn't have this episode"))
        #expect(PlayPress.failedNote("A") == "A couldn't play it")
    }

    @Test func remembersThePlayedSourceFirst() {
        #expect(PlayPress.rememberedSource(played: "A", picked: "B") == "A")
        #expect(PlayPress.rememberedSource(played: nil, picked: "B") == "B")
        #expect(PlayPress.rememberedSource(played: "", picked: nil) == nil)
    }

    private static func stream(_ label: String, _ quality: String) -> MediaStream {
        MediaStream(url: "https://example.invalid/\(label)/\(quality)", quality: quality, label: label)
    }

    private static func stream(_ label: String) -> MediaStream {
        MediaStream(url: "https://example.invalid/\(label)", label: label)
    }

    @Test func pluginsRankAfterAddons() {
        let plugins: Set = ["Nuvio A", "SkyStream B"]
        let list = ["Nuvio A", "Seeder", "SkyStream B", "Comet", "Seeder"].map(Self.stream)
        #expect(PluginStreamOrder.pluginsLast(list, plugins: plugins).map(\.label) == [
            "Seeder", "Comet", "Seeder", "Nuvio A", "SkyStream B",
        ])
        // Only plugins: they stay, in order.
        let only = ["SkyStream B", "Nuvio A"].map(Self.stream)
        #expect(PluginStreamOrder.pluginsLast(only, plugins: plugins).map(\.label) == ["SkyStream B", "Nuvio A"])
        #expect(PluginStreamOrder.pluginsLast(list, plugins: []).map(\.label) == list.map(\.label))
    }

    @Test func playWaitsForAddonsWhileOnlyPluginsAnswered() {
        let plugins: Set = ["Nuvio A"]
        let pluginOnly = [Self.stream("Nuvio A")]
        #expect(PluginStreamOrder.waitsForOthers(playable: pluginOnly, plugins: plugins, othersSearching: true))
        #expect(PluginStreamOrder.waitsForOthers(playable: [], plugins: plugins, othersSearching: true))
        #expect(!PluginStreamOrder.waitsForOthers(playable: pluginOnly, plugins: plugins, othersSearching: false))
        let mixed = pluginOnly + [Self.stream("Seeder")]
        #expect(!PluginStreamOrder.waitsForOthers(playable: mixed, plugins: plugins, othersSearching: true))
    }

    @Test func pickerRowsPutPluginsLast() {
        let rows = [("Nuvio A", 1), ("Seeder", 2), ("Comet", 3)]
        let ordered = PluginStreamOrder.pluginsLast(rows, plugins: ["Nuvio A"]) { $0.0 }
        #expect(ordered.map(\.1) == [2, 3, 1])
    }
}
