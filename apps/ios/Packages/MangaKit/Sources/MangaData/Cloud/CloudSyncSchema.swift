import GRDB

/// Local state for Yorin cloud sync (`contracts/fixtures/sync/README.md`).
///
/// What changed locally comes from the folder sync's change tracking (`sync_changes`, `media_sync_changes`), which
/// triggers fill on every write path. Cloud sync adds two tables:
///
/// - `cloud_sync_rows`: the last copy of each row the server is known to hold (pulled, or pushed by this device),
///   with its `updated_at` on the server's clock. A local row is pushed only when it is newer than that copy, and
///   the copy's `data` keeps fields this app doesn't know, which go back unchanged. `pending` marks pulled rows
///   that won the merge but could not be applied yet (their title, chapter or episode isn't on this device); each
///   sync tries them again.
/// - `cloud_sync_category_tombstones`: categories deleted or renamed here. Category keys are names, so a rename is a
///   tombstone for the old name plus a new row for the new one. Filled by triggers, which `sync_flags.suppress`
///   silences while sync applies the server's changes.
enum CloudSyncSchema {
    static func register(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v9-cloud-sync") { db in
            try db.execute(sql: """
            CREATE TABLE cloud_sync_rows(
                tbl TEXT NOT NULL,
                key TEXT NOT NULL,
                updated_at INTEGER NOT NULL,
                deleted INTEGER NOT NULL DEFAULT 0,
                kind TEXT,
                data TEXT NOT NULL DEFAULT '{}',
                pending INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY(tbl, key)
            ) WITHOUT ROWID;
            CREATE INDEX cloud_sync_rows_pending ON cloud_sync_rows(pending) WHERE pending = 1;

            CREATE TABLE cloud_sync_category_tombstones(
                kind TEXT NOT NULL,
                name TEXT NOT NULL,
                updated_at INTEGER NOT NULL,
                PRIMARY KEY(kind, name)
            ) WITHOUT ROWID;
            """)
            for (table, kind) in [
                ("categories", CloudKeys.mangaCategoryKind),
                ("media_category", CloudKeys.mediaCategoryKind),
            ] {
                try db.execute(sql: tombstoneTrigger(
                    "cloud_\(table)_delete",
                    "AFTER DELETE ON \(table)",
                    kind: kind,
                    when: nil
                ))
                try db.execute(sql: tombstoneTrigger(
                    "cloud_\(table)_rename",
                    "AFTER UPDATE OF name ON \(table)",
                    kind: kind,
                    when: "OLD.name IS NOT NEW.name"
                ))
            }
        }
    }

    static func tombstoneTrigger(_ name: String, _ event: String, kind: String, when: String?) -> String {
        let condition = [SyncSchema.active, when].compactMap(\.self).joined(separator: " AND ")
        let now = SyncSchema.now
        return """
        CREATE TRIGGER \(name) \(event) FOR EACH ROW WHEN \(condition) BEGIN
            INSERT INTO cloud_sync_category_tombstones(kind, name, updated_at) VALUES ('\(kind)', OLD.name, \(now))
            ON CONFLICT(kind, name) DO UPDATE SET updated_at = excluded.updated_at;
        END;
        """
    }
}
