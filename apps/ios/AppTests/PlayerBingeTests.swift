import Foundation
import MediaCore
import MediaRuntime
import Testing
@testable import Tachiyomi

/// Subtitle selection and memory, legible cues, two-tap sync, the sleep timer, prefetching, auto-skip Undo, the
/// cellular rule and Settings → Watching defaults.
@MainActor
struct PlayerBingeTests {
    let english = SubtitleRef(url: "https://s.test/en.vtt", label: "English", lang: "en")
    let spanish = SubtitleRef(url: "https://s.test/es.vtt", label: "Español", lang: "es")
    let french = SubtitleRef(url: "https://s.test/fr.vtt", label: "Français", lang: "fr", isDefault: true)

    static func defaults() -> UserDefaults {
        UserDefaults(suiteName: "binge-tests-\(UUID().uuidString)")!
    }

    // MARK: Subtitle selection

    @Test func preferredLanguagesPickInOrder() {
        let tracks = [french, spanish, english]
        let pick = SubtitleSelection.pick(tracks: tracks, kind: .sub, memory: nil, preferred: ["es", "en"])
        #expect(pick.pick == .track(spanish))
        #expect(!pick.wantsOnline)
    }

    @Test func missingPreferredLanguageFallsBackAndAsksOnline() {
        let pick = SubtitleSelection.pick(tracks: [french, spanish], kind: .sub, memory: nil, preferred: ["en"])
        // The source's default track shows meanwhile.
        #expect(pick.pick == .track(french))
        #expect(pick.wantsOnline)
    }

    @Test func memoryWinsAndRemembersOff() {
        var memory = TitleTrackChoice(subtitleLang: "fr", subtitleLabel: "Français")
        let tracks = [english, french]
        #expect(SubtitleSelection.pick(tracks: tracks, kind: .sub, memory: memory, preferred: ["en"]).pick
            == .track(french))
        memory.subtitleOff = true
        #expect(SubtitleSelection.pick(tracks: tracks, kind: .sub, memory: memory, preferred: ["en"]).pick == .off)
    }

    @Test func dubsStartWithoutSubtitles() {
        let pick = SubtitleSelection.pick(tracks: [english], kind: .dub, memory: nil, preferred: ["en"])
        #expect(pick.pick == .none)
    }

    @Test func labelOnlyTracksMatchByName() {
        let labelled = SubtitleRef(url: "https://s.test/1.vtt", label: "English [CC]")
        #expect(SubtitleSelection.matches(labelled, lang: "eng"))
        #expect(!SubtitleSelection.matches(labelled, lang: "es"))
    }

    @Test func audioFollowsMemoryThenDubPreference() {
        let options = [
            PlayerAudioOption(id: 0, name: "Japanese", language: "ja"),
            PlayerAudioOption(id: 1, name: "English", language: "en"),
        ]
        #expect(SubtitleSelection.pickAudio(options, memory: nil, preference: .sub, preferred: ["en"]) == nil)
        #expect(SubtitleSelection.pickAudio(options, memory: nil, preference: .dub, preferred: ["en"]) == 1)
        let memory = TitleTrackChoice(audioLang: "ja", audioName: "Japanese")
        #expect(SubtitleSelection.pickAudio(options, memory: memory, preference: .dub, preferred: ["en"]) == 0)
    }

    @Test func embeddedRefsRoundTrip() {
        let ref = SubtitleSelection.embeddedRef(index: 2, name: "English", lang: "en")
        #expect(SubtitleSelection.embeddedIndex(ref) == 2)
        #expect(SubtitleSelection.embeddedIndex(english) == nil)
    }

    @Test func modelRemembersTheChoiceForTheNextEpisode() async {
        let memory = TitleTrackMemory(defaults: Self.defaults())
        let harness = PlayerModelTests()
        let streams: [Int64: [MediaStream]] = [
            1: [MediaStream(url: "https://a.test/1.m3u8", kind: .sub, subtitles: [english, spanish])],
            2: [MediaStream(url: "https://a.test/2.m3u8", kind: .sub, subtitles: [english, spanish])],
        ]
        let model = harness.makeModel(streams: streams) { $0.mediaID = 7 }
        model.trackMemory = memory
        await model.start()
        #expect(model.selectedSubtitle == english)
        model.chooseSubtitle(spanish)
        #expect(memory.choice(for: "media-7")?.subtitleLang == "es")

        await model.play(episode: PlayerModelTests.episodes[1])
        #expect(model.selectedSubtitle == spanish)
    }

    @Test func autoOnlineSubtitlesFillAMissingLanguage() async {
        let harness = PlayerModelTests()
        let stream = MediaStream(url: "https://a.test/1.m3u8", kind: .sub, subtitles: [french])
        let streams: [Int64: [MediaStream]] = [1: [stream]]
        let model = harness.makeModel(streams: streams) { $0.imdbID = "tt0000001" }
        model.trackMemory = TitleTrackMemory(defaults: Self.defaults())
        let online = SubtitleRef(url: "https://os.test/en.srt", label: "English", lang: "eng")
        model.onlineSubtitleSearch = { imdb, season, episode in
            imdb == "tt0000001" && season == 1 && episode == 1 ? [online] : []
        }
        await model.start()
        await harness.settle { model.onlineState == .loaded }
        #expect(model.onlineSubtitles == [online])
        #expect(model.selectedSubtitle == online)
    }

    // MARK: Legible cues and sync

    @Test func legibleDeliveriesBecomeCues() {
        var collector = LegibleCueCollector()
        collector.receive(lines: ["Hello"], atMs: 1000)
        let open = SubtitleCue(startMs: 1000, endMs: 1000 + LegibleCueCollector.provisionalMs, text: "Hello")
        #expect(collector.cues == [open])
        collector.receive(lines: [], atMs: 2500)
        collector.receive(lines: ["Bye", " "], atMs: 4000)
        collector.receive(lines: [], atMs: 5000)
        #expect(collector.cues == [
            SubtitleCue(startMs: 1000, endMs: 2500, text: "Hello"),
            SubtitleCue(startMs: 4000, endMs: 5000, text: "Bye"),
        ])
    }

    @Test func twoTapSyncSolvesDelayThenSkew() throws {
        var sync = SubtitleSyncSession()
        // Voice at 10 s, its subtitle shows at 12 s: subtitles are 2 s late.
        let voice = sync.mark(.voice, atMs: 10000, delayMs: 0, skew: 1)
        #expect(voice == nil)
        #expect(sync.waitingFor == .subtitle)
        let firstResult = sync.mark(.subtitle, atMs: 12000, delayMs: 0, skew: 1)
        let first = try #require(firstResult)
        #expect(first.delayMs == -2000)
        #expect(first.skew == 1)
        // Ten minutes in, the drift has grown: a second pair fixes the speed too.
        _ = sync.mark(.subtitle, atMs: 612_000 - 2000 + 6000, delayMs: first.delayMs, skew: first.skew)
        let secondResult = sync.mark(.voice, atMs: 610_000, delayMs: first.delayMs, skew: first.skew)
        let second = try #require(secondResult)
        #expect(second.skew != 1)
        // Both points land: shown = cue × skew + delay.
        #expect(abs(Double(12000) * second.skew + Double(second.delayMs) - 10000) < 2)
    }

    // MARK: Sleep timer

    @Test func sleepTimerMinutesAndEpisodes() {
        let start = Date(timeIntervalSince1970: 0)
        let minutes = SleepTimer(mode: .minutes(15), now: start)
        #expect(!minutes.isDue(at: start.addingTimeInterval(899)))
        #expect(minutes.isDue(at: start.addingTimeInterval(900)))
        #expect(minutes.label(at: start.addingTimeInterval(60)) == "14:00")

        var episodes = SleepTimer(mode: .episodes(2))
        let firstEnd = episodes.episodeEnded()
        #expect(!firstEnd)
        #expect(episodes.label(at: start) == "End of episode")
        let secondEnd = episodes.episodeEnded()
        #expect(secondEnd)
    }

    @Test func sleepTimerStopsAutoplayAtTheEndOfTheEpisode() async {
        let harness = PlayerModelTests()
        let streams: [Int64: [MediaStream]] = [
            1: [MediaStream(url: "https://a.test/1.m3u8")],
            2: [MediaStream(url: "https://a.test/2.m3u8")],
        ]
        let model = harness.makeModel(streams: streams)
        await model.start()
        harness.engine.emit(.ready(durationMs: 1_440_000))
        model.setSleepTimer(.endOfEpisode)
        harness.engine.positionMs = 1_440_000
        harness.engine.emit(.ended)
        #expect(model.upNextCountdown == nil)
        #expect(model.phase == .ended)
        #expect(model.sleepTimer == nil)
    }

    @Test func sleepTimerPausesWhenTheMinutesRunOut() async {
        let harness = PlayerModelTests()
        let model = harness.makeModel(streams: [1: [MediaStream(url: "https://a.test/1.m3u8")]])
        var clock = Date(timeIntervalSince1970: 0)
        model.now = { clock }
        await model.start()
        harness.engine.emit(.ready(durationMs: 1_440_000))
        model.setSleepTimer(.minutes(5))
        clock = clock.addingTimeInterval(301)
        harness.engine.emit(.time(positionMs: 5000, bufferedMs: 5000))
        #expect(!harness.engine.playing)
        #expect(model.sleepTimer == nil)
    }

    // MARK: Prefetch

    @Test func prefetchRuleFiresOnceAtEightyFivePercent() {
        #expect(!PrefetchRule.shouldPrefetch(positionMs: 849, durationMs: 1000, fired: false, hasNext: true))
        #expect(PrefetchRule.shouldPrefetch(positionMs: 850, durationMs: 1000, fired: false, hasNext: true))
        #expect(!PrefetchRule.shouldPrefetch(positionMs: 900, durationMs: 1000, fired: true, hasNext: true))
        #expect(!PrefetchRule.shouldPrefetch(positionMs: 900, durationMs: 1000, fired: false, hasNext: false))
    }

    @Test func prefetchResolvesTheNextEpisodeOnce() async {
        let harness = PlayerModelTests()
        let streams: [Int64: [MediaStream]] = [
            1: [MediaStream(url: "https://a.test/1.m3u8")],
            2: [MediaStream(url: "https://a.test/2.m3u8")],
        ]
        let model = harness.makeModel(streams: streams)
        await model.start()
        harness.engine.emit(.ready(durationMs: 100_000))
        harness.engine.emit(.time(positionMs: 80000, bufferedMs: 80000))
        #expect(harness.counter.count(2) == 0)
        harness.engine.emit(.time(positionMs: 86000, bufferedMs: 86000))
        harness.engine.emit(.time(positionMs: 87000, bufferedMs: 87000))
        await harness.settle { !model.prefetched.isEmpty }
        #expect(harness.counter.count(2) == 1)

        await model.play(episode: PlayerModelTests.episodes[1])
        // The prefetched list was used: no second call to the source.
        #expect(harness.counter.count(2) == 1)
        #expect(harness.engine.loads.last?.url == "https://a.test/2.m3u8")
    }

    // MARK: Skip Undo, cellular

    @Test func autoSkipOffersUndo() async {
        let harness = PlayerModelTests()
        let stream = MediaStream(
            url: "https://a.test/1.m3u8",
            skips: [SkipSegment(type: .op, startMs: 60000, endMs: 150_000)]
        )
        let model = harness.makeModel(streams: [1: [stream]])
        model.settings.skipIntro = .auto
        await model.start()
        harness.engine.emit(.ready(durationMs: 1_440_000))
        harness.engine.emit(.time(positionMs: 61000, bufferedMs: 61000))
        #expect(model.skipUndo?.message == "Skipped intro")
        model.undoSkip()
        #expect(harness.engine.seeks.last == 61000)
        harness.engine.emit(.time(positionMs: 62000, bufferedMs: 62000))
        // Not skipped again after Undo.
        #expect(harness.engine.seeks.last == 61000)
    }

    @Test func skipModeOffHidesThePill() async {
        let harness = PlayerModelTests()
        let stream = MediaStream(
            url: "https://a.test/1.m3u8",
            skips: [SkipSegment(type: .op, startMs: 60000, endMs: 150_000)]
        )
        let model = harness.makeModel(streams: [1: [stream]])
        model.settings.skipIntro = .off
        await model.start()
        harness.engine.emit(.ready(durationMs: 1_440_000))
        harness.engine.emit(.time(positionMs: 61000, bufferedMs: 61000))
        #expect(model.skipPill == nil)
    }

    @Test func cellularAsksFirst() async {
        let harness = PlayerModelTests()
        let model = harness.makeModel(streams: [1: [MediaStream(url: "https://a.test/1.m3u8")]])
        model.isCellular = { true }
        await model.start()
        #expect(model.cellularPrompt?.episode.id == 1)
        #expect(harness.engine.loads.isEmpty)
        model.answerCellular(allow: true)
        await harness.settle { !harness.engine.loads.isEmpty }
        #expect(harness.engine.loads.count == 1)

        let never = PlayerModelTests().makeModel(streams: [1: [MediaStream(url: "https://a.test/1.m3u8")]])
        never.isCellular = { true }
        never.settings.cellularPolicy = .never
        await never.start()
        #expect(never.isDeadEnd)
    }

    // MARK: Settings, search

    @Test func watchingSettingsDefaults() {
        let settings = PlayerSettings(defaults: Self.defaults())
        #expect(settings.skipIntro == .button)
        #expect(settings.skipOutro == .button)
        #expect(settings.cellularPolicy == .ask)
        #expect(settings.autoPiP)
        #expect(settings.volumeBoost)
        #expect(settings.subtitleLanguages == SubtitleLanguages.defaults(preferred: Locale.preferredLanguages))
        #expect(settings.audioPreference == .original)
        #expect(settings.subtitleStyle == SubtitleStyle())
        #expect(settings.defaultQuality(cellular: true) == nil)
        #expect(settings.watchedThreshold == WatchProgressPolicy.defaultWatchedThreshold)
    }

    @Test func legacySettingsMigrate() {
        let defaults = Self.defaults()
        defaults.set(true, forKey: PlayerSettings.Keys.autoSkipOpening)
        defaults.set(2, forKey: PlayerSettings.Keys.subtitleBackground)
        let settings = PlayerSettings(defaults: defaults)
        #expect(settings.skipIntro == .auto)
        #expect(settings.subtitleBackgroundOpacity == 0.65)
        #expect(settings.subtitleEdge == SubtitleEdge.none)
    }

    @Test func externalPlayersOnlyTakeHeaderlessStreams() {
        let plain = MediaStream(url: "https://cdn.test/e1.mkv")
        let strict = MediaStream(url: "https://cdn.test/e1.mkv", headers: ["Referer": "https://site.test"])
        #expect(ExternalPlayer.canHandOver(plain))
        #expect(!ExternalPlayer.canHandOver(strict))
        #expect(ExternalPlayer.vlc.url(for: plain.url)?.absoluteString
            == "vlc-x-callback://x-callback-url/stream?url=https%3A%2F%2Fcdn%2Etest%2Fe1%2Emkv")
    }
}
