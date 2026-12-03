//! Where downloads live under the downloads folder.
//!
//! Manga follows Mihon (`DownloadProvider`, `DiskUtil.buildValidFilename`), so the folder can move between Yorin
//! Desktop and Mihon / Yorin Android: `<source name (LANG)>/<manga title>/<scanlator>_<chapter>_<md5(url)[..6]>.cbz`.
//! Media: `Anime|TV|Movies/<title>/<episode label>/` holding `index.m3u8` (HLS) or `video.<ext>`, `subs/` and the
//! `yorin.json` sidecar.

use md5::{Digest, Md5};

/// Mihon's `DiskUtil.MAX_FILE_NAME_BYTES`.
pub const MAX_FILE_NAME_BYTES: usize = 240;

fn valid_fat_char(c: char) -> bool {
    !matches!(
        c,
        '\u{0}'..='\u{1f}' | '"' | '*' | '/' | ':' | '<' | '>' | '?' | '\\' | '|' | '\u{7f}'
    )
}

/// Mihon's `DiskUtil.buildValidFilename`: trim dots and spaces, replace invalid FAT characters with `_`, at most
/// `max_bytes` UTF-8 bytes (never cutting a character), "(invalid)" when nothing is left.
pub fn valid_filename(name: &str, max_bytes: usize) -> String {
    let name = name.trim_matches(|c| c == '.' || c == ' ');
    if name.is_empty() {
        return "(invalid)".into();
    }
    let mut out = String::with_capacity(name.len());
    for c in name.chars() {
        let c = if valid_fat_char(c) { c } else { '_' };
        if out.len() + c.len_utf8() > max_bytes {
            break;
        }
        out.push(c);
    }
    out
}

/// Mihon's source folder: `HttpSource.toString()` = "Name (LANG)".
pub fn source_dir(name: &str, lang: &str) -> String {
    let label = if lang.is_empty() {
        name.to_string()
    } else {
        format!("{name} ({})", lang.to_uppercase())
    };
    valid_filename(&label, MAX_FILE_NAME_BYTES)
}

pub fn title_dir(title: &str) -> String {
    valid_filename(title, MAX_FILE_NAME_BYTES)
}

/// Mihon's chapter name with the URL hash suffix (the default since 0.17): `<scanlator>_<name>_<md5[..6]>`.
pub fn chapter_name(name: &str, scanlator: Option<&str>, url: &str) -> String {
    let name = if name.trim().is_empty() { "Chapter" } else { name };
    let base = match scanlator.filter(|s| !s.trim().is_empty()) {
        Some(s) => format!("{s}_{name}"),
        None => name.to_string(),
    };
    let hash = Md5::digest(url.as_bytes());
    let hex: String = hash.iter().map(|b| format!("{b:02x}")).collect();
    format!("{}_{}", valid_filename(&base, MAX_FILE_NAME_BYTES - 11), &hex[..6])
}

/// The media kind's top folder.
pub fn media_kind_dir(kind: &str) -> &'static str {
    match kind {
        "movie" => "Movies",
        "tv" => "TV",
        _ => "Anime",
    }
}

/// The sidecar every media download carries (enough to play and re-import it).
pub const SIDECAR: &str = "yorin.json";

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn mihon_names() {
        assert_eq!(valid_filename("  ..Who? Me: <yes>.. ", 240), "Who_ Me_ _yes_");
        assert_eq!(valid_filename("...", 240), "(invalid)");
        assert_eq!(valid_filename("ééé", 5), "éé");
        assert_eq!(source_dir("MangaDex", "en"), "MangaDex (EN)");
        // md5("/chapter/1") = 6c1b9e…
        let name = chapter_name("Ch. 1", Some("Team/X"), "/chapter/1");
        assert!(name.starts_with("Team_X_Ch. 1_"), "{name}");
        assert_eq!(name.len(), "Team_X_Ch. 1_".len() + 6);
        assert!(chapter_name("", None, "/c").starts_with("Chapter_"));
    }
}
