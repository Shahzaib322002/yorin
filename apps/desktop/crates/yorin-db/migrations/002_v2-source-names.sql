-- GRDB migration "v2-source-names", exported from apps/ios MangaData by tools/export-schema. Do not edit.

CREATE TABLE sources(
    _id INTEGER NOT NULL PRIMARY KEY,
    name TEXT NOT NULL,
    lang TEXT NOT NULL DEFAULT ''
);
