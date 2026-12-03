-- GRDB migration "v5-sync-category-sort", exported from apps/ios MangaData by tools/export-schema. Do not edit.

CREATE TRIGGER sync_categories_sort AFTER UPDATE OF manga_order ON categories FOR EACH ROW WHEN (SELECT suppress FROM sync_flags WHERE id = 1) = 0 AND (length(OLD.manga_order) <= 1 OR length(NEW.manga_order) <= 1) AND OLD.manga_order IS NOT NEW.manga_order BEGIN
DELETE FROM sync_changes WHERE entity = 'category' AND field = 'sort' AND key = NEW.sync_uuid AND 1;
INSERT INTO sync_changes(entity, key, field, updated_at)
    SELECT 'category', k, 'sort', COALESCE((SELECT clock FROM sync_flags WHERE id = 1), CAST((julianday('now') - 2440587.5) * 86400000.0 AS INTEGER)) FROM (SELECT NEW.sync_uuid AS k) WHERE k IS NOT NULL AND 1;
END;
