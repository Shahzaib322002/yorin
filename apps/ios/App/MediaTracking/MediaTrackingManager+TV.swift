import Foundation
import MangaData
import MediaCore

/// Movies & TV on Trakt and Simkl: binding by IMDb id, the search sheet's results, scrobbles from the player and a
/// rewatched movie's extra play. Progress is a season code (`TVEpisodeCode`); the rest of the sync is shared.
extension MediaTrackingManager {
    /// Links a movie or show: the user's entry when there is one, otherwise added at what was watched here.
    func bindTV(_ media: TrackerMedia, mediaID: Int64, kind: MediaKind) async throws -> MediaTrackRecord {
        var track = MediaTrackRecord(mediaID: mediaID, trackerID: media.tracker.rawValue, remoteID: media.id)
        track.title = media.title
        track.remoteURL = media.url
        track.totalEpisodes = kind == .movie ? 1 : 0
        if let existing = try await service.tv.entry(media.tracker, media.id, kind) {
            existing.apply(to: &track)
            if track.title.isEmpty {
                track.title = media.title
            }
            store.update(mediaID: mediaID, trackerID: media.tracker.rawValue) {
                $0.remoteUpdatedAt = existing.updatedAt
                $0.airing = existing.airing
            }
        } else {
            let watched = await watchedEpisode(mediaID: mediaID, entryCount: 0)
            let time = now()
            track.lastEpisodeSeen = Double(watched)
            let watchedStatus: AnimeStatus = kind == .movie ? .completed : .watching
            track.status = (watched > 0 ? watchedStatus : .planToWatch).stored(for: media.tracker)
            if watched > 0 {
                track.startDate = time
                if kind == .movie {
                    track.finishDate = time
                }
            }
            let (saved, _) = try await service.save(track)
            track = saved
        }
        try await database.saveMediaTrack(track)
        try? await database.setExternalIDs(
            mediaID: mediaID,
            [media.tracker == .trakt ? "trakt" : "simkl": String(media.id)]
        )
        markSynced(mediaID: mediaID, trackerID: media.tracker.rawValue)
        bump()
        return track
    }

    /// Binds each tracker from the title's IMDb / TMDB / TVDB ids; empty means the search sheet is needed.
    func autoBindTV(mediaID: Int64, kind: MediaKind, trackers: [TrackerID], ids: [String: String]) async
        -> [TrackerID] {
        var done: [TrackerID] = []
        for tracker in trackers {
            guard let found = try? await service.tv.lookup(tracker, kind, ids) else { continue }
            var media = found
            if media.title.isEmpty, let title = await (try? database.media(id: mediaID))?.title {
                media = TrackerMedia(
                    tracker: found.tracker, id: found.id, title: title, cover: found.cover, format: found.format,
                    status: found.status, chapters: found.chapters, summary: found.summary, url: found.url,
                    year: found.year
                )
            }
            if await (try? bindTV(media, mediaID: mediaID, kind: kind)) != nil {
                done.append(tracker)
            }
        }
        return done
    }

    /// The tracking sheet's search: anime trackers as they are; Trakt and Simkl first look the title up by its
    /// IMDb id (when `lookUp`), then search by text, keeping only results of the title's kind.
    func search(_ query: String, tracker: TrackerID, mediaID: Int64, lookUp: Bool) async throws -> [TrackerMedia] {
        let kind = await kind(mediaID: mediaID)
        guard TrackerID.tvTrackers.contains(tracker) else { return try await service.search(query, tracker) }
        var results: [TrackerMedia] = []
        if lookUp, let found = try? await service.tv.lookup(tracker, kind, externalIDs(mediaID: mediaID)) {
            results.append(found)
        }
        let wantedFormat = kind == .movie ? "Movie" : "TV"
        for media in try await service.search(query, tracker)
            where media.format == wantedFormat && !results.contains(where: { $0.id == media.id }) {
            results.append(media)
        }
        // A lookup gives only the id: show it with the first search hit's details when they match.
        if let first = results.first, first.title.isEmpty {
            if let detailed = results.dropFirst().first(where: { $0.id == first.id }) {
                results[0] = detailed
            } else {
                results[0] = TrackerMedia(
                    tracker: first.tracker, id: first.id, title: query, cover: first.cover, format: first.format,
                    status: first.status, chapters: first.chapters, summary: first.summary, url: first.url
                )
            }
        }
        return results
    }

    // MARK: Player

    // A scrobble from the player (`ScrobblePolicy` decides which): only in Always mode and never in incognito.
    // Failures are ignored, since the history sync covers the watched state.
    // swiftlint:disable:next function_parameter_count
    func scrobble(
        mediaID: Int64,
        sourceNumber: Double,
        season: Int?,
        action: ScrobbleAction,
        progress: Double,
        incognito: Bool
    ) async {
        guard !incognito, updateMode == .always else { return }
        let kind = await kind(mediaID: mediaID)
        guard let code = TVEpisodeCode.of(kind: kind, number: sourceNumber, season: season) else { return }
        for track in await tracks(mediaID: mediaID) {
            guard let tracker = track.tracker, TrackerID.tvTrackers.contains(tracker), service.isLoggedIn(tracker)
            else { continue }
            try? await service.tv.scrobble(track, action, code, progress)
        }
    }

    /// A rewatched movie (already Completed): one more play on each tracker, with "Watched again · Undo".
    func addPlays(_ rewatched: [MediaTrackRecord]) async {
        var sent: [MediaTrackRecord] = []
        var failed: [TrackerID] = []
        for track in rewatched {
            guard let tracker = track.tracker else { continue }
            do {
                try await service.tv.addPlay(track)
                sent.append(track)
            } catch {
                failed.append(tracker)
            }
        }
        let sentTrackers = sent.compactMap(\.tracker)
        if !sentTrackers.isEmpty {
            let message = TVTrackRules.watchedAgainMessage(sentTrackers)
            toasts.show(message, style: .success, actionTitle: "Undo", action: { [weak self] in
                guard let self else { return }
                for track in sent {
                    try? await service.tv.removeLastPlay(track)
                }
                toasts.show("Undone on \(TVTrackRules.names(sentTrackers))", style: .success)
            })
        }
        if !failed.isEmpty {
            toasts.show("Couldn't update \(TVTrackRules.names(failed))", style: .failure)
        }
    }
}
