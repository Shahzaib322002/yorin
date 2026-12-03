-- GRDB migration "v6-sync-position-devices", exported from apps/ios MangaData by tools/export-schema. Do not edit.

CREATE TABLE sync_position_devices(
    key TEXT NOT NULL PRIMARY KEY,
    device_id TEXT NOT NULL,
    device_name TEXT NOT NULL,
    updated_at INTEGER NOT NULL
) WITHOUT ROWID;
