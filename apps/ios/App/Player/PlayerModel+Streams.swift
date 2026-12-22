import Foundation
import MangaData
import MediaCore
import OSLog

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
            carryP2PToNextEpisode()
        }
        loadToken += 1
        let token = loadToken
        resetEpisodeState(for: target)
        playRequested = true
        session.callbacks.onEpisodeChange?(target)
        // A downloaded copy plays first, without asking the source: Play works in airplane mode. A stream picked by
        // hand for this episode plays instead.
        if !picksStream(for: target), let local = session.localCopy?(target.id) {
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
            if activeLock != nil {
                sourceLockFailed()
                return
            }
            await askFallback(token: token, atMs: startMs ?? resumePosition(for: target), reason: error)
            return
        }
        guard token == loadToken else { return }
        streams = rank(resolved)
        let pinned = Self.logName(session.pinnedStreamURL)
        let first = Self.logName(streams.first?.stream.url)
        playerLog.info(
            "Play: \(resolved.count) streams, picked \(pinned, privacy: .public), first \(first, privacy: .public)"
        )
        if !resolved.isEmpty {
            addAnimeAddonStreams()
        }
        let lock = activeLock
        // The stream picked by hand plays, whatever ranks above it; only its failure moves on (with a notice).
        let picked = picksStream(for: target) ? streams.first { $0.stream.url == session.pinnedStreamURL } : nil
        if picksStream(for: target), picked == nil {
            playerLog.error("Play: the picked stream \(pinned, privacy: .public) is not in the list")
        }
        guard let first = picked ?? streams.first(where: canStartFirst) else {
            if lock != nil {
                sourceLockFailed()
                return
            }
            await askFallback(token: token, atMs: startMs ?? resumePosition(for: target), reason: nil)
            return
        }
        announceKindFallback(playing: first.stream)
        let resume = startMs ?? resumePosition(for: target)
        await load(first.stream, atMs: resume, resumed: startMs == nil && resume > 0)
    }

    /// Whether `target` is the episode a stream was picked for (Where to watch, the long-press list): the session's
    /// start episode with `pinnedStreamURL`.
    func picksStream(for target: PlayerEpisode) -> Bool {
        session.pinnedStreamURL != nil && target.id == session.startEpisodeID
    }

    func playNext() {
        guard let next = nextEpisode else { return }
        Task { await play(episode: next, startMs: nil) }
    }

    func playPrevious() {
        guard let previous = previousEpisode else { return }
        Task { await play(episode: previous, startMs: nil) }
    }

    /// The episode before this one in watching order: season, then number (`NextEpisodeRule`).
    var previousEpisode: PlayerEpisode? {
        guard session.showsEpisodes else { return nil }
        let previous = NextEpisodeRule.previous(before: String(episode.id), in: episodes.map(\.candidate))
        return previous.flatMap { candidate in episodes.first { String($0.id) == candidate.id } }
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
        let ranked = FailoverOrder.order(StreamRanker.rank(list, preferences: streamPreferences)) {
            health.isDead(url: $0.url)
        }
        // The picked stream before everything.
        var ordered = Self.torrentsLast(ranked)
        // The next episode: the provider and kind the last one played on first (`SameSourceRule`).
        ordered = preferringCarriedSource(ordered)
        // Continue with last source: its streams (P2P too) before the others (which only the viewer can pick until
        // one plays).
        if let lock = activeLock {
            let own = { (ranked: RankedStream) in StreamProvider.matches(ranked.stream.label, provider: lock) }
            ordered = ordered.filter(own) + ordered.filter { !own($0) }
        }
        if picksStream(for: episode), let pinned = session.pinnedStreamURL,
           let index = ordered.firstIndex(where: { $0.stream.url == pinned }) {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        return ordered
    }

    /// Listed torrents only after every web and debrid stream.
    static func torrentsLast(_ list: [RankedStream]) -> [RankedStream] {
        let (torrents, others) = (list.filter { TorrentStreaming.isOffer($0.stream.url) }, list)
        return others.filter { !TorrentStreaming.isOffer($0.stream.url) } + torrents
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
        if StreamOffers.isOffer(stream.url) {
            await loadOffer(stream, atMs: atMs, resumed: resumed)
            return
        }
        loadToken += 1
        let token = loadToken
        playerLog.info("Load \(Self.logName(stream.url), privacy: .public) (\(stream.label ?? "", privacy: .public))")
        triedStreams.insert(stream.url)
        if !StreamOffers.isStarted(stream.url) {
            activeOfferURL = nil
        }
        // A torrent the player moved away from is removed (with its data) now.
        TorrentStreaming.shared.keepOnly(stream.url)
        activeStream = stream
        streamStarted = false
        phase = .loading
        isBuffering = false
        audioApplied = false
        pendingStartMs = atMs
        resumeVerified = atMs <= 0
        resumedAtMs = nil
        announceResume = resumed
        reportedDurationMs = 0
        guard let item = await makeItem(stream), token == loadToken else {
            if token == loadToken {
                streamFailed("The stream address is not valid")
            }
            return
        }
        engine.load(item, startMs: atMs)
        startWatchdog(token: token)
        watchTorrentStatus()
        loadTracks(for: stream, token: token)
    }

    /// A listed offer, started now: a P2P torrent (the one-time explanation first, then the engine) or a TorBox or
    /// Real-Debrid stream (its HTTPS link fetched from that service; no explanation, nothing is peer to peer). Its
    /// stream then loads; a failure moves on to the next stream like any other.
    func loadOffer(_ offer: MediaStream, atMs: Int64, resumed: Bool) async {
        loadToken += 1
        let token = loadToken
        watchdogTask?.cancel()
        stallTask?.cancel()
        triedStreams.insert(offer.url)
        activeStream = offer
        activeOfferURL = offer.url
        if TorrentStreaming.isOffer(offer.url), let provider = StreamProvider.name(offer.label) {
            p2pAttempts.didStart(offer.url, provider: provider)
        }
        torrentStatusTask?.cancel()
        torrentStatus = nil
        streamStarted = false
        phase = .loading
        pendingStartMs = atMs
        if TorrentStreaming.isOffer(offer.url), !TorrentSettings.shared.acknowledged {
            torrentConsent = TorrentConsent(stream: offer, atMs: atMs)
            return
        }
        // Starting has a deadline too (a debrid link that never comes): never an endless spinner.
        startWatchdog(token: token)
        do {
            let started = try await startOffer(offer.url)
            // A torrent no load took is closed by the torrent watchdog.
            guard token == loadToken else { return }
            await load(started, atMs: atMs, resumed: resumed)
        } catch {
            guard token == loadToken else { return }
            streamFailed(error.localizedDescription)
        }
    }

    /// The explanation was accepted (the torrent starts) or cancelled (the next stream, if any).
    func answerTorrentConsent(_ accepted: Bool) {
        guard let consent = torrentConsent else { return }
        torrentConsent = nil
        guard accepted else {
            streamFailed("Torrent streaming needs your OK first.")
            return
        }
        TorrentSettings.shared.acknowledged = true
        Task { await loadOffer(consent.stream, atMs: consent.atMs, resumed: false) }
    }

    func makeItem(_ stream: MediaStream) async -> PlaybackItem? {
        guard let url = URL(string: stream.url) else { return nil }
        let styled = PlaybackEngineRouter.hasStyledSubtitles(stream)
        var direct = PlaybackItem(
            url: url,
            headers: stream.headers,
            container: stream.container,
            proxied: false,
            styledSubtitles: styled,
            originalURL: url
        )
        direct.waitsForPeers = TorrentStreaming.shared.isTorrent(stream.url)
        // A downloaded HLS copy is served by the proxy from disk (AVPlayer doesn't open file playlists reliably).
        let localPlaylist = url.isFileURL && stream.container == .hls
        let dash = url.pathExtension.lowercased() == "mpd"
        guard !stream.headers.isEmpty || localPlaylist || dash, let proxyURL,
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
        guard stream != activeStream, stream.url != activeOfferURL else { return }
        let kind = SubDubChoice.effectiveKind(stream)
        if session.kind == .anime, kind == .sub || kind == .dub, !SubDubChoice.isMultiAudio(stream) {
            rememberKind(kind)
        }
        let position = currentResumePoint
        triedStreams = []
        activeSheet = nil
        // Picked by hand in Sources: the viewer chose another source, the lock no longer applies.
        session.lockedSource = nil
        Task { await load(stream, atMs: position) }
    }

    /// Where the stream being opened or played comes from (the source actually used: the stream in hand, else the
    /// source "Continue with last source" holds the player to); nil when nothing is known yet.
    var playingFrom: WatchSourceInfo? {
        WatchSourceInfo.playing(provider: activeStream?.label ?? activeLock, in: session.knownSources)
    }

    /// The source "Continue with last source" holds the player to, until something plays.
    var activeLock: String? {
        everPlayed ? nil : session.lockedSource
    }

    /// The locked source has nothing that starts: the player closes and the presenter opens Where to watch with
    /// "<source> couldn't play it", instead of moving on to another source.
    func sourceLockFailed() {
        guard let source = session.lockedSource else { return }
        session.lockedSource = nil
        watchdogTask?.cancel()
        stallTask?.cancel()
        engine.stop()
        playerLog.info("Locked source failed: \(source, privacy: .public)")
        session.callbacks.onSourceFailed?(episode, source)
        closeRequested = true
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
        let seconds = startDeadline(for: activeStream)
        lastStartDeadline = seconds
        guard autoTimers else { return }
        watchdogTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, token == loadToken else { return }
            watchdogExpired()
        }
    }

    /// How long `stream` may take to start. A torrent first resolves its magnet and finds peers, also while it is
    /// still a listed offer being started (`loadOffer`): with the web stream deadline there, a picked torrent was
    /// given up after 20 s and the best web stream (often a 4K one) played instead.
    /// Whatever started it (Play, a pick, the next episode, autoplay, failover, a retry).
    func startDeadline(for stream: MediaStream?) -> Double {
        P2PStartRule.deadline(isP2P: isP2P(stream), webSeconds: watchdogSeconds)
    }

    /// How long a torrent may take to start (the engine gives up resolving after 60 s) and to stall.
    static let torrentStartSeconds = P2PStartRule.torrentStartSeconds
    static let torrentStallSeconds: Double = 60

    /// The active stream is a torrent (P2P chip, longer timers).
    var isTorrentActive: Bool {
        TorrentStreaming.shared.isTorrent(activeStream?.url)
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
        torrentStatusTask?.cancel()
        let position = currentResumePoint
        let wasPlaying = streamStarted
        // A torrent's own reason ("Needs a VPN", "Not enough free space…") is worth showing before moving on.
        let failedTorrent = isP2P(activeStream)
        if failedTorrent {
            torrentLog.error("Torrent failed: \(message, privacy: .public)")
        }
        lastFailure = failedTorrent ? "P2P failed: \(message)" : message
        playerLog.info(
            "Stream failed: \(Self.logName(self.activeStream?.url), privacy: .public): \(message, privacy: .public)"
        )
        // No peers: the same torrent once more, then the add-on's next one (`P2PRetryRule`). Only once the add-on
        // is done, failover leaves P2P (no other torrent on its own).
        if failedTorrent {
            if continueP2P(after: message, atMs: position) {
                return
            }
            p2pFailed = true
        }
        guard let next = nextCandidate else {
            if activeLock != nil {
                sourceLockFailed()
                return
            }
            guard canAskFallback || addonTask != nil else {
                exhausted(message)
                return
            }
            if failedTorrent {
                announce("P2P failed: \(message) · looking for other sources…")
            }
            let token = loadToken
            Task { await askFallback(token: token, atMs: position, reason: PlaybackFailure.resolveFailed(message)) }
            return
        }
        let name = next.stream.label ?? next.stream.quality ?? "another stream"
        let pickFailed = !wasPlaying && session.pinnedStreamURL != nil
            && [activeStream?.url, activeOfferURL].contains(session.pinnedStreamURL)
        if pickFailed {
            // Never a silent swap for what the viewer picked: why, and what plays instead.
            announce("The stream you picked didn't start (\(message)) · trying \(name)…")
        } else if failedTorrent {
            announce("P2P failed: \(message) · trying \(name)…")
        } else {
            announce(wasPlaying ? "Stream dropped · trying \(name)" : "Trying \(name)…")
        }
        Task { await load(next.stream, atMs: position) }
    }

    /// Once per load: the source's streams for a downloaded copy, and other add-ons that have the episode. New
    /// streams join the end of the list and the first of them plays; with none, the dead end.
    func askFallback(token: Int, atMs position: Int64, reason: Error?) async {
        let message = (reason as? PlaybackFailure)?.message ?? reason?.localizedDescription
        // The add-ons were already asked: what they answer is the last thing to try.
        if let pending = addonTask {
            phase = .loading
            await pending.value
            guard token == loadToken else { return }
            if let next = nextCandidate {
                announce(tryingLine(next.stream))
                await load(next.stream, atMs: position)
            } else {
                finishWithoutStreams(message)
            }
            return
        }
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
        streams = Self.torrentsLast(FailoverOrder.appending(extra, to: streams, preferences: streamPreferences) {
            health.isDead(url: $0.url)
        })
        guard let next = nextCandidate else {
            finishWithoutStreams(message)
            return
        }
        announce(tryingLine(next.stream))
        await load(next.stream, atMs: position)
    }

    /// "Trying X…", after the last failure's reason when it was a torrent's ("P2P failed: … · trying X…").
    private func tryingLine(_ stream: MediaStream) -> String {
        let name = stream.label ?? stream.quality ?? "another stream"
        if let lastFailure, lastFailure.hasPrefix("P2P failed") {
            return "\(lastFailure) · trying \(name)…"
        }
        return "Trying \(name)…"
    }

    /// Anime (the add-ons' streams, their torrents too) and live lookups (the providers that hadn't answered when
    /// Play started): more streams join the list while the first one starts, so Sources offers them and failover
    /// reaches them. It is this load's one fallback lookup (`askFallback` waits for it).
    func addAnimeAddonStreams() {
        guard session.kind == .anime || session.fallbackJoinsAtStart, let fallback = session.fallback, !fallbackAsked
        else { return }
        fallbackAsked = true
        let target = episode
        let seconds = resolveSeconds
        searchingMore = true
        addonTask = Task { [weak self] in
            let extra = await (try? withTimeout(seconds) { try await fallback(target) }) ?? []
            // A newer load cancelled this one and may have its own lookup running.
            guard let self, !Task.isCancelled else { return }
            addonTask = nil
            searchingMore = false
            guard !extra.isEmpty, target.id == episode.id else { return }
            let health = mirrorHealth
            streams = Self.torrentsLast(FailoverOrder.appending(extra, to: streams, preferences: streamPreferences) {
                health.isDead(url: $0.url)
            })
        }
    }

    /// Whether the once-per-load fallback is still there to ask: a fallback lookup, or the source behind a
    /// downloaded copy.
    var canAskFallback: Bool {
        !fallbackAsked && (session.fallback != nil || streams.contains { MediaDownloadCenter.isLocal($0.stream) })
    }

    /// "None of the streams would play. P2P failed: Not enough free space…" (the dead end's reason).
    static func allFailed(last: String?) -> String {
        let base = PlaybackFailure.allStreamsFailed.message
        guard let last, !last.isEmpty, last != base else { return base }
        return "\(base) \(last)"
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
    /// A torrent's provider (the add-on) is remembered too, with what the stream was (P2P, quality, size): the
    /// next episode and Continue with last source prefer the same.
    func streamPlayed(_ stream: MediaStream) {
        guard !MediaDownloadCenter.isLocal(stream) else { return }
        let offer = activeOfferURL.flatMap { url in streams.first { $0.stream.url == url }?.stream }
        if let trait = trait(of: offer ?? stream) {
            lastPlayedTrait = trait
            streamMemory.remember(trait, mediaID: session.mediaID)
        }
        guard !TorrentStreaming.shared.isTorrent(stream.url) else {
            streamMemory.remember(lastPlayedTrait?.provider, mediaID: session.mediaID)
            return
        }
        mirrorHealth.recordSuccess(url: stream.url)
        streamMemory.remember(stream.label, mediaID: session.mediaID)
    }

    func bufferingChanged(_ buffering: Bool) {
        isBuffering = buffering
        stallTask?.cancel()
        guard buffering, streamStarted, autoTimers else { return }
        let token = loadToken
        let seconds = isTorrentActive ? max(stallSeconds, Self.torrentStallSeconds) : stallSeconds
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
            dropNotice()
            flash("Playback failed: \(message)")
            showControls()
        } else {
            // With one stream its own reason says more; with several, the last one's reason follows.
            let single = streams.filter(\.supported).count <= 1
            phase = .failed(single ? message : Self.allFailed(last: lastFailure ?? message))
            dropNotice()
        }
    }

    /// An end the engine reported well before the stream's length: the connection dropped (a torrent's loopback stream
    /// cut short, a server closing early), so it isn't the episode's end. The same stream opens again where it
    /// stopped, twice at most; after that it counts as failed and the next stream takes over. False: a real end.
    func reloadAfterEarlyEnd() -> Bool {
        guard let stream = activeStream, !MediaDownloadCenter.isLocal(stream) else { return false }
        let position = max(clock.positionMs, engine.positionMs, positionMs)
        guard Self.endedEarly(positionMs: position, reportedDurationMs: reportedDurationMs) else { return false }
        let reloads = earlyEndReloads[stream.url, default: 0]
        guard reloads < Self.earlyEndReloadLimit else {
            streamFailed("The stream ended early")
            return true
        }
        earlyEndReloads[stream.url] = reloads + 1
        flash("Stream dropped · reconnecting")
        Task { await load(stream, atMs: position) }
        return true
    }

    /// Ended with more than this left of the reported length: dropped, not finished.
    nonisolated static let earlyEndMarginMs: Int64 = 30000
    static let earlyEndReloadLimit = 2

    nonisolated static func endedEarly(positionMs: Int64, reportedDurationMs: Int64) -> Bool {
        reportedDurationMs > 0 && positionMs < reportedDurationMs - earlyEndMarginMs
    }

    /// From the dead-end card or the error toast: everything is tried again from the top.
    func retry() {
        triedStreams = []
        fallbackAsked = false
        p2pFailed = false
        p2pAttempts = P2PAttempts()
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
        addonTask?.cancel()
        addonTask = nil
        searchingMore = false
        activeOfferURL = nil
        stallTask?.cancel()
        torrentStatusTask?.cancel()
        torrentStatus = nil
        p2pFailed = false
        p2pAttempts = P2PAttempts()
        lastFailure = nil
        dropNotice()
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
        reportedDurationMs = 0
        earlyEndReloads = [:]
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

extension PlayerModel {
    /// A stream address for the log, without its path or query (a torrent offer keeps its key).
    nonisolated static func logName(_ url: String?) -> String {
        guard let url else { return "none" }
        if StreamOffers.isOffer(url) {
            return url
        }
        guard let parsed = URL(string: url), let host = parsed.host() else { return "?" }
        return "\(parsed.scheme ?? "")://\(host)\(parsed.port.map { ":\($0)" } ?? "")"
    }
}

private let torrentLog = Logger(subsystem: "app.yorin", category: "torrent")
let playerLog = Logger(subsystem: "app.yorin", category: "player")
