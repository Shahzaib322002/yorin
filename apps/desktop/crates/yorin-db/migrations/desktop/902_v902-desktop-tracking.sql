-- Desktop-only tables for M3 (tracking and discovery). The links themselves stay in the iOS tables (manga_sync for
-- manga, media_track for anime, TV and movies), so backups and phones see the same rows.
--
-- Sync state per link: when it last changed here and when it last matched the tracker (the two-way merge), and the
-- retry queue (attempts, next try, the last error and its class). `owner` is 'manga' or 'media'.
CREATE TABLE desktop_track_state(
  owner TEXT NOT NULL,
  local_id INTEGER NOT NULL,
  tracker_id INTEGER NOT NULL,
  local_updated_at INTEGER NOT NULL DEFAULT 0,
  last_synced_at INTEGER NOT NULL DEFAULT 0,
  -- synced | queued | failed
  state TEXT NOT NULL DEFAULT 'synced',
  attempts INTEGER NOT NULL DEFAULT 0,
  next_attempt_at INTEGER NOT NULL DEFAULT 0,
  error TEXT,
  -- transient | login | rejected
  failure TEXT,
  -- What the tracker had before the queued change (Trakt/Simkl send the difference).
  previous_json TEXT,
  PRIMARY KEY(owner, local_id, tracker_id)
);
CREATE INDEX desktop_track_state_due ON desktop_track_state(state, next_attempt_at);
-- Discover rows and other public lists (AniList, Trakt, TMDB, Cinemeta), cached for 6 h.
CREATE TABLE desktop_discover_cache(
  key TEXT NOT NULL PRIMARY KEY,
  json TEXT NOT NULL,
  fetched_at INTEGER NOT NULL DEFAULT 0
);
