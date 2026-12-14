import Foundation
import MangaData
import MediaCore

/// Two-way sync's reading half: pulls each linked entry when the detail page opens and in the library refresh, takes
/// the newer side, keeps scores the same across trackers, and offers to mark episodes watched when a tracker is
/// further along.
extension MediaTrackingManager {
    /// How long a pull counts as fresh, so reopening the page doesn't ask again.
    static let pullInterval: Millis = 60000

    /// Pulls the media's linked entries (queued changes go first). `interactive` is the detail page: Ask offers the
    /// catch-up there; the library refresh only acts on Always.
    func pull(mediaID: Int64, interactive: Bool, force: Bool = false) async {
        let time = now()
        if !force, let last = lastPulled[mediaID], time - last < Self.pullInterval {
            return
        }
        let linked = await tracks(mediaID: mediaID).filter { $0.tracker.map(service.isLoggedIn) ?? false }
        guard !linked.isEmpty else { return }
        lastPulled[mediaID] = time
        if store.data.queue.items.contains(where: { $0.mediaID == mediaID }) {
            await processQueue(mediaID: mediaID)
        }
        var current: [MediaTrackRecord] = []
        var updatedAt: [Int: Millis] = [:]
        for track in await tracks(mediaID: mediaID) {
            let (merged, changedAt) = await pullOne(track)
            current.append(merged)
            if let changedAt {
                updatedAt[track.trackerID] = changedAt
            }
        }
        await syncScores(current, updatedAt: updatedAt)
        await offerCatchUp(mediaID: mediaID, tracks: current, interactive: interactive)
        bump()
    }

    /// Pulls one linked entry and takes the newer side; returns the row now and when it last changed.
    private func pullOne(_ track: MediaTrackRecord) async -> (MediaTrackRecord, Millis?) {
        guard let tracker = track.tracker, service.isLoggedIn(tracker),
              let remote = try? await service.entry(track) else { return (track, nil) }
        let meta = store.meta(mediaID: track.mediaID, trackerID: track.trackerID)
        var result = (track, max(remote.updatedAt, meta.localUpdatedAt))
        switch MediaTrackRules.merge(
            local: track, localUpdatedAt: meta.localUpdatedAt, lastSyncedAt: meta.lastSyncedAt, remote: remote
        ) {
        case .same:
            break
        case let .takeRemote(taken):
            _ = try? await database.saveMediaTrack(taken)
            result = (taken, remote.updatedAt)
        case .pushLocal:
            await push(track)
            result = (track, meta.localUpdatedAt)
        }
        let time = now()
        store.update(mediaID: track.mediaID, trackerID: track.trackerID) {
            $0.airing = remote.airing ?? $0.airing
            if remote.updatedAt > 0 {
                $0.remoteUpdatedAt = remote.updatedAt
            }
            if $0.failure == nil {
                $0.lastSyncedAt = max($0.lastSyncedAt, time)
            }
        }
        return result
    }

    /// Every linked library entry, for the library refresh; also sends anything queued.
    /// Trakt and Simkl are skipped when their `last_activities` say nothing changed since the last pull.
    func refreshLibrary(kinds: Set<MediaKind>? = nil) async {
        let loggedIn = allLoggedInTrackers
        guard !loggedIn.isEmpty else { return }
        await processQueue()
        var mediaIDs: [Int64] = []
        for tracker in loggedIn {
            if TrackerID.tvTrackers.contains(tracker) {
                let changed = await service.tv.hasRemoteChanges(tracker)
                if !changed {
                    continue
                }
            }
            for track in await (try? database.mediaTracks(trackerID: tracker.rawValue)) ?? []
                where !mediaIDs.contains(track.mediaID) {
                if let kinds, let media = try? await database.media(id: track.mediaID),
                   !kinds.contains(media.kind) {
                    continue
                }
                mediaIDs.append(track.mediaID)
            }
        }
        for mediaID in mediaIDs {
            guard !Task.isCancelled else { return }
            await pull(mediaID: mediaID, interactive: false)
        }
    }

    // MARK: Scores

    func scoreScale(_ tracker: TrackerID) -> TrackerScoreScale? {
        TrackerScoreScale(tracker, aniListFormat: service.aniListScoreFormat())
    }

    /// The most recently changed score goes to the other trackers, each in its own scale.
    func syncScores(_ tracks: [MediaTrackRecord], updatedAt: [Int: Millis]) async {
        guard ScoreSyncStore.shared.enabled, tracks.count > 1 else { return }
        for track in MediaTrackRules.scorePushes(tracks, updatedAt: updatedAt, scale: scoreScale) {
            _ = try? await database.saveMediaTrack(track)
            store.update(mediaID: track.mediaID, trackerID: track.trackerID) { $0.localUpdatedAt = self.now() }
            await push(track)
        }
    }

    // MARK: Catching up

    func offerCatchUp(mediaID: Int64, tracks: [MediaTrackRecord], interactive: Bool) async {
        guard let leader = tracks.max(by: { $0.lastEpisodeSeen < $1.lastEpisodeSeen }), let tracker = leader.tracker,
              leader.progress > 0 else {
            catchUpOffers[mediaID] = nil
            return
        }
        let kind = await kind(mediaID: mediaID)
        let episodes = await (try? database.episodes(mediaID: mediaID)) ?? []
        var found: MediaTrackRules.CatchUp?
        if kind == .tv || kind == .movie {
            found = TVTrackRules.catchUp(episodes: episodes, kind: kind, remoteProgress: leader.progress)
        } else {
            let mapper = await mappings(mediaID: mediaID)?.mapper
            found = MediaTrackRules.catchUp(
                episodes: episodes,
                remoteProgress: leader.progress,
                mapper: mapper,
                entryCount: leader.totalEpisodes
            )
        }
        guard let catchUp = found else {
            catchUpOffers[mediaID] = nil
            return
        }
        switch readSyncMode() {
        case .always:
            try? await database.setSeen(episodeIDs: catchUp.episodeIDs, true)
            catchUpOffers[mediaID] = nil
            MediaModeStore.shared.libraryChanged()
        case .ask:
            if interactive, (store.catchUpDismissed(mediaID: mediaID) ?? 0) < catchUp.progress {
                catchUpOffers[mediaID] = CatchUpOffer(
                    tracker: tracker,
                    progress: catchUp.progress,
                    episodeIDs: catchUp.episodeIDs,
                    kind: kind
                )
            }
        case .never:
            catchUpOffers[mediaID] = nil
        }
    }

    /// "Mark watched": returns how many episodes were marked.
    @discardableResult
    func acceptCatchUp(mediaID: Int64) async -> Int {
        guard let offer = catchUpOffers[mediaID] else { return 0 }
        catchUpOffers[mediaID] = nil
        try? await database.setSeen(episodeIDs: offer.episodeIDs, true)
        MediaModeStore.shared.libraryChanged()
        bump()
        return offer.episodeIDs.count
    }

    /// "Not now": don't offer again until a tracker moves past this.
    func dismissCatchUp(mediaID: Int64) {
        guard let offer = catchUpOffers[mediaID] else { return }
        catchUpOffers[mediaID] = nil
        store.dismissCatchUp(mediaID: mediaID, progress: offer.progress)
        bump()
    }

    // MARK: Badges

    /// The poster badge for each library entry with a tracker in its kind's scope: the first tracker's status, and
    /// whether its last sync failed.
    func badges() async -> [Int64: MediaTrackBadge] {
        var badges: [Int64: MediaTrackBadge] = [:]
        for tracker in (TrackerID.animeTrackers + TrackerID.tvTrackers).reversed() {
            for track in await (try? database.mediaTracks(trackerID: tracker.rawValue)) ?? [] {
                guard await TrackerScope.allows(tracker, kind: kind(mediaID: track.mediaID)) else { continue }
                let failed = store.meta(mediaID: track.mediaID, trackerID: track.trackerID).failure != nil
                let previousFailed = badges[track.mediaID]?.failed ?? false
                badges[track.mediaID] = MediaTrackBadge(
                    tracker: tracker,
                    status: track.animeStatus,
                    failed: failed || previousFailed
                )
            }
        }
        return badges
    }
}

/// The poster's status dot: the tracker's letter on the status colour, a red ring when the last sync failed.
struct MediaTrackBadge: Hashable, Sendable {
    let tracker: TrackerID
    let status: AnimeStatus
    let failed: Bool

    /// Watching is the usual state, so it isn't drawn on every cover; a failure always is.
    var isShown: Bool {
        failed || status != .watching
    }
}
