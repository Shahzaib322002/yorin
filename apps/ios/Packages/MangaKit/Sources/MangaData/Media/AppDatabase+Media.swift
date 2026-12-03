import Foundation
import GRDB

/// A media library entry with the counts the library shows.
public struct LibraryMedia: Hashable, Sendable, FetchableRecord, Identifiable {
    public var media: MediaRecord
    public var unseen: Int
    public var seen: Int
    public var totalEpisodes: Int
    /// When an episode of this entry was last watched, 0 if never.
    public var lastSeen: Millis
    /// Newest `date_fetch` among its episodes.
    public var latestFetch: Millis
    /// Categories it belongs to; empty means the default category.
    public var categoryIDs: [Int64]
    /// Unseen episodes fetched after both the last watch and the day it was added: the "new"
    /// badge. A first sync stores `date_fetch` = 0, so it never counts.
    public var newEpisodes: Int

    public var id: Int64 {
        media.id ?? 0
    }

    public init(row: Row) throws {
        media = try MediaRecord(row: row)
        unseen = row["unseen"] ?? 0
        seen = row["seen_count"] ?? 0
        totalEpisodes = row["total"] ?? 0
        lastSeen = row["last_seen"] ?? 0
        latestFetch = row["latest_fetch"] ?? 0
        newEpisodes = row["new_episodes"] ?? 0
        let ids: String? = row["category_ids"]
        categoryIDs = (ids ?? "").split(separator: ",").compactMap { Int64($0) }
    }
}

public extension AppDatabase {
    func media(id: Int64) async throws -> MediaRecord? {
        try await writer.read { try MediaRecord.fetchOne($0, key: id) }
    }

    func media(sourceID: Int64, url: String) async throws -> MediaRecord? {
        try await writer.read { try Self.media(sourceID: sourceID, url: url, db: $0) }
    }

    /// The stored entry for a source listing entry, inserting it if new. A known entry keeps its
    /// data, except a missing thumbnail or backdrop is filled in.
    func networkToLocalMedia(_ media: MediaRecord) async throws -> MediaRecord {
        try await writer.write { db in
            if var stored = try Self.media(sourceID: media.sourceID, url: media.url, db: db) {
                if stored.thumbnailURL == nil || stored.backgroundURL == nil {
                    stored.thumbnailURL = stored.thumbnailURL ?? media.thumbnailURL
                    stored.backgroundURL = stored.backgroundURL ?? media.backgroundURL
                    try stored.update(db)
                }
                return stored
            }
            var record = media
            record.id = nil
            try record.insert(db)
            return record
        }
    }

    func save(_ media: MediaRecord) async throws -> MediaRecord {
        try await writer.write { db in
            var media = media
            try media.save(db)
            return media
        }
    }

    /// Adds to or removes from the library. Adding stamps `date_added`; removing clears categories.
    func setMediaFavorite(mediaID: Int64, _ favorite: Bool, categories: [Int64] = [], now: Millis = .now) async throws {
        try await writer.write { db in
            guard var media = try MediaRecord.fetchOne(db, key: mediaID) else { return }
            media.favorite = favorite
            if favorite {
                media.dateAdded = now
            }
            try media.update(db)
            try MediaCategoryLinkRecord.filter(MediaCategoryLinkRecord.CodingKeys.mediaID == mediaID).deleteAll(db)
            if favorite {
                for categoryID in categories {
                    var link = MediaCategoryLinkRecord(mediaID: mediaID, categoryID: categoryID)
                    try link.insert(db)
                }
            }
        }
    }

    /// The library for one mode (`kinds` nil = every kind), with episode counts.
    func mediaLibrary(kinds: Set<MediaKind>? = nil) async throws -> [LibraryMedia] {
        try await writer.read { db in
            var sql = """
            SELECT m.*,
                (SELECT COUNT(*) FROM media_episode e WHERE e.media_id = m._id AND e.seen = 0) AS unseen,
                (SELECT COUNT(*) FROM media_episode e WHERE e.media_id = m._id AND e.seen = 1) AS seen_count,
                (SELECT COUNT(*) FROM media_episode e WHERE e.media_id = m._id) AS total,
                (SELECT MAX(h.last_seen) FROM media_history h JOIN media_episode e ON e._id = h.episode_id
                    WHERE e.media_id = m._id) AS last_seen,
                (SELECT MAX(e.date_fetch) FROM media_episode e WHERE e.media_id = m._id) AS latest_fetch,
                (SELECT GROUP_CONCAT(c.category_id) FROM media_categories c WHERE c.media_id = m._id) AS category_ids,
                (SELECT COUNT(*) FROM media_episode e WHERE e.media_id = m._id AND e.seen = 0 AND e.date_fetch > 0
                    AND e.date_fetch > MAX(m.date_added, COALESCE((SELECT MAX(h.last_seen) FROM media_history h
                        JOIN media_episode x ON x._id = h.episode_id WHERE x.media_id = m._id), 0))
                ) AS new_episodes
            FROM media m WHERE m.favorite = 1
            """
            var arguments = StatementArguments()
            if let kinds {
                let values = kinds.map(\.rawValue).sorted()
                sql += " AND m.kind IN (\(values.map { _ in "?" }.joined(separator: ",")))"
                arguments = StatementArguments(values)
            }
            sql += " ORDER BY m.title COLLATE NOCASE"
            return try LibraryMedia.fetchAll(db, sql: sql, arguments: arguments)
        }
    }

    // MARK: External ids

    /// Replaces the given providers' ids; providers not named are kept.
    func setExternalIDs(mediaID: Int64, _ ids: [String: String]) async throws {
        try await writer.write { db in
            try Self.setExternalIDs(mediaID: mediaID, ids, db: db)
        }
    }

    func externalIDs(mediaID: Int64) async throws -> [String: String] {
        try await writer.read { db in
            let rows = try MediaExternalIDRecord
                .filter(MediaExternalIDRecord.CodingKeys.mediaID == mediaID)
                .fetchAll(db)
            return Dictionary(rows.map { ($0.provider, $0.value) }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// One provider's id for every entry that has one, by media id (the library's season grouping).
    func externalIDs(provider: String) async throws -> [Int64: String] {
        try await writer.read { db in
            let rows = try MediaExternalIDRecord
                .filter(MediaExternalIDRecord.CodingKeys.provider == provider)
                .fetchAll(db)
            return Dictionary(rows.map { ($0.mediaID, $0.value) }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// Entries carrying an external id, e.g. everything linked to AniList 21.
    func media(provider: String, externalID: String) async throws -> [MediaRecord] {
        try await writer.read { db in
            try MediaRecord.fetchAll(db, sql: """
            SELECT m.* FROM media m JOIN media_external_id x ON x.media_id = m._id
            WHERE x.provider = ? AND x.value = ? ORDER BY m._id
            """, arguments: [provider, externalID])
        }
    }

    internal static func media(sourceID: Int64, url: String, db: Database) throws -> MediaRecord? {
        try MediaRecord
            .filter(MediaRecord.CodingKeys.sourceID == sourceID && MediaRecord.CodingKeys.url == url)
            .fetchOne(db)
    }

    internal static func setExternalIDs(mediaID: Int64, _ ids: [String: String], db: Database) throws {
        for (provider, value) in ids {
            try MediaExternalIDRecord(mediaID: mediaID, provider: provider, value: value)
                .insert(db, onConflict: .replace)
        }
    }
}
