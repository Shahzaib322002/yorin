//! Yorin database (plan §2.5): SQLite with the iOS schema, so queries, backups and shared fixtures line up.
//!
//! The migrations are the iOS GRDB migrations, exported statement by statement from `apps/ios` MangaData by
//! `tools/export-schema` into `migrations/*.sql` (one file per GRDB identifier, never edited by hand). They are
//! recorded in GRDB's own `grdb_migrations` table, so a database file moves between the apps and each one only
//! runs what it is missing. Desktop-only migrations use the `v900+` namespace so iOS migrations never collide.
//!
//! rusqlite (bundled SQLite) rather than sqlx: the API is synchronous and cheap (callers use
//! `spawn_blocking`), no build-time database is needed, and the GRDB-compatible migrator is a few lines.

use std::path::Path;

use rusqlite::{Connection, OptionalExtension};

pub mod downloads;
pub mod manga;
pub mod media;
pub mod nuvio;
pub mod titles;
pub mod track;

pub use rusqlite;

/// A migration, named after the iOS GRDB identifier it mirrors.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Migration {
    pub id: &'static str,
    pub sql: &'static str,
}

macro_rules! migration {
    ($id:literal, $file:literal) => {
        Migration {
            id: $id,
            sql: include_str!(concat!("../migrations/", $file)),
        }
    };
}

/// Every migration in order: the iOS ones (same identifiers and order as `Schema.migrator()`), then `v900+`.
pub const MIGRATIONS: &[Migration] = &[
    migration!("v1-j2k-20", "001_v1-j2k-20.sql"),
    migration!("v2-source-names", "002_v2-source-names.sql"),
    migration!("v3-custom-manga-info", "003_v3-custom-manga-info.sql"),
    migration!("v4-sync-tracking", "004_v4-sync-tracking.sql"),
    migration!("v5-sync-category-sort", "005_v5-sync-category-sort.sql"),
    migration!("v6-sync-position-devices", "006_v6-sync-position-devices.sql"),
    migration!("v7-sync-excluded-scanlators", "007_v7-sync-excluded-scanlators.sql"),
    migration!("habits-reading-log", "008_habits-reading-log.sql"),
    migration!("v100-media-core", "009_v100-media-core.sql"),
    migration!("v101-media-sources", "010_v101-media-sources.sql"),
    migration!("v102-media-sync", "011_v102-media-sync.sql"),
    migration!("v8-title-alias", "012_v8-title-alias.sql"),
    migration!("v900-desktop-manga", "desktop/900_v900-desktop-manga.sql"),
    migration!("v901-desktop-media", "desktop/901_v901-desktop-media.sql"),
    migration!("v902-desktop-tracking", "desktop/902_v902-desktop-tracking.sql"),
    migration!("v903-desktop-downloads", "desktop/903_v903-desktop-downloads.sql"),
    migration!(
        "v904-desktop-auto-downloads",
        "desktop/904_v904-desktop-auto-downloads.sql"
    ),
    migration!("v905-desktop-quick-play", "desktop/905_v905-desktop-quick-play.sql"),
    migration!("v906-desktop-cloud", "desktop/906_v906-desktop-cloud.sql"),
    migration!(
        "v907-desktop-library-update",
        "desktop/907_v907-desktop-library-update.sql"
    ),
    migration!("v908-desktop-nuvio", "desktop/908_v908-desktop-nuvio.sql"),
    migration!(
        "v909-desktop-media-category-section",
        "desktop/909_v909-desktop-media-category-section.sql"
    ),
];

/// Desktop-only migrations live in the `v900+` namespace so iOS migrations never collide.
pub fn is_desktop_only(id: &str) -> bool {
    id.strip_prefix('v')
        .and_then(|rest| rest.split('-').next())
        .and_then(|n| n.parse::<u32>().ok())
        .is_some_and(|n| n >= 900)
}

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("sqlite: {0}")]
    Sqlite(#[from] rusqlite::Error),
    /// The file was migrated by a newer app (another device or a newer iOS build). Opening it could lose data.
    #[error("the database has migrations this version does not know: {0:?}")]
    NewerSchema(Vec<String>),
    #[error("migration {id} left foreign key violations")]
    ForeignKeys { id: &'static str },
}

pub type Result<T> = std::result::Result<T, Error>;

/// Opens (or creates) the database at `path` and brings it to the latest schema.
pub fn open(path: impl AsRef<Path>) -> Result<Connection> {
    let mut conn = Connection::open(path)?;
    configure(&conn)?;
    conn.pragma_update(None, "journal_mode", "WAL")?;
    migrate(&mut conn)?;
    Ok(conn)
}

/// An in-memory database at the latest schema (tests and previews).
pub fn open_in_memory() -> Result<Connection> {
    let mut conn = Connection::open_in_memory()?;
    configure(&conn)?;
    migrate(&mut conn)?;
    Ok(conn)
}

/// The connection settings GRDB uses on iOS: foreign keys on, a busy timeout instead of instant SQLITE_BUSY.
fn configure(conn: &Connection) -> Result<()> {
    conn.pragma_update(None, "foreign_keys", true)?;
    conn.busy_timeout(std::time::Duration::from_secs(5))?;
    Ok(())
}

/// Identifiers already applied, in `grdb_migrations` (created if missing, with GRDB's exact definition).
pub fn applied(conn: &Connection) -> Result<Vec<String>> {
    conn.execute_batch("CREATE TABLE IF NOT EXISTS grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY)")?;
    let mut stmt = conn.prepare("SELECT identifier FROM grdb_migrations")?;
    let ids = stmt
        .query_map([], |r| r.get(0))?
        .collect::<rusqlite::Result<Vec<String>>>()?;
    Ok(ids)
}

/// Runs the missing migrations, each in its own transaction with a foreign key check before commit (as GRDB
/// does). Returns the identifiers it ran. Running it again is a no-op.
pub fn migrate(conn: &mut Connection) -> Result<Vec<&'static str>> {
    let done = applied(conn)?;
    let unknown: Vec<String> = done
        .iter()
        .filter(|id| !MIGRATIONS.iter().any(|m| m.id == id.as_str()))
        .cloned()
        .collect();
    if !unknown.is_empty() {
        return Err(Error::NewerSchema(unknown));
    }
    let mut ran = Vec::new();
    for m in MIGRATIONS.iter().filter(|m| !done.iter().any(|d| d == m.id)) {
        let tx = conn.transaction()?;
        tx.execute_batch(m.sql)?;
        let violation: Option<String> = tx.query_row("PRAGMA foreign_key_check", [], |r| r.get(0)).optional()?;
        if violation.is_some() {
            return Err(Error::ForeignKeys { id: m.id });
        }
        tx.execute("INSERT INTO grdb_migrations (identifier) VALUES (?1)", [m.id])?;
        tx.commit()?;
        ran.push(m.id);
    }
    Ok(ran)
}

/// The schema as SQLite stores it, in the format of `migrations/schema.snapshot` (exported from iOS).
pub fn schema_snapshot(conn: &Connection) -> Result<String> {
    let mut stmt = conn.prepare(
        "SELECT type, name, tbl_name, sql FROM sqlite_master \
         WHERE name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' AND name NOT LIKE 'desktop\\_%' ESCAPE '\\' \
         ORDER BY type, name",
    )?;
    let rows = stmt
        .query_map([], |r| {
            let sql: Option<String> = r.get(3)?;
            Ok(format!(
                "{} {} ON {}\n{}\n",
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
                sql.unwrap_or_else(|| "-".into())
            ))
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows.join("\n"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn desktop_namespace() {
        assert!(is_desktop_only("v900-desktop-downloads"));
        assert!(!is_desktop_only("v101-media-sources"));
        assert!(!is_desktop_only("habits-reading-log"));
        assert!(!is_desktop_only("nonsense"));
    }

    #[test]
    fn ids_are_unique() {
        let mut ids: Vec<_> = MIGRATIONS.iter().map(|m| m.id).collect();
        ids.sort_unstable();
        ids.dedup();
        assert_eq!(ids.len(), MIGRATIONS.len());
    }

    /// Every exported file is listed, in file order, so a re-export that adds an iOS migration fails here first.
    #[test]
    fn every_exported_file_is_listed() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("migrations");
        let mut files: Vec<String> = std::fs::read_dir(dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().into_string().unwrap())
            .filter(|n| n.ends_with(".sql"))
            .collect();
        files.sort();
        let ids: Vec<String> = files
            .iter()
            .map(|f| f.trim_end_matches(".sql").split_once('_').unwrap().1.to_string())
            .collect();
        let listed: Vec<String> = MIGRATIONS
            .iter()
            .filter(|m| !is_desktop_only(m.id))
            .map(|m| m.id.to_string())
            .collect();
        assert_eq!(ids, listed);
    }

    #[test]
    fn fresh_database_reaches_the_ios_schema() {
        let conn = open_in_memory().unwrap();
        assert_eq!(applied(&conn).unwrap().len(), MIGRATIONS.len());
        let expected = include_str!("../migrations/schema.snapshot");
        assert_eq!(schema_snapshot(&conn).unwrap().trim_end(), expected.trim_end());
    }

    #[test]
    fn migrating_twice_is_a_no_op() {
        let dir = std::env::temp_dir().join(format!("yorin-db-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("yorin.db");
        let _ = std::fs::remove_file(&path);
        let before = {
            let conn = open(&path).unwrap();
            let mode: String = conn.query_row("PRAGMA journal_mode", [], |r| r.get(0)).unwrap();
            assert_eq!(mode, "wal");
            schema_snapshot(&conn).unwrap()
        };
        let mut conn = open(&path).unwrap();
        assert!(migrate(&mut conn).unwrap().is_empty());
        assert_eq!(schema_snapshot(&conn).unwrap(), before);
        drop(conn);
        std::fs::remove_dir_all(dir).unwrap();
    }

    /// A database stopped halfway (an older app) continues from where it is, keeping its rows.
    #[test]
    fn partial_database_continues() {
        let mut conn = Connection::open_in_memory().unwrap();
        configure(&conn).unwrap();
        applied(&conn).unwrap();
        for m in &MIGRATIONS[..3] {
            conn.execute_batch(m.sql).unwrap();
            conn.execute("INSERT INTO grdb_migrations VALUES (?1)", [m.id]).unwrap();
        }
        conn.execute(
            "INSERT INTO categories(_id, name, sort, flags, manga_order) VALUES (1, 'Reading', 0, 0, '')",
            [],
        )
        .unwrap();
        let ran = migrate(&mut conn).unwrap();
        assert_eq!(ran.len(), MIGRATIONS.len() - 3);
        // v4 gave the existing category a sync identity.
        let uuid: Option<String> = conn
            .query_row("SELECT sync_uuid FROM categories WHERE _id = 1", [], |r| r.get(0))
            .unwrap();
        assert_eq!(uuid.map(|u| u.len()), Some(32));
    }

    #[test]
    fn newer_schema_is_refused() {
        let mut conn = open_in_memory().unwrap();
        conn.execute("INSERT INTO grdb_migrations VALUES ('v999-from-the-future')", [])
            .unwrap();
        assert!(matches!(migrate(&mut conn), Err(Error::NewerSchema(ids)) if ids == ["v999-from-the-future"]));
    }

    /// The sync triggers work: a favourite manga stamps `sync_changes`, and the suppress flag silences them.
    #[test]
    fn sync_triggers_fire() {
        let conn = open_in_memory().unwrap();
        conn.execute("UPDATE sync_flags SET clock = 1234", []).unwrap();
        conn.execute(
            "INSERT INTO mangas(source, url, title, status, favorite, initialized, viewer, hideTitle, chapter_flags) \
             VALUES (1, '/m/1', 'Frieren', 0, 1, 1, 0, 0, 0)",
            [],
        )
        .unwrap();
        let (key, at): (String, i64) = conn
            .query_row(
                "SELECT key, updated_at FROM sync_changes WHERE entity = 'manga' AND field = 'favorite'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .unwrap();
        assert_eq!((key.as_str(), at), ("1\n/m/1", 1234));
        conn.execute("UPDATE sync_flags SET suppress = 1", []).unwrap();
        conn.execute("UPDATE mangas SET viewer = 2", []).unwrap();
        let n: i64 = conn
            .query_row("SELECT count(*) FROM sync_changes WHERE field = 'viewer'", [], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(n, 0);
    }

    #[test]
    fn foreign_keys_cascade() {
        let conn = open_in_memory().unwrap();
        conn.execute(
            "INSERT INTO media(_id, source_id, url, title) VALUES (1, 7, '/a', 'Show')",
            [],
        )
        .unwrap();
        conn.execute(
            "INSERT INTO media_episode(media_id, url, name) VALUES (1, '/a/1', 'E1')",
            [],
        )
        .unwrap();
        conn.execute("DELETE FROM media WHERE _id = 1", []).unwrap();
        let n: i64 = conn
            .query_row("SELECT count(*) FROM media_episode", [], |r| r.get(0))
            .unwrap();
        assert_eq!(n, 0);
    }
}
