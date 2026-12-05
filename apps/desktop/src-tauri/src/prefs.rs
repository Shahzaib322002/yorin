//! Settings the Rust side acts on in the background (downloads, notifications, the tray, folder sync, automatic
//! backups), in `<app data>/core-prefs.json`. The webview's own settings (`settings.json`) stay UI-only; these are
//! read and written through `core_prefs_get` / `core_prefs_set` so the background jobs never wait for the webview.

use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
    sync::RwLock,
};

use serde::{Deserialize, Serialize};
use specta::Type;

use crate::commands::AppError;

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct DownloadPrefs {
    /// The downloads folder; `None` is `<app data>/downloads`.
    pub folder: Option<String>,
    /// Downloads at once (iOS: 1, 2 default, 3).
    pub at_once: u32,
    /// Items from one source at once (plan §2.9: 2).
    pub per_source: u32,
    /// "best", "1080p", "720p" (iOS default), "480p", "360p".
    pub quality: String,
    pub save_subtitles: bool,
    pub delete_after_watching: bool,
    pub delete_after_reading: bool,
    /// Storage limit in GB; 0 is no limit.
    pub limit_gb: u32,
    pub paused: bool,
}

impl Default for DownloadPrefs {
    fn default() -> Self {
        Self {
            folder: None,
            at_once: 2,
            per_source: 2,
            quality: "720p".into(),
            save_subtitles: true,
            delete_after_watching: false,
            delete_after_reading: false,
            limit_gb: 0,
            paused: false,
        }
    }
}

/// Automatic downloads: new chapters of chosen categories (iOS/J2K "Download new chapters", only unread) and the
/// rolling window of episodes ("keep the next N unwatched episodes downloaded").
#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct AutoDownloadPrefs {
    /// New chapters found by the library update download by themselves.
    pub new_chapters: bool,
    /// Categories whose new chapters download (J2K ids as strings, "0" the default category); empty is all.
    pub chapter_categories: Vec<String>,
    /// Categories whose new chapters never download; they win over `chapter_categories`.
    pub chapter_excluded: Vec<String>,
    /// Anime and shows in the library keep their next episodes downloaded.
    pub rolling_episodes: bool,
    /// How many episodes ahead (1–10, default 2).
    pub rolling_count: u32,
    /// Per title (media id → episodes ahead; 0 is off for that title). Titles not here follow the two above.
    pub rolling_titles: BTreeMap<String, u32>,
    /// Automatic downloads wait while the computer runs on battery (when the OS says so).
    pub pause_on_battery: bool,
    /// … or is on a metered connection (Linux NetworkManager; other OSes don't say).
    pub pause_on_metered: bool,
}

impl Default for AutoDownloadPrefs {
    fn default() -> Self {
        Self {
            new_chapters: false,
            chapter_categories: vec![],
            chapter_excluded: vec![],
            rolling_episodes: false,
            rolling_count: 2,
            rolling_titles: BTreeMap::new(),
            pause_on_battery: true,
            pause_on_metered: true,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct NotificationPrefs {
    pub new_chapters: bool,
    pub new_episodes: bool,
    pub airing: bool,
    pub downloads: bool,
    /// Hours between background checks for new chapters and episodes (plan §1.7: 6). 0 turns them off.
    pub check_hours: u32,
    pub last_check: f64,
}

impl Default for NotificationPrefs {
    fn default() -> Self {
        Self {
            new_chapters: true,
            new_episodes: true,
            airing: true,
            downloads: true,
            check_hours: 6,
            last_check: 0.0,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct SyncPrefs {
    /// The folder the user picked (iCloud Drive, Dropbox, OneDrive, Syncthing…); `Shiori Sync` lives inside it.
    pub folder: Option<String>,
    pub enabled: bool,
    /// This install's id in the sync folder (`devices/<id>.json`, `media/<id>.json.gz`). Made once.
    pub install_id: String,
    /// The name other devices show ("Continue at 12:31 · MacBook Pro").
    pub device_name: String,
    pub last_sync: f64,
    pub last_error: Option<String>,
}

impl Default for SyncPrefs {
    fn default() -> Self {
        Self {
            folder: None,
            enabled: false,
            install_id: String::new(),
            device_name: String::new(),
            last_sync: 0.0,
            last_error: None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct BackupPrefs {
    /// Hours between automatic backups, J2K's choices 0 (off), 6, 12, 24, 168. iOS default 12.
    pub interval_hours: u32,
    /// Backups kept, 1…5. iOS default 2.
    pub keep: u32,
    /// The folder; `None` is `<app data>/backups`.
    pub folder: Option<String>,
    pub last_backup: f64,
    pub last_error: Option<String>,
}

impl Default for BackupPrefs {
    fn default() -> Self {
        Self {
            interval_hours: 12,
            keep: 2,
            folder: None,
            last_backup: 0.0,
            last_error: None,
        }
    }
}

/// Torrent streaming (Settings › Anime, Movies & TV › Torrent streaming). On by default (the owner's call), but a
/// torrent starts only after the explanation sheet was accepted once. "Only when a VPN is connected" is opt-in.
#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct TorrentPrefs {
    pub enabled: bool,
    /// The one-time explanation sheet was accepted ("Turn on").
    pub acknowledged: bool,
    /// Torrent streams start only while a VPN is detected (off by default).
    pub require_vpn: bool,
    /// Upload cap in KB/s; 0 is no upload at all. One of [`UPLOAD_KBPS`].
    pub upload_kbps: u32,
    /// Cache cap in GB. One of [`CACHE_GB`].
    pub cache_gb: u32,
    /// Keep a torrent's data until Yorin quits (default: delete it when playback ends).
    pub keep_until_quit: bool,
    /// Set once the on-by-default change was applied to prefs saved while the default was off. A saved section
    /// without it predates the change, so it reads as false (not the struct default, which is for new installs).
    #[serde(default)]
    pub default_on_applied: bool,
    /// Set once "Only when a VPN is connected" was turned off for prefs saved before it became opt-in (the old
    /// explanation sheet switched it on when accepted, so a saved "on" wasn't the user's choice). Missing means older.
    #[serde(default)]
    pub vpn_default_off_applied: bool,
}

/// The upload caps offered (KB/s); 0 turns upload off.
pub const UPLOAD_KBPS: [u32; 5] = [0, 1, 5, 10, 20];
/// The cache sizes offered (GB).
pub const CACHE_GB: [u32; 4] = [1, 2, 5, 10];

impl Default for TorrentPrefs {
    fn default() -> Self {
        Self {
            enabled: true,
            acknowledged: false,
            require_vpn: false,
            upload_kbps: 0,
            cache_gb: 2,
            keep_until_quit: false,
            default_on_applied: true,
            vpn_default_off_applied: true,
        }
    }
}

/// Settings › Library › Global update: which titles an update checks, the Android app's settings and defaults
/// (`LibraryPreferences.autoUpdateMangaRestrictions`, `updateCategories`, `updateCategoriesExclude`,
/// `autoUpdateMetadata`). Manual, category and background updates all follow them; "Update everything" doesn't.
#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct LibraryUpdatePrefs {
    /// "Skip entries with unread chapter(s)".
    pub skip_unread: bool,
    /// "Skip entries with "Completed" status".
    pub skip_completed: bool,
    /// "Skip unstarted entries".
    pub skip_not_started: bool,
    /// "Predict next release time" (smart update): a title is checked around its expected release.
    pub predict_release: bool,
    /// Skip titles completed or dropped on a tracker.
    pub skip_tracker_finished: bool,
    /// Categories to update (ids as strings, "0" the default category); empty is all.
    pub categories: Vec<String>,
    /// Categories never updated; they win over `categories`.
    pub excluded: Vec<String>,
    /// "Automatically refresh metadata": new covers and details too.
    pub refresh_metadata: bool,
}

impl Default for LibraryUpdatePrefs {
    fn default() -> Self {
        let r = yorin_core::library_update::Restrictions::default();
        Self {
            skip_unread: r.has_unread,
            skip_completed: r.completed,
            skip_not_started: r.not_started,
            predict_release: r.outside_release_period,
            skip_tracker_finished: r.tracker_finished,
            categories: vec![],
            excluded: vec![],
            refresh_metadata: false,
        }
    }
}

impl LibraryUpdatePrefs {
    pub fn restrictions(&self) -> yorin_core::library_update::Restrictions {
        yorin_core::library_update::Restrictions {
            has_unread: self.skip_unread,
            completed: self.skip_completed,
            not_started: self.skip_not_started,
            outside_release_period: self.predict_release,
            tracker_finished: self.skip_tracker_finished,
        }
    }
}

/// Settings › Yorin account (beta): off until the user turns it on.
#[derive(Debug, Clone, Default, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct AccountPrefs {
    pub enabled: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct CorePrefs {
    pub downloads: DownloadPrefs,
    pub auto: AutoDownloadPrefs,
    pub notifications: NotificationPrefs,
    pub sync: SyncPrefs,
    pub backups: BackupPrefs,
    /// The tray / menu bar icon.
    pub tray: bool,
    pub torrent: TorrentPrefs,
    pub account: AccountPrefs,
    pub library_update: LibraryUpdatePrefs,
}

impl Default for CorePrefs {
    fn default() -> Self {
        Self {
            downloads: DownloadPrefs::default(),
            auto: AutoDownloadPrefs::default(),
            notifications: NotificationPrefs::default(),
            sync: SyncPrefs::default(),
            backups: BackupPrefs::default(),
            tray: true,
            torrent: TorrentPrefs::default(),
            account: AccountPrefs::default(),
            library_update: LibraryUpdatePrefs::default(),
        }
    }
}

impl CorePrefs {
    /// Clamps values to their allowed ranges.
    pub fn sanitized(mut self) -> Self {
        let d = &mut self.downloads;
        d.at_once = d.at_once.clamp(1, 3);
        d.per_source = d.per_source.clamp(1, 3);
        if !["best", "1080p", "720p", "480p", "360p"].contains(&d.quality.as_str()) {
            d.quality = "720p".into();
        }
        let b = &mut self.backups;
        if ![0, 6, 12, 24, 168].contains(&b.interval_hours) {
            b.interval_hours = 12;
        }
        b.keep = b.keep.clamp(1, 5);
        let t = &mut self.torrent;
        if !UPLOAD_KBPS.contains(&t.upload_kbps) {
            t.upload_kbps = 0;
        }
        if !CACHE_GB.contains(&t.cache_gb) {
            t.cache_gb = 2;
        }
        // Prefs saved while torrents were off by default: turn them on once, and the VPN rule (then on by default)
        // off, unless the user had already decided (accepting the sheet means both were choices).
        if !t.default_on_applied {
            if !t.acknowledged {
                t.enabled = true;
                t.require_vpn = false;
            }
            t.default_on_applied = true;
        }
        if !t.vpn_default_off_applied {
            t.require_vpn = false;
            t.vpn_default_off_applied = true;
        }
        let a = &mut self.auto;
        a.rolling_count = a.rolling_count.clamp(1, 10);
        a.rolling_titles.retain(|k, v| {
            *v = (*v).min(10);
            k.parse::<u32>().is_ok()
        });
        let u = &mut self.library_update;
        u.categories.retain(|c| c.parse::<u32>().is_ok());
        u.excluded.retain(|c| c.parse::<u32>().is_ok());
        self
    }
}

/// The prefs file, loaded once and written on every change (temp file + rename).
pub struct Prefs {
    path: PathBuf,
    value: RwLock<CorePrefs>,
}

impl Prefs {
    pub fn load(dir: &Path) -> Self {
        let path = dir.join("core-prefs.json");
        let mut value: CorePrefs = std::fs::read_to_string(&path)
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        value = value.sanitized();
        let prefs = Self {
            path,
            value: RwLock::new(value),
        };
        if prefs.get().sync.install_id.is_empty() {
            let _ = prefs.update(|p| p.sync.install_id = new_install_id());
        }
        prefs
    }

    pub fn get(&self) -> CorePrefs {
        self.value.read().unwrap_or_else(|e| e.into_inner()).clone()
    }

    pub fn update(&self, change: impl FnOnce(&mut CorePrefs)) -> Result<CorePrefs, AppError> {
        let mut guard = self.value.write().unwrap_or_else(|e| e.into_inner());
        let mut next = guard.clone();
        change(&mut next);
        next = next.sanitized();
        let json = serde_json::to_string_pretty(&next).map_err(|e| AppError::Settings(e.to_string()))?;
        if let Some(dir) = self.path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        let tmp = self.path.with_extension("json.tmp");
        std::fs::write(&tmp, json)?;
        std::fs::rename(&tmp, &self.path)?;
        *guard = next.clone();
        Ok(next)
    }
}

/// An install id like iOS's (`UUID().uuidString`): uppercase 8-4-4-4-12 hex, random v4.
pub fn new_install_id() -> String {
    use std::hash::{BuildHasher, Hasher};
    let mut bytes = [0u8; 16];
    for (i, chunk) in bytes.chunks_mut(8).enumerate() {
        let mut h = std::collections::hash_map::RandomState::new().build_hasher();
        h.write_u128(
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos())
                .unwrap_or(0),
        );
        h.write_usize(i);
        h.write_u32(std::process::id());
        chunk.copy_from_slice(&h.finish().to_le_bytes());
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let hex: String = bytes.iter().map(|b| format!("{b:02X}")).collect();
    format!(
        "{}-{}-{}-{}-{}",
        &hex[0..8],
        &hex[8..12],
        &hex[12..16],
        &hex[16..20],
        &hex[20..32]
    )
}

/// The computer's name for "Continue at … · <name>" (macOS: the Sharing name).
pub fn default_device_name() -> String {
    #[cfg(target_os = "macos")]
    {
        if let Ok(out) = std::process::Command::new("scutil")
            .args(["--get", "ComputerName"])
            .output()
        {
            let name = String::from_utf8_lossy(&out.stdout).trim().to_string();
            if !name.is_empty() {
                return name;
            }
        }
    }
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .ok()
        .filter(|n| !n.is_empty())
        .unwrap_or_else(|| match std::env::consts::OS {
            "macos" => "Mac".into(),
            "windows" => "Windows PC".into(),
            _ => "Linux PC".into(),
        })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn install_ids_look_like_uuids() {
        let id = new_install_id();
        assert_eq!(id.len(), 36);
        assert_eq!(&id[14..15], "4");
        assert_ne!(id, new_install_id());
    }

    #[test]
    fn values_are_clamped() {
        let mut p = CorePrefs::default();
        p.downloads.at_once = 9;
        p.downloads.quality = "4k".into();
        p.backups.interval_hours = 5;
        p.backups.keep = 0;
        let p = p.sanitized();
        assert_eq!(
            (
                p.downloads.at_once,
                p.downloads.quality.as_str(),
                p.backups.interval_hours,
                p.backups.keep
            ),
            (3, "720p", 12, 1)
        );
    }

    #[test]
    fn library_update_follows_the_phone_defaults() {
        let u = CorePrefs::default().library_update;
        assert!(u.skip_unread && u.skip_completed && u.skip_not_started && u.predict_release);
        assert!(!u.skip_tracker_finished && !u.refresh_metadata && u.categories.is_empty() && u.excluded.is_empty());
        // Older prefs files without the section get the defaults.
        let old: CorePrefs = serde_json::from_str(r#"{"tray": false}"#).unwrap();
        assert_eq!(old.library_update, LibraryUpdatePrefs::default());
    }

    #[test]
    fn torrent_streaming_is_on_by_default_behind_the_sheet() {
        let d = CorePrefs::default().torrent;
        assert!(
            d.enabled
                && !d.acknowledged
                && !d.require_vpn
                && d.upload_kbps == 0
                && d.cache_gb == 2
                && !d.keep_until_quit
        );
        let mut p = CorePrefs::default();
        p.torrent.upload_kbps = 500;
        p.torrent.cache_gb = 99;
        let p = p.sanitized();
        assert_eq!((p.torrent.upload_kbps, p.torrent.cache_gb), (0, 2));
        // Saved while the default was off and never decided: turned on once.
        let old: CorePrefs =
            serde_json::from_str(r#"{"torrent": {"enabled": false, "acknowledged": false, "requireVpn": true}}"#)
                .unwrap();
        let old = old.sanitized();
        assert!(old.torrent.enabled && !old.torrent.require_vpn && old.torrent.default_on_applied);
        // Accepted with the VPN rule (the old sheet switched it on): turned off once.
        let vpn: CorePrefs =
            serde_json::from_str(r#"{"torrent": {"enabled": true, "acknowledged": true, "requireVpn": true}}"#)
                .unwrap();
        let vpn = vpn.sanitized();
        assert!(!vpn.torrent.require_vpn && vpn.torrent.vpn_default_off_applied);
        // Switched on again after that: stays on.
        let mut on = vpn;
        on.torrent.require_vpn = true;
        assert!(on.sanitized().torrent.require_vpn);
        // Turned off after reading the sheet: stays off.
        let chosen: CorePrefs =
            serde_json::from_str(r#"{"torrent": {"enabled": false, "acknowledged": true}}"#).unwrap();
        assert!(!chosen.sanitized().torrent.enabled);
        // And once applied, a later "off" sticks even without the sheet.
        let mut off = CorePrefs::default();
        off.torrent.enabled = false;
        assert!(!off.sanitized().torrent.enabled);
    }
}
