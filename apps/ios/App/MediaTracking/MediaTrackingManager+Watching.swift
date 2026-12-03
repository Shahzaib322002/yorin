import Foundation
import MangaData
import MediaCore

/// The player's side: each watched episode goes to the linked trackers (by the Always / Ask / Never setting, never
/// in incognito), with a merged toast and Undo; and the first-play "Track on AniList?" prompt.
extension MediaTrackingManager {
    /// The changes watching `episode` makes, as (before, after) per linked, logged-in tracker in the title's scope.
    /// For TV the episode is a season code (`season` from the player), for a movie 1.
    func plannedChanges(mediaID: Int64, sourceNumber: Double, season: Int? = nil) async -> (episode: Int, changes: [(
        MediaTrackRecord,
        MediaTrackRecord
    )])? {
        let linked = await tracks(mediaID: mediaID).filter { $0.tracker.map(service.isLoggedIn) ?? false }
        guard !linked.isEmpty else { return nil }
        let kind = await kind(mediaID: mediaID)
        if kind == .tv || kind == .movie {
            guard let code = TVEpisodeCode.of(kind: kind, number: sourceNumber, season: season) else { return nil }
            let time = now()
            let changes = linked.compactMap { track -> (MediaTrackRecord, MediaTrackRecord)? in
                if kind == .movie {
                    return TVTrackRules.movieWatched(track, now: time).map { (track, $0) }
                }
                let airing = store.meta(mediaID: mediaID, trackerID: track.trackerID).airing
                return MediaTrackRules.afterWatching(track, episode: code, airing: airing, now: time)
                    .map { (track, $0) }
            }
            return changes.isEmpty ? nil : (code, changes)
        }
        let entryCount = linked.map(\.totalEpisodes).max() ?? 0
        let mapper = await mappings(mediaID: mediaID)?.mapper
        guard let episode = MediaTrackRules.trackerEpisode(
            sourceNumber: sourceNumber, mapper: mapper, entryCount: entryCount
        ) else { return nil }
        let time = now()
        let changes = linked.compactMap { track -> (MediaTrackRecord, MediaTrackRecord)? in
            let airing = store.meta(mediaID: mediaID, trackerID: track.trackerID).airing
            return MediaTrackRules.afterWatching(track, episode: episode, airing: airing, now: time).map { (track, $0) }
        }
        return changes.isEmpty ? nil : (episode, changes)
    }

    /// The player's `onWatched`: sends the episode unless incognito or the setting is Never; Ask asks first. A
    /// rewatched movie adds a play instead (Always only).
    func episodeWatched(mediaID: Int64, sourceNumber: Double, season: Int? = nil, incognito: Bool) async {
        guard !incognito, updateMode != .never else { return }
        let kind = await kind(mediaID: mediaID)
        if kind == .movie, updateMode == .always {
            let rewatched = await tracks(mediaID: mediaID).filter {
                ($0.tracker.map(service.isLoggedIn) ?? false) && TVTrackRules.isMovieRewatch($0)
            }
            if !rewatched.isEmpty {
                await addPlays(rewatched)
            }
        }
        guard let plan = await plannedChanges(mediaID: mediaID, sourceNumber: sourceNumber, season: season)
        else { return }
        if updateMode == .ask {
            let trackers = plan.changes.compactMap(\.1.tracker)
            let names = trackers.map(\.name).joined(separator: " & ")
            let question = kind == .anime || kind == .other ? "Update \(names) to episode \(plan.episode)?"
                : TVTrackRules.askMessage(trackers, kind: kind, progress: plan.episode)
            toasts.show(
                question,
                style: .question,
                actionTitle: "Update"
            ) { [weak self] in
                await self?.apply(plan.changes, mediaID: mediaID, episode: plan.episode, kind: kind)
            }
            return
        }
        await apply(plan.changes, mediaID: mediaID, episode: plan.episode, kind: kind)
    }

    /// Saves the changes here, sends them, and says how it went: one merged toast with Undo for the ones that
    /// went through, and one that stays for those that didn't.
    func apply(
        _ changes: [(MediaTrackRecord, MediaTrackRecord)],
        mediaID: Int64,
        episode: Int,
        kind: MediaKind = .anime
    ) async {
        let time = now()
        for (_, updated) in changes {
            _ = try? await database.saveMediaTrack(updated)
            store.update(mediaID: mediaID, trackerID: updated.trackerID) { $0.localUpdatedAt = time }
        }
        bump()
        var sent: [TrackerID] = []
        var failed: [(TrackerID, MediaTrackFailure)] = []
        for (_, updated) in changes {
            guard let tracker = updated.tracker else { continue }
            if let failure = await push(updated) {
                failed.append((tracker, failure))
            } else {
                sent.append(tracker)
            }
        }
        if !sent.isEmpty {
            let completed = changes.contains { $0.1.animeStatus == .completed && $0.0.animeStatus != .completed }
            let undo = UndoRecord(
                mediaID: mediaID,
                previous: changes.map(\.0).filter { $0.tracker.map(sent.contains) ?? false }
            )
            let message = kind == .tv || kind == .movie
                ? TVTrackRules.updatedMessage(sent, kind: kind, progress: episode)
                : MediaTrackRules.updatedMessage(sent, episode: episode, completed: completed)
            toasts.show(
                message,
                style: .success,
                actionTitle: "Undo"
            ) { [weak self] in
                await self?.undo(undo)
            }
        }
        if !failed.isEmpty {
            showFailure(failed, mediaID: mediaID)
        }
    }

    func showFailure(_ failed: [(TrackerID, MediaTrackFailure)], mediaID: Int64) {
        let names = failed.map(\.0.name).joined(separator: " & ")
        if let login = failed.first(where: {
            if case .login = $0.1 {
                true
            } else {
                false
            }
        }) {
            toasts.show("Couldn't update \(names): log in to \(login.0.name) again", style: .failure)
        } else if failed.allSatisfy({
            if case .transient = $0.1 {
                true
            } else {
                false
            }
        }) {
            toasts.show("Couldn't update \(names) · will retry when back online", style: .failure)
        } else {
            let reason = failed.first?.1.message ?? ""
            toasts.show("Couldn't update \(names). \(reason)", style: .failure, actionTitle: "Retry") { [weak self] in
                guard let self else { return }
                for (tracker, _) in failed {
                    await retry(mediaID: mediaID, trackerID: tracker.rawValue)
                }
            }
        }
    }

    /// Puts the rows back as they were and sends them, bypassing forward-only. Dates the episode set are cleared
    /// on the tracker too.
    func undo(_ record: UndoRecord) async {
        let current = await tracks(mediaID: record.mediaID)
        var restored: [TrackerID] = []
        for previous in record.previous {
            var outgoing = previous
            if let latest = current.first(where: { $0.trackerID == previous.trackerID }) {
                if previous.startDate <= 0, latest.startDate > 0 {
                    outgoing.startDate = -1
                }
                if previous.finishDate <= 0, latest.finishDate > 0 {
                    outgoing.finishDate = -1
                }
                outgoing.libraryID = latest.libraryID ?? previous.libraryID
            }
            _ = try? await database.saveMediaTrack(previous)
            store.update(mediaID: record.mediaID, trackerID: previous.trackerID) { $0.localUpdatedAt = now() }
            if await push(outgoing) == nil, let tracker = previous.tracker {
                restored.append(tracker)
            }
        }
        bump()
        if !restored.isEmpty {
            toasts.show("Undone on \(restored.map(\.name).joined(separator: " & "))", style: .success)
        }
    }

    // MARK: First play

    /// When a title starts playing with nothing linked: "Track on AniList?". Track binds it from its ids, or asks
    /// its page for the search sheet. Asked once per title.
    func playbackStarted(mediaID: Int64, incognito: Bool) async {
        guard !incognito, updateMode != .never, !store.data.promptDismissed.contains(mediaID) else { return }
        let trackers = await loggedInTrackers(for: kind(mediaID: mediaID))
        guard let first = trackers.first, await tracks(mediaID: mediaID).isEmpty else { return }
        let name = trackers.count == 1 ? first.name : trackers.map(\.shortName).joined(separator: " & ")
        // Asked once per title, whatever the answer.
        store.dismissPrompt(mediaID: mediaID)
        toasts.show(
            "Track on \(name)?",
            style: .question,
            actionTitle: "Track",
            action: { [weak self] in
                guard let self else { return }
                let bound = await autoBind(mediaID: mediaID)
                if bound.isEmpty {
                    sheetRequest = mediaID
                    toasts.show("Pick the entry on the title's page when you're done watching", style: .success)
                } else {
                    toasts.show("Tracking on \(bound.map(\.name).joined(separator: " & "))", style: .success)
                }
            }
        )
    }
}
