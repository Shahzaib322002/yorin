//! The shared folder (`SyncFolder.swift`): `<picked folder>/Shiori Sync/{devices,covers,media}`. Each device only
//! ever writes its own file, atomically (a temporary file renamed over it), so a reader never sees half a file.
//!
//! iCloud Drive keeps files not downloaded yet as `.<name>.icloud` placeholders: they are counted as pending and
//! read on a later sync. (iOS also asks iCloud to download them; on desktop the OS's iCloud client does that.)

use std::path::{Path, PathBuf};

use crate::SyncError;

/// The folder keeps the Shiori name after the Yorin rename, so existing installs keep finding each other.
pub const DIRECTORY_NAME: &str = "Shiori Sync";
const FILE_EXTENSION: &str = "json";
const MEDIA_FILE_EXTENSION: &str = "json.gz";

/// Whether `name` is an iCloud placeholder (`.<name>.icloud`) for a file not downloaded yet.
pub fn is_placeholder(name: &str) -> bool {
    name.starts_with('.') && name.ends_with(".icloud") && name.len() > ".icloud".len()
}

/// The real file name behind a placeholder (`.AAA.json.icloud` → `AAA.json`) when it has the extension
/// (`SyncFolder.placeholderTarget`).
pub fn placeholder_target(name: &str, extension: &str) -> Option<String> {
    if !is_placeholder(name) {
        return None;
    }
    let target = &name[1..name.len() - ".icloud".len()];
    target.ends_with(&format!(".{extension}")).then(|| target.to_owned())
}

/// The files in one of the folder's directories.
#[derive(Debug, Default)]
pub(crate) struct Listing {
    /// Files on this device, ready to read, by name.
    pub(crate) ready: Vec<PathBuf>,
    /// Files still downloading (placeholders), by the real name.
    pub(crate) pending: Vec<String>,
}

/// `Shiori Sync` inside the folder the user picked.
#[derive(Debug, Clone)]
pub struct SyncFolder {
    root: PathBuf,
}

impl SyncFolder {
    /// `picked` is the folder the user chose; `Shiori Sync` lives inside it.
    pub fn new(picked: &Path) -> Self {
        Self {
            root: picked.join(DIRECTORY_NAME),
        }
    }

    pub fn devices_dir(&self) -> PathBuf {
        self.root.join("devices")
    }

    pub fn covers_dir(&self) -> PathBuf {
        self.root.join("covers")
    }

    pub fn media_dir(&self) -> PathBuf {
        self.root.join("media")
    }

    pub fn file_name(install_id: &str) -> String {
        format!("{install_id}.{FILE_EXTENSION}")
    }

    pub fn media_file_name(install_id: &str) -> String {
        format!("{install_id}.{MEDIA_FILE_EXTENSION}")
    }

    /// A synced cover (`covers/<name>.jpg`); it may not have arrived yet.
    pub fn cover_path(&self, name: &str) -> PathBuf {
        self.covers_dir().join(format!("{name}.jpg"))
    }

    pub(crate) fn list(&self) -> Result<Listing, SyncError> {
        list(&self.devices_dir(), FILE_EXTENSION)
    }

    pub(crate) fn list_media(&self) -> Result<Listing, SyncError> {
        list(&self.media_dir(), MEDIA_FILE_EXTENSION)
    }

    pub(crate) fn write(&self, data: &[u8], install_id: &str) -> Result<(), SyncError> {
        write_atomic(&self.devices_dir(), &Self::file_name(install_id), data)
    }

    pub(crate) fn write_media(&self, data: &[u8], install_id: &str) -> Result<(), SyncError> {
        write_atomic(&self.media_dir(), &Self::media_file_name(install_id), data)
    }
}

/// Whether `id` can be an install id: UUID-like letters, digits and dashes only, so it never names a path outside
/// the folder.
fn is_install_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 64 && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
}

/// "Forget this device": removes another device's files (`devices/<id>.json`, `media/<id>.json.gz` and their iCloud
/// placeholders) so it stops showing up and its state is no longer merged. What it already contributed stays in
/// this device's database and file. A device that is still in use writes its file again on its next sync. This
/// device's own files are never removed. Returns how many files went.
pub fn forget_device(picked: &Path, install_id: &str, own_install_id: &str) -> Result<u32, SyncError> {
    if !is_install_id(install_id) || install_id.eq_ignore_ascii_case(own_install_id) {
        return Ok(0);
    }
    let folder = SyncFolder::new(picked);
    let manga = SyncFolder::file_name(install_id);
    let media = SyncFolder::media_file_name(install_id);
    let mut removed = 0;
    for (dir, name) in [(folder.devices_dir(), manga), (folder.media_dir(), media)] {
        for candidate in [dir.join(&name), dir.join(format!(".{name}.icloud"))] {
            match std::fs::remove_file(&candidate) {
                Ok(()) => removed += 1,
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                Err(e) => return Err(SyncError::io(&candidate, e)),
            }
        }
    }
    Ok(removed)
}

fn list(directory: &Path, extension: &str) -> Result<Listing, SyncError> {
    let mut listing = Listing::default();
    if !directory.exists() {
        return Ok(listing);
    }
    let entries = std::fs::read_dir(directory).map_err(|e| SyncError::io(directory, e))?;
    let suffix = format!(".{extension}");
    for entry in entries {
        let entry = entry.map_err(|e| SyncError::io(directory, e))?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if let Some(target) = placeholder_target(&name, extension) {
            listing.pending.push(target);
            continue;
        }
        if !name.ends_with(&suffix) || name.starts_with('.') || !entry.path().is_file() {
            continue;
        }
        listing.ready.push(entry.path());
    }
    let ready: Vec<String> = listing.ready.iter().map(|p| file_name(p)).collect();
    listing.pending.retain(|p| !ready.contains(p));
    listing.ready.sort_by_key(|p| file_name(p));
    Ok(listing)
}

pub(crate) fn file_name(path: &Path) -> String {
    path.file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_default()
}

/// Writes through a hidden temporary file in the same directory (listings skip dot files) and a rename.
fn write_atomic(directory: &Path, name: &str, data: &[u8]) -> Result<(), SyncError> {
    std::fs::create_dir_all(directory).map_err(|e| SyncError::io(directory, e))?;
    let target = directory.join(name);
    let temporary = directory.join(format!(".{name}.{}.tmp", std::process::id()));
    std::fs::write(&temporary, data).map_err(|e| SyncError::io(&temporary, e))?;
    std::fs::rename(&temporary, &target).map_err(|e| {
        let _ = std::fs::remove_file(&temporary);
        SyncError::io(&target, e)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn forgetting_a_device_removes_only_its_files() {
        let root = std::env::temp_dir().join(format!("yorin-sync-forget-{}", std::process::id()));
        let folder = SyncFolder::new(&root);
        for (dir, name) in [
            (folder.devices_dir(), "AAA.json"),
            (folder.devices_dir(), "ME.json"),
            (folder.devices_dir(), "BBB.json"),
            (folder.media_dir(), ".AAA.json.gz.icloud"),
            (folder.media_dir(), "ME.json.gz"),
        ] {
            std::fs::create_dir_all(&dir).unwrap();
            std::fs::write(dir.join(name), b"{}").unwrap();
        }
        assert_eq!(forget_device(&root, "AAA", "ME").unwrap(), 2);
        assert!(!folder.devices_dir().join("AAA.json").exists());
        assert!(!folder.media_dir().join(".AAA.json.gz.icloud").exists());
        assert!(folder.devices_dir().join("BBB.json").exists());
        // Never this device, never a path outside the folder, nothing for an unknown id.
        assert_eq!(forget_device(&root, "ME", "ME").unwrap(), 0);
        assert!(folder.devices_dir().join("ME.json").exists());
        assert_eq!(forget_device(&root, "../ME", "X").unwrap(), 0);
        assert_eq!(forget_device(&root, "CCC", "ME").unwrap(), 0);
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn placeholder_names() {
        // `SyncEngineTests.placeholderNames`, `MediaSyncEngineTests.mediaPlaceholdersArePending`.
        assert_eq!(
            placeholder_target(".AAA.json.icloud", "json").as_deref(),
            Some("AAA.json")
        );
        assert_eq!(placeholder_target("AAA.json", "json"), None);
        assert_eq!(placeholder_target(".other.txt.icloud", "json"), None);
        assert_eq!(
            placeholder_target(".AAA.json.gz.icloud", "json.gz").as_deref(),
            Some("AAA.json.gz")
        );
        assert_eq!(placeholder_target(".AAA.json.icloud", "json.gz"), None);
        assert!(is_placeholder(".cover.jpg.icloud"));
        assert!(!is_placeholder("AAA.json"));
        assert!(!is_placeholder(".icloud"));
    }
}
