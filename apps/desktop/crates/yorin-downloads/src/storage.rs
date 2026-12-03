//! Folder sizes and removal, and the storage-limit cleanup choice.

use std::path::Path;

/// Total size of the files under `path` (a file's own size for a file; 0 when missing). Links are not followed.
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
        .map(|entries| entries.flatten().map(|e| size_of(&e.path())).sum())
        .unwrap_or(0)
}

/// Removes a file or folder, then the empty parents up to (not including) `root`.
pub fn remove(path: &Path, root: &Path) -> std::io::Result<()> {
    if path.is_dir() {
        std::fs::remove_dir_all(path)?;
    } else if path.exists() {
        std::fs::remove_file(path)?;
    }
    let mut parent = path.parent();
    while let Some(p) = parent {
        if p == root || !p.starts_with(root) {
            break;
        }
        if std::fs::remove_dir(p).is_err() {
            break;
        }
        parent = p.parent();
    }
    Ok(())
}

/// A finished download the storage limit may remove.
#[derive(Debug, Clone, PartialEq)]
pub struct Finished {
    pub id: i64,
    pub bytes: u64,
    /// Watched / read.
    pub consumed: bool,
    pub finished_at: i64,
}

/// What to delete to get `used` under `limit`: watched or read downloads only, oldest first (the plan's
/// "oldest-watched-first"). Unwatched downloads are never removed; the caller stops the queue instead.
pub fn to_free(finished: &[Finished], used: u64, limit: u64) -> Vec<i64> {
    if limit == 0 || used <= limit {
        return vec![];
    }
    let mut candidates: Vec<&Finished> = finished.iter().filter(|f| f.consumed).collect();
    candidates.sort_by_key(|f| (f.finished_at, f.id));
    let mut left = used;
    let mut out = vec![];
    for f in candidates {
        if left <= limit {
            break;
        }
        left = left.saturating_sub(f.bytes);
        out.push(f.id);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frees_watched_oldest_first() {
        let f = |id, bytes, consumed, at| Finished {
            id,
            bytes,
            consumed,
            finished_at: at,
        };
        let list = vec![f(1, 50, true, 30), f(2, 40, false, 10), f(3, 30, true, 20)];
        assert_eq!(to_free(&list, 120, 100), [3]);
        assert_eq!(to_free(&list, 200, 100), [3, 1]);
        assert!(to_free(&list, 90, 100).is_empty());
        assert!(to_free(&list, 500, 0).is_empty());
    }

    #[test]
    fn sizes_and_removal() {
        let root = std::env::temp_dir().join(format!(
            "yorin-storage-{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let item = root.join("Anime/Title/E1");
        std::fs::create_dir_all(item.join("v")).unwrap();
        std::fs::write(item.join("v/0.ts"), [0u8; 100]).unwrap();
        std::fs::write(item.join("index.m3u8"), [0u8; 20]).unwrap();
        assert_eq!(size_of(&root), 120);
        remove(&item, &root).unwrap();
        assert!(!root.join("Anime").exists());
        assert!(root.exists());
        let _ = std::fs::remove_dir_all(root);
    }
}
