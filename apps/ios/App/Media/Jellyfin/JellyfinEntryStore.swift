import Foundation
import MangaData
import MediaCore

/// Writes a server title into the media tables and builds its playback.
enum JellyfinEntryStore {
    @MainActor
    static func store(
        _ details: JellyfinDetails,
        episodes list: [JellyfinEpisode],
        target: MediaTarget,
        database: AppDatabase,
        now: Millis = .now
    ) async throws -> MediaUpdateStore.Result {
        let kind: MediaKind = details.kind == .movie ? .movie : .tv
        var record = MediaRecord(kind: kind, sourceID: target.sourceID, url: target.url, title: details.title)
        record.thumbnailURL = details.posterURL ?? target.coverURL
        var saved = try await database.networkToLocalMedia(record)
        saved.kind = kind
        saved.title = details.title
        saved.description = details.description ?? saved.description
        saved.genre = details.genres.isEmpty ? saved.genre : details.genres.joined(separator: ", ")
        saved.thumbnailURL = details.posterURL ?? saved.thumbnailURL
        saved.backgroundURL = details.backdropURL ?? saved.backgroundURL
        saved.year = details.year ?? saved.year
        saved.initialized = true
        saved = try await database.save(saved)
        guard let id = saved.id else { return MediaUpdateStore.Result(media: saved, added: 0) }
        try await database.setExternalIDs(mediaID: id, details.externalIDs)
        let rows = list.enumerated().map { index, episode in
            var row = MediaEpisodeRecord(
                mediaID: id,
                url: episode.url,
                name: episode.title.isEmpty ? "Episode \(MediaTimeText.number(episode.number))" : episode.title,
                episodeNumber: episode.number,
                sourceOrder: index
            )
            row.seasonNumber = episode.season.map(Double.init) ?? -1
            row.previewURL = episode.stillURL
            row.summary = episode.summary
            row.dateUpload = episode.airDateMs ?? 0
            return row
        }
        let added = try await database.syncEpisodes(rows, mediaID: id, now: now)
        // The server keeps the watch state: merge it in (seen is never undone here).
        let stored = try await database.episodes(mediaID: id)
        for episode in list {
            guard let local = stored.first(where: { $0.url == episode.url }), let rowID = local.id else { continue }
            let merged = JellyfinMapping.mergeWatchState(
                localSeen: local.seen,
                localPositionMs: local.positionMs,
                played: episode.played,
                serverPositionMs: episode.positionMs
            )
            if merged.seen != local.seen || merged.positionMs != local.positionMs {
                try await database.setWatchState(
                    episodeID: rowID,
                    seen: merged.seen,
                    positionMs: merged.positionMs,
                    durationMs: episode.durationMs
                )
            }
        }
        return MediaUpdateStore.Result(media: saved, added: added)
    }

    /// Chains the server reports onto the player's callbacks (nothing when there is no reporter: incognito).
    @MainActor
    static func withReports(_ session: PlaybackSession, reporter: JellyfinReporter?) -> PlaybackSession {
        guard let reporter else { return session }
        var session = session
        let onProgress = session.callbacks.onProgress
        session.callbacks.onProgress = { episode, progress in
            onProgress?(episode, progress)
            Task { await reporter.progress(episode.id, positionMs: progress.positionMs, paused: false) }
        }
        let onPlayback = session.callbacks.onPlayback
        session.callbacks.onPlayback = { event, episode, positionMs, durationMs in
            onPlayback?(event, episode, positionMs, durationMs)
            switch event {
            case .pause: Task { await reporter.progress(episode.id, positionMs: positionMs, paused: true) }
            case .close: Task { await reporter.stopped(episode.id, positionMs: positionMs) }
            case .play: break
            }
        }
        let onEpisodeLeft = session.callbacks.onEpisodeLeft
        session.callbacks.onEpisodeLeft = { episode, watched in
            onEpisodeLeft?(episode, watched)
            Task { await reporter.stopped(episode.id, positionMs: nil) }
        }
        let onWatched = session.callbacks.onWatched
        session.callbacks.onWatched = { episode in
            onWatched?(episode)
            Task { await reporter.played(episode.id) }
        }
        return session
    }
}
