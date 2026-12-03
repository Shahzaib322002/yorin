-- GRDB migration "v8-title-alias", exported from apps/ios MangaData by tools/export-schema. Do not edit.

CREATE TABLE title_alias(
    title_key TEXT NOT NULL,
    kind TEXT NOT NULL,
    english TEXT,
    source TEXT NOT NULL,
    remote_id INTEGER,
    fetched_at INTEGER NOT NULL,
    PRIMARY KEY(title_key, kind)
);
