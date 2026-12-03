-- Desktop-only tables for M2 (anime, movies & TV). Named desktop_* like v900, so the iOS schema snapshot stays
-- comparable and the file still opens in the iOS app. The iOS media tables (media, media_episode, stremio_addon,
-- media_source_repo, media_mapping…) are used as they are.
CREATE TABLE desktop_media_flag(
  key TEXT NOT NULL PRIMARY KEY
);
-- Plain (non-secret) media source settings; secrets live in the OS keychain.
CREATE TABLE desktop_media_setting(
  source_id INTEGER NOT NULL,
  key TEXT NOT NULL,
  value_json TEXT NOT NULL,
  PRIMARY KEY(source_id, key)
);
-- The stream the user picked for a title ("remembered per title"): provider (source:<id> / addon:<key>), quality,
-- sub/dub and the Stremio binge group of the last played stream.
CREATE TABLE desktop_media_pref(
  media_id INTEGER NOT NULL PRIMARY KEY REFERENCES media(_id) ON DELETE CASCADE,
  provider TEXT,
  quality TEXT,
  category TEXT,
  binge_group TEXT,
  updated_at INTEGER NOT NULL DEFAULT 0
);
-- Show info the media table has no columns for (cast, facts, rating, links), as the provider returned it.
CREATE TABLE desktop_media_meta(
  media_id INTEGER NOT NULL PRIMARY KEY REFERENCES media(_id) ON DELETE CASCADE,
  json TEXT NOT NULL,
  fetched_at INTEGER NOT NULL DEFAULT 0
);
