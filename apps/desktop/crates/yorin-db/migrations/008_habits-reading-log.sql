-- GRDB migration "habits-reading-log", exported from apps/ios MangaData by tools/export-schema. Do not edit.

CREATE TABLE chapter_finishes(
    chapter_id INTEGER NOT NULL PRIMARY KEY,
    manga_id INTEGER NOT NULL,
    finished_at INTEGER NOT NULL,
    FOREIGN KEY(manga_id) REFERENCES mangas(_id) ON DELETE CASCADE
);

CREATE INDEX chapter_finishes_finished_at_index ON chapter_finishes(finished_at);

CREATE TABLE reading_days(
    day TEXT NOT NULL PRIMARY KEY,
    time_read INTEGER NOT NULL
);

-- Chapters already read, as of their latest read in the history.
INSERT OR IGNORE INTO chapter_finishes(chapter_id, manga_id, finished_at)
SELECT c._id, c.manga_id, h.history_last_read FROM history h
JOIN chapters c ON c._id = h.history_chapter_id
WHERE c.read = 1 AND h.history_last_read > 0;
