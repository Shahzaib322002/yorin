import Foundation
import MangaData
import MediaCore
import Observation

/// Where playback stands.
enum PlayerPhase: Equatable {
    /// Asking the source for streams.
    case resolving
    /// A stream is opening.
    case loading
    case playing
    case paused
    /// The episode finished and nothing plays next (or up next was cancelled).
    case ended
    /// Nothing ever played: the dead-end card.
    case failed(String)
}

/// The panels the player opens over the video.
enum PlayerSheet: String, Identifiable {
    case speed, quality, sources, audioSubtitles, episodes, settings, subtitleStyle, onlineSubtitles, sleepTimer

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .speed: "Speed"
        case .quality: "Quality"
        case .sources: "Sources"
        case .audioSubtitles: "Audio & Subtitles"
        case .episodes: "Episodes"
        case .settings: "Player settings"
        case .subtitleStyle: "Subtitle style"
        case .onlineSubtitles: "Online subtitles"
        case .sleepTimer: "Sleep timer"
        }
    }
}

/// The fast-changing playback position, apart from the model so that only the seek bar and the subtitles follow it
/// at 4 Hz; everything else watches the model's once-a-second `positionMs`.
@MainActor
@Observable
final class PlayerClock {
    var positionMs: Int64 = 0
    var bufferedMs: Int64 = 0
    var durationMs: Int64 = 0
}

/// The player's state and actions: streams and failover, transport, tracks, skips, resume, progress and up next.
/// Engine-agnostic; `AVPlayerEngine` is the live engine and tests drive a fake one.
@MainActor
@Observable
final class PlayerModel {
    // MARK: Inputs

    /// Replaced only by "Switch source for this show" (the same episodes, re-mapped to another source).
    @ObservationIgnored var session: PlaybackSession
    @ObservationIgnored let engine: any PlaybackEngine
    @ObservationIgnored let settings: PlayerSettings
    /// Timers (watchdog, up next countdown, auto-hide) run on their own; tests turn them off and call the tick
    /// methods themselves.
    @ObservationIgnored var autoTimers = true
    @ObservationIgnored var watchdogSeconds: Double = 20
    /// Buffering this long after playback started counts as a failure (a stall).
    @ObservationIgnored var stallSeconds: Double = 20
    /// A stream lookup that takes longer fails (and the fallback is asked).
    @ObservationIgnored var resolveSeconds: Double = 45
    /// Dead mirrors, shared with downloads.
    @ObservationIgnored var mirrorHealth = SharedMirrorHealth.shared
    /// The stream label each title last played on.
    @ObservationIgnored var streamMemory = StreamMemory.shared
    /// Maps a stream URL with headers to the loopback proxy; nil loads directly with the asset header option.
    @ObservationIgnored var proxyURL: (@Sendable (URL, [String: String]) async throws -> URL)? = { url, headers in
        try await LoopbackProxy.shared.url(for: url, headers: headers)
    }

    /// Fetches subtitles and playlists with the stream's headers.
    @ObservationIgnored var fetch: @Sendable (URL, [String: String]) async throws -> Data = PlayerModel.download
    @ObservationIgnored var skipTimes: (@Sendable (Int, Int, Int64) async -> [SkipSegment])? = { mal, episode, ms in
        await PlayerModel.aniSkip.skipTimes(malId: mal, episode: episode, durationMs: ms)
    }

    /// Every subtitle add-on (OpenSubtitles v3 built in) by IMDb id, season and episode.
    @ObservationIgnored var onlineSubtitleSearch: @Sendable (String, Int?, Int?) async -> [SubtitleRef] = {
        await StremioHub.playerSubtitles(imdb: $0, season: $1, episode: $2)
    }

    /// Whether the connection is cellular or otherwise expensive (Low Data Mode, a hotspot).
    @ObservationIgnored var isCellular: @MainActor () -> Bool = { NetworkPath.shared.isExpensive }
    @ObservationIgnored var trackMemory = TitleTrackMemory.shared
    @ObservationIgnored var now: () -> Date = Date.init

    static let aniSkip = AniSkipClient(http: URLSessionMediaHTTP())

    // MARK: State

    let clock = PlayerClock()
    var episodes: [PlayerEpisode]
    var episode: PlayerEpisode
    var phase: PlayerPhase = .resolving
    var isPlaying = false
    var isBuffering = false
    /// Playback is wanted (autoplay or the viewer's Play); false once they paused. The spinner only shows while
    /// this is set, and a stream that finishes opening only starts when it is.
    var playRequested = true
    /// Once a second.
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0

    var streams: [RankedStream] = []
    var activeStream: MediaStream?
    var triedStreams: Set<String> = []
    /// Something played this episode, so a failure no longer ends in the dead-end card.
    var everPlayed = false
    var streamStarted = false
    /// The player asks its view to close (the locked source couldn't play, `sourceLockFailed`).
    var closeRequested = false

    var qualities: [PlayerQuality] = []
    var quality: PlayerQuality = .auto
    var audioOptions: [PlayerAudioOption] = []
    var selectedAudioID: Int?
    var subtitleTracks: [SubtitleRef] = []
    var selectedSubtitle: SubtitleRef?
    var cues: CueIndex?
    var subtitleDelayMs: Int64 = 0
    /// From two-tap sync: cue time × skew + delay.
    var subtitleSkew: Double = 1
    var syncSession = SubtitleSyncSession()
    var onlineSubtitles: [SubtitleRef] = []
    var onlineState: OnlineSubtitlesState = .idle
    /// Files loaded with "Load subtitle file…" for this episode, kept while the player is open.
    var customSubtitles: [SubtitleRef] = []
    /// SubtitleCat: the releases found for this episode, the languages of the ones opened, the tracks loaded.
    var catState: OnlineSubtitlesState = .idle
    var catReleases: [SubtitleCat.Release] = []
    var catDownloads: [String: [SubtitleCat.Download]] = [:]
    var catSubtitles: [SubtitleRef] = []
    var catError: String?
    /// Online results in every language instead of the subtitle languages only.
    var showAllSubtitleLanguages = false

    /// 1 … 2, above the system volume (file-based streams only).
    var volumeBoost: Double = 1
    var sleepTimer: SleepTimer?
    /// The "Skipped intro · Undo" toast after an automatic skip.
    var skipUndo: SkipUndo?
    /// Waiting for "Stream on cellular?" to be answered.
    var cellularPrompt: CellularPrompt?
    /// The iPad's episode panel beside the video.
    var sidePanelVisible = true
    /// Full screen asked for in a window that couldn't turn (an iPad in Split View or Stage Manager): the video
    /// fills the portrait window instead.
    var fillsWindow = false

    var skips: [SkipSegment] = []
    var skipPill: SkipSegment?
    var nextEpisode: PlayerEpisode?
    var showNextPill = false
    /// Seconds left on the "Up next" card, nil when it is not showing.
    var upNextCountdown: Int?
    /// The position an automatic resume jumped to, while the "Resumed at … · Start over" pill shows.
    var resumedAtMs: Int64?

    var rate: Float = 1
    /// The engine drawing the video (the view swaps surfaces when it changes).
    var engineKind: PlaybackEngineKind = .avPlayer
    var fit: VideoFit
    var zoom: Double = 1
    var locked = false
    var controlsVisible = true
    var scrubbing = false
    var activeSheet: PlayerSheet?
    var toast: String?
    /// A listed torrent waiting for the one-time explanation to be accepted.
    var torrentConsent: TorrentConsent?
    /// The listed torrent the active stream was started from (its Sources row shows as playing).
    var activeOfferURL: String?
    /// The torrent playing or opening, polled while it is the active stream (the loading line under the spinner).
    var torrentStatus: TorrentStreamStatus?
    @ObservationIgnored var torrentStatusTask: Task<Void, Never>?
    /// A failover notice on screen ("P2P failed: … · trying X…"): plain flashes don't cover it until it has shown
    /// `noticeSeconds` and the next stream started (or the dead end shows).
    @ObservationIgnored var heldNotice: Date?
    /// P2P gave up this episode (the add-on's retry and next torrents failed, or torrents can't start here):
    /// failover doesn't start other P2P torrents on its own; they stay in Sources to pick.
    @ObservationIgnored var p2pFailed = false
    /// The last stream failure's reason this episode, for the dead end and the next "trying" notice.
    @ObservationIgnored var lastFailure: String?
    /// This episode's P2P torrents started and retried (`P2PRetryRule`).
    @ObservationIgnored var p2pAttempts = P2PAttempts()
    /// What the last stream that played was (provider, P2P or not, quality, size, group): the next episode prefers
    /// the same (`SameSourceRule`).
    @ObservationIgnored var lastPlayedTrait: StreamTrait?
    /// The trait this episode's ranking follows: the last episode's, or the title's remembered one when Continue with
    /// last source started the player on that provider.
    @ObservationIgnored var carriedTrait: StreamTrait?
    /// The start deadline the watchdog was last given (tests read it with the timers off).
    @ObservationIgnored var lastStartDeadline: Double = 0
    /// Starts a listed offer (a P2P torrent or a TorBox/Real-Debrid stream); tests replace it.
    @ObservationIgnored var startOffer: @MainActor (String) async throws -> MediaStream = StreamOffers.start(offer:)

    // MARK: Bookkeeping

    @ObservationIgnored var loadToken = 0
    @ObservationIgnored var pendingStartMs: Int64 = 0
    @ObservationIgnored var resumeVerified = true
    @ObservationIgnored var announceResume = false
    @ObservationIgnored var firedSkipStarts: Set<Int64> = []
    @ObservationIgnored var watchedFired = false
    @ObservationIgnored var throttle = ProgressWriteThrottle(interval: 10)
    @ObservationIgnored var lastGoodMs: Int64 = 0
    @ObservationIgnored var lastGoodAt = Date()
    @ObservationIgnored var userSeeked = false
    @ObservationIgnored var watchedSinceWriteMs: Int64 = 0
    @ObservationIgnored var lastTickMs: Int64 = 0
    @ObservationIgnored var lastWrite: Task<Void, Never>?
    @ObservationIgnored var watchdogTask: Task<Void, Never>?
    @ObservationIgnored var stallTask: Task<Void, Never>?
    /// The once-per-load fallback lookup has been asked (or is running).
    @ObservationIgnored var fallbackAsked = false
    /// Anime's add-on lookup started with the load (`addAnimeAddonStreams`), until it answered.
    @ObservationIgnored var addonTask: Task<Void, Never>?
    /// More streams are still being looked for (the Sources panel says so).
    var searchingMore = false
    @ObservationIgnored var upNextTask: Task<Void, Never>?
    @ObservationIgnored var hideTask: Task<Void, Never>?
    @ObservationIgnored var toastTask: Task<Void, Never>?
    @ObservationIgnored var resumePillTask: Task<Void, Never>?
    @ObservationIgnored var kindOverride: StreamKind?
    /// "Dub not available for this episode, playing Sub", shown once the stream it was about is picked.
    @ObservationIgnored var kindNotice: String?
    @ObservationIgnored var legible = LegibleCueCollector()
    /// The viewer picked a subtitle track this episode, so automatic picks leave it alone.
    @ObservationIgnored var subtitleUserChosen = false
    /// The selected external track is drawn by the engine (mpv with ASS/SSA), not by the overlay.
    @ObservationIgnored var subtitleOnEngine = false
    @ObservationIgnored var audioApplied = false
    @ObservationIgnored var cellularAllowed = false
    @ObservationIgnored var prefetchFired = false
    @ObservationIgnored var prefetched: [Int64: [MediaStream]] = [:]
    @ObservationIgnored var sleepTask: Task<Void, Never>?
    @ObservationIgnored var skipUndoTask: Task<Void, Never>?
    @ObservationIgnored var closed = false
    /// The length the engine reported for the current stream (0 until it did); an end well before it is a dropped
    /// stream, not the episode's end.
    @ObservationIgnored var reportedDurationMs: Int64 = 0
    /// Reloads after a stream ended early, per stream URL, this episode.
    @ObservationIgnored var earlyEndReloads: [String: Int] = [:]

    init(session: PlaybackSession, engine: any PlaybackEngine, settings: PlayerSettings = .shared) {
        self.session = session
        self.engine = engine
        self.settings = settings
        episodes = session.episodes
        let start = session.startEpisode ?? PlayerEpisode(id: 0, number: 1, title: session.title)
        episode = start
        fit = settings.fit
        engineKind = engine.kind
        engine.onEvent = { [weak self] event in self?.handle(event) }
    }

    /// Resolves and plays the start episode.
    func start() async {
        // Continue with last source: the kind and quality the title last played on that provider.
        if let locked = session.lockedSource, let trait = streamMemory.trait(mediaID: session.mediaID),
           StreamProvider.matches(trait.provider, provider: locked) {
            carriedTrait = trait
        }
        await play(episode: episode, startMs: session.startPositionMs)
    }

    var isDeadEnd: Bool {
        if case .failed = phase {
            return true
        }
        return false
    }

    // MARK: Transport

    func togglePlay() {
        if phase == .ended {
            playRequested = true
            // mpv closes the file at its end (keep-open is off): seeking an empty player does nothing, so the
            // stream opens again from the top.
            if engine.kind == .mpv, let stream = activeStream {
                cancelUpNext()
                Task { await load(stream, atMs: 0) }
                return
            }
            seek(toMs: 0)
            engine.play()
            return
        }
        if isPlaying || (playRequested && !isDeadEnd && phase != .paused) {
            pause()
        } else {
            play()
        }
    }

    /// The centre button's spinner: only while playback is wanted and the stream is opening or buffering.
    var showsSpinner: Bool {
        PlayButtonLogic.showsSpinner(
            playRequested: playRequested,
            opening: phase == .resolving || phase == .loading,
            buffering: isBuffering,
            finished: phase == .ended || isDeadEnd
        )
    }

    func play() {
        cancelUpNext()
        playRequested = true
        engine.play()
        if phase == .paused, !streamStarted {
            // Opened while paused: the stream starts now, so the watchdog guards it again.
            startWatchdog(token: loadToken)
        }
        scheduleHide()
    }

    func pause() {
        playRequested = false
        engine.pause()
        persistProgress(force: true)
        showControls()
    }

    /// A seek the user asked for: the jump guard lets it through, and progress is written.
    func seek(toMs target: Int64) {
        let clamped = clamp(target)
        userSeeked = true
        engine.seek(toMs: clamped)
        clock.positionMs = clamped
        positionMs = clamped
        lastTickMs = clamped
        if phase == .ended, clamped < durationMs - 1000 {
            phase = isPlaying ? .playing : .paused
        }
        cancelUpNext()
        persistProgress(force: true)
        evaluatePosition(clamped)
    }

    func seek(byMs delta: Int64) {
        seek(toMs: engine.positionMs + delta)
    }

    func clamp(_ target: Int64) -> Int64 {
        let upper = durationMs > 0 ? durationMs - 500 : Int64.max
        return min(max(0, target), max(0, upper))
    }

    func setRate(_ value: Float) {
        rate = min(max(value, 0.25), 4)
        engine.rate = rate
    }

    func cycleFit() {
        fit = fit.next
        settings.fit = fit
        zoom = 1
        flash(fit.title)
    }

    func toggleLock() {
        locked.toggle()
        activeSheet = nil
        if locked {
            controlsVisible = false
        } else {
            showControls()
        }
    }

    func open(_ sheet: PlayerSheet) {
        activeSheet = sheet
        hideTask?.cancel()
    }

    func closeSheet() {
        activeSheet = nil
        scheduleHide()
    }

    /// Writes progress, stops the engine and tells the presenter.
    func close() {
        guard !closed else { return }
        closed = true
        persistProgress(force: true)
        for task in [
            watchdogTask,
            stallTask,
            upNextTask,
            hideTask,
            toastTask,
            resumePillTask,
            sleepTask,
            skipUndoTask,
            torrentStatusTask,
        ] {
            task?.cancel()
        }
        session.callbacks.onEpisodeLeft?(episode, watchedFired)
        session.callbacks.onPlayback?(.close, episode, engine.positionMs, durationMs)
        engine.stop()
        // Torrents end with the player: removed with their data, nothing seeded afterwards.
        TorrentStreaming.shared.playerClosed()
        session.callbacks.onClose?()
    }

    // MARK: Controls visibility

    func toggleControls() {
        if controlsVisible {
            hideControls()
        } else {
            showControls()
        }
    }

    func showControls() {
        guard !locked else { return }
        controlsVisible = true
        scheduleHide()
    }

    func hideControls() {
        hideTask?.cancel()
        controlsVisible = false
    }

    /// Hides the controls after 4 s, not while paused, scrubbing or with a panel open.
    func scheduleHide() {
        hideTask?.cancel()
        guard autoTimers else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled else { return }
            if isPlaying, !scrubbing, activeSheet == nil {
                controlsVisible = false
            }
        }
    }

    /// The source being switched to ("Switch source for this show").
    var switchingSource: String?

    /// "Switch source for this show": re-maps the show, then plays the same episode on, from the same position.
    func switchSource(_ key: String) {
        guard let sourceSwitch = session.sourceSwitch, switchingSource == nil,
              key != sourceSwitch.current else { return }
        switchingSource = key
        let episode = episode
        let position = positionMs
        Task {
            defer { switchingSource = nil }
            do {
                let next = try await sourceSwitch.switchTo(key, episode)
                session = next
                episodes = next.episodes
                // The same season and number (S2·E3 stays S2·E3), else the same number.
                let same = next.episodes.first { $0.number == episode.number && $0.panelSeason == episode.panelSeason }
                    ?? next.episodes.first { $0.number == episode.number } ?? next.startEpisode ?? episode
                await play(episode: same, startMs: position)
            } catch {
                flash(error.localizedDescription)
            }
        }
    }

    /// A short message over the video for 2.5 s.
    func flash(_ message: String) {
        guard heldNotice == nil else { return }
        toast = message
        toastTask?.cancel()
        guard autoTimers else { return }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: Engine events

    /// The engine gave up on the stream. For a torrent the engine's own reason ("Not enough free space…") says more
    /// than the player's.
    func engineFailed(_ message: String) {
        playerLog.info("Engine failed (torrent \(self.isTorrentActive)): \(message, privacy: .public)")
        guard isTorrentActive, let url = activeStream?.url else {
            streamFailed(message)
            return
        }
        let token = loadToken
        Task {
            let reason = await TorrentStreaming.shared.status(url: url)?.error
            guard token == loadToken else { return }
            streamFailed(reason ?? message)
        }
    }

    func handle(_ event: PlaybackEngineEvent) {
        switch event {
        case let .ready(duration): engineReady(durationMs: duration)
        case let .playing(playing): playingChanged(playing)
        case let .buffering(buffering): bufferingChanged(buffering)
        case let .time(position, buffered): tick(positionMs: position, bufferedMs: buffered)
        case .ended:
            if !reloadAfterEarlyEnd() {
                episodeEnded()
            }
        case let .failed(message): engineFailed(message)
        case .tracksChanged: tracksChanged()
        case let .legible(lines, time): receiveLegible(lines, atMs: time)
        case let .engineChanged(kind): engineKind = kind
        }
    }

    private func engineReady(durationMs duration: Int64) {
        reportedDurationMs = max(0, duration)
        if duration > 0 {
            durationMs = duration
            clock.durationMs = duration
            skips = SkipLogic.sanitize(skips, durationMs: duration)
        }
        if !quality.isAuto {
            engine.setQuality(quality)
        }
        engine.rate = rate
        if playRequested {
            engine.play()
        } else {
            // Paused while it opened: stay paused with Play showing, and don't let the start watchdog fail it.
            watchdogTask?.cancel()
            engine.pause()
            if !isDeadEnd {
                phase = .paused
            }
        }
        fetchSkipTimesIfNeeded()
        engineSubtitleReady()
    }

    private func playingChanged(_ playing: Bool) {
        if playing != isPlaying {
            session.callbacks.onPlayback?(playing ? .play : .pause, episode, engine.positionMs, durationMs)
        }
        isPlaying = playing
        if playing {
            playRequested = true
            if !streamStarted, let active = activeStream {
                streamPlayed(active)
            }
            streamStarted = true
            everPlayed = true
            // Continue with last source started: from here on (next episodes too) the player behaves as always.
            session.lockedSource = nil
            watchdogTask?.cancel()
            releaseNoticeIfDue()
            verifyResume()
            if !isDeadEnd {
                phase = .playing
            }
            scheduleHide()
        } else if phase == .playing {
            // Paused outside the button (an interruption, the lock screen, the end): Play shows, not a spinner.
            phase = .paused
            playRequested = false
            isBuffering = false
        }
    }
}
