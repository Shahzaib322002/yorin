import Foundation
import MangaData
import MediaCore

/// The anime tracking rules, pure for tests: which number a tracker gets, what watching an episode changes, the
/// catch-up range, the two-way merge and score propagation.
enum MediaTrackRules {
    // MARK: Episode numbers

    /// The entry-relative number a tracker gets for an episode the source numbers `sourceNumber`, or nil for a
    /// special (ani.zip says so, or a fractional, zero or out-of-entry number), which is never sent.
    static func trackerEpisode(sourceNumber: Double, mapper: EpisodeMapper?, entryCount: Int) -> Int? {
        guard sourceNumber >= 1, sourceNumber.rounded() == sourceNumber else { return nil }
        let number = Int(sourceNumber)
        if let mapper, !mapper.mappings.isEmpty {
            return mapper.resolveSourceNumber(number)
        }
        if entryCount > 0, number > entryCount {
            return nil
        }
        return number
    }

    // MARK: Watching

    /// The entry after watching tracker episode `episode`, or nil when nothing changes. Only ever forward
    /// (max(remote, episode)), except that a new run after Completed starts Rewatching at that episode.
    /// - First episode, or watching from Planning / Paused / Dropped: Watching, with a start date if unset.
    /// - The last episode of a show that finished airing: Completed, with a finish date if unset.
    static func afterWatching(
        _ track: MediaTrackRecord,
        episode: Int,
        airing: Bool?,
        now: Millis
    ) -> MediaTrackRecord? {
        guard episode >= 1, let tracker = track.tracker else { return nil }
        var updated = track
        let status = track.animeStatus
        let total = track.totalEpisodes
        if status == .completed {
            // Rewatching the last episode again changes nothing; anything earlier starts a new run.
            guard total == 0 || episode < total else { return nil }
            updated.status = AnimeStatus.rewatching.stored(for: tracker)
            updated.lastEpisodeSeen = Double(episode)
            return updated
        }
        guard Double(episode) > track.lastEpisodeSeen || [.planToWatch, .onHold, .dropped].contains(status)
        else { return nil }
        updated.lastEpisodeSeen = max(track.lastEpisodeSeen, Double(episode))
        if status != .rewatching {
            updated.status = AnimeStatus.watching.stored(for: tracker)
            if updated.startDate <= 0 {
                updated.startDate = now
            }
        }
        if total > 0, updated.progress >= total, airing != true {
            updated.status = AnimeStatus.completed.stored(for: tracker)
            if updated.finishDate <= 0 {
                updated.finishDate = now
            }
        }
        return updated.differs(from: track) ? updated : nil
    }

    // MARK: Catching up

    struct CatchUp: Equatable, Sendable {
        /// The tracker's progress.
        let progress: Int
        /// Unwatched local episodes up to it.
        let episodeIDs: [Int64]
    }

    /// Unwatched local episodes up to the furthest tracker's progress, or nil when nothing is behind.
    static func catchUp(
        episodes: [MediaEpisodeRecord],
        remoteProgress: Int,
        mapper: EpisodeMapper?,
        entryCount: Int
    ) -> CatchUp? {
        guard remoteProgress > 0 else { return nil }
        let ids = episodes.compactMap { episode -> Int64? in
            guard !episode.seen, let id = episode.id,
                  let number = trackerEpisode(
                      sourceNumber: episode.episodeNumber,
                      mapper: mapper,
                      entryCount: entryCount
                  ),
                  number <= remoteProgress else { return nil }
            return id
        }
        return ids.isEmpty ? nil : CatchUp(progress: remoteProgress, episodeIDs: ids)
    }

    /// "AniList says you're at E7. Mark 1–7 watched?"
    static func catchUpMessage(tracker: TrackerID, progress: Int) -> String {
        let range = progress == 1 ? "1" : "1–\(progress)"
        return "\(tracker.name) says you're at E\(progress). Mark \(range) watched?"
    }

    // MARK: Two-way merge

    enum Merge: Equatable {
        /// Both sides agree.
        case same
        /// The tracker changed later: take its copy.
        case takeRemote(MediaTrackRecord)
        /// The local copy changed later: send it.
        case pushLocal
    }

    /// The newer side wins. A tracker that gives no time (Kitsu sometimes, MAL on old entries) counts as newer only
    /// when nothing changed here since the last sync.
    static func merge(
        local: MediaTrackRecord,
        localUpdatedAt: Millis,
        lastSyncedAt: Millis,
        remote: RemoteAnimeEntry
    ) -> Merge {
        var taken = local
        remote.apply(to: &taken)
        guard taken.differs(from: local) else {
            return taken.totalEpisodes != local.totalEpisodes || taken.title != local.title ? .takeRemote(taken) : .same
        }
        let remoteTime = remote.updatedAt > 0 ? remote.updatedAt : lastSyncedAt + 1
        let localChanged = localUpdatedAt > lastSyncedAt
        if !localChanged || remoteTime >= localUpdatedAt {
            return .takeRemote(taken)
        }
        return .pushLocal
    }

    // MARK: Scores

    /// A stored 0–10 score in `TrackerScoreScale`'s units for that tracker (AniList's raw 0–100), and back.
    static func scaleUnits(_ score: Double, tracker: TrackerID) -> Double {
        tracker == .aniList ? score * 10 : score
    }

    static func storedUnits(_ score: Double, tracker: TrackerID) -> Double {
        tracker == .aniList ? score / 10 : score
    }

    /// The entries to update so every tracker shows the most recently changed score, each snapped to its own scale
    /// (stored 0–10). A tracker without a score never clears the others'.
    static func scorePushes(
        _ tracks: [MediaTrackRecord],
        updatedAt: [Int: Millis],
        scale: (TrackerID) -> TrackerScoreScale?
    ) -> [MediaTrackRecord] {
        let scored = tracks.filter { $0.score > 0 && $0.tracker.flatMap(scale) != nil }
        guard let source = scored.max(by: { (updatedAt[$0.trackerID] ?? 0) < (updatedAt[$1.trackerID] ?? 0) }),
              let sourceTracker = source.tracker, let sourceScale = scale(sourceTracker),
              let personal = sourceScale.personalScore(scaleUnits(source.score, tracker: sourceTracker))
        else { return [] }
        return tracks.compactMap { track in
            guard track.trackerID != source.trackerID, let tracker = track.tracker, let trackScale = scale(tracker),
                  !trackScale.matches(personal: personal, trackerScore: scaleUnits(track.score, tracker: tracker))
            else { return nil }
            var updated = track
            updated.score = storedUnits(trackScale.trackerScore(personal), tracker: tracker)
            return updated
        }
    }

    // MARK: Toasts

    /// "AniList updated · Episode 5", merged for several trackers.
    static func updatedMessage(_ trackers: [TrackerID], episode: Int, completed: Bool) -> String {
        let names = trackers.map(\.name)
        let who = names.count <= 2 ? names.joined(separator: " & ") : "\(names.count) trackers"
        return "\(who) updated · Episode \(episode)" + (completed ? " · Completed" : "")
    }

    /// The score shown on a chip, in the tracker's own words ("★8").
    static func scoreLabel(_ score: Double, tracker: TrackerID, aniListFormat: AniListScoreFormat) -> String? {
        guard score > 0 else { return nil }
        switch tracker {
        case .aniList: return "★" + aniListFormat.display(score * 10)
        case .kitsu: return "★" + KitsuStatus.formatScore(score)
        default: return "★\(Int(score))"
        }
    }
}

/// Changes that couldn't reach a tracker, retried with backoff while the app runs. The local `media_track` row holds
/// what to send, so an item only names the entry.
struct MediaTrackRetryQueue: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        var mediaID: Int64
        var trackerID: Int
        var attempts: Int
        var nextAttemptAt: Millis
    }

    static let baseDelay: Millis = 30000
    static let maxDelay: Millis = 6 * 3_600_000

    private(set) var items: [Item] = []

    /// 30 s, doubling per attempt, at most 6 hours.
    static func delay(afterAttempts attempts: Int) -> Millis {
        let exponent = min(max(attempts - 1, 0), 20)
        return min(baseDelay << Millis(exponent), maxDelay)
    }

    func contains(mediaID: Int64, trackerID: Int) -> Bool {
        items.contains { $0.mediaID == mediaID && $0.trackerID == trackerID }
    }

    func item(mediaID: Int64, trackerID: Int) -> Item? {
        items.first { $0.mediaID == mediaID && $0.trackerID == trackerID }
    }

    /// Adds the entry, or counts another failed attempt and pushes its next try back.
    mutating func failed(mediaID: Int64, trackerID: Int, now: Millis) {
        if let index = items.firstIndex(where: { $0.mediaID == mediaID && $0.trackerID == trackerID }) {
            items[index].attempts += 1
            items[index].nextAttemptAt = now + Self.delay(afterAttempts: items[index].attempts)
        } else {
            items.append(Item(
                mediaID: mediaID,
                trackerID: trackerID,
                attempts: 1,
                nextAttemptAt: now + Self.delay(afterAttempts: 1)
            ))
        }
    }

    mutating func remove(mediaID: Int64, trackerID: Int) {
        items.removeAll { $0.mediaID == mediaID && $0.trackerID == trackerID }
    }

    /// Items whose time has come, oldest first.
    func due(now: Millis) -> [Item] {
        items.filter { $0.nextAttemptAt <= now }.sorted { $0.nextAttemptAt < $1.nextAttemptAt }
    }

    var nextAttempt: Millis? {
        items.map(\.nextAttemptAt).min()
    }
}

/// How a failed push is handled.
enum MediaTrackFailure: Equatable {
    /// Offline, timed out, rate limited, server trouble: queued and retried.
    case transient(String)
    /// The login is gone: failed until the user logs in again.
    case login(String)
    /// The tracker refused the change: failed until the user retries.
    case rejected(String)

    init(_ error: Error) {
        let message = error.localizedDescription
        switch error {
        case TrackerError.notLoggedIn, TrackerError.loginExpired:
            self = .login(message)
        case TrackerError.rateLimited:
            self = .transient(message)
        case is URLError:
            self = .transient(message)
        case let TrackerError.api(text):
            let lowered = text.lowercased()
            let transient = ["offline", "timed out", "couldn't look up", "http 5", "no http response", "connection"]
            self = transient.contains { lowered.contains($0) } ? .transient(text) : .rejected(text)
        default:
            self = .transient(message)
        }
    }

    var message: String {
        switch self {
        case let .transient(text), let .login(text), let .rejected(text): text
        }
    }
}
