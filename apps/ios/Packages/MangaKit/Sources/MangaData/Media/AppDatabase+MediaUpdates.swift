import Foundation
import GRDB

/// An Updates row: an episode a library refresh found, with its entry.
public struct MediaUpdateItem: Hashable, Sendable, Identifiable {
    public var media: MediaRecord
    public var episode: MediaEpisodeRecord

    public var id: Int64 {
        episode.id ?? 0
    }

    public init(media: MediaRecord, episode: MediaEpisodeRecord) {
        self.media = media
        self.episode = episode
    }
}

public extension AppDatabase {
    /// Episodes of library entries that a refresh found (`date_fetch` > 0, so never a first sync)
    /// at or after the entry was added, since `since`, newest first.
    func mediaEpisodeUpdates(since: Millis, kinds: Set<MediaKind>? = nil, limit: Int = 200) async throws
        -> [MediaUpdateItem] {
        try await writer.read { db in
            var kindFilter = ""
            var arguments: [any DatabaseValueConvertible] = [since]
            if let kinds {
                let values = kinds.map(\.rawValue).sorted()
                kindFilter = "AND m.kind IN (\(values.map { _ in "?" }.joined(separator: ",")))"
                arguments += values
            }
            arguments.append(limit)
            let mediaColumns = try db.columns(in: MediaRecord.databaseTableName).count
            let rows = try Row.fetchAll(db, sql: """
            SELECT m.*, e.* FROM media_episode e
            JOIN media m ON m._id = e.media_id
            WHERE m.favorite = 1 AND e.date_fetch > 0 AND e.date_fetch >= m.date_added AND e.date_fetch >= ?
            \(kindFilter)
            ORDER BY e.date_fetch DESC, m.title COLLATE NOCASE, e.episode_number DESC
            LIMIT ?
            """, arguments: StatementArguments(arguments), adapter: ScopeAdapter([
                "media": RangeRowAdapter(0 ..< mediaColumns),
                "episode": SuffixRowAdapter(fromIndex: mediaColumns),
            ]))
            return try rows.map { row in
                try MediaUpdateItem(
                    media: MediaRecord(row: row.scopes["media"] ?? row),
                    episode: MediaEpisodeRecord(row: row.scopes["episode"] ?? row)
                )
            }
        }
    }
}
