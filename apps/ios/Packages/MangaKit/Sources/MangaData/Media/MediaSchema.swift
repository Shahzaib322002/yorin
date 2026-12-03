import GRDB

/// Tables for watching (anime, TV, movies), kept apart from the manga tables, which media never
/// touches. Column meanings match the Android `media.db` (module `data-media`) one to one; see
/// `docs/MEDIA_PLAN.md` (Data) and `docs/media-backup-format.md`.
///
/// Units: dates are milliseconds since 1970 (`Millis`), positions and durations milliseconds.
/// Unknown episode and season numbers are -1.
enum MediaSchema {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v100-media-core") { db in
            try db.execute(sql: core)
        }
        migrator.registerMigration("v101-media-sources") { db in
            try db.execute(sql: sources)
        }
        // Folder sync for media: `media_sync_changes` and its triggers (`MediaSyncSchema`).
        MediaSyncSchema.register(in: &migrator)
    }

    static let core = """
    CREATE TABLE media(
        _id INTEGER NOT NULL PRIMARY KEY,
        kind INTEGER NOT NULL DEFAULT 0,
        source_id INTEGER NOT NULL,
        url TEXT NOT NULL,
        title TEXT NOT NULL,
        description TEXT,
        genre TEXT,
        status INTEGER NOT NULL DEFAULT 0,
        thumbnail_url TEXT,
        background_url TEXT,
        year INTEGER,
        favorite INTEGER NOT NULL DEFAULT 0,
        date_added INTEGER NOT NULL DEFAULT 0,
        episode_flags INTEGER NOT NULL DEFAULT 0,
        viewer_flags INTEGER NOT NULL DEFAULT 0,
        update_strategy INTEGER NOT NULL DEFAULT 0,
        initialized INTEGER NOT NULL DEFAULT 0,
        last_update INTEGER NOT NULL DEFAULT 0,
        parent_id INTEGER REFERENCES media(_id) ON DELETE SET NULL,
        season_number REAL NOT NULL DEFAULT -1,
        fetch_type INTEGER NOT NULL DEFAULT 0,
        notes TEXT NOT NULL DEFAULT '',
        UNIQUE(source_id, url)
    );
    CREATE INDEX media_favorite_index ON media(favorite) WHERE favorite = 1;
    CREATE INDEX media_parent_index ON media(parent_id);

    CREATE TABLE media_external_id(
        media_id INTEGER NOT NULL REFERENCES media(_id) ON DELETE CASCADE,
        provider TEXT NOT NULL,
        value TEXT NOT NULL,
        PRIMARY KEY(media_id, provider)
    );
    CREATE INDEX media_external_id_lookup_index ON media_external_id(provider, value);

    CREATE TABLE media_episode(
        _id INTEGER NOT NULL PRIMARY KEY,
        media_id INTEGER NOT NULL REFERENCES media(_id) ON DELETE CASCADE,
        url TEXT NOT NULL,
        name TEXT NOT NULL,
        scanlator TEXT,
        episode_number REAL NOT NULL DEFAULT -1,
        season_number REAL NOT NULL DEFAULT -1,
        source_order INTEGER NOT NULL DEFAULT 0,
        date_upload INTEGER NOT NULL DEFAULT 0,
        date_fetch INTEGER NOT NULL DEFAULT 0,
        seen INTEGER NOT NULL DEFAULT 0,
        bookmark INTEGER NOT NULL DEFAULT 0,
        filler INTEGER NOT NULL DEFAULT 0,
        position_ms INTEGER NOT NULL DEFAULT 0,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        summary TEXT,
        preview_url TEXT,
        UNIQUE(media_id, url)
    );
    CREATE INDEX media_episode_seen_index ON media_episode(media_id, seen);
    CREATE INDEX media_episode_date_fetch_index ON media_episode(date_fetch);

    CREATE TABLE media_history(
        _id INTEGER NOT NULL PRIMARY KEY,
        episode_id INTEGER NOT NULL UNIQUE REFERENCES media_episode(_id) ON DELETE CASCADE,
        last_seen INTEGER NOT NULL DEFAULT 0,
        watch_duration_ms INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX media_history_last_seen_index ON media_history(last_seen);

    CREATE TABLE media_category(
        _id INTEGER NOT NULL PRIMARY KEY,
        name TEXT NOT NULL,
        sort INTEGER NOT NULL DEFAULT 0,
        flags INTEGER NOT NULL DEFAULT 0,
        sync_uuid TEXT NOT NULL UNIQUE DEFAULT (lower(hex(randomblob(16))))
    );

    CREATE TABLE media_categories(
        _id INTEGER NOT NULL PRIMARY KEY,
        media_id INTEGER NOT NULL REFERENCES media(_id) ON DELETE CASCADE,
        category_id INTEGER NOT NULL REFERENCES media_category(_id) ON DELETE CASCADE,
        UNIQUE(media_id, category_id)
    );
    CREATE INDEX media_categories_category_index ON media_categories(category_id);

    CREATE TABLE media_track(
        _id INTEGER NOT NULL PRIMARY KEY,
        media_id INTEGER NOT NULL REFERENCES media(_id) ON DELETE CASCADE,
        tracker_id INTEGER NOT NULL,
        remote_id INTEGER NOT NULL DEFAULT 0,
        library_id INTEGER,
        title TEXT NOT NULL DEFAULT '',
        last_episode_seen REAL NOT NULL DEFAULT 0,
        total_episodes INTEGER NOT NULL DEFAULT 0,
        status INTEGER NOT NULL DEFAULT 0,
        score REAL NOT NULL DEFAULT 0,
        remote_url TEXT NOT NULL DEFAULT '',
        start_date INTEGER NOT NULL DEFAULT 0,
        finish_date INTEGER NOT NULL DEFAULT 0,
        private INTEGER NOT NULL DEFAULT 0,
        UNIQUE(media_id, tracker_id) ON CONFLICT REPLACE
    );
    """

    static let sources = """
    CREATE TABLE stremio_addon(
        transport_url TEXT NOT NULL PRIMARY KEY,
        manifest_json TEXT NOT NULL DEFAULT '',
        position INTEGER NOT NULL DEFAULT 0,
        enabled INTEGER NOT NULL DEFAULT 1,
        added_at INTEGER NOT NULL DEFAULT 0
    );

    CREATE TABLE media_source_repo(
        url TEXT NOT NULL PRIMARY KEY,
        name TEXT NOT NULL DEFAULT '',
        kind TEXT NOT NULL DEFAULT 'shiori',
        signing_key TEXT
    );

    -- A catalog entry (AniList, Cinemeta, ...) matched to a source's url, so "Matched on X"
    -- survives restarts and the user's manual choice wins over the matcher.
    CREATE TABLE media_mapping(
        _id INTEGER NOT NULL PRIMARY KEY,
        catalog_provider TEXT NOT NULL,
        catalog_id TEXT NOT NULL,
        source_id INTEGER NOT NULL,
        url TEXT NOT NULL,
        manual INTEGER NOT NULL DEFAULT 0,
        updated_at INTEGER NOT NULL DEFAULT 0,
        UNIQUE(catalog_provider, catalog_id, source_id) ON CONFLICT REPLACE
    );
    CREATE INDEX media_mapping_source_index ON media_mapping(source_id, url);
    """
}
