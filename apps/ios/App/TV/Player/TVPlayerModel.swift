import AVFoundation
import Foundation
import MangaData
import MediaCore
import Observation
import os

/// Where playback stands on the TV.
enum TVPlayerPhase: Equatable {
    case resolving
    case loading
    case playing
    case paused
    case ended
    case failed(String)
}

/// The TV player's state and actions on top of `PlaybackSession` and the shared engines: streams and failover,
/// resume, progress writes, the watched mark, scrobble events, tracks, and the next episode (a proposal in the last
/// 30 s, a card with a 10 s countdown at the end). The views (`AVPlayerViewController`, the mpv overlay) only draw it.
@MainActor
@Observable
final class TVPlayerModel {
    static let proposalWindowMs: Int64 = 30000
    static let countdownSeconds = 10
    private static let logger = Logger(subsystem: "Yorin", category: "tv-player")

    @ObservationIgnored var session: PlaybackSession
    @ObservationIgnored let engine: HybridPlaybackEngine
    @ObservationIgnored var watchdogSeconds: Double = 20
    @ObservationIgnored var resolveSeconds: Double = 45
    @ObservationIgnored private var loadToken = 0
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var tried: Set<String> = []
    @ObservationIgnored private var watchedFired = false
    @ObservationIgnored private var lastWriteAt = Date.distantPast
    @ObservationIgnored private var lastTickMs: Int64 = 0
    @ObservationIgnored private var watchedSinceWriteMs: Int64 = 0
    @ObservationIgnored private var started = false
    @ObservationIgnored private var pendingStartMs: Int64 = 0
    @ObservationIgnored private var firstReady = false
    @ObservationIgnored private var resumeMs: Int64 = 0
    /// Closes the player screen.
    @ObservationIgnored var close: () -> Void = {}

    var episodes: [PlayerEpisode]
    var episode: PlayerEpisode
    var phase = TVPlayerPhase.resolving
    var streams: [RankedStream] = []
    var activeStream: MediaStream?
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0
    var engineKind = PlaybackEngineKind.avPlayer
    var audioOptions: [PlayerAudioOption] = []
    var selectedAudioID: Int?
    var embeddedSubtitles: [PlayerAudioOption] = []
    var selectedEmbedded: Int?
    var externalSubtitles: [SubtitleRef] = []
    var selectedExternal: SubtitleRef?
    var cues: CueIndex?
    var legibleLines: [String] = []
    var rate: Float = 1
    var notice: String?
    var nextEpisode: PlayerEpisode?
    /// The "Next episode" proposal is on in the last 30 s.
    var proposesNext = false
    /// Seconds left on the end-of-episode card, nil when it is not showing.
    var countdown: Int?
    /// A bumped counter the AV controller watches to rebuild its custom menus.
    var menuVersion = 0
    /// The saved position this episode resumed from, shown as a note for a few seconds.
    var resumedAtMs: Int64?

    init(session: PlaybackSession, engine: HybridPlaybackEngine = HybridPlaybackEngine()) {
        self.session = session
        self.engine = engine
        episodes = session.episodes
        episode = session.startEpisode ?? session.episodes[0]
        engine.onEvent = { [weak self] event in self?.handle(event) }
    }

    // MARK: Start and stop

    func start() async {
        guard !started else { return }
        started = true
        await play(episode: episode, startMs: session.startPositionMs)
    }

    func stop() {
        persist(force: true)
        watchdog?.cancel()
        countdownTask?.cancel()
        if started {
            session.callbacks.onPlayback?(.close, episode, positionMs, durationMs)
            session.callbacks.onEpisodeLeft?(episode, watchedFired)
            session.callbacks.onClose?()
        }
        started = false
        engine.onEvent = nil
        engine.stop()
    }

    // MARK: Episodes and streams

    func play(episode target: PlayerEpisode, startMs: Int64? = nil) async {
        if target.id != episode.id, started {
            persist(force: true)
            session.callbacks.onEpisodeLeft?(episode, watchedFired)
        }
        // The old stream must not keep ticking into the next episode while it resolves (watched marks, positions,
        // `.ended`): pause it and ignore its events until the new stream is ready.
        engine.pause()
        watchdog?.cancel()
        firstReady = false
        loadToken += 1
        let token = loadToken
        resetState(for: target)
        phase = .resolving
        session.callbacks.onEpisodeChange?(target)
        let resolved: [MediaStream]
        do {
            let kind = session.preferredKind
            let session = session
            resolved = try await Self.timeout(resolveSeconds) {
                if let byKind = session.resolveKind {
                    return try await byKind(target, kind)
                }
                return try await session.resolve(target)
            }
        } catch {
            guard token == loadToken else { return }
            await askFallback(token: token, reason: error)
            return
        }
        guard token == loadToken else { return }
        streams = rank(resolved)
        guard let first = streams.first(where: \.supported) else {
            await askFallback(token: token, reason: nil)
            return
        }
        if session.fallbackJoinsAtStart, let more = session.fallback {
            Task { [weak self] in
                let extra = await (try? more(target)) ?? []
                guard let self, token == loadToken, !extra.isEmpty else { return }
                streams = FailoverOrder.appending(extra, to: streams, preferences: preferences) { _ in false }
            }
        }
        let resume = startMs ?? resumePosition(for: target)
        await load(first.stream, atMs: resume)
    }

    private var preferences: StreamPreferences {
        StreamPreferences(
            kind: session.preferredKind ?? TVPlayerSettings.kind,
            audioLang: TVPlayerSettings.audioLanguage,
            rememberedLabel: nil,
            quality: TVPlayerSettings.quality,
            supportsMKV: true
        )
    }

    private func rank(_ list: [MediaStream]) -> [RankedStream] {
        let ranked = FailoverOrder.order(StreamRanker.rank(list, preferences: preferences)) {
            SharedMirrorHealth.shared.isDead(url: $0.url)
        }
        guard let pinned = session.pinnedStreamURL, episode.id == session.startEpisodeID,
              let index = ranked.firstIndex(where: { $0.stream.url == pinned }) else { return ranked }
        var ordered = ranked
        ordered.insert(ordered.remove(at: index), at: 0)
        return ordered
    }

    private func askFallback(token: Int, reason: Error?) async {
        if let more = session.fallback, !session.fallbackJoinsAtStart {
            let extra = await (try? more(episode)) ?? []
            guard token == loadToken else { return }
            if !extra.isEmpty {
                streams = rank(extra)
                if let first = streams.first(where: \.supported) {
                    await load(first.stream, atMs: resumePosition(for: episode))
                    return
                }
            }
        }
        guard token == loadToken else { return }
        if let reason {
            phase = .failed(PlaybackFailure.resolveFailed(Self.text(reason)).message)
        } else {
            phase = .failed(PlaybackFailure.noStreams.message)
        }
        if session.lockedSource != nil {
            session.callbacks.onSourceFailed?(episode, session.lockedSource ?? "")
            close()
        }
    }

    func load(_ stream: MediaStream, atMs: Int64) async {
        let token = loadToken
        phase = .loading
        activeStream = stream
        tried.insert(stream.url)
        firstReady = false
        pendingStartMs = atMs
        resumeMs = atMs
        let made = await makeItem(stream)
        // A newer load (Sources pick, failover, next episode) started while this one built its item.
        guard token == loadToken else { return }
        guard let item = made else {
            streamFailed("This stream's address is invalid.")
            return
        }
        externalSubtitles = stream.subtitles
        chooseDefaultSubtitle()
        engine.load(item, startMs: atMs)
        armWatchdog()
        menuVersion += 1
    }

    private func makeItem(_ stream: MediaStream) async -> PlaybackItem? {
        guard let url = URL(string: stream.url) else { return nil }
        var item = PlaybackItem(
            url: url,
            headers: stream.headers,
            container: stream.container,
            proxied: false,
            styledSubtitles: PlaybackEngineRouter.hasStyledSubtitles(stream),
            originalURL: url
        )
        let local = url.isFileURL && stream.container == .hls
        guard !stream.headers.isEmpty || local || url.pathExtension.lowercased() == "mpd",
              let proxied = try? await LoopbackProxy.shared.url(for: url, headers: stream.headers) else { return item }
        item.url = proxied
        item.proxied = true
        return item
    }

    /// Switches to a stream picked in Sources, keeping the position.
    func select(_ stream: MediaStream) {
        guard stream != activeStream else { return }
        let position = engine.positionMs
        loadToken += 1
        Task { await load(stream, atMs: position) }
    }

    private func streamFailed(_ message: String) {
        watchdog?.cancel()
        if let failed = activeStream {
            SharedMirrorHealth.shared.recordFailure(url: failed.url)
        }
        Self.logger.error("Stream failed: \(message, privacy: .public)")
        if let next = streams.first(where: { $0.supported && !tried.contains($0.stream.url) }) {
            notice = "That stream failed, trying \(next.stream.label ?? "another")…"
            let position = max(engine.positionMs, pendingStartMs)
            loadToken += 1
            Task { await load(next.stream, atMs: position) }
        } else if started, !firstReady {
            phase = .failed(PlaybackFailure.allStreamsFailed.message)
        } else {
            phase = .failed(message)
        }
    }

    private func armWatchdog() {
        watchdog?.cancel()
        let seconds = watchdogSeconds
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !firstReady else { return }
            streamFailed("The stream took too long to start.")
        }
    }

    // MARK: Engine events

    private func handle(_ event: PlaybackEngineEvent) {
        switch event {
        case let .ready(duration):
            firstReady = true
            watchdog?.cancel()
            if duration > 0 {
                durationMs = duration
            }
            engine.rate = rate
            syncTracks()
            if resumeMs > 30000 {
                resumedAtMs = resumeMs
            }
            #if DEBUG
                // `-tvPlayPaused`: stays paused, which shows the transport bar for a screenshot.
                if ProcessInfo.processInfo.arguments.contains("-tvPlayPaused") {
                    engine.pause()
                    phase = .paused
                    return
                }
            #endif
            engine.play()
        case let .playing(playing):
            if playing {
                phase = .playing
                session.callbacks.onPlayback?(.play, episode, positionMs, durationMs)
            } else if phase == .playing {
                phase = .paused
                persist(force: true)
                session.callbacks.onPlayback?(.pause, episode, positionMs, durationMs)
            }
        case .buffering:
            break
        case let .time(position, _):
            guard firstReady else { return }
            tick(position)
        case .ended:
            guard firstReady else { return }
            ended()
        case let .failed(message):
            streamFailed(message)
        case .tracksChanged:
            syncTracks()
        case let .legible(lines, _):
            legibleLines = lines
        case let .engineChanged(kind):
            engineKind = kind
        }
    }

    private func syncTracks() {
        audioOptions = engine.audioOptions
        selectedAudioID = engine.selectedAudioID
        embeddedSubtitles = engine.subtitleOptions
        let duration = engine.durationMs
        if duration > 0 {
            durationMs = duration
        }
        menuVersion += 1
    }

    // MARK: Ticks, progress, watched, next

    private func tick(_ position: Int64) {
        if phase == .playing {
            let delta = position - lastTickMs
            if delta > 0, delta < 3000 {
                watchedSinceWriteMs += delta
            }
        }
        lastTickMs = position
        positionMs = position
        if engine.durationMs > 0 {
            durationMs = engine.durationMs
        }
        if WatchProgressPolicy.isWatched(positionMs: position, durationMs: durationMs), !watchedFired {
            watchedFired = true
            if let index = episodes.firstIndex(where: { $0.id == episode.id }) {
                episodes[index].seen = true
            }
            episode.seen = true
            persist(force: true)
            session.callbacks.onWatched?(episode)
        }
        let inWindow = nextEpisode != nil && durationMs > 0 && durationMs - position <= Self.proposalWindowMs
        if inWindow != proposesNext {
            proposesNext = inWindow
            menuVersion += 1
        }
        persist(force: false)
    }

    func persist(force: Bool) {
        guard started, firstReady || force, positionMs > 0 || force,
              force || Date().timeIntervalSince(lastWriteAt) >= 10 else { return }
        let position = engine.positionMs > 0 ? engine.positionMs : positionMs
        guard position > 0 else { return }
        lastWriteAt = Date()
        let progress = MediaProgress(
            positionMs: position,
            durationMs: durationMs,
            watchedMs: watchedSinceWriteMs,
            markSeen: watchedFired
        )
        watchedSinceWriteMs = 0
        if let index = episodes.firstIndex(where: { $0.id == episode.id }) {
            episodes[index].positionMs = position
            episodes[index].durationMs = durationMs
        }
        session.callbacks.onProgress?(episode, progress)
        guard !session.incognito, let store = session.store else { return }
        let previous = lastWrite
        let id = episode.id
        lastWrite = Task {
            await previous?.value
            try? await store.saveProgress(episodeID: id, progress)
        }
    }

    /// Waits for queued progress writes (the player closing).
    func flushWrites() async {
        await lastWrite?.value
    }

    private func ended() {
        positionMs = durationMs
        persist(force: true)
        if !watchedFired {
            watchedFired = true
            episode.seen = true
            session.callbacks.onWatched?(episode)
        }
        phase = .ended
        guard nextEpisode != nil else {
            close()
            return
        }
        countdown = Self.countdownSeconds
        countdownTask?.cancel()
        // With "Play next episode automatically" off the card waits for Play now.
        guard TVPlayerSettings.autoplayNext else { return }
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, let left = countdown else { return }
                if left <= 1 {
                    playNextNow()
                    return
                }
                countdown = left - 1
            }
        }
    }

    func playNextNow() {
        countdownTask?.cancel()
        countdown = nil
        guard let next = nextEpisode else { return }
        Task { await play(episode: next, startMs: 0) }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdown = nil
        close()
    }

    private func computeNext(for target: PlayerEpisode) -> PlayerEpisode? {
        guard session.showsEpisodes else { return nil }
        let next = NextEpisodeRule.next(after: String(target.id), in: episodes.map(\.candidate), skipFiller: false)
        return next.flatMap { candidate in episodes.first { String($0.id) == candidate.id } }
    }

    private func resumePosition(for target: PlayerEpisode) -> Int64 {
        WatchProgressPolicy.resumePosition(savedMs: target.positionMs, durationMs: target.durationMs)
    }

    private func resetState(for target: PlayerEpisode) {
        episode = target
        nextEpisode = computeNext(for: target)
        proposesNext = false
        countdown = nil
        countdownTask?.cancel()
        tried = []
        watchedFired = target.seen
        positionMs = 0
        durationMs = 0
        lastTickMs = 0
        watchedSinceWriteMs = 0
        lastWriteAt = Date()
        notice = nil
        resumedAtMs = nil
        cues = nil
        selectedExternal = nil
        legibleLines = []
        audioOptions = []
        embeddedSubtitles = []
        selectedEmbedded = nil
        menuVersion += 1
    }

    // MARK: Transport

    func togglePlay() {
        if phase == .playing {
            engine.pause()
        } else {
            engine.play()
        }
    }

    func seek(by deltaMs: Int64) {
        let target = min(max(0, engine.positionMs + deltaMs), max(durationMs - 1000, 0))
        engine.seek(toMs: target)
        positionMs = target
        persist(force: false)
    }

    func seek(toMs target: Int64) {
        engine.seek(toMs: target)
        positionMs = target
    }

    func setRate(_ value: Float) {
        rate = value
        engine.rate = value
        menuVersion += 1
    }

    func selectAudio(_ id: Int) {
        engine.selectAudio(id)
        selectedAudioID = id
        menuVersion += 1
    }

    // MARK: Subtitles

    private func chooseDefaultSubtitle() {
        guard !TVPlayerSettings.subtitlesOff,
              let ref = SubtitleSelection.best(in: externalSubtitles, lang: TVPlayerSettings.subtitleLanguage)
        else { return }
        selectExternal(ref)
    }

    func selectExternal(_ ref: SubtitleRef?) {
        engine.selectSubtitleOption(nil)
        selectedEmbedded = nil
        selectedExternal = ref
        cues = nil
        legibleLines = []
        menuVersion += 1
        guard let ref, let url = URL(string: ref.url) else { return }
        Task { [weak self] in
            let data: Data? = if url.isFileURL {
                try? Data(contentsOf: url)
            } else {
                try? await URLSession.shared.data(from: url).0
            }
            guard let data, let self, selectedExternal == ref else { return }
            let document = SubtitleParser.parse(data: data)
            cues = CueIndex(cues: document.cues)
        }
    }

    func selectEmbedded(_ id: Int?) {
        selectedExternal = nil
        cues = nil
        selectedEmbedded = id
        engine.selectSubtitleOption(id)
        if id == nil {
            legibleLines = []
        }
        menuVersion += 1
    }

    /// The lines to draw now: the external track at the engine's position, or the embedded rendition's lines.
    func subtitleLines(atMs position: Int64) -> [String] {
        if let cues {
            return cues.active(atMs: position).map(\.text)
        }
        return legibleLines
    }

    // MARK: Helpers

    static func text(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    static func timeout<T: Sendable>(
        _ seconds: Double,
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw PlaybackFailure.resolveFailed("The source took too long to answer.")
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}
