import Foundation
import MangaData

/// Which trackers follow which kind of title, as one rule for every screen and sync path: anime on AniList,
/// MyAnimeList and Kitsu; shows and movies on Trakt and Simkl. A stored link of the wrong kind (from an older build,
/// e.g. a movie bound to AniList) is ignored, never deleted.
enum TrackerScope {
    static func trackers(for kind: MediaKind) -> [TrackerID] {
        switch kind {
        case .anime: TrackerID.animeTrackers
        case .tv, .movie: TrackerID.tvTrackers
        case .other: []
        }
    }

    static func allows(_ tracker: TrackerID, kind: MediaKind) -> Bool {
        trackers(for: kind).contains(tracker)
    }

    static func allows(trackerID: Int, kind: MediaKind) -> Bool {
        TrackerID(rawValue: trackerID).map { allows($0, kind: kind) } ?? false
    }

    /// The links a title of `kind` uses, in the scope's order.
    static func scoped(_ tracks: [MediaTrackRecord], kind: MediaKind) -> [MediaTrackRecord] {
        let order = trackers(for: kind)
        return tracks
            .filter { allows(trackerID: $0.trackerID, kind: kind) }
            .sorted { lhs, rhs in
                (order.firstIndex { $0.rawValue == lhs.trackerID } ?? 0)
                    < (order.firstIndex { $0.rawValue == rhs.trackerID } ?? 0)
            }
    }

    /// "Tracks with Trakt & Simkl" for the tracking sheet.
    static func tracksWithLine(_ kind: MediaKind) -> String {
        let names = trackers(for: kind).map(\.name)
        guard let last = names.last else { return "" }
        let list = names.count <= 1 ? last : names.dropLast().joined(separator: ", ") + " & " + last
        return "Tracks with \(list)"
    }

    /// "Log in to Trakt / Simkl to track this title".
    static func logInLine(_ kind: MediaKind) -> String {
        "Log in to \(trackers(for: kind).map(\.name).joined(separator: " / ")) to track this title"
    }
}

/// How Movies & TV progress fits `media_track.last_episode_seen` / `total_episodes`, shared with Android:
/// TV is `season × 1000 + episode` ("S2E5" is 2005), with the final episode's code as the total once the show ended
/// (else 0); a movie has one episode (1 once watched, total 1).
enum TVEpisodeCode {
    static let seasonFactor = 1000

    static func encode(season: Int, episode: Int) -> Int {
        max(season, 1) * seasonFactor + episode
    }

    static func season(_ code: Int) -> Int {
        code / seasonFactor
    }

    static func episode(_ code: Int) -> Int {
        code % seasonFactor
    }

    /// "S1E5", nil for nothing watched.
    static func label(_ code: Int) -> String? {
        code <= 0 ? nil : "S\(season(code))E\(episode(code))"
    }

    /// The tracker progress of a stored episode: a season code for TV (season 0 and half episodes are specials and
    /// never sent; an unknown season counts as season 1), 1 for a movie, nil for anime (its own rules apply).
    static func of(kind: MediaKind, number: Double, season: Int?) -> Int? {
        switch kind {
        case .movie:
            return 1
        case .tv:
            guard number >= 1, number.rounded() == number, season != 0 else { return nil }
            return encode(season: max(season ?? 1, 1), episode: Int(number))
        case .anime, .other:
            return nil
        }
    }

    /// `of` for a stored episode row (`season_number` is -1 when unknown).
    static func of(kind: MediaKind, episode: MediaEpisodeRecord) -> Int? {
        let season = episode.seasonNumber < 0 ? nil : Int(episode.seasonNumber)
        return of(kind: kind, number: episode.episodeNumber, season: season)
    }
}

/// The Movies & TV additions to `MediaTrackRules`, pure for tests.
enum TVTrackRules {
    /// A watched movie that was already completed: it adds a play rather than changing the entry.
    static func isMovieRewatch(_ track: MediaTrackRecord) -> Bool {
        track.animeStatus == .completed && track.lastEpisodeSeen >= 1
    }

    /// A movie's entry once watched: Completed, one of one, with the dates; nil for a rewatch.
    static func movieWatched(_ track: MediaTrackRecord, now: Millis) -> MediaTrackRecord? {
        guard !isMovieRewatch(track), let tracker = track.tracker else { return nil }
        var updated = track
        updated.status = AnimeStatus.completed.stored(for: tracker)
        updated.lastEpisodeSeen = 1
        updated.totalEpisodes = 1
        if updated.startDate <= 0 {
            updated.startDate = now
        }
        updated.finishDate = now
        return updated
    }

    /// The sheet's Watched / Not watched for a movie.
    static func movieToggled(_ track: MediaTrackRecord, watched: Bool, now: Millis) -> MediaTrackRecord {
        guard let tracker = track.tracker else { return track }
        var updated = track
        updated.totalEpisodes = 1
        if watched {
            updated.lastEpisodeSeen = 1
            updated.status = AnimeStatus.completed.stored(for: tracker)
            if updated.startDate <= 0 {
                updated.startDate = now
            }
            if updated.finishDate <= 0 {
                updated.finishDate = now
            }
        } else {
            updated.lastEpisodeSeen = 0
            if track.animeStatus == .completed || track.animeStatus == .rewatching {
                updated.status = AnimeStatus.planToWatch.stored(for: tracker)
            }
            updated.finishDate = 0
        }
        return updated
    }

    /// The sheet's stepper for TV: one episode back or forward within the code's season (down to E1, or to nothing
    /// watched in season 1).
    static func stepped(_ code: Int, by delta: Int) -> Int {
        let season = max(TVEpisodeCode.season(code), 1)
        let episode = max(TVEpisodeCode.episode(code) + delta, season == 1 ? 0 : 1)
        return episode == 0 ? 0 : TVEpisodeCode.encode(season: season, episode: episode)
    }

    struct HistoryDiff: Equatable, Sendable {
        var add: [Int]
        var remove: [Int]

        var isEmpty: Bool {
            add.isEmpty && remove.isEmpty
        }
    }

    /// The episodes a history sync adds and removes when progress moves from `previous` to `target` (codes), given
    /// the aired episodes and which of them the tracker already has as watched. Forward adds every aired, unwatched
    /// episode up to the target; backward (Undo, "−" in the sheet) removes only those after the target up to
    /// `previous`, so plays made elsewhere are never wiped. `previous` nil (Rewatching) never removes.
    static func historyDiff(aired: [Int], watched: Set<Int>, previous: Int?, target: Int) -> HistoryDiff {
        let add = aired.filter { $0 <= target && !watched.contains($0) }
        var remove: [Int] = []
        if let previous, previous > target {
            remove = aired.filter { $0 > target && $0 <= previous && watched.contains($0) }
        }
        return HistoryDiff(add: add.sorted(), remove: remove.sorted())
    }

    /// Season codes grouped as season → episode numbers, the shape Trakt and Simkl take.
    static func bySeason(_ codes: [Int]) -> [(season: Int, episodes: [Int])] {
        Dictionary(grouping: codes, by: TVEpisodeCode.season)
            .map { ($0.key, $0.value.map(TVEpisodeCode.episode).sorted()) }
            .sorted { $0.season < $1.season }
    }

    /// Trakt keeps no list status: worked out from history, the watchlist and whether the show ended.
    static func traktStatus(
        kind: MediaKind,
        watchedCount: Int,
        airedCount: Int,
        ended: Bool,
        onWatchlist: Bool
    ) -> AnimeStatus? {
        if kind == .movie, watchedCount > 0 {
            return .completed
        }
        if watchedCount > 0, ended, watchedCount >= airedCount {
            return .completed
        }
        if watchedCount > 0 {
            return .watching
        }
        return onWatchlist ? .planToWatch : nil
    }

    /// A derived status (Trakt) never overrides a local On hold, Dropped or Rewatching.
    static func keepsLocalStatus(_ local: AnimeStatus) -> Bool {
        [.onHold, .dropped, .rewatching].contains(local)
    }

    /// Unwatched local episodes up to a TV tracker's code (or the movie's one episode).
    static func catchUp(episodes: [MediaEpisodeRecord], kind: MediaKind, remoteProgress: Int)
        -> MediaTrackRules.CatchUp? {
        guard remoteProgress > 0 else { return nil }
        let ids = episodes.compactMap { episode -> Int64? in
            guard !episode.seen, let id = episode.id,
                  let code = TVEpisodeCode.of(kind: kind, episode: episode), code <= remoteProgress else { return nil }
            return id
        }
        return ids.isEmpty ? nil : MediaTrackRules.CatchUp(progress: remoteProgress, episodeIDs: ids)
    }

    // MARK: Wording

    /// "S1E5" for a show, "Watched" for a movie.
    static func progressLabel(kind: MediaKind, progress: Int) -> String {
        kind == .movie ? "Watched" : TVEpisodeCode.label(progress) ?? "Not started"
    }

    static func names(_ trackers: [TrackerID]) -> String {
        let names = trackers.map(\.name)
        return names.count <= 2 ? names.joined(separator: " & ") : "\(names.count) trackers"
    }

    /// "Trakt updated · S1E5".
    static func updatedMessage(_ trackers: [TrackerID], kind: MediaKind, progress: Int) -> String {
        "\(names(trackers)) updated · \(progressLabel(kind: kind, progress: progress))"
    }

    /// "Trakt updated · Watched again".
    static func watchedAgainMessage(_ trackers: [TrackerID]) -> String {
        "\(names(trackers)) updated · Watched again"
    }

    /// "Update Simkl to S2E1?".
    static func askMessage(_ trackers: [TrackerID], kind: MediaKind, progress: Int) -> String {
        "Update \(trackers.map(\.name).joined(separator: " & ")) to \(progressLabel(kind: kind, progress: progress))?"
    }

    /// "Trakt is at S2E3" (catch-up); a movie: "Trakt has it as watched".
    static func catchUpMessage(tracker: TrackerID, kind: MediaKind, progress: Int) -> String {
        kind == .movie ? "\(tracker.name) has it as watched"
            : "\(tracker.name) is at \(TVEpisodeCode.label(progress) ?? "S1E1")"
    }
}
