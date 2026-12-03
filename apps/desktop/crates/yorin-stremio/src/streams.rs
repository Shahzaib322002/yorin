//! What the app does with add-on streams (iOS `StremioStreams.swift`):
//!
//! - `url` (http/https): played, labelled with the add-on's name; `proxyHeaders.request` become request headers;
//!   `notWebReady` doesn't matter.
//! - `ytId`: a trailer link that opens YouTube. `externalUrl`: a link opened outside the app.
//! - `infoHash` or a `magnet:` url: counted in `hidden_torrents` and kept in `torrents` (with `fileIdx`, `sources`, the
//!   seeders and size the add-on's text gives). The app lists them only when the user turned torrent streaming on;
//!   this crate never resolves them.

use std::collections::{HashMap, HashSet};

use serde::Serialize;
use yorin_media_core::{language::display_name, ranker::quality_height, MediaStream, StreamContainer, SubtitleRef};

use crate::{
    models::{Stream, Subtitle},
    routes::FileHints,
};

/// A stream the player can play, with what Stremio adds on top of `MediaStream`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Playable {
    /// url, quality, label (= add-on name), container, request headers and subtitles.
    pub stream: MediaStream,
    /// The player ranks a stream of the previous episode's group first so autoplay stays on the release.
    pub binge_group: Option<String>,
    pub filename: Option<String>,
    pub video_size: Option<i64>,
    pub video_hash: Option<String>,
    /// The add-on's own line, whitespace folded: "Show S01E02 · 1.1 GB".
    pub detail: Option<String>,
    /// The picker's subtitle: `detail`, then the container ("Show S01E02 · 1.1 GB · MP4").
    pub detail_line: Option<String>,
    /// The add-on's own text as Stremio shows it: `name`, then `title` (else `description`), lines kept.
    pub raw: Option<String>,
    /// Set for a torrent stream (its `stream.url` is a `magnet:` link that only identifies it).
    pub torrent: Option<TorrentRef>,
}

/// What a torrent stream needs to play, plus what the picker shows.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TorrentRef {
    /// Lower-case, as the add-on gave it (40 hex or 32 base32 characters).
    pub info_hash: String,
    pub file_idx: Option<i64>,
    /// `tracker:<url>` / `dht:<hash>` entries.
    pub sources: Vec<String>,
    /// From the add-on's text ("👤 52"), when it says.
    pub seeders: Option<u32>,
}

impl Playable {
    pub fn addon_name(&self) -> Option<&str> {
        self.stream.label.as_deref()
    }

    /// The hints subtitle add-ons take; `None` when the add-on gave none.
    pub fn file_hints(&self) -> Option<FileHints> {
        let h = FileHints {
            filename: self.filename.clone(),
            video_size: self.video_size,
            video_hash: self.video_hash.clone(),
        };
        (!h.is_empty()).then_some(h)
    }
}

/// A trailer (opens YouTube) or an external link (opens outside the app).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Link {
    pub title: String,
    pub url: String,
    pub addon_name: String,
}

/// One add-on's (or several merged add-ons') streams.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct StreamResult {
    /// Grouped by add-on (in add-on order), best quality first within each.
    pub playable: Vec<Playable>,
    pub trailers: Vec<Link>,
    pub external_links: Vec<Link>,
    /// Torrent streams (`infoHash` or `magnet:`), counted whether or not they can be played.
    pub hidden_torrents: usize,
    /// The torrent streams with a usable info hash, best quality first.
    pub torrents: Vec<Playable>,
}

impl StreamResult {
    pub fn streams(&self) -> Vec<&MediaStream> {
        self.playable.iter().map(|p| &p.stream).collect()
    }

    pub fn is_empty(&self) -> bool {
        self.playable.is_empty()
            && self.trailers.is_empty()
            && self.external_links.is_empty()
            && self.hidden_torrents == 0
    }
}

fn is_playable_url(url: &str) -> bool {
    let l = url.to_lowercase();
    l.starts_with("http://") || l.starts_with("https://")
}

pub fn map(streams: &[Stream], addon_name: &str) -> StreamResult {
    let mut result = StreamResult::default();
    let mut playable = vec![];
    for s in streams {
        if let Some(url) = s.url.as_deref().filter(|u| is_playable_url(u)) {
            playable.push(play(s, url, addon_name));
        } else if let Some(yt) = &s.yt_id {
            result.trailers.push(Link {
                title: s
                    .title
                    .clone()
                    .or_else(|| s.name.clone())
                    .unwrap_or_else(|| "Trailer".into()),
                url: youtube_url(yt),
                addon_name: addon_name.into(),
            });
        } else if let Some(ext) = &s.external_url {
            result.external_links.push(Link {
                title: s
                    .title
                    .clone()
                    .or_else(|| s.name.clone())
                    .unwrap_or_else(|| ext.clone()),
                url: ext.clone(),
                addon_name: addon_name.into(),
            });
        } else if s.info_hash.is_some()
            || s.url
                .as_deref()
                .is_some_and(|u| u.to_lowercase().starts_with("magnet:"))
        {
            result.hidden_torrents += 1;
            if let Some(t) = torrent_playable(s, addon_name) {
                result.torrents.push(t);
            }
        }
    }
    // Stable: best quality first, ties keep add-on order.
    let by_quality = |p: &Playable| std::cmp::Reverse(quality_height(p.stream.quality.as_deref()).unwrap_or(0));
    playable.sort_by_key(by_quality);
    result.torrents.sort_by_key(by_quality);
    result.playable = playable;
    result
}

/// A v1 info hash as the add-on wrote it: 40 hex or 32 base32 characters, lower-cased.
fn info_hash(raw: &str) -> Option<String> {
    let raw = raw.trim();
    let ok = (raw.len() == 40 && raw.chars().all(|c| c.is_ascii_hexdigit()))
        || (raw.len() == 32 && raw.chars().all(|c| c.is_ascii_alphanumeric()));
    ok.then(|| raw.to_ascii_lowercase())
}

fn magnet_hash(url: &str) -> Option<String> {
    let lower = url.to_ascii_lowercase();
    let start = lower.find("urn:btih:")? + "urn:btih:".len();
    info_hash(lower[start..].split('&').next()?)
}

fn torrent_playable(s: &Stream, addon_name: &str) -> Option<Playable> {
    let hash = s
        .info_hash
        .as_deref()
        .and_then(info_hash)
        .or_else(|| s.url.as_deref().and_then(magnet_hash))?;
    let mut sources = s.sources.clone();
    if let Some(url) = s
        .url
        .as_deref()
        .filter(|u| u.to_ascii_lowercase().starts_with("magnet:"))
    {
        // A magnet's own trackers (`tr=`), as `tracker:` sources.
        let query = url.split_once('?').map(|(_, q)| q).unwrap_or("");
        for (k, v) in url::form_urlencoded::parse(query.as_bytes()) {
            if k == "tr" {
                sources.push(format!("tracker:{v}"));
            }
        }
    }
    let file_idx = s.file_idx.filter(|i| *i >= 0);
    let url = match file_idx {
        Some(i) => format!("magnet:?xt=urn:btih:{hash}&so={i}"),
        None => format!("magnet:?xt=urn:btih:{hash}"),
    };
    let text = [&s.name, &s.title, &s.description]
        .into_iter()
        .flatten()
        .cloned()
        .collect::<Vec<_>>()
        .join(" ");
    let mut p = play(s, &url, addon_name);
    if p.video_size.is_none() {
        p.video_size = size_bytes(&text);
    }
    p.torrent = Some(TorrentRef {
        info_hash: hash,
        file_idx,
        sources,
        seeders: seeders(&text),
    });
    Some(p)
}

/// "👤 52" (most torrent add-ons) or "Seeders: 52" / "seeds 52".
pub fn seeders(text: &str) -> Option<u32> {
    let digits_after = |rest: &str| -> Option<u32> {
        let rest = rest.trim_start_matches(|c: char| c.is_whitespace() || c == ':');
        let n: String = rest.chars().take_while(|c| c.is_ascii_digit()).collect();
        n.parse().ok()
    };
    if let Some(i) = text.find('\u{1F464}') {
        if let Some(n) = digits_after(&text[i + '\u{1F464}'.len_utf8()..]) {
            return Some(n);
        }
    }
    let lower = text.to_lowercase();
    ["seeders", "seeds"]
        .iter()
        .find_map(|w| lower.find(w).and_then(|i| digits_after(&lower[i + w.len()..])))
}

/// "💾 1.2 GB", "700 MB", "4.37 GiB" → bytes.
pub fn size_bytes(text: &str) -> Option<i64> {
    let words: Vec<&str> = text.split_whitespace().collect();
    words.windows(2).find_map(|w| {
        let n: f64 = w[0].trim_start_matches('\u{1F4BE}').replace(',', ".").parse().ok()?;
        let unit = w[1]
            .trim_end_matches(|c: char| !c.is_ascii_alphabetic())
            .to_ascii_uppercase();
        let mult = match unit.as_str() {
            "TB" | "TIB" => 1024f64.powi(4),
            "GB" | "GIB" => 1024f64.powi(3),
            "MB" | "MIB" => 1024f64.powi(2),
            _ => return None,
        };
        Some((n * mult) as i64)
    })
}

/// Several add-ons' results in add-on order; a repeated URL (stream or link) is kept only the first time.
pub fn merge(results: Vec<StreamResult>) -> StreamResult {
    let mut seen = HashSet::new();
    let mut merged = StreamResult::default();
    for r in results {
        merged
            .playable
            .extend(r.playable.into_iter().filter(|p| seen.insert(p.stream.url.clone())));
        merged
            .trailers
            .extend(r.trailers.into_iter().filter(|l| seen.insert(l.url.clone())));
        merged
            .external_links
            .extend(r.external_links.into_iter().filter(|l| seen.insert(l.url.clone())));
        merged.hidden_torrents += r.hidden_torrents;
        merged
            .torrents
            .extend(r.torrents.into_iter().filter(|p| seen.insert(p.stream.url.clone())));
    }
    merged
}

/// "3 torrent streams hidden" / "1 torrent stream hidden"; `None` for none.
pub fn hidden_torrents_text(count: usize) -> Option<String> {
    match count {
        0 => None,
        1 => Some("1 torrent stream hidden".into()),
        n => Some(format!("{n} torrent streams hidden")),
    }
}

pub fn youtube_url(yt_id: &str) -> String {
    format!("https://www.youtube.com/watch?v={yt_id}")
}

/// "1080p" from a stream's text ("4k" and "uhd" read as 2160p); `None` when none says.
pub fn quality(text: &str) -> Option<&'static str> {
    text.to_lowercase()
        .split(|c: char| !(c.is_alphanumeric() || c == '_'))
        .find_map(|t| {
            Some(match t {
                "4320p" => "4320p",
                "2160p" | "4k" | "uhd" => "2160p",
                "1440p" => "1440p",
                "1080p" => "1080p",
                "720p" => "720p",
                "576p" => "576p",
                "480p" => "480p",
                "360p" => "360p",
                "240p" => "240p",
                _ => return None,
            })
        })
}

/// From the URL, else the file name the add-on gave.
pub fn container(url: &str, filename: Option<&str>) -> StreamContainer {
    let from_url = StreamContainer::sniff(url);
    match (from_url, filename) {
        (StreamContainer::Unknown, Some(f)) => StreamContainer::sniff(&format!("https://file/{f}")),
        _ => from_url,
    }
}

/// For the next episode: streams of the same binge group first, order otherwise unchanged.
pub fn prefer_group(streams: Vec<Playable>, binge_group: Option<&str>) -> Vec<Playable> {
    let Some(group) = binge_group else {
        return streams;
    };
    let (mut first, rest): (Vec<_>, Vec<_>) = streams
        .into_iter()
        .partition(|p| p.binge_group.as_deref() == Some(group));
    first.extend(rest);
    first
}

/// Subtitle refs from several add-ons: repeated URLs dropped, repeated language names numbered ("English 2").
pub fn subtitle_refs(subtitles: &[Subtitle]) -> Vec<SubtitleRef> {
    let mut seen = HashSet::new();
    let mut counts: HashMap<String, usize> = HashMap::new();
    subtitles
        .iter()
        .filter(|s| seen.insert(s.url.clone()))
        .map(|s| {
            let name = display_name(s.lang.as_deref());
            let n = counts.entry(name.clone()).or_insert(0);
            *n += 1;
            let label = if *n == 1 { name } else { format!("{name} {n}") };
            SubtitleRef::new(s.url.clone(), label, s.lang.clone())
        })
        .collect()
}

fn play(s: &Stream, url: &str, addon_name: &str) -> Playable {
    let text = [&s.name, &s.title, &s.description, &s.filename]
        .into_iter()
        .flatten()
        .cloned()
        .collect::<Vec<_>>()
        .join(" ");
    let container = container(url, s.filename.as_deref());
    let mut stream = MediaStream::new(url);
    stream.quality = quality(&text).map(str::to_string);
    stream.label = Some(addon_name.into());
    stream.container = container;
    stream.headers = s.headers.clone();
    stream.subtitles = s
        .subtitles
        .iter()
        .map(|sub| SubtitleRef::new(sub.url.clone(), display_name(sub.lang.as_deref()), sub.lang.clone()))
        .collect();
    let detail = detail(s);
    let mut container_name = (container != StreamContainer::Unknown).then(|| container.as_str().to_uppercase());
    if let (Some(name), Some(d)) = (&container_name, &detail) {
        if d.to_uppercase().ends_with(name.as_str()) {
            container_name = None;
        }
    }
    let line = [detail.clone(), container_name]
        .into_iter()
        .flatten()
        .collect::<Vec<_>>()
        .join(" · ");
    Playable {
        stream,
        binge_group: s.binge_group.clone(),
        filename: s.filename.clone(),
        video_size: s.video_size,
        video_hash: s.video_hash.clone(),
        detail,
        detail_line: (!line.is_empty()).then_some(line),
        torrent: None,
        raw: raw(s),
    }
}

/// `name`, then `title` (else `description`): each line trimmed, blank lines dropped, line breaks kept.
pub fn raw(s: &Stream) -> Option<String> {
    let text = [s.name.as_ref(), s.title.as_ref().or(s.description.as_ref())]
        .into_iter()
        .flatten()
        .flat_map(|t| t.lines())
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect::<Vec<_>>()
        .join("\n");
    (!text.is_empty()).then_some(text)
}

/// The stream's title (else description, else name), its lines trimmed and joined with " · ".
fn detail(s: &Stream) -> Option<String> {
    let text = s.title.as_ref().or(s.description.as_ref()).or(s.name.as_ref())?;
    let line = text
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty())
        .collect::<Vec<_>>()
        .join(" · ");
    (!line.is_empty()).then_some(line)
}
