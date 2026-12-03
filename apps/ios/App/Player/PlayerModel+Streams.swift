import Foundation
import MangaData
import MediaCore

/// Episodes, streams and failover.
extension PlayerModel {
    /// Plays `target`: writes the old episode's progress, resolves streams and opens the best one at the resume
    /// position (or `startMs`).
    func play(episode target: PlayerEpisode, startMs: Int64? = nil) async {
        if target.id != episode.id || phase != .resolving {
            persistProgress(force: true)
        }
        if target.id != episode.id {
            session.callbacks.onEpisodeLeft?(episode, watchedFired)
        }
        loadToken += 1
        let token = loadToken
        resetEpisodeState(for: target)
        playRequested = true
        session.callbacks.onEpisodeChange?(target)
        // A downloaded copy plays first, without asking the source: Play works in airplane mode.
        if let local = session.localCopy?(target.id) {
            streams = [RankedStream(stream: local, supported: true)]
            let resume = startMs ?? resumePosition(for: target)
            await load(local, atMs: resume, resumed: startMs == nil && resume > 0)
            return
        }
        guard cellularGate(target, startMs: startMs) else { return }
        let resolved: [MediaStream]
        do {
            resolved = try await withTimeout(resolveSeconds) { try await self.streams(for: target) }
        } catch {
            guard token == loadToken else { return }
            await askFallback(token: token, atMs: startMs ?? resumePosition(for: target), reason: error)
            return
        }
        guard token == loadToken else { return }
        streams = rank(resolved)
        guard let first = streams.first(where: \.supported) else {
            await askFallback(token: token, atMs: startMs ?? resumePosition(for: target), reason: nil)
            return
        }
        announceKindFallback(playing: first.stream)
        let resume = startMs ?? resumePosition(for: target)
        await load(first.stream, atMs: resume, resumed: startMs == nil && resume > 0)
    }

    func playNext() {
        guard let next = nextEpisode else { return }
        Task { await play(episode: next, startMs: nil) }
    }

    func playPrevious() {
        guard let previous = previousEpisode else { return }
        Task { await play(episode: previous, startMs: nil) }
    }

    var previousEpisode: PlayerEpisode? {
        let ordered = episodes.sorted { $0.number < $1.number }
        guard let index = ordered.firstIndex(where: { $0.id == episode.id }), index > 0 else { return nil }
        return ordered[index - 1]
    }

    func computeNextEpisode() -> PlayerEpisode? {
        guard session.showsEpisodes else { return nil }
        let next = NextEpisodeRule.next(
            after: String(episode.id),
            in: episodes.map(\.candidate),
            skipFiller: settings.skipFillerOnAutoplay
        )
        return next.flatMap { candidate in episodes.first { String($0.id) == candidate.id } }
    }

    /// The failover order: the remembered stream label first, then the ranker's keys, with dead mirrors last.
    func rank(_ list: [MediaStream]) -> [RankedStream] {
        let health = mirrorHealth
        return FailoverOrder.order(StreamRanker.rank(list, preferences: streamPreferences)) {
            health.isDead(url: $0.url)
        }
    }

    var streamPreferences: StreamPreferences {
        StreamPreferences(
            kind: wantedKind,
            rememberedLabel: streamMemory.label(mediaID: session.mediaID),
            quality: settings.defaultQuality(cellular: isCellular()),
            supportsMKV: settings.engine.supportsMKV
        )
    }

    /// Opens `stream` at `atMs`, through the loopback proxy when it carries headers.
    func load(_ stream: MediaStream, atMs: Int64, resumed: Bool = false) async {
        loadToken += 1
        let token = loadToken
        triedStreams.insert(stream.url)
        activeStream = stream
        streamStarted = false
        phase = .loading
        isBuffering = false
        audioApplied = false
        pendingStartMs = atMs
        resumeVerified = atMs <= 0
        resumedAtMs = nil
        announceResume = resumed
        guard let item = await makeItem(stream), token == loadToken else {
            if token == loadToken {
                streamFailed("The stream address is not valid")
            }
            return
        }
        engine.load(item, startMs: atMs)
        startWatchdog(token: token)
        loadTracks(for: stream, token: token)
    }

    func makeItem(_ stream: MediaStream) async -> PlaybackItem? {
        guard let url = URL(string: stream.url) else { return nil }
        let styled = PlaybackEngineRouter.hasStyledSubtitles(stream)
        let direct = PlaybackItem(
            url: url,
            headers: stream.headers,
            container: stream.container,
            proxied: false,
            styledSubtitles: styled,
            originalURL: url
        )
        // A downloaded HLS copy is served by the proxy from disk (AVPlayer doesn't open file playlists reliably).
        let localPlaylist = url.isFileURL && stream.container == .hls
        guard !stream.headers.isEmpty || localPlaylist, let proxyURL,
              let proxied = try? await proxyURL(url, stream.headers) else { return direct }
        return PlaybackItem(
            url: proxied,
            headers: stream.headers,
            container: stream.container,
            proxied: true,
            styledSubtitles: styled,
            originalURL: url
        )
    }

    /// Switches to another stream (a server, a quality) and keeps the position. Picking a sub or dub stream makes
    /// that the title's choice.
    func select(_ stream: MediaStream) {
        guard stream != activeStream else { return }
        let kind = SubDubChoice.effectiveKind(stream)
        if session.kind == .anime, kind == .sub || kind == .dub, !SubDubChoice.isMultiAudio(stream) {
            rememberKind(kind)
        }
        let position = currentResumePoint
        triedStreams = []
        activeSheet = nil
        Task { await load(stream, atMs: position) }
    }

    /// Sub/dub switch, from the player's quick switch: the title remembers it; a stream with both audio tracks
    /// changes track in place; otherwise a stream of that kind continues at the same position (asking the source
    /// again with the new category when the list has none).
    func switchKind(to kind: StreamKind) async {
        guard kind != currentKind else { return }
        rememberKind(kind)
        if audioTracksOfferBoth {
            applyKindToAudio(kind)
            applyKindToSubtitles(kind)
            flash(SubDubChoice.title(kind))
            return
        }
        let position = currentResumePoint
        if let match = streams.first(where: { $0.supported && SubDubChoice.matchRank($0.stream, wanted: kind) == 0 }) {
            activeSheet = nil
            triedStreams = []
            await load(match.stream, atMs: position)
            return
        }
        activeSheet = nil
        phase = .loading
        loadToken += 1
        let token = loadToken
        guard let resolved = try? await resolveStreams(episode, notify: false), token == loadToken else {
            if token == loadToken {
                flash("Could not switch to \(kind.title)")
                if let current = activeStream {
                    await load(current, atMs: position)
                }
            }
            return
        }
        let ranked = rank(resolved)
        guard let match = ranked.first(where: { $0.supported && SubDubChoice.matchRank($0.stream, wanted: kind) <= 1 })
        else {
            flash("\(kind.title) not available for this episode")
            if let current = activeStream {
                await load(current, atMs: position)
            }
            return
        }
        streams = ranked
        triedStreams = []
        await load(match.stream, atMs: position)
    }

    /// Where a reload should continue: the live position once something played, else where the load was headed.
    var currentResumePoint: Int64 {
        streamStarted ? engine.positionMs : max(pendingStartMs, engine.positionMs)
    }

    /// Kinds the current episode offers, for the sub/dub switch: the streams' kinds, both when the source lists
    /// sub and dub for the title or the stream carries both audio tracks, and raw when a stream is raw.
    var availableKinds: [StreamKind] {
        let supported = streams.filter(\.supported).map(\.stream)
        var kinds = SubDubChoice.offeredKinds(supported)
        if session.offersSubAndDub || audioTracksOfferBoth {
            kinds = [.sub, .dub]
        }
        if supported.contains(where: { $0.kind == .raw }) {
            kinds.append(.raw)
        }
        return kinds
    }

    // MARK: Failover

    func startWatchdog(token: Int) {
        stallTask?.cancel()
        watchdogTask?.cancel()
        guard autoTimers else { return }
        let seconds = watchdogSeconds
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, token == loadToken else { return }
            watchdogExpired()
        }
    }

    /// The stream has not started in time.
    func watchdogExpired() {
        guard !streamStarted else { return }
        streamFailed("The stream took too long to start")
    }

    /// The active stream failed (or never started): the next untried stream takes over at the same position.
    /// When every stream failed, the fallback is asked once for more; with nothing left, the dead-end card shows
    /// only when nothing played this episode.
    func streamFailed(_ message: String) {
        watchdogTask?.cancel()
        stallTask?.cancel()
        if let active = activeStream, !MediaDownloadCenter.isLocal(active) {
            mirrorHealth.recordFailure(url: active.url, at: now())
        }
        let position = currentResumePoint
        let wasPlaying = streamStarted
        guard let next = streams.first(where: { $0.supported && !triedStreams.contains($0.stream.url) }) else {
            guard canAskFallback else {
                exhausted(message)
                return
            }
            let token = loadToken
            Task { await askFallback(token: token, atMs: position, reason: PlaybackFailure.resolveFailed(message)) }
            return
        }
        let name = next.stream.label ?? next.stream.quality ?? "another stream"
        flash(wasPlaying ? "Stream dropped · trying \(name)" : "Trying \(name)…")
        Task { await load(next.stream, atMs: position) }
    }

    /// Once per load: the source's streams for a downloaded copy, and other add-ons that have the episode. New
    /// streams join the end of the list and the first of them plays; with none, the dead end.
    func askFallback(token: Int, atMs position: Int64, reason: Error?) async {
        let message = (reason as? PlaybackFailure)?.message ?? reason?.localizedDescription
        guard canAskFallback else {
            finishWithoutStreams(message)
            return
        }
        fallbackAsked = true
        let target = episode
        var extra: [MediaStream] = []
        let playedLocal = streams.contains { MediaDownloadCenter.isLocal($0.stream) }
        if playedLocal {
            extra += await (try? withTimeout(resolveSeconds) { try await self.session.resolve(target) }) ?? []
        }
        if let fallback = session.fallback {
            extra += await (try? withTimeout(resolveSeconds) { try await fallback(target) }) ?? []
        }
        guard token == loadToken, target.id == episode.id else { return }
        let health = mirrorHealth
        streams = FailoverOrder.appending(extra, to: streams, preferences: streamPreferences) {
            health.isDead(url: $0.url)
        }
        guard let next = streams.first(where: { $0.supported && !triedStreams.contains($0.stream.url) }) else {
            finishWithoutStreams(message)
            return
        }
        let name = next.stream.label ?? next.stream.quality ?? "another stream"
        flash("Trying \(name)…")
        await load(next.stream, atMs: position)
    }

    /// Whether the once-per-load fallback is still there to ask: a fallback lookup, or the source behind a
    /// downloaded copy.
    var canAskFallback: Bool {
        !fallbackAsked && (session.fallback != nil || streams.contains { MediaDownloadCenter.isLocal($0.stream) })
    }

    private func finishWithoutStreams(_ message: String?) {
        if streams.contains(where: \.supported) {
            exhausted(message ?? PlaybackFailure.allStreamsFailed.message)
        } else if let message {
            phase = .failed(PlaybackFailure.resolveFailed(message).message)
        } else {
            phase = .failed(PlaybackFailure.noStreams.message)
        }
    }

    /// A stream started: its host is healthy again, and the title remembers it (not a downloaded copy).
    func streamPlayed(_ stream: MediaStream) {
        guard !MediaDownloadCenter.isLocal(stream) else { return }
        mirrorHealth.recordSuccess(url: stream.url)
        streamMemory.remember(stream.label, mediaID: session.mediaID)
    }

    func bufferingChanged(_ buffering: Bool) {
        isBuffering = buffering
        stallTask?.cancel()
        guard buffering, streamStarted, autoTimers else { return }
        let token = loadToken
        let seconds = stallSeconds
        stallTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, token == loadToken else { return }
            stallExpired()
        }
    }

    /// Still buffering after `stallSeconds`: the stream counts as failed, and the next one continues here.
    func stallExpired() {
        guard isBuffering, streamStarted else { return }
        streamFailed("The stream stalled")
    }

    private func exhausted(_ message: String) {
        if everPlayed {
            phase = .paused
            isPlaying = false
            playRequested = false
            isBuffering = false
            flash("Playback failed: \(message)")
            showControls()
        } else {
            phase = .failed(PlaybackFailure.allStreamsFailed.message)
        }
    }

    /// From the dead-end card or the error toast: everything is tried again from the top.
    func retry() {
        triedStreams = []
        fallbackAsked = false
        kindOverride = nil
        let position = currentResumePoint
        Task { await play(episode: episode, startMs: position) }
    }

    func resetEpisodeState(for target: PlayerEpisode) {
        engine.stop()
        episode = target
        phase = .resolving
        isPlaying = false
        isBuffering = false
        streams = []
        activeStream = nil
        triedStreams = []
        fallbackAsked = false
        stallTask?.cancel()
        everPlayed = false
        streamStarted = false
        positionMs = 0
        durationMs = target.durationMs
        clock.positionMs = 0
        clock.bufferedMs = 0
        clock.durationMs = target.durationMs
        resetTracks()
        resetProgressState()
        nextEpisode = computeNextEpisode()
        cancelUpNext()
        showNextPill = false
        skipPill = nil
        skipUndo = nil
        prefetchFired = false
        resetSubtitleState()
    }

    private func resetTracks() {
        qualities = []
        quality = .auto
        audioOptions = []
        selectedAudioID = nil
        subtitleTracks = []
        selectedSubtitle = nil
        cues = nil
        skips = []
        firedSkipStarts = []
    }
}

extension StreamKind {
    var title: String {
        switch self {
        case .sub: "Sub"
        case .dub: "Dub"
        case .raw: "Raw"
        case .unknown: "Default"
        }
    }
}

/// Runs `work`, failing with `URLError(.timedOut)` after `seconds`.
func withTimeout<T: Sendable>(
    _ seconds: Double,
    _ work: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw URLError(.timedOut)
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw URLError(.timedOut) }
        return first
    }
}
