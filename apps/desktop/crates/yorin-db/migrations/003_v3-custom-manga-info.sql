-- GRDB migration "v3-custom-manga-info", exported from apps/ios MangaData by tools/export-schema. Do not edit.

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
