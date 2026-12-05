//! The folder rules every platform shares (WebDAV here; SMB on the phones): hidden entries are left out, folders and
//! video files show (folders first, natural sort by name), subtitles with the video's base name ride along with it,
//! and a file's title is cleaned up from its name.

use std::cmp::Ordering;

use serde::Serialize;

/// The video files a share shows.
pub const VIDEO_EXTENSIONS: [&str; 7] = ["mkv", "mp4", "webm", "avi", "m4v", "mov", "ts"];
/// Subtitles next to a video with the same base name (`Movie.srt`, `Movie.en.srt`).
pub const SUBTITLE_EXTENSIONS: [&str; 4] = ["srt", "ass", "ssa", "vtt"];
/// NAS bookkeeping folders, left out like dot files.
const HIDDEN: [&str; 6] = [
    "@eadir",
    "#recycle",
    "#snapshot",
    "$recycle.bin",
    "system volume information",
    "lost+found",
];

/// One entry as the server lists it, before the rules.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RawEntry {
    pub name: String,
    pub folder: bool,
    pub size: Option<u64>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Subtitle {
    pub name: String,
    pub path: String,
    /// The part between the video's base name and the extension (`en` in `Movie.en.srt`).
    pub lang: Option<String>,
}

/// A folder or a video file. `path` is the decoded path inside the share (`/Movies/Alien.mkv`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Entry {
    pub name: String,
    pub path: String,
    pub folder: bool,
    pub size: Option<u64>,
    pub subtitles: Vec<Subtitle>,
}

/// The lower-cased extension after the last dot.
pub fn extension(name: &str) -> Option<String> {
    let (stem, ext) = name.rsplit_once('.')?;
    (!stem.is_empty() && !ext.is_empty()).then(|| ext.to_lowercase())
}

fn stem(name: &str) -> &str {
    match name.rsplit_once('.') {
        Some((s, e)) if !s.is_empty() && !e.is_empty() => s,
        _ => name,
    }
}

pub fn is_video(name: &str) -> bool {
    extension(name).is_some_and(|e| VIDEO_EXTENSIONS.contains(&e.as_str()))
}

pub fn is_subtitle(name: &str) -> bool {
    extension(name).is_some_and(|e| SUBTITLE_EXTENSIONS.contains(&e.as_str()))
}

pub fn is_hidden(name: &str) -> bool {
    name.starts_with('.') || HIDDEN.contains(&name.to_lowercase().as_str())
}

/// `folder` + `/` + `name` (`/` is the root).
pub fn child_path(folder: &str, name: &str) -> String {
    format!("{}/{name}", folder.trim_end_matches('/'))
}

/// The parent folder of a path (`/` for a top-level entry).
pub fn parent_path(path: &str) -> String {
    match path.trim_end_matches('/').rsplit_once('/') {
        Some(("", _)) | None => "/".into(),
        Some((p, _)) => p.into(),
    }
}

/// The last segment of a path.
pub fn last_segment(path: &str) -> &str {
    path.trim_end_matches('/').rsplit('/').next().unwrap_or("")
}

/// Applies the rules to a folder's raw entries.
pub fn build(folder: &str, raw: Vec<RawEntry>) -> Vec<Entry> {
    let raw: Vec<RawEntry> = raw.into_iter().filter(|r| !is_hidden(&r.name)).collect();
    let mut subs: Vec<&RawEntry> = raw.iter().filter(|r| !r.folder && is_subtitle(&r.name)).collect();
    subs.sort_by(|a, b| natural_cmp(&a.name, &b.name));
    let entry = |r: &RawEntry, subtitles: Vec<Subtitle>| Entry {
        name: r.name.clone(),
        path: child_path(folder, &r.name),
        folder: r.folder,
        size: if r.folder { None } else { r.size },
        subtitles,
    };
    let mut folders: Vec<Entry> = raw.iter().filter(|r| r.folder).map(|r| entry(r, vec![])).collect();
    let mut videos: Vec<Entry> = raw
        .iter()
        .filter(|r| !r.folder && is_video(&r.name))
        .map(|r| {
            let video = stem(&r.name);
            let subtitles = subs
                .iter()
                .filter_map(|s| {
                    let lang = subtitle_lang(video, stem(&s.name))?;
                    Some(Subtitle {
                        name: s.name.clone(),
                        path: child_path(folder, &s.name),
                        lang,
                    })
                })
                .collect();
            entry(r, subtitles)
        })
        .collect();
    folders.sort_by(|a, b| natural_cmp(&a.name, &b.name));
    videos.sort_by(|a, b| natural_cmp(&a.name, &b.name));
    folders.extend(videos);
    folders
}

/// `Some(lang)` when a subtitle's base name belongs to the video's (equal, or the video's plus `.lang…`),
/// case-insensitively.
fn subtitle_lang(video: &str, sub: &str) -> Option<Option<String>> {
    let (v, s) = (video.to_lowercase(), sub.to_lowercase());
    if s == v {
        return Some(None);
    }
    if !s.starts_with(&format!("{v}.")) {
        return None;
    }
    let rest: String = sub.chars().skip(video.chars().count() + 1).collect();
    let lang = rest.split('.').next().unwrap_or("").to_string();
    Some((!lang.is_empty()).then_some(lang))
}

/// The entries whose name contains `query` (case-insensitive); a blank query keeps them all.
pub fn search(entries: &[Entry], query: &str) -> Vec<Entry> {
    let q = query.trim().to_lowercase();
    entries
        .iter()
        .filter(|e| q.is_empty() || e.name.to_lowercase().contains(&q))
        .cloned()
        .collect()
}

/// Natural order on names: lower-cased, digit runs compared as numbers ("Episode 2" before "Episode 10"), other runs
/// by Unicode scalar; ties broken by the raw names.
pub fn natural_cmp(a: &str, b: &str) -> Ordering {
    let (ca, cb) = (chunks(&a.to_lowercase()), chunks(&b.to_lowercase()));
    for (x, y) in ca.iter().zip(cb.iter()) {
        let o = if x.0 && y.0 {
            let (nx, ny) = (x.1.trim_start_matches('0'), y.1.trim_start_matches('0'));
            nx.len().cmp(&ny.len()).then_with(|| nx.cmp(ny))
        } else {
            x.1.cmp(&y.1)
        };
        if o != Ordering::Equal {
            return o;
        }
    }
    ca.len().cmp(&cb.len()).then_with(|| a.cmp(b))
}

fn chunks(s: &str) -> Vec<(bool, String)> {
    let mut out: Vec<(bool, String)> = vec![];
    for c in s.chars() {
        let digit = c.is_ascii_digit();
        match out.last_mut() {
            Some((d, run)) if *d == digit => run.push(c),
            _ => out.push((digit, c.to_string())),
        }
    }
    out
}

/// Words that end a release name's title part (resolution, source, codec).
const STOP: [&str; 28] = [
    "2160p", "1440p", "1080p", "1080i", "720p", "576p", "480p", "360p", "4k", "uhd", "hdr", "hdr10", "bluray", "bdrip",
    "brrip", "bdremux", "remux", "web-dl", "webdl", "webrip", "hdtv", "dvdrip", "x264", "x265", "h264", "h265", "hevc",
    "xvid",
];

/// A title from a video's file name: `Alien.1979.Directors.Cut.1080p.BluRay.x264-GROUP.mkv` → `Alien (1979)`,
/// `Some_Show_S01E02_The_Pilot.mkv` → `Some Show S01E02`. Bracketed parts go; the words split on spaces, dots and
/// underscores; the title ends at a year (kept as `(1979)`), an `S01E02` tag (kept) or a release word (dropped),
/// never at the first word.
pub fn file_title(name: &str) -> String {
    let base = if is_video(name) { stem(name) } else { name };
    let mut cleaned = String::new();
    let chars: Vec<char> = base.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        let close = match chars[i] {
            '[' => Some(']'),
            '{' => Some('}'),
            _ => None,
        };
        if let Some(close) = close {
            if let Some(end) = chars[i + 1..].iter().position(|c| *c == close) {
                cleaned.push(' ');
                i += end + 2;
                continue;
            }
        }
        cleaned.push(chars[i]);
        i += 1;
    }
    let mut words: Vec<&str> = vec![];
    let mut tail = None;
    for (i, word) in cleaned.split([' ', '.', '_']).filter(|w| !w.is_empty()).enumerate() {
        if i > 0 {
            let bare = word.strip_prefix('(').unwrap_or(word);
            let bare = bare.strip_suffix(')').unwrap_or(bare);
            if bare.len() == 4 && bare.chars().all(|c| c.is_ascii_digit()) {
                let year: u32 = bare.parse().unwrap_or(0);
                if (1900..=2099).contains(&year) {
                    tail = Some(format!("({year})"));
                    break;
                }
            }
            if let Some((s, e)) = episode_tag(word) {
                tail = Some(format!("S{s:02}E{e:02}"));
                break;
            }
            let lower = word.to_lowercase();
            let head = lower.split('-').next().unwrap_or("");
            if STOP.contains(&lower.as_str()) || STOP.contains(&head) {
                break;
            }
        }
        words.push(word);
    }
    let title = words.join(" ").trim_matches(|c: char| " -–_.".contains(c)).to_string();
    if title.is_empty() {
        return base.trim().to_string();
    }
    match tail {
        Some(t) => format!("{title} {t}"),
        None => title,
    }
}

/// `S01E02` / `s2e3` → (1, 2) / (2, 3).
fn episode_tag(word: &str) -> Option<(u32, u32)> {
    let lower = word.to_lowercase();
    let rest = lower.strip_prefix('s')?;
    let (season, rest) = rest.split_once('e')?;
    let ok = |d: &str, max: usize| !d.is_empty() && d.len() <= max && d.chars().all(|c| c.is_ascii_digit());
    (ok(season, 2) && ok(rest, 3)).then(|| (season.parse().unwrap_or(0), rest.parse().unwrap_or(0)))
}
