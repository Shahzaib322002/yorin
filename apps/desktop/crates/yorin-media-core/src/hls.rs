//! HLS master (multivariant) playlist parsing (iOS `HLSMasterParser.swift`): variants with bandwidth, resolution
//! and codecs, plus audio and subtitle renditions, URIs resolved against the playlist URL. I-frame playlists and
//! closed captions are ignored.

use std::collections::HashMap;

use serde::Serialize;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HlsVariant {
    pub url: String,
    pub bandwidth: i64,
    pub average_bandwidth: Option<i64>,
    pub width: Option<i64>,
    pub height: Option<i64>,
    pub codecs: Option<String>,
    pub frame_rate: Option<f64>,
    pub audio_group: Option<String>,
    pub subtitle_group: Option<String>,
}

impl HlsVariant {
    /// "1080p" from the resolution, else the bandwidth in kbps ("800 kbps").
    pub fn quality_label(&self) -> String {
        match self.height {
            Some(h) => format!("{h}p"),
            None => format!("{} kbps", (self.bandwidth as f64 / 1000.0).round() as i64),
        }
    }
}

/// An `EXT-X-MEDIA` audio or subtitle rendition.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HlsRendition {
    pub group_id: String,
    pub name: String,
    pub language: Option<String>,
    pub url: Option<String>,
    pub is_default: bool,
    pub autoselect: bool,
    /// Leading channel count of `CHANNELS` ("6" or "16/JOC" → 6). Audio only.
    pub channels: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HlsMaster {
    /// False for a media playlist (no `EXT-X-STREAM-INF`); everything else is then empty.
    pub is_master: bool,
    pub variants: Vec<HlsVariant>,
    pub audio: Vec<HlsRendition>,
    pub subtitles: Vec<HlsRendition>,
}

pub fn parse(text: &str, base_url: &str) -> HlsMaster {
    let mut variants = vec![];
    let mut audio = vec![];
    let mut subtitles = vec![];
    let mut pending: Option<HashMap<String, String>> = None;
    let normalized = text.replace("\r\n", "\n").replace('\r', "\n");
    for line in normalized.split('\n').map(str::trim).filter(|l| !l.is_empty()) {
        if let Some(rest) = line.strip_prefix("#EXT-X-STREAM-INF:") {
            pending = Some(attributes(rest));
        } else if let Some(rest) = line.strip_prefix("#EXT-X-MEDIA:") {
            let attrs = attributes(rest);
            match attrs.get("TYPE").map(|t| t.to_uppercase()).as_deref() {
                Some("AUDIO") => audio.push(rendition(&attrs, true, base_url)),
                Some("SUBTITLES") => subtitles.push(rendition(&attrs, false, base_url)),
                _ => {}
            }
        } else if !line.starts_with('#') {
            if let Some(attrs) = pending.take() {
                variants.push(variant(&attrs, line, base_url));
            }
        }
    }
    let is_master = !variants.is_empty();
    HlsMaster {
        is_master,
        variants,
        audio: if is_master { audio } else { vec![] },
        subtitles: if is_master { subtitles } else { vec![] },
    }
}

fn yes(v: Option<&String>) -> bool {
    v.is_some_and(|v| v.eq_ignore_ascii_case("YES"))
}

fn rendition(attrs: &HashMap<String, String>, is_audio: bool, base: &str) -> HlsRendition {
    HlsRendition {
        group_id: attrs.get("GROUP-ID").cloned().unwrap_or_default(),
        name: attrs.get("NAME").cloned().unwrap_or_default(),
        language: attrs.get("LANGUAGE").cloned(),
        url: attrs.get("URI").map(|u| resolve(u, base)),
        is_default: yes(attrs.get("DEFAULT")),
        autoselect: yes(attrs.get("AUTOSELECT")),
        channels: if is_audio {
            attrs.get("CHANNELS").and_then(|c| leading_int(c))
        } else {
            None
        },
    }
}

fn variant(attrs: &HashMap<String, String>, uri: &str, base: &str) -> HlsVariant {
    let resolution: Vec<i64> = attrs
        .get("RESOLUTION")
        .map(|r| r.to_lowercase().split('x').filter_map(|p| p.parse().ok()).collect())
        .unwrap_or_default();
    let has = resolution.len() == 2;
    HlsVariant {
        url: resolve(uri, base),
        bandwidth: attrs.get("BANDWIDTH").and_then(|b| b.parse().ok()).unwrap_or(0),
        average_bandwidth: attrs.get("AVERAGE-BANDWIDTH").and_then(|b| b.parse().ok()),
        width: has.then(|| resolution[0]),
        height: has.then(|| resolution[1]),
        codecs: attrs.get("CODECS").cloned(),
        frame_rate: attrs.get("FRAME-RATE").and_then(|f| f.parse().ok()),
        audio_group: attrs.get("AUDIO").cloned(),
        subtitle_group: attrs.get("SUBTITLES").cloned(),
    }
}

/// `KEY=value,KEY="quoted, value"` → map with quotes removed.
pub fn attributes(list: &str) -> HashMap<String, String> {
    let mut result = HashMap::new();
    let mut key = String::new();
    let mut value = String::new();
    let mut reading_key = true;
    let mut quoted = false;
    let mut commit = |key: &mut String, value: &mut String, reading_key: &mut bool| {
        let k = key.trim();
        if !k.is_empty() {
            result.insert(k.to_string(), std::mem::take(value));
        }
        key.clear();
        value.clear();
        *reading_key = true;
    };
    for c in list.chars() {
        if reading_key {
            match c {
                '=' => reading_key = false,
                ',' => commit(&mut key, &mut value, &mut reading_key),
                _ => key.push(c),
            }
        } else if c == '"' {
            quoted = !quoted;
        } else if c == ',' && !quoted {
            commit(&mut key, &mut value, &mut reading_key);
        } else {
            value.push(c);
        }
    }
    commit(&mut key, &mut value, &mut reading_key);
    result
}

/// RFC 3986 reference resolution; the reference comes back unchanged when either side does not parse.
pub fn resolve(reference: &str, base: &str) -> String {
    url::Url::parse(base)
        .and_then(|b| b.join(reference))
        .map(|u| u.to_string())
        .unwrap_or_else(|_| reference.to_string())
}

fn leading_int(text: &str) -> Option<i64> {
    let digits: String = text.chars().take_while(|c| c.is_ascii_digit()).collect();
    digits.parse().ok()
}
