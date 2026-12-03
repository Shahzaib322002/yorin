import GRDB

/// Change tracking for media sync, the media twin of `SyncSchema`: `media_sync_changes` holds
/// one row per (entity, key, field) with the time of the last change in milliseconds, filled by
/// triggers on the `media_*` tables, so every write path (player, detail page, restores) is
/// covered without sync code.
///
/// Keys are cross-device identities: a media entry is `source_id \n url`, an episode
/// `source_id \n media url \n episode url`, a tracker entry `source_id \n media url \n tracker_id`,
/// a media category its `sync_uuid`. Entities: `media` (favorite, episodeFlags, viewerFlags,
/// categories), `episode` (seen, bookmark, position, historyCleared), `track` (link, status,
/// score, progress, dates, deleted), `category` (name, order, flags, deleted).
///
/// `media_sync_position_devices` remembers the other device behind an episode position, like
/// `sync_position_devices` does for pages. The suppress flag and test clock are the manga
/// side's `sync_flags`, shared: sync applies both in the same way.
enum MediaSyncSchema {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v102-media-sync") { db in
            for statement in statements {
                try db.execute(sql: statement)
            }
        }
    }

    static let changes = "media_sync_changes"

    static func mediaKey(_ row: String) -> String {
        "(\(row).source_id || char(10) || \(row).url)"
    }

    static func mediaKey(id: String) -> String {
        "(SELECT m.source_id || char(10) || m.url FROM media m WHERE m._id = \(id))"
    }

    static func episodeKey(_ row: String) -> String {
        """
        (SELECT m.source_id || char(10) || m.url || char(10) || \(row).url FROM media m \
        WHERE m._id = \(row).media_id)
        """
    }

    static func episodeKey(id: String) -> String {
        """
        (SELECT m.source_id || char(10) || m.url || char(10) || e.url FROM media_episode e \
        JOIN media m ON m._id = e.media_id WHERE e._id = \(id))
        """
    }

    static func trackKey(_ row: String) -> String {
        """
        (SELECT m.source_id || char(10) || m.url || char(10) || \(row).tracker_id FROM media m \
        WHERE m._id = \(row).media_id)
        """
    }

    /// Records that `field` of the entity at `key` changed now (see `SyncSchema.stamp`).
    static func stamp(_ entity: String, key: String, field: String, condition: String = "1") -> String {
        """
        DELETE FROM \(changes) WHERE entity = '\(entity)' AND field = '\(field)' AND key = \(key) AND \(condition);
        INSERT INTO \(changes)(entity, key, field, updated_at)
            SELECT '\(entity)', k, '\(field)', \(SyncSchema.now) FROM (SELECT \(key) AS k)
            WHERE k IS NOT NULL AND \(condition);
        """
    }

    static func trigger(_ name: String, _ event: String, when: String? = nil, body: [String]) -> String {
        let condition = [SyncSchema.active, when].compactMap(\.self).joined(separator: " AND ")
        return """
        CREATE TRIGGER \(name) \(event) FOR EACH ROW WHEN \(condition) BEGIN
        \(body.joined(separator: "\n"))
        END;
        """
    }

    static func onUpdate(_ table: String, _ columns: [String], entity: String, key: String, field: String) -> String {
        let changed = columns.map { "OLD.\($0) IS NOT NEW.\($0)" }.joined(separator: " OR ")
        return trigger(
            "media_sync_\(table)_\(field)",
            "AFTER UPDATE OF \(columns.joined(separator: ", ")) ON \(table)",
            when: "(\(changed))",
            body: [stamp(entity, key: key, field: field)]
        )
    }

    static var statements: [String] {
        tables + mediaTriggers + categoryTriggers + episodeTriggers + trackTriggers
    }

    static let tables = [
        """
        CREATE TABLE media_sync_changes(
            entity TEXT NOT NULL,
            key TEXT NOT NULL,
            field TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY(entity, key, field)
        ) WITHOUT ROWID
        """,
        """
        CREATE TABLE media_sync_position_devices(
            key TEXT NOT NULL PRIMARY KEY,
            device_id TEXT NOT NULL,
            device_name TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        ) WITHOUT ROWID
        """,
    ]

    static var mediaTriggers: [String] {
        let key = mediaKey("NEW")
        return [
            trigger(
                "media_sync_media_insert",
                "AFTER INSERT ON media",
                when: "NEW.favorite = 1",
                body: [stamp("media", key: key, field: "favorite")]
            ),
            onUpdate("media", ["favorite", "date_added"], entity: "media", key: key, field: "favorite"),
            onUpdate("media", ["episode_flags"], entity: "media", key: key, field: "episodeFlags"),
            onUpdate("media", ["viewer_flags"], entity: "media", key: key, field: "viewerFlags"),
            trigger(
                "media_sync_categories_insert",
                "AFTER INSERT ON media_categories",
                body: [stamp("media", key: mediaKey(id: "NEW.media_id"), field: "categories")]
            ),
            trigger(
                "media_sync_categories_delete",
                "AFTER DELETE ON media_categories",
                body: [stamp("media", key: mediaKey(id: "OLD.media_id"), field: "categories")]
            ),
        ]
    }

    static var categoryTriggers: [String] {
        let key = "NEW.sync_uuid"
        return [
            trigger(
                "media_sync_category_insert",
                "AFTER INSERT ON media_category",
                body: ["name", "order", "flags"].map { stamp("category", key: key, field: $0) }
            ),
            onUpdate("media_category", ["name"], entity: "category", key: key, field: "name"),
            onUpdate("media_category", ["sort"], entity: "category", key: key, field: "order"),
            onUpdate("media_category", ["flags"], entity: "category", key: key, field: "flags"),
            trigger(
                "media_sync_category_delete",
                "AFTER DELETE ON media_category",
                body: [stamp("category", key: "OLD.sync_uuid", field: "deleted")]
            ),
        ]
    }

    static var episodeTriggers: [String] {
        let key = episodeKey("NEW")
        return [
            trigger(
                "media_sync_episode_insert",
                "AFTER INSERT ON media_episode",
                when: "(NEW.seen = 1 OR NEW.bookmark = 1 OR NEW.position_ms > 0)",
                body: [
                    stamp("episode", key: key, field: "seen", condition: "NEW.seen = 1"),
                    stamp("episode", key: key, field: "bookmark", condition: "NEW.bookmark = 1"),
                    stamp("episode", key: key, field: "position", condition: "NEW.position_ms > 0"),
                ]
            ),
            onUpdate("media_episode", ["seen"], entity: "episode", key: key, field: "seen"),
            onUpdate("media_episode", ["bookmark"], entity: "episode", key: key, field: "bookmark"),
            onUpdate("media_episode", ["position_ms"], entity: "episode", key: key, field: "position"),
            trigger(
                "media_sync_history_delete",
                "AFTER DELETE ON media_history",
                body: [stamp("episode", key: episodeKey(id: "OLD.episode_id"), field: "historyCleared")]
            ),
        ]
    }

    static var trackTriggers: [String] {
        let key = trackKey("NEW")
        return [
            trigger(
                "media_sync_track_insert",
                "AFTER INSERT ON media_track",
                body: ["link", "status", "score", "progress", "dates", "deleted"].map {
                    stamp("track", key: key, field: $0)
                }
            ),
            onUpdate(
                "media_track",
                ["remote_id", "library_id", "title", "remote_url", "total_episodes", "private"],
                entity: "track",
                key: key,
                field: "link"
            ),
            onUpdate("media_track", ["status"], entity: "track", key: key, field: "status"),
            onUpdate("media_track", ["score"], entity: "track", key: key, field: "score"),
            onUpdate("media_track", ["last_episode_seen"], entity: "track", key: key, field: "progress"),
            onUpdate("media_track", ["start_date", "finish_date"], entity: "track", key: key, field: "dates"),
            trigger(
                "media_sync_track_delete",
                "AFTER DELETE ON media_track",
                body: [stamp("track", key: trackKey("OLD"), field: "deleted")]
            ),
        ]
    }
}
