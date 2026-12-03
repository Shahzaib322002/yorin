-- Yorin account sync (contracts/fixtures/sync/README.md). `desktop_cloud_row` is the last state of each cloud row this
-- device knows: pulled from the server or pushed from here. A local row whose content differs from it (and changed
-- later, by the sync_changes stamps) is "changed since pushed"; `applied` is 0 while a pulled row still has to reach
-- the local tables (a chapter or episode that isn't listed here yet). `key` is the item_key, item_key + "\n" +
-- unit_key, or the category_key. Times are ms on the server's clock.
CREATE TABLE desktop_cloud_row(
    tbl TEXT NOT NULL,
    key TEXT NOT NULL,
    kind TEXT,
    data TEXT NOT NULL DEFAULT '{}',
    updated_at INTEGER NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0,
    applied INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY(tbl, key)
) WITHOUT ROWID;
CREATE INDEX desktop_cloud_row_pending ON desktop_cloud_row(tbl) WHERE applied = 0;
-- The account's sync state: user id, pull cursor, clock offset, last sync, activity already posted.
CREATE TABLE desktop_cloud_meta(
    key TEXT NOT NULL PRIMARY KEY,
    value TEXT NOT NULL
) WITHOUT ROWID;
