//! The torrent cache: one folder per torrent (`<cache>/<info hash>/`) under the app cache dir. Data is deleted when
//! playback ends (or, with "keep until quit", when the app quits or starts); the size cap evicts the oldest folders
//! that aren't playing.

use std::{
    path::{Path, PathBuf},
    time::SystemTime,
};

/// Default cap: 2 GB.
pub const DEFAULT_CAP_BYTES: u64 = 2 * 1024 * 1024 * 1024;

/// One torrent's folder.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Entry {
    pub path: PathBuf,
    /// The folder name (the info hash).
    pub name: String,
    pub bytes: u64,
    pub modified: SystemTime,
}

/// Bytes on disk under `path` (files' lengths; sparse files count their length).
pub fn size_of(path: &Path) -> u64 {
    let Ok(meta) = std::fs::symlink_metadata(path) else {
        return 0;
    };
    if meta.is_file() {
        return meta.len();
    }
    if !meta.is_dir() {
        return 0;
    }
    std::fs::read_dir(path)
        .map(|rd| rd.flatten().map(|e| size_of(&e.path())).sum())
        .unwrap_or(0)
}

/// The newest file time under `path` (a folder's own time only when it holds no files).
fn newest(path: &Path) -> SystemTime {
    let own = std::fs::metadata(path)
        .and_then(|m| m.modified())
        .unwrap_or(SystemTime::UNIX_EPOCH);
    if !path.is_dir() {
        return own;
    }
    std::fs::read_dir(path)
        .ok()
        .and_then(|rd| rd.flatten().map(|e| newest(&e.path())).max())
        .unwrap_or(own)
}

/// The torrent folders in `dir`, oldest first.
pub fn entries(dir: &Path) -> Vec<Entry> {
    let mut out: Vec<Entry> = std::fs::read_dir(dir)
        .map(|rd| {
            rd.flatten()
                .filter(|e| e.file_type().is_ok_and(|t| t.is_dir()))
                .map(|e| Entry {
                    name: e.file_name().to_string_lossy().into_owned(),
                    bytes: size_of(&e.path()),
                    modified: newest(&e.path()),
                    path: e.path(),
                })
                .collect()
        })
        .unwrap_or_default();
    out.sort_by_key(|e| e.modified);
    out
}

/// Bytes free for this user on the disk holding `dir`; None when unknown (Windows, or the call failed).
pub fn free_bytes(dir: &Path) -> Option<u64> {
    #[cfg(unix)]
    {
        use std::{ffi::CString, os::unix::ffi::OsStrExt};
        let path = CString::new(dir.as_os_str().as_bytes()).ok()?;
        // SAFETY: a NUL-terminated path and a zeroed statvfs the call fills in.
        let mut stat: libc::statvfs = unsafe { std::mem::zeroed() };
        if unsafe { libc::statvfs(path.as_ptr(), &mut stat) } != 0 {
            return None;
        }
        // The field types differ per platform (u32 on some, u64 on others).
        #[allow(clippy::unnecessary_cast)]
        Some((stat.f_bavail as u64).saturating_mul(stat.f_frsize as u64))
    }
    #[cfg(not(unix))]
    {
        let _ = dir;
        None
    }
}

/// Room left on the disk after the video, so a full download never fills a phone.
pub const FREE_SPACE_MARGIN: u64 = 1024 * 1024 * 1024;

/// Whether a `len`-byte video fits next to [`FREE_SPACE_MARGIN`] with `free` bytes free (unknown: assumed to fit).
pub fn fits(len: u64, free: Option<u64>) -> bool {
    free.is_none_or(|free| len.saturating_add(FREE_SPACE_MARGIN) <= free)
}

/// Why a `len`-byte video doesn't fit, with the numbers: "Not enough free space for this video (23.4 GB, 8.1 GB
/// free). Free up space or pick a smaller file." Every platform shows it as it is.
pub fn no_space_message(len: u64, free: Option<u64>) -> String {
    let gb = |b: u64| b as f64 / 1e9;
    let free = free.map_or(String::new(), |f| format!(", {:.1} GB free", gb(f)));
    format!(
        "Not enough free space for this video ({:.1} GB{free}). Free up space or pick a smaller file.",
        gb(len)
    )
}

/// Deletes the oldest folders not in `keep` until the total is at most `cap`. Returns the bytes freed. Folders in
/// `keep` (what is playing) are never touched, even when they alone exceed the cap.
pub fn evict_to_cap(dir: &Path, cap: u64, keep: &[&str]) -> u64 {
    let all = entries(dir);
    let mut total: u64 = all.iter().map(|e| e.bytes).sum();
    let mut freed = 0;
    for e in all {
        if total <= cap {
            break;
        }
        if keep.iter().any(|k| k.eq_ignore_ascii_case(&e.name)) {
            continue;
        }
        if remove(&e.path) {
            total = total.saturating_sub(e.bytes);
            freed += e.bytes;
        }
    }
    freed
}

/// Deletes one torrent's folder.
pub fn remove(path: &Path) -> bool {
    std::fs::remove_dir_all(path).is_ok() || !path.exists()
}

/// Deletes everything in the cache (launch and quit). Returns the bytes freed.
pub fn clear(dir: &Path) -> u64 {
    entries(dir)
        .into_iter()
        .filter(|e| remove(&e.path))
        .map(|e| e.bytes)
        .sum()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::Duration;

    #[test]
    fn a_video_has_to_fit_with_room_to_spare() {
        const GB: u64 = 1024 * 1024 * 1024;
        assert!(fits(2 * GB, Some(10 * GB)));
        assert!(!fits(40 * GB, Some(30 * GB)));
        assert!(!fits(9 * GB + 1, Some(10 * GB)), "the margin stays free");
        assert!(fits(80 * GB, None), "unknown free space doesn't block");
        assert_eq!(
            no_space_message(23_400_000_000, Some(8_100_000_000)),
            "Not enough free space for this video (23.4 GB, 8.1 GB free). Free up space or pick a smaller file."
        );
        if cfg!(unix) {
            assert!(free_bytes(&std::env::temp_dir()).is_some_and(|b| b > 0));
        }
    }

    fn temp() -> PathBuf {
        let d = std::env::temp_dir().join(format!(
            "yorin-torrent-cache-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(SystemTime::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    fn put(dir: &Path, name: &str, bytes: usize, age_s: u64) {
        let folder = dir.join(name);
        std::fs::create_dir_all(folder.join("sub")).unwrap();
        let file = folder.join("sub/video.mkv");
        std::fs::write(&file, vec![0u8; bytes]).unwrap();
        let t = SystemTime::now() - Duration::from_secs(age_s);
        std::fs::File::options()
            .write(true)
            .open(&file)
            .unwrap()
            .set_modified(t)
            .unwrap();
    }

    #[test]
    fn the_cap_evicts_oldest_first_and_never_what_plays() {
        let dir = temp();
        put(&dir, "aaa", 400, 300);
        put(&dir, "bbb", 300, 200);
        put(&dir, "ccc", 500, 100);
        assert_eq!(
            entries(&dir).iter().map(|e| e.name.as_str()).collect::<Vec<_>>(),
            ["aaa", "bbb", "ccc"]
        );
        assert_eq!(entries(&dir).iter().map(|e| e.bytes).sum::<u64>(), 1200);
        // Over the cap by 400: "aaa" is the oldest but playing, so "bbb" then "ccc" go… until under 800.
        let freed = evict_to_cap(&dir, 800, &["AAA"]);
        assert_eq!(freed, 300 + 500);
        let left: Vec<_> = entries(&dir).into_iter().map(|e| e.name).collect();
        assert_eq!(left, ["aaa"]);
        // The playing torrent alone over the cap stays.
        assert_eq!(evict_to_cap(&dir, 10, &["aaa"]), 0);
        // Under the cap nothing happens.
        assert_eq!(evict_to_cap(&dir, 10_000, &[]), 0);
        assert_eq!(clear(&dir), 400);
        assert!(entries(&dir).is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn missing_dirs_are_empty() {
        let dir = temp().join("missing");
        assert!(entries(&dir).is_empty());
        assert_eq!(clear(&dir), 0);
        assert_eq!(size_of(&dir), 0);
    }
}
