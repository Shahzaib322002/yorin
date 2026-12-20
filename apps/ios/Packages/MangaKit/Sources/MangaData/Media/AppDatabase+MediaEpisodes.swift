import Foundation
import GRDB

/// What one progress write says: where the player is, how long the episode is, and how long
/// was watched since the last write.
public struct MediaProgress: Hashable, Sendable {
    public var positionMs: Int64
    public var durationMs: Int64
    /// Watch time since the previous write, added to the history's total.
    public var watchedMs: Int64
    /// The watched threshold was reached.
    public var markSeen: Bool

    public init(positionMs: Int64, durationMs: Int64, watchedMs: Int64 = 0, markSeen: Bool = false) {
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.watchedMs = watchedMs
        self.markSeen = markSeen
    }
}

public extension AppDatabase {
    /// Episodes in source order (the source's first item first).
    func episodes(mediaID: Int64) async throws -> [MediaEpisodeRecord] {
        try await writer.read { db in
            try MediaEpisodeRecord
                .filter(MediaEpisodeRecord.CodingKeys.mediaID == mediaID)
                .order(MediaEpisodeRecord.CodingKeys.sourceOrder)
                .fetchAll(db)
        }
    }

    func episode(id: Int64) async throws -> MediaEpisodeRecord? {
        try await writer.read { try MediaEpisodeRecord.fetchOne($0, key: id) }
    }

    /// Stores the episode list a source returned, in its order. New episodes get `date_fetch` =
    /// `now`; known ones (same url) keep their watch state and take the source's details;
    /// episodes the source dropped are removed unless they carry state or history.
    ///
    /// The first sync of an entry (nothing stored yet) is never "new": its episodes get
    /// `date_fetch` = 0, so they stay out of Updates and the library's new-episode badge.
    ///
    /// - Returns: how many episodes were new (0 on a first sync).
    @discardableResult
    func syncEpisodes(_ list: [MediaEpisodeRecord], mediaID: Int64, now: Millis = .now) async throws -> Int {
        try await writer.write { db in
            let stored = try MediaEpisodeRecord.filter(MediaEpisodeRecord.CodingKeys.mediaID == mediaID).fetchAll(db)
            var byURL = Dictionary(stored.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
            let firstSync = stored.isEmpty
            var added = 0
            // A source may list the same link twice (a movie's video repeated): keep the first, as Mihon does.
            var seenURLs = Set<String>()
            let unique = list.filter { seenURLs.insert($0.url).inserted }
            for (order, incoming) in unique.enumerated() {
                if var episode = byURL.removeValue(forKey: incoming.url) {
                    episode.name = incoming.name
                    episode.scanlator = incoming.scanlator
                    episode.episodeNumber = incoming.episodeNumber
                    episode.seasonNumber = incoming.seasonNumber
                    episode.sourceOrder = order
                    episode.dateUpload = incoming.dateUpload
                    episode.filler = episode.filler || incoming.filler
                    episode.summary = incoming.summary ?? episode.summary
                    episode.previewURL = incoming.previewURL ?? episode.previewURL
                    try episode.update(db)
                } else {
                    var episode = incoming
                    episode.id = nil
                    episode.mediaID = mediaID
                    episode.sourceOrder = order
                    episode.dateFetch = firstSync ? 0 : now
                    try episode.insert(db)
                    added += firstSync ? 0 : 1
                }
            }
            let watched = try Set(Int64.fetchAll(db, sql: """
            SELECT h.episode_id FROM media_history h JOIN media_episode e ON e._id = h.episode_id
            WHERE e.media_id = ?
            """, arguments: [mediaID]))
            for gone in byURL.values where !gone.hasState {
                guard let id = gone.id, !watched.contains(id) else { continue }
                _ = try MediaEpisodeRecord.deleteOne(db, key: id)
            }
            return added
        }
    }

    /// One progress write from the player: position and duration, the seen mark at the watched
    /// threshold (which never clears it), and history. Incognito callers skip this entirely.
    func saveProgress(episodeID: Int64, _ progress: MediaProgress, at time: Millis = .now) async throws {
        try await writer.write { db in
            guard var episode = try MediaEpisodeRecord.fetchOne(db, key: episodeID) else { return }
            episode.positionMs = max(0, progress.positionMs)
            if progress.durationMs > 0 {
                episode.durationMs = progress.durationMs
            }
            episode.seen = episode.seen || progress.markSeen
            try episode.update(db)
            try db.execute(
                sql: """
                INSERT INTO media_history (episode_id, last_seen, watch_duration_ms) VALUES (?, ?, ?)
                ON CONFLICT(episode_id) DO UPDATE SET
                    last_seen = MAX(last_seen, excluded.last_seen),
                    watch_duration_ms = watch_duration_ms + excluded.watch_duration_ms
                """,
                arguments: [episodeID, time, max(0, progress.watchedMs)]
            )
        }
    }

    /// Marks episodes seen or unseen. Unseen also resets the position, so it starts over.
    func setSeen(episodeIDs: [Int64], _ seen: Bool) async throws {
        guard !episodeIDs.isEmpty else { return }
        try await writer.write { db in
            let marks = episodeIDs.map { _ in "?" }.joined(separator: ",")
            let reset = seen ? "" : ", position_ms = 0"
            try db.execute(
                sql: "UPDATE media_episode SET seen = ?\(reset) WHERE _id IN (\(marks))",
                arguments: StatementArguments([seen ? 1 : 0] + episodeIDs.map { Int($0) })
            )
        }
    }

    /// Sets an episode's watch state as a media server reports it (no history row: nothing was played here). A seen
    /// episode keeps no position.
    func setWatchState(episodeID: Int64, seen: Bool, positionMs: Int64, durationMs: Int64?) async throws {
        try await writer.write { db in
            guard var episode = try MediaEpisodeRecord.fetchOne(db, key: episodeID) else { return }
            episode.seen = seen
            episode.positionMs = seen ? 0 : max(0, positionMs)
            if let durationMs, durationMs > 0 {
                episode.durationMs = durationMs
            }
            try episode.update(db)
        }
    }

    func setEpisodeBookmark(episodeIDs: [Int64], _ bookmark: Bool) async throws {
        guard !episodeIDs.isEmpty else { return }
        try await writer.write { db in
            let marks = episodeIDs.map { _ in "?" }.joined(separator: ",")
            try db.execute(
                sql: "UPDATE media_episode SET bookmark = ? WHERE _id IN (\(marks))",
                arguments: StatementArguments([bookmark ? 1 : 0] + episodeIDs.map { Int($0) })
            )
        }
    }
}
