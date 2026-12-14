import GRDB

/// The database schema: J2K's tables at its database version 20, with the same table and column
/// names, so Android backups and J2K's queries map across one to one.
public enum Schema {
    public static func migrator() -> DatabaseMigrator {
        // Never erase on schema change, not even in Debug: sideloaded Debug builds hold the real library.
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1-j2k-20") { db in
            try db.execute(sql: j2kSchema)
        }

        // Not in J2K, which keeps these in preferences: names of sources seen, so manga from
        // sources whose extension is gone (or not yet installed after a restore) can still show
        // a name, like J2K's StubSource.
        migrator.registerMigration("v2-source-names") { db in
            try db.execute(sql: """
            CREATE TABLE sources(
                _id INTEGER NOT NULL PRIMARY KEY,
                name TEXT NOT NULL,
                lang TEXT NOT NULL DEFAULT ''
            );
            """)
        }

        // J2K keeps these in `edits.json` (`CustomMangaManager`): the user's edits to a manga's
        // details, which a refresh from the source must not overwrite. The `source_*` columns
        // hold what the source last said, so an edit can be undone without a network call.
        migrator.registerMigration("v3-custom-manga-info") { db in
            try db.execute(sql: """
            CREATE TABLE manga_custom_info(
                manga_id INTEGER NOT NULL PRIMARY KEY,
                title TEXT,
                author TEXT,
                artist TEXT,
                description TEXT,
                genre TEXT,
                status INTEGER,
                source_title TEXT NOT NULL,
                source_author TEXT,
                source_artist TEXT,
                source_description TEXT,
                source_genre TEXT,
                source_status INTEGER NOT NULL,
                FOREIGN KEY(manga_id) REFERENCES mangas(_id) ON DELETE CASCADE
            );
            """)
        }

        // Not in J2K: per-field change times for folder sync (see `SyncSchema`).
        SyncSchema.register(in: &migrator)
        // Not in J2K: the first finish of each chapter and reading time per day (`HabitsSchema`).
        HabitsSchema.register(in: &migrator)
        // Not in J2K: anime, TV and movies, in their own `media_*` tables (`MediaSchema`).
        MediaSchema.register(in: &migrator)
        // Not in J2K: cached English titles for library series (`TitleAliasSchema`), never backed up.
        TitleAliasSchema.register(in: &migrator)
        // Not in J2K: Yorin account cloud sync's known server rows and category tombstones (`CloudSyncSchema`).
        CloudSyncSchema.register(in: &migrator)
        // Not in J2K: novels, light novels and books in their own `novel_*` tables (`NovelSchema`).
        NovelSchema.register(in: &migrator)
        return migrator
    }

    /// J2K's tables, indexes and constraints at database version 20.
    static let j2kSchema = """
    CREATE TABLE mangas(
        _id INTEGER NOT NULL PRIMARY KEY,
        source INTEGER NOT NULL,
        url TEXT NOT NULL,
        artist TEXT,
        author TEXT,
        description TEXT,
        genre TEXT,
        title TEXT NOT NULL,
        status INTEGER NOT NULL,
        thumbnail_url TEXT,
        favorite INTEGER NOT NULL,
        last_update LONG,
        initialized BOOLEAN NOT NULL,
        viewer INTEGER NOT NULL,
        hideTitle INTEGER NOT NULL,
        chapter_flags INTEGER NOT NULL,
        date_added LONG,
        filtered_scanlators TEXT,
        update_strategy INTEGER NOT NULL DEFAULT 0,
        memo TEXT NOT NULL DEFAULT '{}'
    );
    CREATE INDEX mangas_url_index ON mangas(url);
    CREATE INDEX mangas_source_index ON mangas(source);
    CREATE INDEX library_favorite_index ON mangas(favorite) WHERE favorite = 1;
    -- Not in J2K, which avoids duplicates in code: one row per manga per source.
    CREATE UNIQUE INDEX mangas_source_url_unique ON mangas(source, url);

    CREATE TABLE chapters(
        _id INTEGER NOT NULL PRIMARY KEY,
        manga_id INTEGER NOT NULL,
        url TEXT NOT NULL,
        name TEXT NOT NULL,
        scanlator TEXT,
        read BOOLEAN NOT NULL,
        bookmark BOOLEAN NOT NULL,
        last_page_read INT NOT NULL,
        pages_left INT NOT NULL,
        chapter_number FLOAT NOT NULL,
        source_order INTEGER NOT NULL,
        date_fetch LONG NOT NULL,
        date_upload LONG NOT NULL,
        memo TEXT NOT NULL DEFAULT '{}',
        FOREIGN KEY(manga_id) REFERENCES mangas(_id) ON DELETE CASCADE
    );
    CREATE INDEX chapters_manga_id_index ON chapters(manga_id);
    CREATE INDEX chapters_url_index ON chapters(url);
    CREATE INDEX chapters_unread_by_manga_index ON chapters(manga_id, read) WHERE read = 0;
    CREATE INDEX chapters_date_fetch_index ON chapters(date_fetch);
    CREATE INDEX chapters_read_by_scanlator_index ON chapters(manga_id, scanlator) WHERE read = 1;
    CREATE INDEX chapters_bookmarked_by_manga_index ON chapters(manga_id) WHERE bookmark = 1;

    CREATE TABLE categories(
        _id INTEGER NOT NULL PRIMARY KEY,
        name TEXT NOT NULL,
        sort INTEGER NOT NULL,
        flags INTEGER NOT NULL,
        manga_order TEXT NOT NULL
    );

    CREATE TABLE mangas_categories(
        _id INTEGER NOT NULL PRIMARY KEY,
        manga_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL,
        FOREIGN KEY(category_id) REFERENCES categories(_id) ON DELETE CASCADE,
        FOREIGN KEY(manga_id) REFERENCES mangas(_id) ON DELETE CASCADE
    );
    CREATE INDEX mangas_categories_manga_id_index ON mangas_categories(manga_id);
    CREATE INDEX mangas_categories_category_id_index ON mangas_categories(category_id);

    CREATE TABLE history(
        history_id INTEGER NOT NULL PRIMARY KEY,
        history_chapter_id INTEGER NOT NULL UNIQUE,
        history_last_read LONG,
        history_time_read LONG,
        FOREIGN KEY(history_chapter_id) REFERENCES chapters(_id) ON DELETE CASCADE
    );
    CREATE INDEX history_history_chapter_id_index ON history(history_chapter_id);
    CREATE INDEX history_history_last_read_index ON history(history_last_read);

    CREATE TABLE manga_sync(
        _id INTEGER NOT NULL PRIMARY KEY,
        manga_id INTEGER NOT NULL,
        sync_id INTEGER NOT NULL,
        remote_id INTEGER NOT NULL,
        library_id INTEGER,
        title TEXT NOT NULL,
        last_chapter_read REAL NOT NULL,
        total_chapters INTEGER NOT NULL,
        status INTEGER NOT NULL,
        score FLOAT NOT NULL,
        remote_url TEXT NOT NULL,
        start_date LONG NOT NULL,
        finish_date LONG NOT NULL,
        private INTEGER NOT NULL DEFAULT 0,
        UNIQUE (manga_id, sync_id) ON CONFLICT REPLACE,
        FOREIGN KEY(manga_id) REFERENCES mangas(_id) ON DELETE CASCADE
    );
    """
}
