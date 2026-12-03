//! One sync (`SyncEngine.swift`): read every other device's files, merge them into the database, publish this
//! device's merged state; the same for media. Safe to run any number of times on any number of devices: merging
//! is idempotent and each device writes only its own files.

use std::path::Path;

use serde::Serialize;
use yorin_db::rusqlite::Connection;

use crate::file::{FileError, MediaSyncFile, SyncDevice, SyncFile};
use crate::folder::{file_name, SyncFolder};
use crate::manga_db::{self, SyncApplyReport};
use crate::media_db::{self, MediaSyncApplyReport};
use crate::model::{Millis, SyncExtras, SyncPositionDevice};
use crate::SyncError;

/// An unchanged file is still rewritten after this long, so the others see the device is alive
/// (`SyncEngine.heartbeat`, 6 h).
pub const HEARTBEAT_MS: i64 = 6 * 3600 * 1000;

/// This install, as it appears in the folder.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Device {
    /// Random, made once per install.
    pub install_id: String,
    /// "MacBook Pro".
    pub name: String,
    /// The app, e.g. "Yorin".
    pub brand: String,
    pub model: String,
    pub app_version: String,
}

impl Device {
    fn sync_device(&self) -> SyncDevice {
        SyncDevice {
            install_id: self.install_id.clone(),
            name: self.name.clone(),
            brand: self.brand.clone(),
            model: self.model.clone(),
            app_version: self.app_version.clone(),
        }
    }

    fn position_device(&self) -> SyncPositionDevice {
        SyncPositionDevice {
            id: self.install_id.clone(),
            name: self.name.clone(),
        }
    }
}

/// Another device seen in the folder (`SyncPeer`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct RemoteDevice {
    pub id: String,
    pub name: String,
    pub brand: String,
    pub model: String,
    pub app_version: String,
    /// When it last wrote its manga file (or its media file, for a device seen only there), in milliseconds.
    pub written_at: Millis,
    /// Manga in its library.
    pub library_count: u32,
}

/// Another device's custom cover (or its reset) for a manga, merged across devices. Desktop has no custom
/// covers yet; this is what a future cover store would take in (`AppSyncExtras.applyCover`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct RemoteCover {
    pub source: i64,
    pub url: String,
    /// The JPEG's name in `covers/<name>.jpg` (see [`SyncFolder::cover_path`]); `None` once reset.
    pub name: Option<String>,
    pub updated_at: Millis,
}

/// What a sync did.
#[derive(Debug, Clone, Default, PartialEq, Serialize)]
pub struct SyncReport {
    pub devices_read: Vec<RemoteDevice>,
    /// iCloud placeholders (`.<name>.icloud`) skipped, read on a later sync.
    pub pending_placeholders: u32,
    /// Their names (`media/` prefixed for media files).
    pub pending: Vec<String>,
    /// Files with `mr` newer than this reader, each with iOS's message.
    pub skipped_newer: Vec<String>,
    pub wrote_manga: bool,
    pub wrote_media: bool,
    /// Whether anything here changed from the other devices.
    pub changed_local: bool,
    pub manga: SyncApplyReport,
    pub media: MediaSyncApplyReport,
    /// The other devices' custom covers, merged.
    pub remote_covers: Vec<RemoteCover>,
    /// Files that could not be read, with why.
    pub errors: Vec<String>,
}

/// One full pass, as iOS `SyncEngine.run` (manga, then media): read every other device's files, merge into the
/// database, write this device's files (skipped when unchanged, except the 6 h heartbeat). `folder` is the folder
/// the user picked; `Shiori Sync` is created inside it.
pub fn run(conn: &mut Connection, folder: &Path, device: &Device, now_ms: i64) -> Result<SyncReport, SyncError> {
    let folder = SyncFolder::new(folder);
    let me = device.sync_device();
    let position = device.position_device();
    let mut report = SyncReport::default();

    // Manga.
    let listing = folder.list()?;
    report.pending.extend(listing.pending.iter().cloned());
    let own_name = SyncFolder::file_name(&device.install_id);
    let mut remotes: Vec<SyncFile> = Vec::new();
    let mut own: Option<SyncFile> = None;
    for path in &listing.ready {
        let name = file_name(path);
        let is_own = name == own_name;
        match read(path).and_then(|data| SyncFile::decode(&data)) {
            Ok(file) if is_own => own = Some(file),
            Ok(file) if file.device.install_id == device.install_id => {}
            Ok(file) => remotes.push(file),
            // Our own file unreadable is not a problem: it is about to be rewritten.
            Err(_) if is_own => {}
            Err(error) => report_problem(&mut report, &name, error),
        }
    }
    let snapshots: Vec<_> = remotes.iter().map(|f| &f.snapshot).collect();
    let (manga_report, snapshot) = manga_db::apply_manga(conn, &snapshots, Some(&position))?;
    let extras = SyncExtras::merge(remotes.iter().filter_map(|f| f.extras.as_ref()));
    report.remote_covers = extras
        .covers
        .iter()
        .filter_map(|(key, stamped)| {
            let key = SyncExtras::manga_key(key)?;
            Some(RemoteCover {
                source: key.source,
                url: key.url,
                name: stamped.value.clone(),
                updated_at: stamped.updated_at,
            })
        })
        .collect();
    // Desktop keeps no settings or covers of its own, so it publishes no extras.
    let file = SyncFile::new(me.clone(), now_ms, snapshot, None);
    let unchanged = own.as_ref().is_some_and(|previous| {
        previous.snapshot == file.snapshot
            && previous.extras == file.extras
            && previous.device == file.device
            && previous.format == file.format
            && now_ms - previous.written_at < HEARTBEAT_MS
    });
    if !unchanged {
        folder.write(&file.encoded(), &device.install_id)?;
        report.wrote_manga = true;
    }
    report.devices_read = remotes
        .iter()
        .map(|f| RemoteDevice {
            id: f.device.install_id.clone(),
            name: f.device.name.clone(),
            brand: f.device.brand.clone(),
            model: f.device.model.clone(),
            app_version: f.device.app_version.clone(),
            written_at: f.written_at,
            library_count: f.snapshot.manga.iter().filter(|m| m.library.value.favorite).count() as u32,
        })
        .collect();

    // Media.
    let listing = folder.list_media()?;
    report
        .pending
        .extend(listing.pending.iter().map(|p| format!("media/{p}")));
    let own_name = SyncFolder::media_file_name(&device.install_id);
    let mut remotes: Vec<MediaSyncFile> = Vec::new();
    let mut own: Option<MediaSyncFile> = None;
    for path in &listing.ready {
        let name = file_name(path);
        let is_own = name == own_name;
        match read(path).and_then(|data| MediaSyncFile::decode(&data)) {
            Ok(file) if is_own => own = Some(file),
            Ok(file) if file.device.install_id == device.install_id => {}
            Ok(file) => remotes.push(file),
            Err(_) if is_own => {}
            Err(error) => report_problem(&mut report, &format!("media/{name}"), error),
        }
    }
    let snapshots: Vec<_> = remotes.iter().map(|f| &f.snapshot).collect();
    let (media_report, snapshot) = media_db::apply_media(conn, &snapshots, Some(&position))?;
    let file = MediaSyncFile::new(me, now_ms, snapshot);
    // A device that has never had any media writes no media file.
    let skip = match &own {
        Some(previous) => {
            previous.snapshot == file.snapshot
                && previous.device == file.device
                && previous.format == file.format
                && now_ms - previous.written_at < HEARTBEAT_MS
        }
        None => file.snapshot.is_empty(),
    };
    if !skip {
        folder.write_media(&file.encoded(), &device.install_id)?;
        report.wrote_media = true;
    }
    for remote in &remotes {
        match report
            .devices_read
            .iter_mut()
            .find(|d| d.id == remote.device.install_id)
        {
            Some(known) => known.written_at = known.written_at.max(remote.written_at),
            None => report.devices_read.push(RemoteDevice {
                id: remote.device.install_id.clone(),
                name: remote.device.name.clone(),
                brand: remote.device.brand.clone(),
                model: remote.device.model.clone(),
                app_version: remote.device.app_version.clone(),
                written_at: remote.written_at,
                library_count: 0,
            }),
        }
    }

    report.pending_placeholders = report.pending.len() as u32;
    report.changed_local = manga_report.total() > 0 || media_report.total() > 0;
    report.manga = manga_report;
    report.media = media_report;
    Ok(report)
}

fn read(path: &Path) -> Result<Vec<u8>, FileError> {
    std::fs::read(path).map_err(|e| FileError::Invalid(e.to_string()))
}

fn report_problem(report: &mut SyncReport, name: &str, error: FileError) {
    match error {
        FileError::NewerFormat { .. } => report.skipped_newer.push(format!("{name}: {error}")),
        FileError::Invalid(_) => report.errors.push(format!("{name}: {error}")),
    }
}
