-- GRDB migration "v4-sync-tracking", exported from apps/ios MangaData by tools/export-schema. Do not edit.

CREATE TABLE sync_changes(
    entity TEXT NOT NULL,
    key TEXT NOT NULL,
    field TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY(entity, key, field)
) WITHOUT ROWID;

CREATE TABLE sync_flags(id INTEGER PRIMARY KEY CHECK (id = 1), suppress INTEGER NOT NULL, clock INTEGER);

INSERT INTO sync_flags(id, suppress, clock) VALUES (1, 0, NULL);

ALTER TABLE categories ADD COLUMN sync_uuid TEXT;

UPDATE categories SET sync_uuid = lower(hex(randomblob(16)));

CREATE UNIQUE INDEX categories_sync_uuid_index ON categories(sync_uuid);

CREATE TRIGGER sync_mangas_insert AFTER INSERT ON mangas FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND NEW.favorite = 1 BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'favorite' AND key = (NEW.source || char(10) || NEW.url) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'favorite', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (NEW.source || char(10) || NEW.url) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_mangas_favorite AFTER UPDATE OF favorite, date_added ON mangas FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.favorite IS NOT NEW.favorite OR OLD.date_added IS NOT NEW.date_added) BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'favorite' AND key = (NEW.source || char(10) || NEW.url) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'favorite', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (NEW.source || char(10) || NEW.url) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_mangas_viewer AFTER UPDATE OF viewer ON mangas FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.viewer IS NOT NEW.viewer) BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'viewer' AND key = (NEW.source || char(10) || NEW.url) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'viewer', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (NEW.source || char(10) || NEW.url) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_mangas_chapterFlags AFTER UPDATE OF chapter_flags ON mangas FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.chapter_flags IS NOT NEW.chapter_flags) BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'chapterFlags' AND key = (NEW.source || char(10) || NEW.url) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'chapterFlags', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (NEW.source || char(10) || NEW.url) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_mangas_categories_insert AFTER INSERT ON mangas_categories FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'categories' AND key = (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'categories', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_mangas_categories_delete AFTER DELETE ON mangas_categories FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'categories' AND key = (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = OLD.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'categories', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = OLD.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_custom_insert AFTER INSERT ON manga_custom_info FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'custom' AND key = (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'custom', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_manga_custom_info_custom AFTER UPDATE OF title, author, artist, description, genre, status ON manga_custom_info FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.title IS NOT NEW.title OR OLD.author IS NOT NEW.author OR OLD.artist IS NOT NEW.artist OR OLD.description IS NOT NEW.description OR OLD.genre IS NOT NEW.genre OR OLD.status IS NOT NEW.status) BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'custom' AND key = (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'custom', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_custom_delete AFTER DELETE ON manga_custom_info FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'custom' AND key = (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = OLD.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'custom', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url FROM mangas m WHERE m._id = OLD.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_categories_uuid AFTER INSERT ON categories FOR EACH ROW WHEN NEW.sync_uuid IS NULL
BEGIN
    UPDATE categories SET sync_uuid = lower(hex(randomblob(16))) WHERE _id = NEW._id;
    DELETE FROM sync_changes WHERE entity = 'category' AND field = 'name' AND key = (SELECT sync_uuid FROM categories WHERE _id = NEW._id) AND (SELECT suppress FROM sync_flags WHERE id = 1) = 0;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'name', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT sync_uuid FROM categories WHERE _id = NEW._id) AS k) WHERE k IS NOT NULL AND (SELECT suppress FROM sync_flags WHERE id = 1) = 0;
    DELETE FROM sync_changes WHERE entity = 'category' AND field = 'order' AND key = (SELECT sync_uuid FROM categories WHERE _id = NEW._id) AND (SELECT suppress FROM sync_flags WHERE id = 1) = 0;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'order', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT sync_uuid FROM categories WHERE _id = NEW._id) AS k) WHERE k IS NOT NULL AND (SELECT suppress FROM sync_flags WHERE id = 1) = 0;
    DELETE FROM sync_changes WHERE entity = 'category' AND field = 'flags' AND key = (SELECT sync_uuid FROM categories WHERE _id = NEW._id) AND (SELECT suppress FROM sync_flags WHERE id = 1) = 0;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'flags', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT sync_uuid FROM categories WHERE _id = NEW._id) AS k) WHERE k IS NOT NULL AND (SELECT suppress FROM sync_flags WHERE id = 1) = 0;
END;

CREATE TRIGGER sync_categories_name AFTER UPDATE OF name ON categories FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.name IS NOT NEW.name) BEGIN
DELETE FROM sync_changes WHERE entity = 'category' AND field = 'name' AND key = NEW.sync_uuid AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'name', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_categories_order AFTER UPDATE OF sort ON categories FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.sort IS NOT NEW.sort) BEGIN
DELETE FROM sync_changes WHERE entity = 'category' AND field = 'order' AND key = NEW.sync_uuid AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'order', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_categories_flags AFTER UPDATE OF flags ON categories FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.flags IS NOT NEW.flags) BEGIN
DELETE FROM sync_changes WHERE entity = 'category' AND field = 'flags' AND key = NEW.sync_uuid AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'flags', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_categories_delete AFTER DELETE ON categories FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM sync_changes WHERE entity = 'category' AND field = 'deleted' AND key = OLD.sync_uuid AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'deleted', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT OLD.sync_uuid AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_chapters_insert AFTER INSERT ON chapters FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (NEW.read = 1 OR NEW.bookmark = 1 OR NEW.last_page_read > 0) BEGIN
DELETE FROM sync_changes WHERE entity = 'chapter' AND field = 'read' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AND NEW.read = 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'chapter', k, 'read', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND NEW.read = 1;
DELETE FROM sync_changes WHERE entity = 'chapter' AND field = 'bookmark' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AND NEW.bookmark = 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'chapter', k, 'bookmark', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND NEW.bookmark = 1;
DELETE FROM sync_changes WHERE entity = 'chapter' AND field = 'lastPage' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AND NEW.last_page_read > 0;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'chapter', k, 'lastPage', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND NEW.last_page_read > 0;
END;

CREATE TRIGGER sync_chapters_read AFTER UPDATE OF read ON chapters FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.read IS NOT NEW.read) BEGIN
DELETE FROM sync_changes WHERE entity = 'chapter' AND field = 'read' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'chapter', k, 'read', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_chapters_bookmark AFTER UPDATE OF bookmark ON chapters FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.bookmark IS NOT NEW.bookmark) BEGIN
DELETE FROM sync_changes WHERE entity = 'chapter' AND field = 'bookmark' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'chapter', k, 'bookmark', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_chapters_lastPage AFTER UPDATE OF last_page_read ON chapters FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.last_page_read IS NOT NEW.last_page_read) BEGIN
DELETE FROM sync_changes WHERE entity = 'chapter' AND field = 'lastPage' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'chapter', k, 'lastPage', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.url FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_history_delete AFTER DELETE ON history FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM sync_changes WHERE entity = 'chapter' AND field = 'historyCleared' AND key = (SELECT m.source || char(10) || m.url || char(10) || c.url FROM chapters c JOIN mangas m ON m._id = c.manga_id WHERE c._id = OLD.history_chapter_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'chapter', k, 'historyCleared', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || c.url FROM chapters c JOIN mangas m ON m._id = c.manga_id WHERE c._id = OLD.history_chapter_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_manga_sync_insert AFTER INSERT ON manga_sync FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'link' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'link', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'status' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'status', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'score' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'score', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'progress' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'progress', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'deleted' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'deleted', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_manga_sync_link AFTER UPDATE OF remote_id, library_id, title, remote_url, total_chapters, private ON manga_sync FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.remote_id IS NOT NEW.remote_id OR OLD.library_id IS NOT NEW.library_id OR OLD.title IS NOT NEW.title OR OLD.remote_url IS NOT NEW.remote_url OR OLD.total_chapters IS NOT NEW.total_chapters OR OLD.private IS NOT NEW.private) BEGIN
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'link' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'link', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_manga_sync_status AFTER UPDATE OF status ON manga_sync FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.status IS NOT NEW.status) BEGIN
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'status' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'status', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_manga_sync_score AFTER UPDATE OF score ON manga_sync FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.score IS NOT NEW.score) BEGIN
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'score' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'score', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_manga_sync_progress AFTER UPDATE OF last_chapter_read ON manga_sync FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.last_chapter_read IS NOT NEW.last_chapter_read) BEGIN
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'progress' AND key = (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'progress', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || NEW.sync_id FROM mangas m WHERE m._id = NEW.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER sync_manga_sync_delete AFTER DELETE ON manga_sync FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM sync_changes WHERE entity = 'track' AND field = 'deleted' AND key = (SELECT m.source || char(10) || m.url || char(10) || OLD.sync_id FROM mangas m WHERE m._id = OLD.manga_id) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'deleted', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source || char(10) || m.url || char(10) || OLD.sync_id FROM mangas m WHERE m._id = OLD.manga_id) AS k) WHERE k IS NOT NULL AND 1;
END;
