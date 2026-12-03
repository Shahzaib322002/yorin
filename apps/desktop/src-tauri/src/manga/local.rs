//! The Local source (id 0): `<app data>/local/<Title>/<chapter>.cbz|.zip` or `<Title>/<chapter>/<images>`, the
//! layout Mihon's Local source uses. A manga's url is its folder name; a chapter's url is its entry name.
//! Dropped files are copied in: a `.cbz`/`.zip` becomes a one-chapter title named after the file; a folder of
//! images becomes a one-chapter title; a folder of archives or chapter folders is copied as a title.

use std::{
    io::Read,
    path::{Path, PathBuf},
};

use serde::Serialize;
use specta::Type;
use yorin_db::manga::{self as db, NetworkChapter, NetworkManga};

use super::{MangaState, LOCAL_SOURCE_ID};
use crate::commands::AppError;

const IMAGE_EXTS: [&str; 7] = ["jpg", "jpeg", "png", "webp", "gif", "avif", "jxl"];

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct LocalImportResult {
    pub added: u32,
    pub titles: Vec<String>,
    pub skipped: Vec<String>,
}

fn ext_of(p: &Path) -> String {
    p.extension()
        .and_then(|e| e.to_str())
        .unwrap_or_default()
        .to_ascii_lowercase()
}

pub fn is_image(p: &Path) -> bool {
    IMAGE_EXTS.contains(&ext_of(p).as_str())
}

fn is_archive(p: &Path) -> bool {
    matches!(ext_of(p).as_str(), "cbz" | "zip")
}

/// Natural order ("2" before "10"), as file managers sort pages.
pub fn natural_cmp(a: &str, b: &str) -> std::cmp::Ordering {
    let (mut ai, mut bi) = (a.chars().peekable(), b.chars().peekable());
    loop {
        match (ai.peek(), bi.peek()) {
            (None, None) => return std::cmp::Ordering::Equal,
            (None, _) => return std::cmp::Ordering::Less,
            (_, None) => return std::cmp::Ordering::Greater,
            (Some(x), Some(y)) if x.is_ascii_digit() && y.is_ascii_digit() => {
                let na: String = std::iter::from_fn(|| ai.next_if(|c| c.is_ascii_digit())).collect();
                let nb: String = std::iter::from_fn(|| bi.next_if(|c| c.is_ascii_digit())).collect();
                let o = na
                    .trim_start_matches('0')
                    .len()
                    .cmp(&nb.trim_start_matches('0').len())
                    .then(na.trim_start_matches('0').cmp(nb.trim_start_matches('0')));
                if o != std::cmp::Ordering::Equal {
                    return o;
                }
            }
            (Some(_), Some(_)) => {
                let (x, y) = (
                    ai.next().unwrap().to_ascii_lowercase(),
                    bi.next().unwrap().to_ascii_lowercase(),
                );
                if x != y {
                    return x.cmp(&y);
                }
            }
        }
    }
}

fn sorted_entries(dir: &Path) -> Vec<PathBuf> {
    let mut v: Vec<PathBuf> = std::fs::read_dir(dir)
        .map(|r| r.filter_map(|e| e.ok()).map(|e| e.path()).collect())
        .unwrap_or_default();
    v.retain(|p| {
        !p.file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| n.starts_with('.'))
    });
    v.sort_by(|a, b| natural_cmp(&a.to_string_lossy(), &b.to_string_lossy()));
    v
}

/// Image entry names in an archive, in natural order.
pub fn archive_pages(path: &Path) -> Result<Vec<String>, AppError> {
    let file = std::fs::File::open(path)?;
    let zip = zip::ZipArchive::new(file).map_err(|e| AppError::Io(e.to_string()))?;
    let mut names: Vec<String> = zip
        .file_names()
        .filter_map(|n| n.ok().map(|c| c.into_owned()))
        .filter(|n| is_image(Path::new(n)) && !n.starts_with("__MACOSX"))
        .collect();
    names.sort_by(|a, b| natural_cmp(a, b));
    Ok(names)
}

pub fn read_archive_entry(path: &Path, name: &str) -> Result<Vec<u8>, AppError> {
    let file = std::fs::File::open(path)?;
    let mut zip = zip::ZipArchive::new(file).map_err(|e| AppError::Io(e.to_string()))?;
    let mut entry = zip.by_name(name).map_err(|e| AppError::NotFound(e.to_string()))?;
    let mut out = Vec::with_capacity(entry.size() as usize);
    entry.read_to_end(&mut out)?;
    Ok(out)
}

impl MangaState {
    pub fn local_dir(&self) -> PathBuf {
        self.data_dir.join("local")
    }

    /// Page references of a local chapter: `archive.cbz#entry` or a file path.
    pub fn local_pages(&self, manga_url: &str, chapter_url: &str) -> Result<Vec<String>, AppError> {
        let path = self.local_dir().join(manga_url).join(chapter_url);
        if is_archive(&path) {
            Ok(archive_pages(&path)?
                .into_iter()
                .map(|n| format!("{}#{n}", path.display()))
                .collect())
        } else {
            Ok(sorted_entries(&path)
                .into_iter()
                .filter(|p| is_image(p))
                .map(|p| p.display().to_string())
                .collect())
        }
    }

    pub fn read_local_page(reference: &str) -> Result<Vec<u8>, AppError> {
        if let Some((archive, entry)) = reference.split_once(".cbz#").map(|(a, e)| (format!("{a}.cbz"), e)) {
            return read_archive_entry(Path::new(&archive), entry);
        }
        if let Some((archive, entry)) = reference.split_once(".zip#").map(|(a, e)| (format!("{a}.zip"), e)) {
            return read_archive_entry(Path::new(&archive), entry);
        }
        Ok(std::fs::read(reference)?)
    }

    /// The chapters of a local title, newest (last in natural order) first.
    fn local_chapters(&self, title_dir: &Path) -> Vec<NetworkChapter> {
        let mut entries: Vec<PathBuf> = sorted_entries(title_dir)
            .into_iter()
            .filter(|p| is_archive(p) || p.is_dir())
            .collect();
        entries.reverse();
        entries
            .iter()
            .map(|p| {
                let name = p.file_name().unwrap_or_default().to_string_lossy().to_string();
                let modified = std::fs::metadata(p)
                    .and_then(|m| m.modified())
                    .ok()
                    .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                    .map(|d| d.as_millis() as i64)
                    .unwrap_or(0);
                let display = Path::new(&name)
                    .file_stem()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .to_string();
                NetworkChapter {
                    url: name,
                    name: display,
                    date_upload: modified,
                    chapter_number: -1.0,
                    scanlator: None,
                }
            })
            .collect()
    }

    /// Registers (or rescans) one title folder: the manga row (in the library), and its chapters.
    pub fn register_local_title(&self, title: &str) -> Result<usize, AppError> {
        let dir = self.local_dir().join(title);
        let chapters = self.local_chapters(&dir);
        let mut conn = self.conn();
        let network = NetworkManga {
            url: title.to_string(),
            title: title.to_string(),
            thumbnail_url: Some(format!("local:{title}")),
            ..Default::default()
        };
        let row = db::network_to_local(&conn, LOCAL_SOURCE_ID, &network)?;
        db::update_details(&conn, row.id as i64, &network)?;
        if !row.favorite {
            db::set_favorite(&conn, row.id as i64, true, &[])?;
        }
        db::remember_source(&conn, LOCAL_SOURCE_ID, "Local", "")?;
        let row = db::manga(&conn, row.id as i64)?.expect("local manga");
        if chapters.is_empty() {
            return Ok(0);
        }
        Ok(db::sync_chapters(&mut conn, &row, &chapters, db::now_ms())?)
    }

    /// First page of the oldest chapter, for the cover.
    pub fn local_cover(&self, title: &str) -> Option<Vec<u8>> {
        let dir = self.local_dir().join(title);
        let mut chapters = self.local_chapters(&dir);
        chapters.reverse();
        let first = chapters.first()?;
        let pages = self.local_pages(title, &first.url).ok()?;
        Self::read_local_page(pages.first()?).ok()
    }

    /// Copies dropped files into the Local folder and registers them.
    pub fn import_local(&self, paths: &[String]) -> Result<LocalImportResult, AppError> {
        let root = self.local_dir();
        std::fs::create_dir_all(&root)?;
        let mut result = LocalImportResult {
            added: 0,
            titles: vec![],
            skipped: vec![],
        };
        for raw in paths {
            let path = PathBuf::from(raw);
            let name = path.file_name().unwrap_or_default().to_string_lossy().to_string();
            let stem = path.file_stem().unwrap_or_default().to_string_lossy().to_string();
            let title = if path.is_file() && is_archive(&path) {
                let dest = root.join(&stem);
                std::fs::create_dir_all(&dest)?;
                std::fs::copy(&path, dest.join(&name))?;
                stem
            } else if path.is_dir() {
                let entries = sorted_entries(&path);
                let images = entries.iter().any(|p| is_image(p));
                let chapters = entries.iter().any(|p| is_archive(p) || p.is_dir());
                if images && !chapters {
                    copy_dir(&path, &root.join(&name).join(&name))?;
                } else if chapters {
                    copy_dir(&path, &root.join(&name))?;
                } else {
                    result.skipped.push(name);
                    continue;
                }
                name
            } else {
                result.skipped.push(name);
                continue;
            };
            self.register_local_title(&title)?;
            result.added += 1;
            result.titles.push(title);
        }
        Ok(result)
    }
}

fn copy_dir(from: &Path, to: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(to)?;
    for entry in std::fs::read_dir(from)? {
        let entry = entry?;
        let target = to.join(entry.file_name());
        if entry.file_type()?.is_dir() {
            copy_dir(&entry.path(), &target)?;
        } else {
            std::fs::copy(entry.path(), target)?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::natural_cmp;

    #[test]
    fn natural_order() {
        let mut v = vec!["p10.jpg", "p2.jpg", "p1.jpg", "P3.jpg"];
        v.sort_by(|a, b| natural_cmp(a, b));
        assert_eq!(v, ["p1.jpg", "p2.jpg", "P3.jpg", "p10.jpg"]);
    }
}
