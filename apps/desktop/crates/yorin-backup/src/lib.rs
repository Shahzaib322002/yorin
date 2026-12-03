//! `.tachibk` backups for Yorin desktop (plan §2.6), byte-compatible with the iOS and Android apps.
//!
//! A `.tachibk` is gzipped protobuf in kotlinx.serialization's `ProtoBuf` dialect. The field plan is
//! `docs/media-backup-format.md` (the contract), pinned in iOS `BackupFieldPlan.swift`:
//!
//! - **1 / 2 / 101** manga, categories, sources: written exactly as the pre-media encoder did, so stock
//!   Tachiyomi, J2K and Mihon restore the manga and skip the rest. 100 (old source list) is read only.
//! - **500 = false, 501 / 502 / 503** Aniyomi's anime, anime categories, anime sources, written only when there is
//!   media. Aniyomi's old layout (**3 / 4 / 103**, used when 500 is absent or true) is read, never written; nor
//!   are 504/506.
//! - **7700** `ShioriExtras`: format version, app id, Stremio add-ons, media source repos, media settings. Inside
//!   `BackupAnime` 7700–7703 carry kind, external ids, year and the Stremio ref; `BackupEpisode` 7700 the season.
//!
//! The encoder is a port of iOS `Protobuf.swift` and the model encoders, field order and default-omission rules
//! included, and is checked byte for byte against the golden fixtures in `contracts/fixtures/backup/`.
//!
//! **App id.** The doc lists `shiori-ios` and `shiori-android` and no desktop value; desktop follows the same
//! `shiori-<platform>` scheme ([`DESKTOP_APP_ID`]): the id names the writer for diagnostics only, readers never
//! branch on it, and wire identifiers keep the Shiori names through the Yorin rebrand as bundle ids do.
//!
//! **Gzip.** Gzip bytes differ between zlib builds, so only the uncompressed protobuf is compared in tests.
//! [`decode`] also accepts plain (uncompressed) protobuf, as iOS does.

mod export;
pub mod model;
mod proto;
mod restore;
mod scanlators;

use std::io::{Read, Write};

use serde::Serialize;
use yorin_db::rusqlite::Connection;

pub use model::Backup;
pub use model::{
    BackupAnime, BackupCategory, BackupChapter, BackupEpisode, BackupExternalId, BackupHistory, BackupManga,
    BackupMediaSourceRepo, BackupSetting, BackupSource, BackupStremioAddon, BackupStremioRef, BackupTracking,
    SettingValue, ShioriExtras,
};

/// `ShioriExtras.appId` written by desktop.
pub const DESKTOP_APP_ID: &str = "shiori-desktop";

/// The source id of Stremio items: `md5("stremio/all/1")` taken as any Tachiyomi source id (first 8 bytes,
/// big endian, sign bit cleared).
pub const STREMIO_SOURCE_ID: i64 = 8_425_771_932_667_600_381;

#[derive(Debug, thiserror::Error)]
pub enum Error {
    /// Not a Tachiyomi backup (bad gzip or protobuf). The text is the reason, as iOS' `BackupError.unreadable`.
    #[error("this is not a Tachiyomi backup ({0})")]
    Unreadable(String),
    #[error("database: {0}")]
    Database(#[from] yorin_db::rusqlite::Error),
    #[error("i/o: {0}")]
    Io(#[from] std::io::Error),
}

/// Counts for the restore sheet, from decoding only.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize)]
pub struct BackupPreview {
    pub mangas: u32,
    /// Manga with `favorite` (the ones that land in the library).
    pub library_mangas: u32,
    pub chapters: u32,
    pub categories: u32,
    pub history: u32,
    pub tracks: u32,
    pub sources: u32,
    pub anime: u32,
    pub episodes: u32,
    /// `ShioriExtras.appId` (`shiori-ios`, `shiori-android`, `shiori-desktop`), `None` for other apps' backups.
    pub app_id: Option<String>,
}

/// What to restore. All on by default.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct RestoreOptions {
    /// Manga, categories, chapters, history, tracking, source names.
    pub manga: bool,
    /// Media entries, episodes, media categories/history/tracks, Stremio add-ons and media repos.
    pub media: bool,
    /// Return the backup's media settings in [`RestoreSummary::settings`] for the app to apply.
    pub settings: bool,
}

impl Default for RestoreOptions {
    fn default() -> Self {
        RestoreOptions {
            manga: true,
            media: true,
            settings: true,
        }
    }
}

/// A source id and the name the backup gives it. Ids are strings: source ids exceed 2^53.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize)]
pub struct SourceName {
    pub id: String,
    pub name: String,
}

/// One media setting from `ShioriExtras`, flattened: `value_type` is `bool`, `sint64`, `double`, `string` or
/// `strings`, and exactly the matching `*_value` is set.
#[derive(Debug, Clone, PartialEq, Default, Serialize)]
pub struct RestoredSetting {
    pub key: String,
    pub value_type: String,
    pub bool_value: Option<bool>,
    pub int_value: Option<i64>,
    pub double_value: Option<f64>,
    pub string_value: Option<String>,
    pub strings_value: Option<Vec<String>>,
}

/// What a restore did.
#[derive(Debug, Clone, PartialEq, Default, Serialize)]
pub struct RestoreSummary {
    /// Manga restored (new or merged).
    pub mangas: u32,
    pub chapters_added: u32,
    pub categories_created: u32,
    /// History rows written or merged.
    pub history: u32,
    /// Tracks upserted.
    pub tracks: u32,
    /// Manga sources in the backup, with the backup's names ("" when it gives none).
    pub sources: Vec<SourceName>,
    /// Media entries restored (new or merged).
    pub media: u32,
    pub episodes_added: u32,
    pub media_categories_created: u32,
    pub media_history: u32,
    pub media_tracks: u32,
    pub media_sources: Vec<SourceName>,
    pub stremio_addons_added: u32,
    pub media_repos_added: u32,
    /// Media settings for the app's preferences (empty unless [`RestoreOptions::settings`]).
    pub settings: Vec<RestoredSetting>,
    /// Entries that failed ("title: reason"); everything else was restored.
    pub errors: Vec<String>,
}

/// What an export includes. iOS always writes everything; `Default` matches it (lean episode lists).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct ExportOptions {
    pub categories: bool,
    /// Chapters, and media episodes.
    pub chapters: bool,
    pub history: bool,
    pub tracking: bool,
    /// Media (500–503) and the extras (7700).
    pub media: bool,
    /// Every episode, not only those with state (seen, bookmark, filler, a position or history).
    pub full_episode_lists: bool,
}

impl Default for ExportOptions {
    fn default() -> Self {
        ExportOptions {
            categories: true,
            chapters: true,
            history: true,
            tracking: true,
            media: true,
            full_episode_lists: false,
        }
    }
}

/// What the app knows that the database doesn't (iOS passes the same into `createBackup`).
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ExportContext {
    /// Manga source names by id; they override the `sources` table (installed sources know their name).
    pub source_names: Vec<(i64, String)>,
    /// Media source names by id, for 503 (media sources have no table of names).
    pub media_source_names: Vec<(i64, String)>,
    /// Media settings for `ShioriExtras.settings`.
    pub settings: Vec<BackupSetting>,
}

/// Whether `data` starts with the gzip magic.
pub fn is_gzip(data: &[u8]) -> bool {
    data.len() > 2 && data[0] == 0x1F && data[1] == 0x8B
}

/// Gunzips a `.tachibk`; anything without the gzip magic is returned as is (plain protobuf).
pub fn decompress(data: &[u8]) -> Result<std::borrow::Cow<'_, [u8]>, Error> {
    if !is_gzip(data) {
        return Ok(std::borrow::Cow::Borrowed(data));
    }
    let mut out = Vec::with_capacity(data.len().saturating_mul(4));
    flate2::read::MultiGzDecoder::new(data)
        .read_to_end(&mut out)
        .map_err(|_| Error::Unreadable("could not decompress".into()))?;
    Ok(std::borrow::Cow::Owned(out))
}

/// Gzips protobuf at zlib's default level, as iOS' `Gzip.compress`.
pub fn compress(protobuf: &[u8]) -> Result<Vec<u8>, Error> {
    let mut encoder = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
    encoder.write_all(protobuf)?;
    Ok(encoder.finish()?)
}

/// Reads a `.tachibk` (gzipped protobuf) or plain protobuf.
pub fn decode(bytes: &[u8]) -> Result<Backup, Error> {
    let raw = decompress(bytes)?;
    Backup::from_protobuf(&raw)
}

impl Backup {
    /// The `.tachibk` bytes: gzipped protobuf.
    pub fn encode(&self) -> Result<Vec<u8>, Error> {
        compress(&self.to_protobuf())
    }

    /// Counts for the restore sheet.
    pub fn preview(&self) -> BackupPreview {
        let n = |count: usize| u32::try_from(count).unwrap_or(u32::MAX);
        BackupPreview {
            mangas: n(self.manga.len()),
            library_mangas: n(self.manga.iter().filter(|m| m.favorite).count()),
            chapters: n(self.manga.iter().map(|m| m.chapters.len()).sum()),
            categories: n(self.categories.len()),
            history: n(self.manga.iter().map(|m| m.history.len()).sum()),
            tracks: n(self.manga.iter().map(|m| m.tracking.len()).sum()),
            sources: n(self.sources.len()),
            anime: n(self.anime.len()),
            episodes: n(self.anime.iter().map(|a| a.episodes.len()).sum()),
            app_id: self.extras.as_ref().map(|e| e.app_id.clone()),
        }
    }
}

/// Decodes and counts, for the restore sheet.
pub fn preview(bytes: &[u8]) -> Result<BackupPreview, Error> {
    Ok(decode(bytes)?.preview())
}

/// Milliseconds since 1970.
fn now_millis() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| i64::try_from(d.as_millis()).unwrap_or(i64::MAX))
}

/// Restores `backup` into the database (one transaction), merging with what is there. See `restore.rs` for the
/// rules. New chapters/episodes without a fetch time get the current time.
pub fn restore(conn: &mut Connection, backup: &Backup, options: &RestoreOptions) -> Result<RestoreSummary, Error> {
    restore::restore(conn, backup, options, now_millis())
}

/// [`restore`] with an explicit clock (ms) for new chapters/episodes that carry no fetch time.
pub fn restore_at(
    conn: &mut Connection,
    backup: &Backup,
    options: &RestoreOptions,
    now: i64,
) -> Result<RestoreSummary, Error> {
    restore::restore(conn, backup, options, now)
}

/// Builds the backup from the database, as iOS `createBackup` does.
pub fn build_backup(conn: &Connection, options: &ExportOptions, context: &ExportContext) -> Result<Backup, Error> {
    export::build(conn, options, context)
}

/// The library as a gzipped `.tachibk`.
pub fn export(conn: &Connection, options: &ExportOptions) -> Result<Vec<u8>, Error> {
    export_with(conn, options, &ExportContext::default())
}

/// [`export`] with source names and media settings from the app.
pub fn export_with(conn: &Connection, options: &ExportOptions, context: &ExportContext) -> Result<Vec<u8>, Error> {
    build_backup(conn, options, context)?.encode()
}

/// J2K's file name for a backup made at `millis` (UTC): `tachiyomi_2026-11-10_22-30.tachibk`.
pub fn file_name(millis: i64) -> String {
    let secs = millis.div_euclid(1000);
    let days = secs.div_euclid(86_400);
    let rem = secs.rem_euclid(86_400);
    // Civil date from days since 1970-01-01 (Howard Hinnant's algorithm).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    format!(
        "tachiyomi_{year:04}-{month:02}-{day:02}_{:02}-{:02}.tachibk",
        rem / 3600,
        (rem % 3600) / 60
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gzip_round_trip() {
        let text = "tachiyomi ".repeat(5000).into_bytes();
        let compressed = compress(&text).unwrap();
        assert!(is_gzip(&compressed));
        assert!(compressed.len() < text.len());
        assert_eq!(decompress(&compressed).unwrap().as_ref(), text.as_slice());
    }

    #[test]
    fn rejects_what_is_not_a_backup() {
        assert!(matches!(decode(&[0x1F, 0x8B, 0x00, 0x01]), Err(Error::Unreadable(_))));
    }

    #[test]
    fn plain_protobuf_decodes() {
        let backup = Backup {
            sources: vec![BackupSource::new("S", 42)],
            ..Default::default()
        };
        assert_eq!(decode(&backup.to_protobuf()).unwrap(), backup);
    }

    #[test]
    fn file_name_matches_j2k() {
        assert_eq!(file_name(0), "tachiyomi_1970-01-01_00-00.tachibk");
        assert_eq!(file_name(1_762_813_800_000), "tachiyomi_2025-11-10_22-30.tachibk");
    }
}
