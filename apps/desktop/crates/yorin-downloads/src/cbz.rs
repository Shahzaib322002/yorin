//! Chapters as CBZ, the way Mihon writes them (`Downloader.archiveChapter` + `ComicInfo.xml`): pages are staged as
//! `NNN.<ext>` in `<chapter>.tmp/` (so a killed download resumes per page), then zipped with `ComicInfo.xml` into
//! `<chapter>.cbz.tmp` and renamed, so a half-written archive never looks finished.

use std::{
    io::Write,
    path::{Path, PathBuf},
};

use crate::DlError;

/// Mihon's `ComicInfo` fields (the ones it fills for a downloaded chapter).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct ComicInfo {
    /// The chapter name.
    pub title: String,
    pub series: String,
    pub number: Option<f64>,
    pub web: Option<String>,
    pub summary: Option<String>,
    pub writer: Option<String>,
    pub penciller: Option<String>,
    pub translator: Option<String>,
    pub genre: Option<String>,
    /// Tachiyomi's publishing status ("Ongoing", "Completed", …).
    pub status: Option<String>,
    pub source: Option<String>,
}

fn escape(text: &str) -> String {
    text.chars()
        .filter(|c| !c.is_control() || matches!(c, '\n' | '\t'))
        .fold(String::with_capacity(text.len()), |mut s, c| {
            match c {
                '&' => s.push_str("&amp;"),
                '<' => s.push_str("&lt;"),
                '>' => s.push_str("&gt;"),
                '"' => s.push_str("&quot;"),
                '\'' => s.push_str("&apos;"),
                c => s.push(c),
            }
            s
        })
}

fn number_text(n: f64) -> String {
    if n.fract() == 0.0 {
        format!("{}", n as i64)
    } else {
        format!("{n}")
    }
}

impl ComicInfo {
    pub fn to_xml(&self) -> String {
        let mut out = String::from(
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<ComicInfo xmlns:xsd=\"http://www.w3.org/2001/XMLSchema\" \
xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\" xmlns:ty=\"http://www.w3.org/2001/XMLSchema\">\n",
        );
        let mut field = |name: &str, value: Option<&str>| {
            if let Some(v) = value.filter(|v| !v.trim().is_empty()) {
                out.push_str(&format!("  <{name}>{}</{name}>\n", escape(v)));
            }
        };
        field("Title", Some(&self.title));
        field("Series", Some(&self.series));
        field("Number", self.number.filter(|n| *n >= 0.0).map(number_text).as_deref());
        field("Summary", self.summary.as_deref());
        field("Writer", self.writer.as_deref());
        field("Penciller", self.penciller.as_deref());
        field("Translator", self.translator.as_deref());
        field("Genre", self.genre.as_deref());
        field("Web", self.web.as_deref());
        field("ty:PublishingStatusTachiyomi", self.status.as_deref());
        field("ty:SourceMihon", self.source.as_deref());
        out.push_str("</ComicInfo>\n");
        out
    }
}

/// The image type from its first bytes (`jpg`, `png`, `gif`, `webp`, `avif`, `jxl`), or `jpg`.
pub fn image_extension(bytes: &[u8]) -> &'static str {
    match bytes {
        [0xFF, 0xD8, ..] => "jpg",
        [0x89, b'P', b'N', b'G', ..] => "png",
        [b'G', b'I', b'F', ..] => "gif",
        [b'R', b'I', b'F', b'F', _, _, _, _, b'W', b'E', b'B', b'P', ..] => "webp",
        [_, _, _, _, b'f', b't', b'y', b'p', b'a', b'v', b'i', b'f', ..] => "avif",
        [0xFF, 0x0A, ..] | [0, 0, 0, 0x0C, b'J', b'X', b'L', b' ', ..] => "jxl",
        _ => "jpg",
    }
}

/// The staging folder of `<chapter>.cbz`.
pub fn staging_dir(cbz: &Path) -> PathBuf {
    let mut name = cbz.file_stem().map(|n| n.to_os_string()).unwrap_or_default();
    name.push(".tmp");
    cbz.with_file_name(name)
}

/// The staged file of page `index` (1-based names, as Mihon: `001.jpg`), if it is there.
pub fn staged_page(staging: &Path, index: usize) -> Option<PathBuf> {
    let prefix = format!("{:03}.", index + 1);
    std::fs::read_dir(staging).ok()?.flatten().map(|e| e.path()).find(|p| {
        p.file_name()
            .and_then(|n| n.to_str())
            .is_some_and(|n| n.starts_with(&prefix) && !n.ends_with(".part"))
    })
}

/// Stores page `index` in the staging folder (`.part`, then renamed).
pub fn stage_page(staging: &Path, index: usize, bytes: &[u8]) -> Result<PathBuf, DlError> {
    std::fs::create_dir_all(staging)?;
    let name = format!("{:03}.{}", index + 1, image_extension(bytes));
    let dest = staging.join(&name);
    let part = staging.join(format!("{name}.part"));
    std::fs::write(&part, bytes)?;
    std::fs::rename(&part, &dest)?;
    Ok(dest)
}

/// Zips the staged pages (in name order) and `ComicInfo.xml` into `cbz`, then removes the staging folder.
/// Images are stored (they don't compress), the XML deflated.
pub fn pack(staging: &Path, cbz: &Path, info: &ComicInfo) -> Result<u64, DlError> {
    let mut pages: Vec<PathBuf> = std::fs::read_dir(staging)?
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.is_file() && p.extension().is_some_and(|e| e != "part"))
        .collect();
    pages.sort();
    if pages.is_empty() {
        return Err(DlError::Invalid("The chapter has no pages".into()));
    }
    if let Some(dir) = cbz.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let mut tmp_name = cbz.file_name().map(|n| n.to_os_string()).unwrap_or_default();
    tmp_name.push(".tmp");
    let tmp = cbz.with_file_name(tmp_name);
    let file = std::fs::File::create(&tmp)?;
    let mut zip = zip::ZipWriter::new(std::io::BufWriter::new(file));
    let stored = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Stored);
    let deflated = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
    let zerr = |e: zip::result::ZipError| DlError::Io(e.to_string());
    for page in &pages {
        let name = page
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or_default()
            .to_string();
        zip.start_file(name, stored).map_err(zerr)?;
        zip.write_all(&std::fs::read(page)?)?;
    }
    zip.start_file("ComicInfo.xml", deflated).map_err(zerr)?;
    zip.write_all(info.to_xml().as_bytes())?;
    let mut writer = zip.finish().map_err(zerr)?;
    writer.flush()?;
    drop(writer);
    std::fs::rename(&tmp, cbz)?;
    let _ = std::fs::remove_dir_all(staging);
    Ok(std::fs::metadata(cbz)?.len())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn comic_info_like_mihon() {
        let info = ComicInfo {
            title: "Chapter 12 <Final>".into(),
            series: "Frieren & Co".into(),
            number: Some(12.0),
            translator: Some("Team".into()),
            status: Some("Ongoing".into()),
            ..Default::default()
        };
        let xml = info.to_xml();
        assert!(xml.contains("<Title>Chapter 12 &lt;Final&gt;</Title>"));
        assert!(xml.contains("<Series>Frieren &amp; Co</Series>"));
        assert!(xml.contains("<Number>12</Number>"));
        assert!(xml.contains("<ty:PublishingStatusTachiyomi>Ongoing</ty:PublishingStatusTachiyomi>"));
        assert!(!xml.contains("<Writer>"));
    }

    #[test]
    fn stages_resumes_and_packs() {
        let dir = std::env::temp_dir().join(format!(
            "yorin-cbz-{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let cbz = dir.join("Source/Title/Team_Chapter 1.cbz");
        let staging = staging_dir(&cbz);
        assert_eq!(staging.file_name().unwrap(), "Team_Chapter 1.tmp");
        stage_page(&staging, 0, &[0xFF, 0xD8, 1, 2]).unwrap();
        stage_page(&staging, 1, b"\x89PNG....").unwrap();
        assert!(staged_page(&staging, 1).unwrap().ends_with("002.png"));
        assert!(staged_page(&staging, 2).is_none());
        let size = pack(
            &staging,
            &cbz,
            &ComicInfo {
                title: "Chapter 1".into(),
                ..Default::default()
            },
        )
        .unwrap();
        assert!(size > 0);
        assert!(!staging.exists());
        let mut zip = zip::ZipArchive::new(std::fs::File::open(&cbz).unwrap()).unwrap();
        let names: Vec<String> = (0..zip.len())
            .map(|i| zip.by_index(i).unwrap().name().unwrap().to_string())
            .collect();
        assert_eq!(names, ["001.jpg", "002.png", "ComicInfo.xml"]);
        let _ = std::fs::remove_dir_all(dir);
    }
}
