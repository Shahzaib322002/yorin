import AVFoundation
import Foundation
import MangaData
import MediaCore
import Testing
@testable import Tachiyomi

/// A scripted engine: records loads and seeks, and the test emits the events.
@MainActor
final class FakePlaybackEngine: PlaybackEngine {
    struct Load: Equatable {
        var url: String
        var startMs: Int64
    }

    var onEvent: ((PlaybackEngineEvent) -> Void)?
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0
    var rate: Float = 1
    var player: AVPlayer? {
        nil
    }

    var loads: [Load] = []
    var seeks: [Int64] = []
    var kind: PlaybackEngineKind = .avPlayer
    var playing = false
    /// Like streams that land at 0 whatever start position they were given.
    var ignoreStartPosition = false
    var audioOptions: [PlayerAudioOption] = []
    var selectedAudioID: Int?
    var quality: PlayerQuality?

    func load(_ item: PlaybackItem, startMs: Int64) {
        loads.append(Load(url: item.url.absoluteString, startMs: startMs))
        positionMs = ignoreStartPosition ? 0 : startMs
        playing = false
    }

    func play() {
        playing = true
        onEvent?(.playing(true))
    }

    func pause() {
        playing = false
        onEvent?(.playing(false))
    }

    func seek(toMs: Int64) {
        seeks.append(toMs)
        positionMs = toMs
    }

    func stop() {
        playing = false
    }

    func selectAudio(_ id: Int) {
        selectedAudioID = id
    }

    func setQuality(_ quality: PlayerQuality) {
        self.quality = quality
    }

    func emit(_ event: PlaybackEngineEvent) {
        onEvent?(event)
    }

    /// Like mpv: draws ASS/SSA files itself.
    var drawsStyledSubtitles = false
    var shownExternal: [(file: URL, ref: SubtitleRef)] = []
    var subtitleTiming: (delayMs: Int64, skew: Double)?

    func rendersExternalSubtitle(_ ref: SubtitleRef) -> Bool {
        drawsStyledSubtitles && PlaybackEngineRouter.isStyled(ref)
    }

    func showExternalSubtitle(file: URL, ref: SubtitleRef) {
        shownExternal.append((file, ref))
    }

    func setSubtitleTiming(delayMs: Int64, skew: Double) {
        subtitleTiming = (delayMs, skew)
    }
}

/// Records progress writes.
actor RecordingPlaybackStore: PlaybackStore {
    private(set) var writes: [(episodeID: Int64, progress: MediaProgress)] = []

    func saveProgress(episodeID: Int64, _ progress: MediaProgress) async throws {
        writes.append((episodeID, progress))
    }
}

/// Counts resolver calls per episode.
final class ResolveCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [Int64: Int] = [:]

    func hit(_ id: Int64) {
        lock.withLock { counts[id, default: 0] += 1 }
    }

    func count(_ id: Int64) -> Int {
        lock.withLock { counts[id] ?? 0 }
    }
}

/// The kinds a session's `resolveKind` was asked for.
final class KindRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [StreamKind?] = []

    func record(_ kind: StreamKind?) {
        lock.withLock { asked.append(kind) }
    }

    var kinds: [StreamKind?] {
        lock.withLock { asked }
    }
}

@MainActor
struct PlayerModelTests {
    let engine = FakePlaybackEngine()
    let store = RecordingPlaybackStore()
    let counter = ResolveCounter()

    static let episodes = [
        PlayerEpisode(id: 1, number: 1, title: "One", positionMs: 0, durationMs: 1_440_000),
        PlayerEpisode(id: 2, number: 2, title: "Two"),
    ]

    func makeModel(
        streams: [Int64: [MediaStream]],
        episodes: [PlayerEpisode] = episodes,
        start: Int64 = 1,
        configure: (inout PlaybackSession) -> Void = { _ in }
    ) -> PlayerModel {
        let counter = counter
        var session = PlaybackSession(
            title: "Show",
            episodes: episodes,
            startEpisodeID: start,
            resolve: { episode in
                counter.hit(episode.id)
                return streams[episode.id] ?? []
            },
            store: store
        )
        configure(&session)
        let settings = PlayerSettings(defaults: UserDefaults(suiteName: "player-tests-\(UUID().uuidString)")!)
        let model = PlayerModel(session: session, engine: engine, settings: settings)
        model.autoTimers = false
        model.proxyURL = nil
        model.fetch = { _, _ in Data() }
        model.skipTimes = nil
        model.mirrorHealth = SharedMirrorHealth()
        model.streamMemory = StreamMemory(defaults: nil)
        model.trackMemory = TitleTrackMemory(defaults: UserDefaults(suiteName: "player-tracks-\(UUID().uuidString)")!)
        return model
    }

    /// Lets the main actor run the tasks the model started until `condition` holds.
    func settle(until condition: () -> Bool) async {
        for _ in 0 ..< 200 where !condition() {
            await Task.yield()
        }
    }

    // MARK: Failover

    @Test func failsOverInRankOrderThenShowsTheDeadEnd() async {
        let streams: [Int64: [MediaStream]] = [1: [
            MediaStream(url: "https://a.test/file.mp4", label: "C"),
            MediaStream(url: "https://a.test/one.m3u8", label: "A"),
            MediaStream(url: "https://a.test/two.m3u8", label: "B"),
        ]]
        let model = makeModel(streams: streams)
        await model.start()
        #expect(engine.loads.map(\.url) == ["https://a.test/one.m3u8"])

        engine.emit(.failed("403"))
        await settle { engine.loads.count == 2 }
        #expect(engine.loads.last?.url == "https://a.test/two.m3u8")

        // B never starts: the watchdog moves on.
        model.watchdogExpired()
        await settle { engine.loads.count == 3 }
        #expect(engine.loads.last?.url == "https://a.test/file.mp4")

        engine.emit(.failed("404"))
        await settle { model.isDeadEnd }
        #expect(model.isDeadEnd)
        #expect(engine.loads.count == 3)
    }

    @Test func lockedSourceNeverFailsOverToAnotherSource() async {
        let streams: [Int64: [MediaStream]] = [1: [
            MediaStream(url: "https://b.test/one.m3u8", label: "B"),
            MediaStream(url: "https://a.test/file.mp4", label: "A"),
        ]]
        var failed: String?
        let model = makeModel(streams: streams) { session in
            session.lockedSource = "A"
            session.callbacks.onSourceFailed = { _, source in failed = source }
        }
        await model.start()
        // The locked source plays first although B ranks higher.
        #expect(engine.loads.map(\.url) == ["https://a.test/file.mp4"])

        engine.emit(.failed("404"))
        await settle { model.closeRequested }
        #expect(failed == "A")
        #expect(model.closeRequested)
        #expect(engine.loads.count == 1)
    }

    // MARK: A stream picked by hand

    static let pickStreams: [Int64: [MediaStream]] = [1: [
        MediaStream(url: "https://a.test/4k.m3u8", quality: "4K", label: "A"),
        MediaStream(url: "https://b.test/1080.mp4", quality: "1080p", label: "B"),
        MediaStream(url: "https://c.test/720.m3u8", quality: "720p", label: "C"),
    ]]

    @Test func pickedStreamPlaysOverABetterRankedOne() async {
        let model = makeModel(streams: Self.pickStreams) { $0.pinnedStreamURL = "https://b.test/1080.mp4" }
        await model.start()
        // The 1080p row the viewer tapped plays, not the 4K one the ranker puts first.
        #expect(engine.loads.map(\.url) == ["https://b.test/1080.mp4"])
    }

    @Test func pickedStreamBeatsADownloadedCopy() async {
        let model = makeModel(streams: Self.pickStreams) { session in
            session.pinnedStreamURL = "https://b.test/1080.mp4"
            session.localCopy = { _ in MediaStream(url: "file:///tmp/episode-1.mp4", label: "Downloaded") }
        }
        await model.start()
        #expect(engine.loads.map(\.url) == ["https://b.test/1080.mp4"])
    }

    @Test func pickedStreamOnlyFallsBackOnFailureAndSaysSo() async {
        let model = makeModel(streams: Self.pickStreams) { $0.pinnedStreamURL = "https://b.test/1080.mp4" }
        await model.start()
        engine.emit(.failed("403"))
        await settle { engine.loads.count == 2 }
        #expect(engine.loads.last?.url == "https://a.test/4k.m3u8")
        #expect(model.toast?.hasPrefix("The stream you picked didn't start (403)") == true)
    }

    @Test func pickedStreamIsForItsEpisodeOnly() async {
        var streams = Self.pickStreams
        streams[2] = Self.pickStreams[1]
        let model = makeModel(streams: streams) { $0.pinnedStreamURL = "https://b.test/1080.mp4" }
        await model.start()
        await model.play(episode: Self.episodes[1])
        // The next episode ranks as always.
        #expect(engine.loads.map(\.url) == ["https://b.test/1080.mp4", "https://a.test/4k.m3u8"])
    }

    @Test func aTorrentBeingStartedGetsTheTorrentDeadline() {
        let model = makeModel(streams: [:])
        model.watchdogSeconds = 20
        // A listed torrent still resolving its magnet: the torrent deadline, not the web one (it used to fail over to
        // the best web stream after 20 s).
        #expect(model.startDeadline(for: MediaStream(url: "yorin-torrent://abc")) == PlayerModel.torrentStartSeconds)
        #expect(model.startDeadline(for: MediaStream(url: "https://a.test/one.m3u8")) == 20)
        #expect(model.startDeadline(for: nil) == 20)
    }

    @Test func lockedSourceLetsGoOncePlaying() async {
        let streams: [Int64: [MediaStream]] = [1: [
            MediaStream(url: "https://a.test/file.mp4", label: "A"),
            MediaStream(url: "https://b.test/one.m3u8", label: "B"),
        ]]
        let model = makeModel(streams: streams) { $0.lockedSource = "A" }
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        #expect(model.session.lockedSource == nil)
        engine.positionMs = 200_000
        engine.emit(.failed("stalled"))
        await settle { engine.loads.count == 2 }
        #expect(engine.loads.last?.url == "https://b.test/one.m3u8")
        #expect(!model.closeRequested)
    }

    @Test func failureAfterPlaybackKeepsThePositionAndAvoidsTheDeadEnd() async {
        let streams: [Int64: [MediaStream]] = [1: [
            MediaStream(url: "https://a.test/one.m3u8"),
            MediaStream(url: "https://a.test/two.m3u8"),
        ]]
        let model = makeModel(streams: streams)
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        engine.positionMs = 200_000
        engine.emit(.failed("stalled"))
        await settle { engine.loads.count == 2 }
        #expect(engine.loads.last == .init(url: "https://a.test/two.m3u8", startMs: 200_000))

        engine.emit(.failed("gone"))
        await settle { model.phase == .paused }
        #expect(model.phase == .paused)
        #expect(!model.isDeadEnd)
    }

    // MARK: Resume

    @Test func resumesThenVerifiesTheLandingPosition() async {
        var episodes = Self.episodes
        episodes[0].positionMs = 120_000
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]], episodes: episodes)
        engine.ignoreStartPosition = true
        await model.start()
        #expect(engine.loads.first?.startMs == 120_000)

        engine.emit(.ready(durationMs: 1_440_000))
        // The stream ignored the start position, so the model seeks again once playing.
        #expect(engine.seeks == [120_000])
        #expect(model.resumedAtMs == 120_000)

        model.startOver()
        #expect(engine.seeks.last == 0)
        #expect(model.resumedAtMs == nil)
    }

    @Test func savedPositionsUnderThirtySecondsStartFromTheTop() async {
        var episodes = Self.episodes
        episodes[0].positionMs = 20000
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]], episodes: episodes)
        await model.start()
        #expect(engine.loads.first?.startMs == 0)
    }

    // MARK: Up next

    @Test func upNextCountsDownThenPlaysTheNextEpisode() async {
        let streams: [Int64: [MediaStream]] = [
            1: [MediaStream(url: "https://a.test/one.m3u8")],
            2: [MediaStream(url: "https://a.test/two.m3u8")],
        ]
        let model = makeModel(streams: streams)
        await model.start()
        engine.emit(.ready(durationMs: 600_000))
        engine.positionMs = 600_000
        engine.emit(.ended)
        #expect(model.upNextCountdown == 5)
        for expected in [4, 3, 2, 1] {
            model.tickUpNext()
            #expect(model.upNextCountdown == expected)
        }
        model.tickUpNext()
        #expect(model.upNextCountdown == nil)
        await settle { engine.loads.count == 2 }
        #expect(model.episode.id == 2)
        #expect(engine.loads.last?.url == "https://a.test/two.m3u8")
    }

    @Test func cancellingUpNextStaysOnTheEndedEpisode() async {
        let streams: [Int64: [MediaStream]] = [
            1: [MediaStream(url: "https://a.test/one.m3u8")],
            2: [MediaStream(url: "https://a.test/two.m3u8")],
        ]
        let model = makeModel(streams: streams)
        await model.start()
        engine.emit(.ready(durationMs: 600_000))
        engine.positionMs = 600_000
        engine.emit(.ended)
        model.cancelUpNext()
        model.tickUpNext()
        await settle { false }
        #expect(model.upNextCountdown == nil)
        #expect(model.phase == .ended)
        #expect(model.episode.id == 1)
        #expect(counter.count(2) == 0)
    }

    // MARK: Early end

    @Test func anEndWellBeforeTheLengthReconnectsTwiceThenFailsOver() async {
        let streams: [Int64: [MediaStream]] = [1: [
            MediaStream(url: "https://a.test/one.m3u8", label: "A"),
            MediaStream(url: "https://a.test/two.m3u8", label: "B"),
        ]]
        let model = makeModel(streams: streams)
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        engine.positionMs = 90000
        engine.emit(.ended)
        await settle { engine.loads.count == 2 }
        #expect(engine.loads.last == .init(url: "https://a.test/one.m3u8", startMs: 90000))
        #expect(model.phase != .ended)

        engine.emit(.ready(durationMs: 1_440_000))
        engine.positionMs = 95000
        engine.emit(.ended)
        await settle { engine.loads.count == 3 }
        #expect(engine.loads.last == .init(url: "https://a.test/one.m3u8", startMs: 95000))

        // A third early end: the stream counts as failed and the next one continues there.
        engine.emit(.ready(durationMs: 1_440_000))
        engine.positionMs = 96000
        engine.emit(.ended)
        await settle { engine.loads.count == 4 }
        #expect(engine.loads.last == .init(url: "https://a.test/two.m3u8", startMs: 96000))
        #expect(model.phase != .ended)
    }

    @Test func anEndNearTheLengthOrWithoutOneIsTheEpisodesEnd() {
        #expect(PlayerModel.endedEarly(positionMs: 60000, reportedDurationMs: 1_440_000))
        #expect(!PlayerModel.endedEarly(positionMs: 1_420_000, reportedDurationMs: 1_440_000))
        #expect(!PlayerModel.endedEarly(positionMs: 60000, reportedDurationMs: 0), "unknown length: trust the end")
    }

    @Test func replayAfterTheEndOnMPVOpensTheStreamAgain() async {
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one-mpv.m3u8")]])
        engine.kind = .mpv
        await model.start()
        engine.emit(.ready(durationMs: 600_000))
        engine.positionMs = 600_000
        engine.emit(.ended)
        #expect(model.phase == .ended)
        model.cancelUpNext()
        model.togglePlay()
        await settle { engine.loads.count == 2 }
        #expect(engine.loads.last == .init(url: "https://a.test/one-mpv.m3u8", startMs: 0))
    }

    // MARK: Sub/dub

    @Test func switchingToDubKeepsThePositionAndIsRememberedForTheTitle() async {
        let streams: [Int64: [MediaStream]] = [1: [
            MediaStream(url: "https://a.test/sub.m3u8", kind: .sub),
            MediaStream(url: "https://a.test/dub.m3u8", kind: .dub),
        ]]
        let model = makeModel(streams: streams) { $0.mediaID = 7 }
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        engine.positionMs = 300_000
        #expect(model.availableKinds == [.sub, .dub])

        await model.switchKind(to: .dub)
        // The list already had a dub stream: no second lookup.
        #expect(counter.count(1) == 1)
        #expect(engine.loads.last == .init(url: "https://a.test/dub.m3u8", startMs: 300_000))
        #expect(model.activeStream?.kind == .dub)
        #expect(model.trackMemory.kind(for: model.memoryKey) == .dub)
    }

    @Test func switchingAsksTheSourceInTheNewKind() async {
        let asked = KindRecorder()
        let model = makeModel(streams: [:]) { session in
            session.offersSubAndDub = true
            session.resolveKind = { _, kind in
                asked.record(kind)
                return [MediaStream(url: "https://a.test/\(kind?.rawValue ?? "x").m3u8", kind: kind ?? .sub)]
            }
            session.preferredKind = .sub
        }
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        #expect(model.availableKinds == [.sub, .dub])
        await model.switchKind(to: .dub)
        #expect(asked.kinds == [.sub, .dub])
        #expect(engine.loads.last?.url == "https://a.test/dub.m3u8")
    }

    @Test func theTitleChoiceWinsAndAMissingDubFallsBackWithANotice() async {
        let asked = KindRecorder()
        let model = makeModel(streams: [:]) { session in
            session.mediaID = 9
            session.preferredKind = .sub
            session.resolveKind = { _, kind in
                asked.record(kind)
                return kind == .dub ? [] : [MediaStream(url: "https://a.test/sub.m3u8", kind: .sub)]
            }
        }
        model.trackMemory.setKind(.dub, for: model.memoryKey)
        await model.start()
        #expect(asked.kinds == [.dub, .sub])
        #expect(engine.loads.last?.url == "https://a.test/sub.m3u8")
        #expect(model.toast == "Dub not available for this episode, playing Sub")
    }

    @Test func aStreamWithBothAudioTracksStartsOnTheChosenOne() async {
        engine.audioOptions = [
            PlayerAudioOption(id: 0, name: "Japanese", language: "ja"),
            PlayerAudioOption(id: 1, name: "English", language: "en"),
        ]
        engine.selectedAudioID = 0
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/dual.m3u8", label: "Dual Audio")]]) {
            $0.preferredKind = .dub
        }
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        engine.emit(.tracksChanged)
        #expect(engine.selectedAudioID == 1)
        #expect(model.availableKinds == [.sub, .dub])
        #expect(model.currentKind == .dub)
        // The quick switch changes the track in place.
        await model.switchKind(to: .sub)
        #expect(engine.selectedAudioID == 0)
        #expect(engine.loads.count == 1)
    }

    // MARK: Play button

    @Test func pausedWhileOpeningStaysPausedWithPlayShowing() async {
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]])
        await model.start()
        #expect(model.showsSpinner)
        model.togglePlay()
        #expect(!model.playRequested)
        #expect(!model.showsSpinner)
        engine.emit(.ready(durationMs: 1_440_000))
        #expect(!engine.playing)
        #expect(model.phase == .paused)
        #expect(!model.showsSpinner)
        model.togglePlay()
        #expect(engine.playing)
        #expect(model.phase == .playing)
    }

    @Test func bufferingWhilePausedShowsPlay() async {
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]])
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        #expect(model.phase == .playing)
        model.pause()
        // A seek or the background while paused can leave the engine reporting an empty buffer.
        engine.emit(.buffering(true))
        model.seek(toMs: 600_000)
        #expect(!model.showsSpinner)
        model.play()
        #expect(model.showsSpinner == model.isBuffering)
        engine.emit(.buffering(false))
        #expect(!model.showsSpinner)
    }

    @Test func aPauseFromOutsideTheButtonShowsPlay() async {
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]])
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        engine.emit(.buffering(true))
        engine.emit(.playing(false))
        #expect(!model.playRequested)
        #expect(!model.showsSpinner)
    }

    // MARK: Watched and progress

    @Test func watchedFiresOnceAndIsWritten() async {
        var watched: [Int64] = []
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]]) { session in
            session.callbacks.onWatched = { watched.append($0.id) }
        }
        await model.start()
        engine.emit(.ready(durationMs: 1_000_000))
        model.seek(toMs: 950_000)
        engine.emit(.time(positionMs: 951_000, bufferedMs: 980_000))
        engine.emit(.time(positionMs: 960_000, bufferedMs: 980_000))
        model.seek(toMs: 10000)
        model.seek(toMs: 990_000)
        #expect(watched == [1])
        #expect(model.episodes[0].seen)

        await model.flushWrites()
        let writes = await store.writes
        #expect(writes.contains { $0.episodeID == 1 && $0.progress.markSeen })
        #expect(writes.allSatisfy { $0.episodeID == 1 })
    }

    @Test func incognitoWritesNothing() async {
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]]) { session in
            session.incognito = true
        }
        await model.start()
        engine.emit(.ready(durationMs: 1_000_000))
        model.seek(toMs: 500_000)
        model.pause()
        model.close()
        await model.flushWrites()
        #expect(await store.writes.isEmpty)
    }

    @Test func pauseWritesProgressImmediately() async {
        let model = makeModel(streams: [1: [MediaStream(url: "https://a.test/one.m3u8")]])
        await model.start()
        engine.emit(.ready(durationMs: 1_000_000))
        engine.emit(.time(positionMs: 2000, bufferedMs: 5000))
        engine.positionMs = 4000
        engine.emit(.time(positionMs: 4000, bufferedMs: 8000))
        model.pause()
        await model.flushWrites()
        let writes = await store.writes
        #expect(writes.last?.progress.positionMs == 4000)
        #expect(writes.last?.progress.durationMs == 1_000_000)
    }

    @Test func autoSkipsAnEnabledOpeningOnce() async {
        let stream = MediaStream(
            url: "https://a.test/one.m3u8",
            skips: [SkipSegment(type: .op, startMs: 60000, endMs: 150_000)]
        )
        let model = makeModel(streams: [1: [stream]])
        model.settings.autoSkipOpening = true
        await model.start()
        engine.emit(.ready(durationMs: 1_440_000))
        model.seek(toMs: 61000)
        #expect(engine.seeks.last == 150_000)
        model.seek(toMs: 62000)
        // Seeking back into it plays it, with the pill instead.
        #expect(engine.seeks.last == 62000)
        #expect(model.skipPill?.type == .op)
    }
}
