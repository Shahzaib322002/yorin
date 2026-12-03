-- Desktop-only tables for M4. The download queue (plan §2.9): one row per chapter or episode, kept after it finishes
-- (state 'done', `path` relative to the downloads folder) so pages and the player find the local copy. `kind` is
-- 'chapter' (target = chapters._id, owner = mangas._id) or 'episode' (target = media_episode._id, owner = media._id).
-- `source` groups items for the per-source limit. No foreign keys: a removed title keeps its files until the user
-- deletes them, and sync or a restore may recreate the rows.
CREATE TABLE desktop_download(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  kind TEXT NOT NULL,
  target_id INTEGER NOT NULL,
  owner_id INTEGER NOT NULL,
  source TEXT NOT NULL,
  title TEXT NOT NULL,
  label TEXT NOT NULL,
  -- queued | preparing | downloading | paused | failed | done
  state TEXT NOT NULL DEFAULT 'queued',
  position INTEGER NOT NULL DEFAULT 0,
  progress REAL NOT NULL DEFAULT 0,
  bytes INTEGER NOT NULL DEFAULT 0,
  total_bytes INTEGER,
  error TEXT,
  path TEXT,
  -- The quality asked for ("720p", "best") and what was saved ("1080p").
  quality TEXT,
  created_at INTEGER NOT NULL,
  finished_at INTEGER,
  UNIQUE(kind, target_id)
);
CREATE INDEX desktop_download_owner ON desktop_download(kind, owner_id);
-- Airing reminders ("Remind me" on the schedule): one per AniList media, the next airing time and episode.
CREATE TABLE desktop_reminder(
  anilist_id INTEGER NOT NULL PRIMARY KEY,
  title TEXT NOT NULL,
  episode INTEGER,
  airing_at INTEGER NOT NULL,
  notified_episode INTEGER,
  created_at INTEGER NOT NULL
);
