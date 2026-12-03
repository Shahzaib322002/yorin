//! "Continue from page 23 · iPhone" / "Continue at 12:31 · iPad": the latest position on any device and the
//! device that set it, offered when another device set it (`AppDatabase.latestReadingPosition` in
//! `SyncPosition.swift`, `AppDatabase.latestWatchPosition` in `MediaSyncApply.swift`, and the app's
//! `ReadingPositionSync.hint` / `WatchPositionSync.hint`).

use serde::Serialize;
use yorin_db::rusqlite::{Connection, OptionalExtension};

use crate::model::{Millis, SyncPositionDevice};
use crate::stamps::{self, PositionEntry};
use crate::SyncError;

/// Another device's position, as the detail page offers it.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct PositionHint {
    /// `chapters._id` or `media_episode._id`.
    pub chapter_or_episode_id: i64,
    /// The chapter's or episode's name.
    pub name: String,
    /// The episode number (media only; iOS `WatchContinueHint.episodeNumber`).
    pub episode_number: Option<f64>,
    /// What iOS shows, without the "· 5 min ago" the manga page appends from `updated_at_ms`:
    /// "Continue from page 23 · iPhone" or "Continue at 12:31 · iPad".
    pub label: String,
    /// The zero-based page index (`chapters.last_page_read`) or milliseconds into the episode.
    pub position: i64,
    pub device_id: String,
    /// "another device" when the device sent no name, as iOS.
    pub device_name: String,
    pub updated_at_ms: Millis,
}

/// The manga's latest reading position when another device set it, in a chapter not read, past its first page
/// (`ReadingPositionSync.hint`). `own_install_id` is this install, never offered to itself.
pub fn manga_position_hint(
    conn: &Connection,
    manga_id: i64,
    own_install_id: &str,
) -> Result<Option<PositionHint>, SyncError> {
    let row = conn
        .query_row(
            "SELECT c._id, c.name, c.last_page_read, c.read, s.updated_at, \
                d.device_id, d.device_name, d.updated_at AS device_at \
             FROM chapters c \
             JOIN mangas m ON m._id = c.manga_id \
             JOIN sync_changes s ON s.entity = 'chapter' AND s.field = 'lastPage' \
                AND s.key = m.source || char(10) || m.url || char(10) || c.url \
             LEFT JOIN sync_position_devices d ON d.key = s.key \
             WHERE c.manga_id = ? ORDER BY s.updated_at DESC LIMIT 1",
            [manga_id],
            |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, i64>(2)?,
                    r.get::<_, bool>(3)?,
                    r.get::<_, i64>(4)?,
                    r.get::<_, Option<String>>(5)?,
                    r.get::<_, Option<String>>(6)?,
                    r.get::<_, Option<i64>>(7)?,
                ))
            },
        )
        .optional()?;
    let Some((id, name, page, read, stamp, device_id, device_name, device_at)) = row else {
        return Ok(None);
    };
    let Some(device) = other_device(device_id, device_name, device_at, stamp, own_install_id) else {
        return Ok(None);
    };
    if read || page <= 0 {
        return Ok(None);
    }
    let device_name = display_name(&device);
    Ok(Some(PositionHint {
        chapter_or_episode_id: id,
        name,
        episode_number: None,
        label: format!("Continue from page {} · {device_name}", page + 1),
        position: page,
        device_id: device.id,
        device_name,
        updated_at_ms: stamp,
    }))
}

/// The entry's latest watch position when another device set it, in an episode not seen, at least 5 s in
/// (`WatchPositionSync.hint`).
pub fn media_position_hint(
    conn: &Connection,
    media_id: i64,
    own_install_id: &str,
) -> Result<Option<PositionHint>, SyncError> {
    let row = conn
        .query_row(
            "SELECT e._id, e.name, e.episode_number, e.position_ms, e.seen, s.updated_at, \
                d.device_id, d.device_name, d.updated_at AS device_at \
             FROM media_episode e \
             JOIN media m ON m._id = e.media_id \
             JOIN media_sync_changes s ON s.entity = 'episode' AND s.field = 'position' \
                AND s.key = m.source_id || char(10) || m.url || char(10) || e.url \
             LEFT JOIN media_sync_position_devices d ON d.key = s.key \
             WHERE e.media_id = ? ORDER BY s.updated_at DESC LIMIT 1",
            [media_id],
            |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, f64>(2)?,
                    r.get::<_, i64>(3)?,
                    r.get::<_, bool>(4)?,
                    r.get::<_, i64>(5)?,
                    r.get::<_, Option<String>>(6)?,
                    r.get::<_, Option<String>>(7)?,
                    r.get::<_, Option<i64>>(8)?,
                ))
            },
        )
        .optional()?;
    let Some((id, name, number, position, seen, stamp, device_id, device_name, device_at)) = row else {
        return Ok(None);
    };
    let Some(device) = other_device(device_id, device_name, device_at, stamp, own_install_id) else {
        return Ok(None);
    };
    if seen || position < 5000 {
        return Ok(None);
    }
    let device_name = display_name(&device);
    Ok(Some(PositionHint {
        chapter_or_episode_id: id,
        name,
        episode_number: Some(number),
        label: format!("Continue at {} · {device_name}", watch_clock(position)),
        position,
        device_id: device.id,
        device_name,
        updated_at_ms: stamp,
    }))
}

/// "12:31", "1:02:05" (`WatchContinueHint.clock`).
pub fn watch_clock(ms: i64) -> String {
    let total = (ms / 1000).max(0);
    let (hours, minutes, seconds) = (total / 3600, total % 3600 / 60, total % 60);
    if hours > 0 {
        format!("{hours}:{minutes:02}:{seconds:02}")
    } else {
        format!("{minutes}:{seconds:02}")
    }
}

/// The other device behind a position stamped at `stamp`: set only when the recorded entry is for that same
/// change (a newer local change has no row), and not this install.
fn other_device(
    device_id: Option<String>,
    device_name: Option<String>,
    device_at: Option<i64>,
    stamp: Millis,
    own_install_id: &str,
) -> Option<SyncPositionDevice> {
    let entry =
        device_id.map(|id| PositionEntry::from_row(id, device_name.unwrap_or_default(), device_at.unwrap_or(0)));
    stamps::position_device(entry.as_ref(), stamp, None).filter(|d| d.id != own_install_id)
}

fn display_name(device: &SyncPositionDevice) -> String {
    if device.name.is_empty() {
        "another device".to_owned()
    } else {
        device.name.clone()
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn clock() {
        assert_eq!(super::watch_clock(751_000), "12:31");
        assert_eq!(super::watch_clock(3_725_000), "1:02:05");
        assert_eq!(super::watch_clock(-5), "0:00");
    }
}
