import Foundation
import MangaData

/// The tracking side of one player session: play / pause / close become Trakt / Simkl scrobbles (`ScrobblePolicy`),
/// and a watched episode stops its scrobble first (so Trakt records the play itself) and then runs the list update
/// with its toast and Undo. Work runs in order, and outlives the player closing.
@MainActor
final class TVScrobbleHooks {
    private let tracking: MediaTrackingManager
    private let mediaID: Int64
    private let incognito: Bool
    private var policy = ScrobblePolicy()
    private var lastProgress = 0.0
    private var episodes: [Int64: PlayerEpisode] = [:]
    private var queue: Task<Void, Never>?

    init(tracking: MediaTrackingManager, mediaID: Int64, incognito: Bool) {
        self.tracking = tracking
        self.mediaID = mediaID
        self.incognito = incognito
    }

    func playback(_ event: PlaybackEvent, episode: PlayerEpisode, positionMs: Int64, durationMs: Int64) {
        episodes[episode.id] = episode
        let progress = ScrobblePolicy.percent(positionMs: positionMs, durationMs: durationMs)
        lastProgress = progress
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        switch event {
        case .play: send(policy.onPlay(episode.id, progress: progress, now: now))
        case .pause: send(policy.onPause(episode.id, progress: progress, now: now))
        case .close: send(policy.onClose(progress: progress, now: now))
        }
    }

    func watched(_ episode: PlayerEpisode) {
        episodes[episode.id] = episode
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        send(policy.onWatched(episode.id, progress: lastProgress, now: now))
        let tracking = tracking
        let mediaID = mediaID
        let incognito = incognito
        enqueue {
            await tracking.episodeWatched(
                mediaID: mediaID, sourceNumber: episode.number, season: episode.season, incognito: incognito
            )
        }
    }

    private func send(_ sends: [ScrobblePolicy.Send]) {
        for send in sends {
            guard let episode = episodes[send.episodeID] else { continue }
            let tracking = tracking
            let mediaID = mediaID
            let incognito = incognito
            enqueue {
                await tracking.scrobble(
                    mediaID: mediaID, sourceNumber: episode.number, season: episode.season, action: send.action,
                    progress: send.progress, incognito: incognito
                )
            }
        }
    }

    private func enqueue(_ job: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task {
            await previous?.value
            await job()
        }
    }
}
