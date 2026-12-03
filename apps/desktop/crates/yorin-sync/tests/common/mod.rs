//! Shared test helpers: a temporary sync folder, devices with their own in-memory database and a hand-set clock
//! (the iOS tests' `SyncTestDevice` / `MediaSyncDevice`).
#![allow(dead_code)]

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};

use yorin_db::rusqlite::{params, Connection};
use yorin_sync::Device;

pub fn fixture(name: &str) -> Vec<u8> {
    std::fs::read(Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/fixtures").join(name)).unwrap()
}

/// A fixture as iOS writes it: one line, no trailing newline.
pub fn fixture_line(name: &str) -> Vec<u8> {
    let mut data = fixture(name);
    while data.last() == Some(&b'\n') {
        data.pop();
    }
    data
}

/// A temporary folder, removed when dropped.
pub struct TempFolder(pub PathBuf);

impl TempFolder {
    pub fn new() -> Self {
        static NEXT: AtomicU32 = AtomicU32::new(0);
        let path = std::env::temp_dir().join(format!(
            "yorin-sync-test-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).unwrap();
        Self(path)
    }

    pub fn devices(&self) -> PathBuf {
        self.0.join("Shiori Sync/devices")
    }

    pub fn media(&self) -> PathBuf {
        self.0.join("Shiori Sync/media")
    }
}

impl Drop for TempFolder {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

pub struct TestDevice {
    pub conn: Connection,
    pub device: Device,
}

impl TestDevice {
    pub fn new(id: &str, name: &str) -> Self {
        Self {
            conn: yorin_db::open_in_memory().unwrap(),
            device: Device {
                install_id: id.into(),
                name: name.into(),
                brand: "Yorin".into(),
                model: "Mac".into(),
                app_version: "0.0.1".into(),
            },
        }
    }

    /// Makes changes from now on look as if they happened at `time` (`sync_flags.clock`, as the iOS tests).
    pub fn at(&self, time: i64) {
        self.conn.execute("UPDATE sync_flags SET clock = ?", [time]).unwrap();
    }

    pub fn run(&mut self, folder: &TempFolder, now: i64) -> yorin_sync::SyncReport {
        yorin_sync::run(&mut self.conn, &folder.0, &self.device, now).unwrap()
    }

    pub fn q<T: yorin_db::rusqlite::types::FromSql>(&self, sql: &str, args: impl yorin_db::rusqlite::Params) -> T {
        self.conn.query_row(sql, args, |r| r.get(0)).unwrap()
    }

    pub fn exec(&self, sql: &str, args: impl yorin_db::rusqlite::Params) {
        self.conn.execute(sql, args).unwrap();
    }

    // MARK: Manga

    /// A manga from source 7 with `chapters` chapters `<url>/c/<n>`, added to the library unless `favorite` is
    /// false (`SyncTestDevice.addManga`).
    pub fn add_manga(&self, url: &str, chapters: i64, favorite: bool) -> i64 {
        self.exec(
            "INSERT INTO mangas (source, url, title, status, favorite, initialized, viewer, hideTitle, chapter_flags, \
             date_added) VALUES (7, ?, ?, 0, 0, 1, 0, 0, 0, 0)",
            params![url, format!("Manga {url}")],
        );
        let id = self.conn.last_insert_rowid();
        for n in (1..=chapters).rev() {
            self.exec(
                "INSERT INTO chapters (manga_id, url, name, read, bookmark, last_page_read, pages_left, \
                 chapter_number, source_order, date_fetch, date_upload) VALUES (?, ?, ?, 0, 0, 0, 0, ?, ?, 0, 0)",
                params![id, format!("{url}/c/{n}"), format!("Ch. {n}"), n as f64, chapters - n],
            );
        }
        if favorite {
            self.exec("UPDATE mangas SET favorite = 1 WHERE _id = ?", [id]);
        }
        id
    }

    pub fn manga_id(&self, url: &str) -> Option<i64> {
        self.conn
            .query_row("SELECT _id FROM mangas WHERE source = 7 AND url = ?", [url], |r| {
                r.get(0)
            })
            .ok()
    }

    pub fn chapter_id(&self, url: &str) -> i64 {
        self.q("SELECT _id FROM chapters WHERE url = ?", [url])
    }

    pub fn chapter_read(&self, url: &str) -> Option<bool> {
        self.conn
            .query_row("SELECT read FROM chapters WHERE url = ?", [url], |r| r.get(0))
            .ok()
    }

    pub fn favorite(&self, url: &str) -> Option<bool> {
        self.conn
            .query_row("SELECT favorite FROM mangas WHERE source = 7 AND url = ?", [url], |r| {
                r.get(0)
            })
            .ok()
    }

    pub fn stamp(&self, table: &str, entity: &str, key: &str, field: &str) -> Option<i64> {
        self.conn
            .query_row(
                &format!("SELECT updated_at FROM {table} WHERE entity = ? AND key = ? AND field = ?"),
                params![entity, key, field],
                |r| r.get(0),
            )
            .ok()
    }

    pub fn position(&self) -> yorin_sync::model::SyncPositionDevice {
        yorin_sync::model::SyncPositionDevice {
            id: self.device.install_id.clone(),
            name: self.device.name.clone(),
        }
    }

    /// Takes in the others' published manga state, as a sync does (`SyncTestDevice.sync(with:)`).
    pub fn sync_with(&mut self, others: &[&TestDevice]) -> yorin_sync::SyncApplyReport {
        let snapshots: Vec<_> = others
            .iter()
            .map(|o| yorin_sync::manga_snapshot(&o.conn, Some(&o.position())).unwrap())
            .collect();
        let refs: Vec<_> = snapshots.iter().collect();
        let me = self.position();
        yorin_sync::apply_manga(&mut self.conn, &refs, Some(&me)).unwrap().0
    }

    // MARK: Media

    /// A show from source 9 with `episodes` episodes `<url>/e/<n>` (`MediaSyncDevice.addShow`).
    pub fn add_show(&self, url: &str, episodes: i64, favorite: bool) -> i64 {
        self.exec(
            "INSERT INTO media (source_id, url, title) VALUES (9, ?, ?)",
            params![url, format!("Show {url}")],
        );
        let id = self.conn.last_insert_rowid();
        for n in 1..=episodes {
            self.exec(
                "INSERT INTO media_episode (media_id, url, name, episode_number) VALUES (?, ?, ?, ?)",
                params![id, format!("{url}/e/{n}"), format!("E{n}"), n as f64],
            );
        }
        if favorite {
            self.exec("UPDATE media SET favorite = 1, date_added = 1000 WHERE _id = ?", [id]);
        }
        id
    }

    pub fn media_id(&self, url: &str) -> Option<i64> {
        self.conn
            .query_row("SELECT _id FROM media WHERE source_id = 9 AND url = ?", [url], |r| {
                r.get(0)
            })
            .ok()
    }

    pub fn episode_id(&self, url: &str) -> i64 {
        self.q("SELECT _id FROM media_episode WHERE url = ?", [url])
    }

    /// The player's progress save: position, duration, history.
    pub fn watch(&self, url: &str, position: i64, duration: i64, watched: i64, at: i64) {
        let id = self.episode_id(url);
        self.exec(
            "UPDATE media_episode SET position_ms = ?, duration_ms = ? WHERE _id = ?",
            params![position, duration, id],
        );
        self.exec(
            "INSERT INTO media_history (episode_id, last_seen, watch_duration_ms) VALUES (?, ?, ?) \
             ON CONFLICT(episode_id) DO UPDATE SET last_seen = excluded.last_seen, \
             watch_duration_ms = watch_duration_ms + excluded.watch_duration_ms",
            params![id, at, watched],
        );
    }

    pub fn sync_media_with(&mut self, others: &[&TestDevice]) -> yorin_sync::MediaSyncApplyReport {
        let snapshots: Vec<_> = others
            .iter()
            .map(|o| yorin_sync::media_snapshot(&o.conn, Some(&o.position())).unwrap())
            .collect();
        let refs: Vec<_> = snapshots.iter().collect();
        let me = self.position();
        yorin_sync::apply_media(&mut self.conn, &refs, Some(&me)).unwrap().0
    }
}
