import Foundation
import MediaCore
import UIKit

/// "Stream on cellular?" for an episode, with where it was going to start.
struct CellularPrompt: Equatable {
    var episode: PlayerEpisode
    var startMs: Int64?
}

/// Players that open a plain stream URL, for containers AVPlayer can't play (MKV). Only streams without request
/// headers can be handed over: the URL schemes carry no headers.
enum ExternalPlayer: String, CaseIterable, Identifiable {
    case vlc, infuse, outplayer

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .vlc: "VLC"
        case .infuse: "Infuse"
        case .outplayer: "Outplayer"
        }
    }

    func url(for stream: String) -> URL? {
        guard let encoded = stream.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        switch self {
        case .vlc: return URL(string: "vlc-x-callback://x-callback-url/stream?url=\(encoded)")
        case .infuse: return URL(string: "infuse://x-callback-url/play?url=\(encoded)")
        case .outplayer: return URL(string: "outplayer://\(stream)")
        }
    }

    static func canHandOver(_ stream: MediaStream) -> Bool {
        stream.headers.isEmpty && URL(string: stream.url)?.scheme?.hasPrefix("http") == true
    }
}

/// Binge-watching: the cellular rule, prefetching the next episode, the sleep timer, auto-skip Undo and the volume
/// boost.
extension PlayerModel {
    // MARK: Cellular

    /// Whether `target` may stream now; otherwise asks (or refuses) per Settings → Watching.
    func cellularGate(_ target: PlayerEpisode, startMs: Int64?) -> Bool {
        guard !cellularAllowed, isCellular() else { return true }
        switch settings.cellularPolicy {
        case .always:
            return true
        case .never:
            phase = .failed("Streaming on cellular is off. Change it in Settings → Watching.")
            return false
        case .ask:
            cellularPrompt = CellularPrompt(episode: target, startMs: startMs)
            return false
        }
    }

    func answerCellular(allow: Bool) {
        guard let prompt = cellularPrompt else { return }
        cellularPrompt = nil
        guard allow else {
            phase = .failed("Not streaming on cellular.")
            return
        }
        cellularAllowed = true
        Task { await play(episode: prompt.episode, startMs: prompt.startMs) }
    }

    // MARK: Prefetch

    /// The prefetched list when there is one (used once), else the source.
    func streams(for target: PlayerEpisode) async throws -> [MediaStream] {
        if let cached = prefetched.removeValue(forKey: target.id), !cached.isEmpty {
            return cached
        }
        return try await resolveStreams(target)
    }

    /// At 85% the next episode's streams are resolved, and its best HLS playlist fetched so the connection is warm.
    func prefetchIfNeeded(_ position: Int64) {
        guard PrefetchRule.shouldPrefetch(
            positionMs: position,
            durationMs: durationMs,
            fired: prefetchFired,
            hasNext: nextEpisode != nil
        ), let next = nextEpisode else { return }
        prefetchFired = true
        let fetch = fetch
        Task { [weak self] in
            guard let list = try? await self?.resolveStreams(next, notify: false), !list.isEmpty, let self,
                  nextEpisode?.id == next.id else { return }
            prefetched = [next.id: list]
            guard let best = rank(list).first(where: \.supported)?.stream, best.container == .hls,
                  let url = URL(string: best.url) else { return }
            _ = try? await fetch(url, best.headers)
        }
    }

    // MARK: Sleep timer

    func setSleepTimer(_ mode: SleepTimer.Mode?) {
        sleepTask?.cancel()
        sleepTimer = mode.map { SleepTimer(mode: $0, now: now()) }
        guard let timer = sleepTimer else {
            flash("Sleep timer off")
            return
        }
        flash("Sleep timer: \(timer.label(at: now()))")
        guard case .minutes = timer.mode, autoTimers else { return }
        sleepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                checkSleepTimer()
                if sleepTimer == nil {
                    return
                }
            }
        }
    }

    /// Pauses once the minutes run out.
    func checkSleepTimer() {
        guard let timer = sleepTimer, timer.isDue(at: now()) else { return }
        sleepTimer = nil
        sleepTask?.cancel()
        pause()
        flash("Sleep timer: paused")
    }

    /// At an episode's end: true when the timer stops playback here (no up next).
    func sleepTimerStopsAtEnd() -> Bool {
        guard var timer = sleepTimer else { return false }
        let stop = timer.episodeEnded()
        sleepTimer = stop ? nil : timer
        if stop {
            flash("Sleep timer: stopped")
        }
        return stop
    }

    // MARK: Auto-skip Undo

    func showSkipUndo(_ undo: SkipUndo) {
        skipUndo = undo
        skipUndoTask?.cancel()
        guard autoTimers else { return }
        skipUndoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.skipUndo = nil
        }
    }

    /// Back to where the skip jumped from; the segment stays marked, so it isn't skipped again.
    func undoSkip() {
        guard let undo = skipUndo else { return }
        skipUndo = nil
        skipUndoTask?.cancel()
        seek(toMs: undo.fromMs)
    }

    // MARK: Volume boost

    var canBoostVolume: Bool {
        settings.volumeBoost && engine.supportsVolumeBoost
    }

    func setVolumeBoost(_ value: Double) {
        volumeBoost = canBoostVolume ? min(max(value, 1), 2) : 1
        engine.setVolumeBoost(Float(volumeBoost))
    }

    // MARK: Keyboard

    /// ↑/↓: system volume first, then the boost above it.
    func nudgeVolume(by delta: Double, system: SystemVolume) {
        let level = Double(system.value) + (volumeBoost - 1)
        let upper = canBoostVolume ? 2.0 : 1.0
        let target = min(max(level + delta, 0), upper)
        system.value = Float(min(target, 1))
        setVolumeBoost(max(1, target))
        flash("Volume \(Int((target * 100).rounded()))%")
    }

    /// N: the next episode.
    func keyNext() {
        guard nextEpisode != nil else {
            flash("No next episode")
            return
        }
        playUpNextNow()
    }

    /// S: the skip pill's segment.
    func keySkip() {
        if skipPill != nil {
            skipCurrentSegment()
        } else {
            seek(byMs: 85000)
            flash("+85s")
        }
    }

    // MARK: External players

    func openExternally(_ stream: MediaStream, in player: ExternalPlayer) {
        guard ExternalPlayer.canHandOver(stream), let url = player.url(for: stream.url) else {
            flash("This stream needs headers, so it can only play here")
            return
        }
        persistProgress(force: true)
        pause()
        UIApplication.shared.open(url) { [weak self] opened in
            guard !opened else { return }
            Task { @MainActor in self?.flash("\(player.title) isn't installed") }
        }
    }

    /// Streams AVPlayer can't play but another app might.
    var externalStreams: [MediaStream] {
        streams.filter { !$0.supported && ExternalPlayer.canHandOver($0.stream) }.map(\.stream)
    }
}
