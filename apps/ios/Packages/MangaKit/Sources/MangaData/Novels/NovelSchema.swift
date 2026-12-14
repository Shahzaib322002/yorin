import GRDB

/// Tables for reading novels (web novels, light novels, books), kept apart from the manga and
/// media tables. Column meanings match the Android `novel.db` (module `data-novel`) and the
/// desktop's exported copy; see `docs/NOVELS_PLAN.md` (Data, backup, sync).
///
/// Units: dates are milliseconds since 1970 (`Millis`). Unknown chapter numbers and volumes are -1.
/// `novel.kind`: 0 web, 1 light, 2 book. `locator` is opaque JSON written by the shared reader;
/// `progress` is 0...1 within the chapter.
enum NovelSchema {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v110-novels") { db in
            try db.execute(sql: core)
            for statement in NovelSyncSchema.statements {
                try db.execute(sql: statement)
            }
        }
        // Account sync keys categories by name, so deleting or renaming a novel category leaves a tombstone.
        migrator.registerMigration("v111-novel-cloud-tombstones") { db in
            try db.execute(sql: CloudSyncSchema.tombstoneTrigger(
                "cloud_novel_category_delete",
                "AFTER DELETE ON novel_category",
                kind: CloudKeys.novelCategoryKind,
                when: nil
            ))
            try db.execute(sql: CloudSyncSchema.tombstoneTrigger(
                "cloud_novel_category_rename",
                "AFTER UPDATE OF name ON novel_category",
                kind: CloudKeys.novelCategoryKind,
                when: "OLD.name IS NOT NEW.name"
            ))
        }
        // Bookmarks with a location, highlights and notes (`docs/NOVELS_PLAN.md`, "Annotations"). Backed up
        // in `BackupNovel.19`; not in account sync yet, so no change triggers.
        migrator.registerMigration("v112-novel-annotations") { db in
            try db.execute(sql: annotations)
        }
    }

    /// `kind`: 0 bookmark, 1 highlight. `color`: 0...3. `locator` is the reader's locator JSON;
    /// `text` the quoted text (at most 1000 characters). One row per (chapter, locator, kind).
    static let annotations = """
    CREATE TABLE novel_annotation(
        _id INTEGER NOT NULL PRIMARY KEY,
        novel_id INTEGER NOT NULL REFERENCES novel(_id) ON DELETE CASCADE,
        chapter_url TEXT NOT NULL,
        locator TEXT NOT NULL,
        kind INTEGER NOT NULL DEFAULT 0,
        color INTEGER NOT NULL DEFAULT 0,
        text TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL DEFAULT 0,
        UNIQUE(novel_id, chapter_url, locator, kind)
    );
    CREATE INDEX novel_annotation_chapter_index ON novel_annotation(novel_id, chapter_url);
    """

    static let core = """
    CREATE TABLE novel(
        _id INTEGER NOT NULL PRIMARY KEY,
        source_id INTEGER NOT NULL,
        url TEXT NOT NULL,
        title TEXT NOT NULL,
        author TEXT,
        artist TEXT,
        description TEXT,
        genre TEXT,
        status INTEGER NOT NULL DEFAULT 0,
        cover_url TEXT,
        kind INTEGER NOT NULL DEFAULT 0,
        favorite INTEGER NOT NULL DEFAULT 0,
        date_added INTEGER NOT NULL DEFAULT 0,
        last_update INTEGER NOT NULL DEFAULT 0,
        initialized INTEGER NOT NULL DEFAULT 0,
        viewer_flags INTEGER NOT NULL DEFAULT 0,
        chapter_flags INTEGER NOT NULL DEFAULT 0,
        file_path TEXT,
        file_sha256 TEXT,
        UNIQUE(source_id, url)
    );
    CREATE INDEX novel_favorite_index ON novel(favorite) WHERE favorite = 1;

    CREATE TABLE novel_chapter(
        _id INTEGER NOT NULL PRIMARY KEY,
        novel_id INTEGER NOT NULL REFERENCES novel(_id) ON DELETE CASCADE,
        url TEXT NOT NULL,
        name TEXT NOT NULL,
        number REAL NOT NULL DEFAULT -1,
        volume REAL NOT NULL DEFAULT -1,
        source_order INTEGER NOT NULL DEFAULT 0,
        date_upload INTEGER NOT NULL DEFAULT 0,
        date_fetch INTEGER NOT NULL DEFAULT 0,
        read INTEGER NOT NULL DEFAULT 0,
        bookmark INTEGER NOT NULL DEFAULT 0,
        locator TEXT,
        progress REAL NOT NULL DEFAULT 0,
        last_read INTEGER NOT NULL DEFAULT 0,
        downloaded INTEGER NOT NULL DEFAULT 0,
        UNIQUE(novel_id, url)
    );
    CREATE INDEX novel_chapter_read_index ON novel_chapter(novel_id, read);
    CREATE INDEX novel_chapter_date_fetch_index ON novel_chapter(date_fetch);

    CREATE TABLE novel_history(
        _id INTEGER NOT NULL PRIMARY KEY,
        chapter_id INTEGER NOT NULL UNIQUE REFERENCES novel_chapter(_id) ON DELETE CASCADE,
        last_read INTEGER NOT NULL DEFAULT 0,
        read_duration_ms INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX novel_history_last_read_index ON novel_history(last_read);

    CREATE TABLE novel_category(
        _id INTEGER NOT NULL PRIMARY KEY,
        name TEXT NOT NULL,
        sort INTEGER NOT NULL DEFAULT 0,
        flags INTEGER NOT NULL DEFAULT 0,
        sync_uuid TEXT NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(16))))
    );

    CREATE TABLE novel_categories(
        _id INTEGER NOT NULL PRIMARY KEY,
        novel_id INTEGER NOT NULL REFERENCES novel(_id) ON DELETE CASCADE,
        category_id INTEGER NOT NULL REFERENCES novel_category(_id) ON DELETE CASCADE,
        UNIQUE(novel_id, category_id)
    );
    CREATE INDEX novel_categories_category_index ON novel_categories(category_id);

    CREATE TABLE novel_external_id(
        novel_id INTEGER NOT NULL REFERENCES novel(_id) ON DELETE CASCADE,
        provider TEXT NOT NULL,
        value TEXT NOT NULL,
        PRIMARY KEY(novel_id, provider)
    );
    CREATE INDEX novel_external_id_lookup_index ON novel_external_id(provider, value);

    CREATE TABLE novel_track(
        _id INTEGER NOT NULL PRIMARY KEY,
        novel_id INTEGER NOT NULL REFERENCES novel(_id) ON DELETE CASCADE,
        tracker_id INTEGER NOT NULL,
        remote_id INTEGER NOT NULL DEFAULT 0,
        library_id INTEGER,
        title TEXT NOT NULL DEFAULT '',
        last_chapter_read REAL NOT NULL DEFAULT 0,
        total_chapters INTEGER NOT NULL DEFAULT 0,
        status INTEGER NOT NULL DEFAULT 0,
        score REAL NOT NULL DEFAULT 0,
        remote_url TEXT NOT NULL DEFAULT '',
        start_date INTEGER NOT NULL DEFAULT 0,
        finish_date INTEGER NOT NULL DEFAULT 0,
        private INTEGER NOT NULL DEFAULT 0,
        UNIQUE(novel_id, tracker_id) ON CONFLICT REPLACE
    );

    CREATE TABLE novel_source_repo(
        _id INTEGER NOT NULL PRIMARY KEY,
        url TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL DEFAULT '',
        kind TEXT NOT NULL DEFAULT 'lnreader',
        added_at INTEGER NOT NULL DEFAULT 0,
        position INTEGER NOT NULL DEFAULT 0
    );
    """
}

/// Change tracking for novel sync, the twin of `MediaSyncSchema`: `novel_sync_changes` holds one
/// row per (entity, key, field) with the time of the last change in milliseconds, filled by
/// triggers on the `novel_*` tables. The suppress flag and test clock are the manga side's
/// `sync_flags`.
///
/// Keys: a novel is `source_id \n url`, a chapter `source_id \n novel url \n chapter url`, a track
/// `source_id \n novel url \n tracker_id`, a category its `sync_uuid`. Entities: `novel`
/// (favorite, categories, viewerFlags, chapterFlags), `chapter` (read, bookmark, locator,
/// historyCleared), `track` (link, status, score, progress, dates, deleted), `category` (name,
/// order, flags, deleted).
enum NovelSyncSchema {
    static let changes = "novel_sync_changes"

    static func novelKey(_ row: String) -> String {
        "(\(row).source_id || char(10) || \(row).url)"
    }

    static func novelKey(id: String) -> String {
        "(SELECT n.source_id || char(10) || n.url FROM novel n WHERE n._id = \(id))"
    }

    static func chapterKey(_ row: String) -> String {
        """
        (SELECT n.source_id || char(10) || n.url || char(10) || \(row).url FROM novel n \
        WHERE n._id = \(row).novel_id)
        """
    }

    static func chapterKey(id: String) -> String {
        """
        (SELECT n.source_id || char(10) || n.url || char(10) || c.url FROM novel_chapter c \
        JOIN novel n ON n._id = c.novel_id WHERE c._id = \(id))
        """
    }

    static func trackKey(_ row: String) -> String {
        """
        (SELECT n.source_id || char(10) || n.url || char(10) || \(row).tracker_id FROM novel n \
        WHERE n._id = \(row).novel_id)
        """
    }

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
            "novel_sync_\(table)_\(field)",
            "AFTER UPDATE OF \(columns.joined(separator: ", ")) ON \(table)",
            when: "(\(changed))",
            body: [stamp(entity, key: key, field: field)]
        )
    }

    static var statements: [String] {
        tables + novelTriggers + categoryTriggers + chapterTriggers + trackTriggers
    }

    static let tables = [
        """
        CREATE TABLE novel_sync_changes(
            entity TEXT NOT NULL,
            key TEXT NOT NULL,
            field TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY(entity, key, field)
        ) WITHOUT ROWID
        """,
        """
        CREATE TABLE novel_sync_position_devices(
            key TEXT NOT NULL PRIMARY KEY,
            device_id TEXT NOT NULL,
            device_name TEXT NOT NULL,
            updated_at INTEGER NOT NULL
        ) WITHOUT ROWID
        """,
    ]

    static var novelTriggers: [String] {
        let key = novelKey("NEW")
        return [
            trigger(
                "novel_sync_novel_insert",
                "AFTER INSERT ON novel",
                when: "NEW.favorite = 1",
                body: [stamp("novel", key: key, field: "favorite")]
            ),
            onUpdate("novel", ["favorite", "date_added"], entity: "novel", key: key, field: "favorite"),
            onUpdate("novel", ["chapter_flags"], entity: "novel", key: key, field: "chapterFlags"),
            onUpdate("novel", ["viewer_flags"], entity: "novel", key: key, field: "viewerFlags"),
            trigger(
                "novel_sync_categories_insert",
                "AFTER INSERT ON novel_categories",
                body: [stamp("novel", key: novelKey(id: "NEW.novel_id"), field: "categories")]
            ),
            trigger(
                "novel_sync_categories_delete",
                "AFTER DELETE ON novel_categories",
                body: [stamp("novel", key: novelKey(id: "OLD.novel_id"), field: "categories")]
            ),
        ]
    }

    static var categoryTriggers: [String] {
        let key = "NEW.sync_uuid"
        return [
            trigger(
                "novel_sync_category_insert",
                "AFTER INSERT ON novel_category",
                body: ["name", "order", "flags"].map { stamp("category", key: key, field: $0) }
            ),
            onUpdate("novel_category", ["name"], entity: "category", key: key, field: "name"),
            onUpdate("novel_category", ["sort"], entity: "category", key: key, field: "order"),
            onUpdate("novel_category", ["flags"], entity: "category", key: key, field: "flags"),
            trigger(
                "novel_sync_category_delete",
                "AFTER DELETE ON novel_category",
                body: [stamp("category", key: "OLD.sync_uuid", field: "deleted")]
            ),
        ]
    }

    static var chapterTriggers: [String] {
        let key = chapterKey("NEW")
        return [
            trigger(
                "novel_sync_chapter_insert",
                "AFTER INSERT ON novel_chapter",
                when: "(NEW.read = 1 OR NEW.bookmark = 1 OR NEW.locator IS NOT NULL)",
                body: [
                    stamp("chapter", key: key, field: "read", condition: "NEW.read = 1"),
                    stamp("chapter", key: key, field: "bookmark", condition: "NEW.bookmark = 1"),
                    stamp("chapter", key: key, field: "locator", condition: "NEW.locator IS NOT NULL"),
                ]
            ),
            onUpdate("novel_chapter", ["read"], entity: "chapter", key: key, field: "read"),
            onUpdate("novel_chapter", ["bookmark"], entity: "chapter", key: key, field: "bookmark"),
            onUpdate("novel_chapter", ["locator"], entity: "chapter", key: key, field: "locator"),
            trigger(
                "novel_sync_history_delete",
                "AFTER DELETE ON novel_history",
                body: [stamp("chapter", key: chapterKey(id: "OLD.chapter_id"), field: "historyCleared")]
            ),
        ]
    }

    static var trackTriggers: [String] {
        let key = trackKey("NEW")
        return [
            trigger(
                "novel_sync_track_insert",
                "AFTER INSERT ON novel_track",
                body: ["link", "status", "score", "progress", "dates", "deleted"].map {
                    stamp("track", key: key, field: $0)
                }
            ),
            onUpdate(
                "novel_track",
                ["remote_id", "library_id", "title", "remote_url", "total_chapters", "private"],
                entity: "track",
                key: key,
                field: "link"
            ),
            onUpdate("novel_track", ["status"], entity: "track", key: key, field: "status"),
            onUpdate("novel_track", ["score"], entity: "track", key: key, field: "score"),
            onUpdate("novel_track", ["last_chapter_read"], entity: "track", key: key, field: "progress"),
            onUpdate("novel_track", ["start_date", "finish_date"], entity: "track", key: key, field: "dates"),
            trigger(
                "novel_sync_track_delete",
                "AFTER DELETE ON novel_track",
                body: [stamp("track", key: trackKey("OLD"), field: "deleted")]
            ),
        ]
    }
}
