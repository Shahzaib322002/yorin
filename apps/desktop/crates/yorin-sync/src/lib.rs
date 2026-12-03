//! Yorin's folder sync with the phones (plan §2.7), byte-compatible with the iOS "Shiori Sync" folder:
//!
//! ```text
//! <picked folder>/Shiori Sync/
//!   devices/<installID>.json        manga, categories, extras (MangaSync format 3; plain JSON, gzip also read)
//!   covers/<name>.jpg               custom covers, named by content (written by phones; desktop only reads)
//!   media/<installID>.json.gz       anime, TV, movies (docs/media-sync.md)
//! ```
//!
//! A port of iOS `MangaData/Sync/*.swift` and `MangaSync/*.swift`: each device writes only its own files and reads
//! every other one; per field the latest change wins (`merge`); changes taken from other devices land with their
//! times because the change-tracking triggers are suppressed while sync writes (`sync_flags.suppress`).
//!
//! **Extras.** Desktop has no iOS app settings and no custom covers, so it publishes no extras (`"x"` left out,
//! as a device without an extras store does on iOS). Other devices' merged settings and covers are read and the
//! covers are reported ([`SyncReport::remote_covers`]), so nothing of theirs is lost or changed.

mod engine;
mod file;
mod folder;
#[doc(hidden)]
pub mod json;
mod manga_db;
mod media_db;
pub mod media_model;
pub mod merge;
pub mod model;
mod position;
mod stamps;

pub use engine::{run, Device, RemoteCover, RemoteDevice, SyncReport, HEARTBEAT_MS};
pub use file::{FileError, MediaSyncFile, SyncDevice, SyncFile};
pub use folder::{forget_device, is_placeholder, placeholder_target, SyncFolder, DIRECTORY_NAME};
pub use manga_db::{apply_manga, manga_snapshot, SyncApplyReport};
pub use media_db::{apply_media, media_snapshot, MediaSyncApplyReport};
pub use position::{manga_position_hint, media_position_hint, watch_clock, PositionHint};

/// A sync that could not run (a database or folder error). Unreadable or newer files from other devices are
/// not errors: they are reported in [`SyncReport`].
#[derive(Debug, thiserror::Error)]
pub enum SyncError {
    #[error("database: {0}")]
    Db(#[from] yorin_db::rusqlite::Error),
    #[error("{path}: {source}")]
    Io {
        path: String,
        #[source]
        source: std::io::Error,
    },
}

impl SyncError {
    pub(crate) fn io(path: &std::path::Path, source: std::io::Error) -> Self {
        Self::Io {
            path: path.display().to_string(),
            source,
        }
    }
}
