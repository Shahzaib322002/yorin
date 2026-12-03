-- GRDB migration "v101-media-sources", exported from apps/ios MangaData by tools/export-schema. Do not edit.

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
