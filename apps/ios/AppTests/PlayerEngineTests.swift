import Foundation
import MediaCore
import Testing
@testable import Tachiyomi

/// The second engine (mpv): which items go where, the AVPlayer → mpv retry rule, the setting, and the model's side
/// (engine changes, MKV ranking, subtitles the engine draws).
@MainActor
struct PlayerEngineTests {
    private func item(_ url: String, container: StreamContainer = .unknown, styled: Bool = false) -> PlaybackItem {
        PlaybackItem(
            url: URL(string: "http://127.0.0.1:5000/p/abc")!,
            headers: [:],
            container: container,
            proxied: true,
            styledSubtitles: styled,
            originalURL: URL(string: url)!
        )
    }

    @Test func automaticRoutesByContainerFileTypeAndStyledSubtitles() {
        let auto = PlayerEnginePreference.automatic
        #expect(PlaybackEngineRouter.engine(for: item("https://a.test/e.m3u8", container: .hls), preference: auto)
            == .avPlayer)
        #expect(PlaybackEngineRouter.engine(for: item("https://a.test/e.mp4", container: .mp4), preference: auto)
            == .avPlayer)
        #expect(PlaybackEngineRouter.engine(for: item("https://a.test/e.mkv", container: .mkv), preference: auto)
            == .mpv)
        // WebM has no container of its own: the original URL's file type decides, not the proxy's.
        #expect(PlaybackEngineRouter.engine(for: item("https://a.test/e.webm?t=1"), preference: auto) == .mpv)
        #expect(PlaybackEngineRouter.engine(
            for: item("https://a.test/e.m3u8", container: .hls, styled: true),
            preference: auto
        ) == .mpv)
    }

    @Test func forcedPreferencesWin() {
        let mkv = item("https://a.test/e.mkv", container: .mkv)
        let hls = item("https://a.test/e.m3u8", container: .hls)
        #expect(PlaybackEngineRouter.engine(for: mkv, preference: .avPlayer) == .avPlayer)
        #expect(PlaybackEngineRouter.engine(for: hls, preference: .mpv) == .mpv)
        #expect(!PlayerEnginePreference.avPlayer.supportsMKV)
        #expect(PlayerEnginePreference.automatic.supportsMKV)
        #expect(PlayerEnginePreference.mpv.supportsMKV)
    }

    @Test func avPlayerFailuresRetryOnMPVOnlyInAutomaticAndNotForTheNetwork() {
        #expect(PlaybackEngineRouter.fallsBackToMPV(
            preference: .automatic,
            failedBeforeReady: true,
            networkError: false
        ))
        #expect(!PlaybackEngineRouter.fallsBackToMPV(
            preference: .automatic,
            failedBeforeReady: true,
            networkError: true
        ))
        #expect(!PlaybackEngineRouter.fallsBackToMPV(
            preference: .automatic,
            failedBeforeReady: false,
            networkError: false
        ))
        #expect(!PlaybackEngineRouter.fallsBackToMPV(
            preference: .avPlayer,
            failedBeforeReady: true,
            networkError: false
        ))
    }

    @Test func styledSubtitlesByFormatOrFileName() {
        #expect(PlaybackEngineRouter.isStyled(SubtitleRef(url: "https://s.test/a", label: "EN", format: "ass")))
        #expect(PlaybackEngineRouter.isStyled(SubtitleRef(url: "https://s.test/a.SSA?x=1", label: "EN")))
        #expect(!PlaybackEngineRouter.isStyled(SubtitleRef(url: "https://s.test/a.srt", label: "EN")))
        #expect(!PlaybackEngineRouter.isStyled(SubtitleRef(url: "https://s.test/a.vtt", label: "EN", format: "vtt")))
    }

    @Test func settingPersists() throws {
        let defaults = try #require(UserDefaults(suiteName: "engine-tests-\(UUID().uuidString)"))
        let settings = PlayerSettings(defaults: defaults)
        #expect(settings.engine == .automatic)
        settings.engine = .mpv
        #expect(PlayerSettings(defaults: defaults).engine == .mpv)
    }

    @Test func mkvStreamsArePlayableUnlessAlwaysAVPlayer() async {
        let harness = PlayerModelTests()
        let streams: [Int64: [MediaStream]] = [1: [MediaStream(url: "https://a.test/e.mkv", container: .mkv)]]
        let model = harness.makeModel(streams: streams)
        await model.start()
        #expect(harness.engine.loads.map(\.url) == ["https://a.test/e.mkv"])

        let avOnly = PlayerModelTests()
        let blocked = avOnly.makeModel(streams: streams)
        blocked.settings.engine = .avPlayer
        await blocked.start()
        #expect(avOnly.engine.loads.isEmpty)
        #expect(blocked.isDeadEnd)
    }

    @Test func engineChangesReachTheView() {
        let harness = PlayerModelTests()
        let model = harness.makeModel(streams: [1: [MediaStream(url: "https://a.test/e.m3u8")]])
        #expect(model.engineKind == .avPlayer)
        harness.engine.emit(.engineChanged(.mpv))
        #expect(model.engineKind == .mpv)
    }

    @Test func styledExternalSubtitlesGoToTheEngineWithTheirTiming() async {
        let harness = PlayerModelTests()
        harness.engine.drawsStyledSubtitles = true
        let ass = SubtitleRef(url: "https://s.test/ep1.ass", label: "English", lang: "en", format: "ass")
        let srt = SubtitleRef(url: "https://s.test/ep1.srt", label: "Deutsch", lang: "de", format: "srt")
        let stream = MediaStream(url: "https://a.test/e.mkv", container: .mkv, subtitles: [ass, srt])
        let model = harness.makeModel(streams: [1: [stream]])
        model.fetch = { _, _ in Data("[Script Info]\n".utf8) }
        await model.start()

        // English is the preferred language: the ASS track is picked and handed to the engine as a file.
        await harness.settle { !harness.engine.shownExternal.isEmpty }
        #expect(harness.engine.shownExternal.last?.ref == ass)
        #expect(harness.engine.shownExternal.last?.file.isFileURL == true)
        #expect(model.cues?.cues.isEmpty == true)

        model.setSubtitleDelay(1500)
        #expect(harness.engine.subtitleTiming?.delayMs == 1500)

        // A plain track stays with the overlay.
        let shown = harness.engine.shownExternal.count
        model.chooseSubtitle(srt)
        await harness.settle { model.cues != nil }
        #expect(harness.engine.shownExternal.count == shown)
        #expect(model.subtitleOnEngine == false)
    }
}
