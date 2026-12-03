-- GRDB migration "v7-sync-excluded-scanlators", exported from apps/ios MangaData by tools/export-schema. Do not edit.

CREATE TRIGGER sync_mangas_scanlators AFTER UPDATE OF filtered_scanlators ON mangas FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (OLD.filtered_scanlators IS NOT NEW.filtered_scanlators) BEGIN
DELETE FROM sync_changes WHERE entity = 'manga' AND field = 'scanlators' AND key = (NEW.source || char(10) || NEW.url) AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'manga', k, 'scanlators', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT (NEW.source || char(10) || NEW.url) AS k) WHERE k IS NOT NULL AND 1;
END;
