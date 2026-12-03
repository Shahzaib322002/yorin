-- Smart library update (the Android app's fetch interval, crates/yorin-core/src/library_update.rs). Per library title:
-- `fetch_interval` 0 = not worked out yet, > 0 = days estimated from its releases, < 0 = every that many days, set by
-- the user; `next_update` when the next release is expected (ms, the start of that day); `last_changed` when its chapter
-- list last changed (ms), which a schedule set by the user counts from.
CREATE TABLE desktop_manga_update(
    manga_id INTEGER NOT NULL PRIMARY KEY REFERENCES mangas(_id) ON DELETE CASCADE,
    fetch_interval INTEGER NOT NULL DEFAULT 0,
    next_update INTEGER,
    last_changed INTEGER
);
