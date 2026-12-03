import GRDB

/// Change tracking for folder sync: when each synced field last changed on this device.
///
/// `sync_changes` holds one row per (entity, key, field) with the time of the last change in
/// milliseconds. Keys are the cross-device identities, not row IDs: a manga is
/// `source \n url`, a chapter `source \n manga url \n chapter url`, a tracker entry
/// `source \n manga url \n sync id`, a category its `sync_uuid`. Triggers fill the table from
/// every existing write path, so screens, restores and migrations need no sync code.
///
/// Removals leave their stamp behind (`deleted`, `historyCleared`; a library removal is the
/// `favorite` stamp with the row's favorite = 0), which is what keeps them from coming back.
///
/// `sync_flags.suppress` is set while sync applies changes from other devices, so those land
/// with the other device's timestamps instead of "now". `sync_flags.clock`, when set, replaces
/// the wall clock (tests only).
enum SyncSchema {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v4-sync-tracking") { db in
            for statement in statements {
                try db.execute(sql: statement)
            }
        }
        // A category's own manga sort. Only sort codes count: a manual order holds this
        // device's manga IDs, so moving between two manual orders is not a change to publish.
        migrator.registerMigration("v5-sync-category-sort") { db in
            try db.execute(sql: trigger(
                "sync_categories_sort",
                "AFTER UPDATE OF manga_order ON categories",
                when: """
                (length(OLD.manga_order) <= 1 OR length(NEW.manga_order) <= 1) \
                AND OLD.manga_order IS NOT NEW.manga_order
                """,
                body: [stamp("category", key: "NEW.sync_uuid", field: "sort")]
            ))
        }
        SyncPositionSchema.register(in: &migrator)
        // The scanlators hidden per series (`filtered_scanlators`), synced like `chapter_flags`.
        migrator.registerMigration("v7-sync-excluded-scanlators") { db in
            try db.execute(sql: onUpdate(
                "mangas",
                ["filtered_scanlators"],
                entity: "manga",
                key: mangaKey("NEW"),
                field: scanlatorsField
            ))
        }
    }

    /// The `sync_changes` field for a manga's hidden scanlators.
    static let scanlatorsField = "scanlators"

    static let now = """
    COALESCE((SELECT clock FROM sync_flags WHERE id = 1), \
    CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER))
    """
    static let active = "(SELECT suppress FROM sync_flags WHERE id = 1) = 0"

    static func mangaKey(_ row: String) -> String {
        "(\(row).source || char(10) || \(row).url)"
    }

    static func mangaKey(id: String) -> String {
        "(SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = \(id))"
    }

    static func chapterKey(id: String) -> String {
        """
        (SELECT m.source || char(10) || m.url || char(10) || c.url FROM chapters c \
        JOIN mangas m ON m._id = c.manga_id WHERE c._id = \(id))
        """
    }

    static func chapterKey(_ row: String) -> String {
        "(SELECT m.source || char(10) || m.url || char(10) || \(row).url FROM mangas m WHERE m._id = \(row).manga_id)"
    }

    static func trackKey(_ row: String) -> String {
        """
        (SELECT m.source || char(10) || m.url || char(10) || \(row).sync_id FROM mangas m \
        WHERE m._id = \(row).manga_id)
        """
    }

    /// Records that `field` of the entity at `key` changed now. Delete-then-insert rather than
    /// `INSERT OR REPLACE`, because an outer `INSERT OR IGNORE` would override the trigger's
    /// conflict clause and keep the old time.
    static func stamp(_ entity: String, key: String, field: String, condition: String = "1") -> String {
        """
        DELETE FROM sync_changes WHERE entity = '\(entity)' AND field = '\(field)' AND key = \(key) AND \(condition);
        INSERT INTO sync_changes(entity, key, field, updated_at)
            SELECT '\(entity)', k, '\(field)', \(now) FROM (SELECT \(key) AS k) WHERE k IS NOT NULL AND \(condition);
        """
    }

    static func trigger(_ name: String, _ event: String, when: String? = nil, body: [String]) -> String {
        let condition = [active, when].compactMap(\.self).joined(separator: " AND ")
        return """
        CREATE TRIGGER \(name) \(event) FOR EACH ROW WHEN \(condition) BEGIN
        \(body.joined(separator: "\n"))
        END;
        """
    }

    /// A trigger stamping `field` when any of `columns` changes.
    static func onUpdate(_ table: String, _ columns: [String], entity: String, key: String, field: String) -> String {
        let changed = columns.map { "OLD.\($0) IS NOT NEW.\($0)" }.joined(separator: " OR ")
        return trigger(
            "sync_\(table)_\(field)",
            "AFTER UPDATE OF \(columns.joined(separator: ", ")) ON \(table)",
            when: "(\(changed))",
            body: [stamp(entity, key: key, field: field)]
        )
    }

    static var statements: [String] {
        tables + mangaTriggers + categoryTriggers + chapterTriggers + trackTriggers
    }

    static let tables = [
        """
        CREATE TABLE sync_changes(
            entity TEXT NOT NULL,
            key TEXT NOT NULL,
            field TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY(entity, key, field)
        ) WITHOUT ROWID
        """,
        "CREATE TABLE sync_flags(id INTEGER PRIMARY KEY CHECK (id = 1), suppress INTEGER NOT NULL, clock INTEGER)",
        "INSERT INTO sync_flags(id, suppress, clock) VALUES (1, 0, NULL)",
        // A category's identity across devices; names can change.
        "ALTER TABLE categories ADD COLUMN sync_uuid TEXT",
        "UPDATE categories SET sync_uuid = lower(hex(randomblob(16)))",
        "CREATE UNIQUE INDEX categories_sync_uuid_index ON categories(sync_uuid)",
    ]

    static var mangaTriggers: [String] {
        let key = mangaKey("NEW")
        return [
            trigger(
                "sync_mangas_insert",
                "AFTER INSERT ON mangas",
                when: "NEW.favorite = 1",
                body: [stamp("manga", key: key, field: "favorite")]
            ),
            onUpdate("mangas", ["favorite", "date_added"], entity: "manga", key: key, field: "favorite"),
            onUpdate("mangas", ["viewer"], entity: "manga", key: key, field: "viewer"),
            onUpdate("mangas", ["chapter_flags"], entity: "manga", key: key, field: "chapterFlags"),
            trigger(
                "sync_mangas_categories_insert",
                "AFTER INSERT ON mangas_categories",
                body: [stamp("manga", key: mangaKey(id: "NEW.manga_id"), field: "categories")]
            ),
            trigger(
                "sync_mangas_categories_delete",
                "AFTER DELETE ON mangas_categories",
                body: [stamp("manga", key: mangaKey(id: "OLD.manga_id"), field: "categories")]
            ),
            trigger(
                "sync_custom_insert",
                "AFTER INSERT ON manga_custom_info",
                body: [stamp("manga", key: mangaKey(id: "NEW.manga_id"), field: "custom")]
            ),
            onUpdate(
                "manga_custom_info",
                ["title", "author", "artist", "description", "genre", "status"],
                entity: "manga",
                key: mangaKey(id: "NEW.manga_id"),
                field: "custom"
            ),
            trigger(
                "sync_custom_delete",
                "AFTER DELETE ON manga_custom_info",
                body: [stamp("manga", key: mangaKey(id: "OLD.manga_id"), field: "custom")]
            ),
        ]
    }

    static var categoryTriggers: [String] {
        let key = "NEW.sync_uuid"
        let inserted = "(SELECT sync_uuid FROM categories WHERE _id = NEW._id)"
        return [
            // Not gated on `active`: every category needs an identity, including ones sync creates.
            """
            CREATE TRIGGER sync_categories_uuid AFTER INSERT ON categories FOR EACH ROW WHEN NEW.sync_uuid IS NULL
            BEGIN
                UPDATE categories SET sync_uuid = lower(hex(randomblob(16))) WHERE _id = NEW._id;
                \(stamp("category", key: inserted, field: "name", condition: active))
                \(stamp("category", key: inserted, field: "order", condition: active))
                \(stamp("category", key: inserted, field: "flags", condition: active))
            END;
            """,
            onUpdate("categories", ["name"], entity: "category", key: key, field: "name"),
            onUpdate("categories", ["sort"], entity: "category", key: key, field: "order"),
            onUpdate("categories", ["flags"], entity: "category", key: key, field: "flags"),
            trigger(
                "sync_categories_delete",
                "AFTER DELETE ON categories",
                body: [stamp("category", key: "OLD.sync_uuid", field: "deleted")]
            ),
        ]
    }

    static var chapterTriggers: [String] {
        let key = chapterKey("NEW")
        return [
            trigger(
                "sync_chapters_insert",
                "AFTER INSERT ON chapters",
                when: "(NEW.read = 1 OR NEW.bookmark = 1 OR NEW.last_page_read > 0)",
                body: [
                    stamp("chapter", key: key, field: "read", condition: "NEW.read = 1"),
                    stamp("chapter", key: key, field: "bookmark", condition: "NEW.bookmark = 1"),
                    stamp("chapter", key: key, field: "lastPage", condition: "NEW.last_page_read > 0"),
                ]
            ),
            onUpdate("chapters", ["read"], entity: "chapter", key: key, field: "read"),
            onUpdate("chapters", ["bookmark"], entity: "chapter", key: key, field: "bookmark"),
            onUpdate("chapters", ["last_page_read"], entity: "chapter", key: key, field: "lastPage"),
            trigger(
                "sync_history_delete",
                "AFTER DELETE ON history",
                body: [stamp("chapter", key: chapterKey(id: "OLD.history_chapter_id"), field: "historyCleared")]
            ),
        ]
    }

    static var trackTriggers: [String] {
        let key = trackKey("NEW")
        return [
            trigger(
                "sync_manga_sync_insert",
                "AFTER INSERT ON manga_sync",
                body: ["link", "status", "score", "progress", "deleted"].map { stamp("track", key: key, field: $0) }
            ),
            onUpdate(
                "manga_sync",
                ["remote_id", "library_id", "title", "remote_url", "total_chapters", "private"],
                entity: "track",
                key: key,
                field: "link"
            ),
            onUpdate("manga_sync", ["status"], entity: "track", key: key, field: "status"),
            onUpdate("manga_sync", ["score"], entity: "track", key: key, field: "score"),
            onUpdate("manga_sync", ["last_chapter_read"], entity: "track", key: key, field: "progress"),
            trigger(
                "sync_manga_sync_delete",
                "AFTER DELETE ON manga_sync",
                body: [stamp("track", key: trackKey("OLD"), field: "deleted")]
            ),
        ]
    }
}
