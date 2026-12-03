import Foundation
import MangaData
import MediaCore

/// Resume, progress writes, watched, skip segments and up next.
extension PlayerModel {
    /// The "Next episode" pill shows in the last 75 s.
    static let nextPillWindowMs: Int64 = 75000
    static let upNextSeconds = 5

    // MARK: Ticks

    func tick(positionMs position: Int64, bufferedMs buffered: Int64) {
        clock.positionMs = position
        clock.bufferedMs = buffered
        if isPlaying {
            let delta = position - lastTickMs
            if delta > 0, delta < 3000 {
                watchedSinceWriteMs += delta
            }
        }
        lastTickMs = position
        if position / 1000 != positionMs / 1000 {
            positionMs = position
        }
        evaluatePosition(position)
        prefetchIfNeeded(position)
        checkSleepTimer()
        persistProgress(force: false)
    }

    /// Segments whose mode isn't Off.
    var activeSkips: [SkipSegment] {
        skips.filter { settings.skipMode(for: $0.type) != .off }
    }

    /// Skips, pills and the watched mark for `position`.
    func evaluatePosition(_ position: Int64) {
        let toggles = settings.skipToggles
        let pending = !resumeVerified
        let segments = activeSkips
        if let auto = SkipLogic.autoSkipAt(
            positionMs: position,
            segments: segments,
            toggles: toggles,
            firedStarts: firedSkipStarts,
            resumePending: pending
        ) {
            firedSkipStarts.insert(auto.startMs)
            engine.seek(toMs: auto.endMs)
            showSkipUndo(SkipUndo(type: auto.type, fromMs: position, segmentStartMs: auto.startMs))
            return
        }
        skipPill = SkipLogic.pillSegment(
            positionMs: position,
            segments: segments,
            toggles: toggles,
            firedStarts: firedSkipStarts,
            resumePending: pending
        )
        showNextPill = nextEpisode != nil && durationMs > 0 && durationMs - position <= Self.nextPillWindowMs
            && upNextCountdown == nil && skipPill == nil
        checkWatched(position)
    }

    /// Jumps past the pill's segment.
    func skipCurrentSegment() {
        guard let segment = skipPill else { return }
        firedSkipStarts.insert(segment.startMs)
        skipPill = nil
        if SkipLogic.isEnding(segment.type), nextEpisode != nil, segment.endMs >= durationMs - 5000 {
            // An ending that runs to the end: straight to the next episode.
            persistProgress(force: true)
            playNext()
            return
        }
        seek(toMs: segment.endMs)
    }

    // MARK: Watched

    var endingStartMs: Int64? {
        skips.first { SkipLogic.isEnding($0.type) }?.startMs
    }

    private func checkWatched(_ position: Int64) {
        guard !watchedFired, WatchProgressPolicy.isWatched(
            positionMs: position,
            durationMs: durationMs,
            endingStartMs: endingStartMs,
            threshold: settings.watchedThreshold
        ) else { return }
        watchedFired = true
        if let index = episodes.firstIndex(where: { $0.id == episode.id }) {
            episodes[index].seen = true
        }
        episode.seen = true
        persistProgress(force: true)
        session.callbacks.onWatched?(episode)
    }

    // MARK: Progress

    /// Writes position, duration, watch time and the seen mark: every 10 s while playing, and at once on pause,
    /// seek, background, episode change, the watched threshold and close. Incognito writes nothing.
    func persistProgress(force: Bool) {
        let position = streamStarted ? engine.positionMs : 0
        guard streamStarted, position > 0 || force else { return }
        let elapsed = Int64(Date().timeIntervalSince(lastGoodAt) * 1000)
        guard WatchProgressPolicy.shouldPersist(
            positionMs: position,
            lastGoodMs: lastGoodMs,
            elapsedMs: elapsed,
            durationMs: durationMs,
            userSeeked: userSeeked
        ), throttle.decide(at: Date(), force: force) == .now else { return }
        lastGoodMs = position
        lastGoodAt = Date()
        userSeeked = false
        let progress = MediaProgress(
            positionMs: position,
            durationMs: durationMs,
            watchedMs: watchedSinceWriteMs,
            markSeen: watchedFired
        )
        watchedSinceWriteMs = 0
        write(progress, for: episode)
    }

    private func write(_ progress: MediaProgress, for target: PlayerEpisode) {
        if let index = episodes.firstIndex(where: { $0.id == target.id }) {
            episodes[index].positionMs = progress.positionMs
            episodes[index].durationMs = progress.durationMs
        }
        session.callbacks.onProgress?(target, progress)
        guard !session.incognito, let store = session.store else { return }
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            try? await store.saveProgress(episodeID: target.id, progress)
        }
    }

    /// Waits for queued progress writes (tests, and closing).
    func flushWrites() async {
        await lastWrite?.value
    }

    func resetProgressState() {
        throttle = ProgressWriteThrottle(interval: 10)
        watchedFired = false
        lastGoodMs = 0
        lastGoodAt = Date()
        userSeeked = false
        watchedSinceWriteMs = 0
        lastTickMs = 0
        resumedAtMs = nil
        resumeVerified = true
    }

    // MARK: Resume

    func resumePosition(for target: PlayerEpisode) -> Int64 {
        guard settings.resume == .automatic else { return 0 }
        return WatchProgressPolicy.resumePosition(
            savedMs: target.positionMs,
            durationMs: target.durationMs,
            threshold: settings.watchedThreshold
        )
    }

    /// Some streams ignore the first seek (it lands before the item can seek); once playing, the position is
    /// checked and the seek repeated once if it is more than 3 s off.
    func verifyResume() {
        guard !resumeVerified else { return }
        resumeVerified = true
        let target = pendingStartMs
        if abs(engine.positionMs - target) > 3000 {
            engine.seek(toMs: target)
        }
        // A resumed position counts as a user seek for the jump guard.
        userSeeked = true
        lastGoodMs = target
        lastTickMs = target
        if announceResume {
            announceResume = false
            showResumePill(target)
        }
    }

    func showResumePill(_ position: Int64) {
        resumedAtMs = position
        resumePillTask?.cancel()
        guard autoTimers else { return }
        resumePillTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.resumedAtMs = nil
        }
    }

    func startOver() {
        resumedAtMs = nil
        resumePillTask?.cancel()
        seek(toMs: 0)
    }

    // MARK: Up next

    func episodeEnded() {
        persistProgress(force: true)
        checkWatched(durationMs)
        isPlaying = false
        showNextPill = false
        guard !sleepTimerStopsAtEnd(), nextEpisode != nil, settings.autoplay else {
            phase = .ended
            showControls()
            return
        }
        phase = .ended
        upNextCountdown = Self.upNextSeconds
        upNextTask?.cancel()
        guard autoTimers else { return }
        upNextTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                tickUpNext()
                if upNextCountdown == nil {
                    return
                }
            }
        }
    }

    /// One second of the "Up next in 5" card; at zero the next episode starts.
    func tickUpNext() {
        guard let left = upNextCountdown else { return }
        if left <= 1 {
            upNextCountdown = nil
            upNextTask?.cancel()
            playNext()
        } else {
            upNextCountdown = left - 1
        }
    }

    func cancelUpNext() {
        upNextTask?.cancel()
        upNextTask = nil
        upNextCountdown = nil
    }

    func playUpNextNow() {
        cancelUpNext()
        playNext()
    }
}

extension SkipType {
    var spokenName: String {
        switch self {
        case .op, .mixedOp: "opening"
        case .ed, .mixedEd: "ending"
        case .recap: "recap"
        }
    }
}
