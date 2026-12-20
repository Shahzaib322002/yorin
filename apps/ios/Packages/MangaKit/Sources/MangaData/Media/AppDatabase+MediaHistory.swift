import Foundation
import GRDB

/// A Recents row: the last-watched episode of one media entry. Recents merges these with manga
/// history in code.
public struct MediaHistoryItem: Hashable, Sendable, FetchableRecord, Identifiable {
    public var media: MediaRecord
    public var episode: MediaEpisodeRecord
    public var history: MediaHistoryRecord

    public var id: Int64 {
        history.id ?? 0
    }

    /// Time left in the episode, 0 when seen or unknown.
    public var remainingMs: Int64 {
        guard !episode.seen, episode.durationMs > 0 else { return 0 }
        return max(0, episode.durationMs - episode.positionMs)
    }

    public init(row: Row) throws {
        media = try MediaRecord(row: row.scopes["media"] ?? row)
        episode = try MediaEpisodeRecord(row: row.scopes["episode"] ?? row)
        history = try MediaHistoryRecord(row: row.scopes["history"] ?? row)
    }
}

public extension AppDatabase {
    /// Watch history, newest first, one row per media entry (its latest episode).
    func recentMediaHistory(limit: Int = 50, offset: Int = 0, kinds: Set<MediaKind>? = nil) async throws
        -> [MediaHistoryItem] {
        try await writer.read { db in
            try Self.mediaHistory(db: db, kinds: kinds, extraWhere: "", limit: limit, offset: offset)
        }
    }

    /// "Continue watching": entries whose latest watched episode is started but not seen.
    func continueWatching(limit: Int = 20, kinds: Set<MediaKind>? = nil) async throws -> [MediaHistoryItem] {
        try await writer.read { db in
            try Self.mediaHistory(
                db: db,
                kinds: kinds,
                extraWhere: "AND e.seen = 0 AND e.position_ms > 0",
                limit: limit,
                offset: 0
            )
        }
    }

    /// When each of these episodes was last watched (episodes without history are left out).
    func lastSeen(episodeIDs: [Int64]) async throws -> [Int64: Millis] {
        guard !episodeIDs.isEmpty else { return [:] }
        return try await writer.read { db in
            let marks = episodeIDs.map { _ in "?" }.joined(separator: ",")
            let rows = try Row.fetchAll(
                db, sql: "SELECT episode_id, last_seen FROM media_history WHERE episode_id IN (\(marks))",
                arguments: StatementArguments(episodeIDs)
            )
            return Dictionary(uniqueKeysWithValues: rows.map { ($0["episode_id"] as Int64, $0["last_seen"] as Millis) })
        }
    }

    /// Forgets the watch history of one entry (episodes keep their seen marks).
    func removeMediaHistory(mediaID: Int64) async throws {
        try await writer.write { db in
            try db.execute(
                sql: "DELETE FROM media_history WHERE episode_id IN (SELECT _id FROM media_episode WHERE media_id = ?)",
                arguments: [mediaID]
            )
        }
    }

    func removeMediaHistory(episodeID: Int64) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM media_history WHERE episode_id = ?", arguments: [episodeID])
        }
    }

    private static func mediaHistory(
        db: Database,
        kinds: Set<MediaKind>?,
        extraWhere: String,
        limit: Int,
        offset: Int
    ) throws -> [MediaHistoryItem] {
        var kindFilter = ""
        var arguments: [any DatabaseValueConvertible] = []
        if let kinds {
            let values = kinds.map(\.rawValue).sorted()
            kindFilter = "AND m.kind IN (\(values.map { _ in "?" }.joined(separator: ",")))"
            arguments += values
        }
        arguments += [limit, offset]
        let mediaColumns = try db.columns(in: MediaRecord.databaseTableName).count
        let episodeColumns = try db.columns(in: MediaEpisodeRecord.databaseTableName).count
        let rows = try Row.fetchAll(db, sql: """
        SELECT m.*, e.*, h.* FROM media_history h
        JOIN media_episode e ON e._id = h.episode_id
        JOIN media m ON m._id = e.media_id
        WHERE h.last_seen = (
            SELECT MAX(h2.last_seen) FROM media_history h2 JOIN media_episode e2 ON e2._id = h2.episode_id
            WHERE e2.media_id = m._id
        ) \(kindFilter) \(extraWhere)
        GROUP BY m._id
        ORDER BY h.last_seen DESC
        LIMIT ? OFFSET ?
        """, arguments: StatementArguments(arguments), adapter: ScopeAdapter([
            "media": RangeRowAdapter(0 ..< mediaColumns),
            "episode": RangeRowAdapter(mediaColumns ..< mediaColumns + episodeColumns),
            "history": SuffixRowAdapter(fromIndex: mediaColumns + episodeColumns),
        ]))
        return try rows.map(MediaHistoryItem.init(row:))
    }
}
