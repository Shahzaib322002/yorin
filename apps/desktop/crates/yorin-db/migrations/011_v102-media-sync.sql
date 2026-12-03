-- GRDB migration "v102-media-sync", exported from apps/ios MangaData by tools/export-schema. Do not edit.

CREATE TABLE media_sync_changes(
    entity TEXT NOT NULL,
    key TEXT NOT NULL,
    field TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY(entity, key, field)
) WITHOUT ROWID;

CREATE TABLE media_sync_position_devices(
    key TEXT NOT NULL PRIMARY KEY,
    device_id TEXT NOT NULL,
    device_name TEXT NOT NULL,
    updated_at INTEGER NOT NULL
) WITHOUT ROWID;

CREATE TRIGGER media_sync_media_insert AFTER INSERT ON media FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND NEW.favorite = 1 BEGIN
DELETE FROM media_sync_changes WHERE entity = 'media' AND field = 'favorite' AND key = (NEW.source_id || char(10) || NEW.url) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'media', k, 'favorite', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (NEW.source_id || char(10) || NEW.url) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_favorite AFTER UPDATE OF favorite, date_added ON media FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.favorite IS NOT NEW.favorite OR OLD.date_added IS NOT NEW.date_added) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'media' AND field = 'favorite' AND key = (NEW.source_id || char(10) || NEW.url) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'media', k, 'favorite', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (NEW.source_id || char(10) || NEW.url) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_episodeFlags AFTER UPDATE OF episode_flags ON media FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.episode_flags IS NOT NEW.episode_flags) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'media' AND field = 'episodeFlags' AND key = (NEW.source_id || char(10) || NEW.url) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'media', k, 'episodeFlags', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (NEW.source_id || char(10) || NEW.url) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_viewerFlags AFTER UPDATE OF viewer_flags ON media FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.viewer_flags IS NOT NEW.viewer_flags) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'media' AND field = 'viewerFlags' AND key = (NEW.source_id || char(10) || NEW.url) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'media', k, 'viewerFlags', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (NEW.source_id || char(10) || NEW.url) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_categories_insert AFTER INSERT ON media_categories FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM media_sync_changes WHERE entity = 'media' AND field = 'categories' AND key = (SELECT m.source_id || char(10) || m.url FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'media', k, 'categories', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_categories_delete AFTER DELETE ON media_categories FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM media_sync_changes WHERE entity = 'media' AND field = 'categories' AND key = (SELECT m.source_id || char(10) || m.url FROM media m WHERE m._id = OLD.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'media', k, 'categories', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url FROM media m WHERE m._id = OLD.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_category_insert AFTER INSERT ON media_category FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM media_sync_changes WHERE entity = 'category' AND field = 'name' AND key = NEW.sync_uuid AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'name', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k)
    WHERE k IS NOT NULL AND 1;
DELETE FROM media_sync_changes WHERE entity = 'category' AND field = 'order' AND key = NEW.sync_uuid AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'order', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k)
    WHERE k IS NOT NULL AND 1;
DELETE FROM media_sync_changes WHERE entity = 'category' AND field = 'flags' AND key = NEW.sync_uuid AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'flags', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_category_name AFTER UPDATE OF name ON media_category FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.name IS NOT NEW.name) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'category' AND field = 'name' AND key = NEW.sync_uuid AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'name', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_category_order AFTER UPDATE OF sort ON media_category FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.sort IS NOT NEW.sort) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'category' AND field = 'order' AND key = NEW.sync_uuid AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'order', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_category_flags AFTER UPDATE OF flags ON media_category FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.flags IS NOT NEW.flags) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'category' AND field = 'flags' AND key = NEW.sync_uuid AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'flags', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_category_delete AFTER DELETE ON media_category FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM media_sync_changes WHERE entity = 'category' AND field = 'deleted' AND key = OLD.sync_uuid AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'deleted', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT OLD.sync_uuid AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_episode_insert AFTER INSERT ON media_episode FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (NEW.seen = 1 OR NEW.bookmark = 1 OR NEW.position_ms > 0) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'episode' AND field = 'seen' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AND NEW.seen = 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'episode', k, 'seen', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND NEW.seen = 1;
DELETE FROM media_sync_changes WHERE entity = 'episode' AND field = 'bookmark' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AND NEW.bookmark = 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'episode', k, 'bookmark', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND NEW.bookmark = 1;
DELETE FROM media_sync_changes WHERE entity = 'episode' AND field = 'position' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AND NEW.position_ms > 0;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'episode', k, 'position', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND NEW.position_ms > 0;
END;

CREATE TRIGGER media_sync_media_episode_seen AFTER UPDATE OF seen ON media_episode FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.seen IS NOT NEW.seen) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'episode' AND field = 'seen' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'episode', k, 'seen', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_episode_bookmark AFTER UPDATE OF bookmark ON media_episode FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.bookmark IS NOT NEW.bookmark) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'episode' AND field = 'bookmark' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'episode', k, 'bookmark', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_episode_position AFTER UPDATE OF position_ms ON media_episode FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.position_ms IS NOT NEW.position_ms) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'episode' AND field = 'position' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'episode', k, 'position', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.url FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_history_delete AFTER DELETE ON media_history FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM media_sync_changes WHERE entity = 'episode' AND field = 'historyCleared' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || e.url FROM media_episode e JOIN media m ON m._id = e.media_id WHERE e._id = OLD.episode_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'episode', k, 'historyCleared', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || e.url FROM media_episode e JOIN media m ON m._id = e.media_id WHERE e._id = OLD.episode_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_track_insert AFTER INSERT ON media_track FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'link' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'link', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'status' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'status', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'score' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'score', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'progress' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'progress', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'dates' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'dates', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'deleted' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'deleted', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_track_link AFTER UPDATE OF remote_id, library_id, title, remote_url, total_episodes, private ON media_track FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.remote_id IS NOT NEW.remote_id OR OLD.library_id IS NOT NEW.library_id OR OLD.title IS NOT NEW.title OR OLD.remote_url IS NOT NEW.remote_url OR OLD.total_episodes IS NOT NEW.total_episodes OR OLD.private IS NOT NEW.private) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'link' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'link', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_track_status AFTER UPDATE OF status ON media_track FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.status IS NOT NEW.status) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'status' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'status', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_track_score AFTER UPDATE OF score ON media_track FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.score IS NOT NEW.score) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'score' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'score', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_track_progress AFTER UPDATE OF last_episode_seen ON media_track FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.last_episode_seen IS NOT NEW.last_episode_seen) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'progress' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'progress', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_media_track_dates AFTER UPDATE OF start_date, finish_date ON media_track FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.start_date IS NOT NEW.start_date OR OLD.finish_date IS NOT NEW.finish_date) BEGIN
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'dates' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'dates', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || NEW.tracker_id FROM media m WHERE m._id = NEW.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;

CREATE TRIGGER media_sync_track_delete AFTER DELETE ON media_track FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 BEGIN
DELETE FROM media_sync_changes WHERE entity = 'track' AND field = 'deleted' AND key = (SELECT m.source_id || char(10) || m.url || char(10) || OLD.tracker_id FROM media m WHERE m._id = OLD.media_id) AND 1;
INSERT INTO media_sync_changes(entity, key, field, updated_at)
    SELECT 'track', k, 'deleted', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (SELECT m.source_id || char(10) || m.url || char(10) || OLD.tracker_id FROM media m WHERE m._id = OLD.media_id) AS k)
    WHERE k IS NOT NULL AND 1;
END;
