//! What a provider's stream objects become (`docs/NUVIO_PLUGINS.md`, "Streams"). Providers are loose about
//! types (numbers for strings, `headers` under `behaviorHints`), so this reads leniently and drops what can't play.

use std::collections::BTreeMap;

use serde::Serialize;
use serde_json::Value;

/// A provider's stream, normalised. `url` is `http(s)://` or `magnet:`; a bare `infoHash` becomes a magnet.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginStream {
    pub url: String,
    /// The provider's label (`name`), e.g. "Provider A 1080p".
    pub name: Option<String>,
    /// The description line(s) (`title`, else `description`).
    pub title: Option<String>,
    /// As given: "1080p", "4K", "720", "Auto"…
    pub quality: Option<String>,
    /// As given: "1.4 GB", or a byte count as text.
    pub size: Option<String>,
    /// Request headers playback needs (`headers`, else `behaviorHints.proxyHeaders.request`, else
    /// `behaviorHints.headers`).
    pub headers: BTreeMap<String, String>,
    /// Set for torrents: the lower-case info hash.
    pub info_hash: Option<String>,
    pub file_idx: Option<i64>,
    /// `tracker:<url>` sources (a magnet's `tr=` and `sources`).
    pub sources: Vec<String>,
    pub filename: Option<String>,
    /// The audio language the provider gives (`language`).
    pub language: Option<String>,
    pub seeders: Option<u32>,
    pub subtitles: Vec<PluginSubtitle>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PluginSubtitle {
    pub url: String,
    pub lang: Option<String>,
    pub label: Option<String>,
}

impl PluginStream {
    pub fn is_torrent(&self) -> bool {
        self.info_hash.is_some()
    }
}

fn text(v: &Value, key: &str) -> Option<String> {
    match v.get(key)? {
        // "[object Object]" and friends are a provider bug, read as missing (as the Nuvio app).
        Value::String(s) if !s.trim().is_empty() && !s.contains("[object") => Some(s.trim().to_string()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn string_map(v: Option<&Value>) -> BTreeMap<String, String> {
    let mut out = BTreeMap::new();
    if let Some(Value::Object(map)) = v {
        for (k, v) in map {
            let value = match v {
                Value::String(s) => s.clone(),
                Value::Number(n) => n.to_string(),
                Value::Bool(b) => b.to_string(),
                _ => continue,
            };
            if !k.trim().is_empty()
                && !k.trim().eq_ignore_ascii_case("range")
                && !value.trim().is_empty()
                && !value.contains(['\r', '\n'])
            {
                out.insert(k.trim().to_string(), value);
            }
        }
    }
    out
}

/// A v1 info hash: 40 hex or 32 base32 characters, lower-cased.
pub fn info_hash(raw: &str) -> Option<String> {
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

/// One stream object, or `None` when it has nothing playable.
pub fn normalize(v: &Value) -> Option<PluginStream> {
    if !v.is_object() {
        return None;
    }
    // `url` is a string or `{ url }`.
    let raw_url = text(v, "url")
        .or_else(|| v.get("url").and_then(|u| text(u, "url")))
        .or_else(|| text(v, "link"));
    let hints = v.get("behaviorHints");
    let mut headers = string_map(v.get("headers"));
    if headers.is_empty() {
        headers = string_map(hints.and_then(|h| h.get("proxyHeaders")).and_then(|p| p.get("request")));
    }
    if headers.is_empty() {
        headers = string_map(hints.and_then(|h| h.get("headers")));
    }
    let mut sources: Vec<String> = v
        .get("sources")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|s| s.as_str().map(str::to_string))
        .collect();
    let file_idx = v.get("fileIdx").and_then(Value::as_i64).filter(|i| *i >= 0);
    let hash = text(v, "infoHash")
        .and_then(|h| info_hash(&h))
        .or_else(|| raw_url.as_deref().and_then(magnet_hash));
    let url = match (&raw_url, &hash) {
        (Some(u), None) if is_http(u) => u.clone(),
        (_, Some(hash)) => {
            if let Some(magnet) = raw_url
                .as_deref()
                .filter(|u| u.to_ascii_lowercase().starts_with("magnet:"))
            {
                let query = magnet.split_once('?').map(|(_, q)| q).unwrap_or("");
                for (k, v) in url::form_urlencoded::parse(query.as_bytes()) {
                    if k == "tr" {
                        sources.push(format!("tracker:{v}"));
                    }
                }
            }
            match file_idx {
                Some(i) => format!("magnet:?xt=urn:btih:{hash}&so={i}"),
                None => format!("magnet:?xt=urn:btih:{hash}"),
            }
        }
        _ => return None,
    };
    let subtitles = v
        .get("subtitles")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|s| {
            let url = text(s, "url")?;
            is_http(&url).then(|| PluginSubtitle {
                url,
                lang: text(s, "lang").or_else(|| text(s, "language")),
                label: text(s, "label").or_else(|| text(s, "name")),
            })
        })
        .collect();
    Some(PluginStream {
        url,
        name: text(v, "name"),
        title: text(v, "title").or_else(|| text(v, "description")),
        quality: text(v, "quality").or_else(|| text(v, "resolution")),
        size: text(v, "size"),
        headers,
        info_hash: hash,
        file_idx,
        sources,
        filename: text(v, "filename").or_else(|| hints.and_then(|h| text(h, "filename"))),
        language: text(v, "language"),
        seeders: v
            .get("seeders")
            .and_then(Value::as_u64)
            .map(|n| n.min(u32::MAX as u64) as u32),
        subtitles,
    })
}

fn is_http(url: &str) -> bool {
    let l = url.trim().to_ascii_lowercase();
    l.starts_with("https://") || l.starts_with("http://")
}

/// "1080p", "4K", "720", "2160p HDR" → the height the ranker uses ("1080p"); `None` for "Auto" or unknown.
pub fn quality_label(quality: &str) -> Option<String> {
    let lower = quality.to_ascii_lowercase();
    if lower.contains("4k") || lower.contains("uhd") {
        return Some("2160p".into());
    }
    let digits: String = lower
        .split(|c: char| !c.is_ascii_digit())
        .find(|d| d.len() >= 3 && d.len() <= 4)?
        .to_string();
    let height: u32 = digits.parse().ok()?;
    matches!(height, 144..=4320).then(|| format!("{height}p"))
}

/// "1.4 GB", "700MB", "1,2 GiB", or a plain byte count → bytes.
pub fn size_bytes(size: &str) -> Option<i64> {
    let s = size.trim();
    if let Ok(n) = s.parse::<i64>() {
        return (n > 0).then_some(n);
    }
    let split = s.find(|c: char| c.is_ascii_alphabetic())?;
    let number: f64 = s[..split].trim().replace(',', ".").parse().ok()?;
    let unit = s[split..].trim().to_ascii_uppercase();
    let mult = match unit.as_str() {
        "TB" | "TIB" => 1024f64.powi(4),
        "GB" | "GIB" => 1024f64.powi(3),
        "MB" | "MIB" => 1024f64.powi(2),
        "KB" | "KIB" => 1024f64,
        _ => return None,
    };
    Some((number * mult) as i64)
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn http_streams_keep_their_headers() {
        let s = normalize(&json!({
            "name": "Provider A 1080p", "title": "Movie (2020)\n1.4 GB", "url": "https://cdn.example.test/a.m3u8",
            "quality": "1080p", "size": "1.4 GB", "headers": { "Referer": "https://site.example.test/", "X-N": 5 }
        }))
        .unwrap();
        assert_eq!(s.url, "https://cdn.example.test/a.m3u8");
        assert_eq!(
            s.headers.get("Referer").map(String::as_str),
            Some("https://site.example.test/")
        );
        assert_eq!(s.headers.get("X-N").map(String::as_str), Some("5"));
        assert!(!s.is_torrent());
    }

    #[test]
    fn headers_from_behavior_hints() {
        let s = normalize(&json!({
            "url": "https://cdn.example.test/a.mp4",
            "behaviorHints": { "proxyHeaders": { "request": { "Origin": "https://o.example.test" } } }
        }))
        .unwrap();
        assert_eq!(
            s.headers.get("Origin").map(String::as_str),
            Some("https://o.example.test")
        );
    }

    #[test]
    fn torrents_become_magnets_with_trackers() {
        let hash = "0123456789abcdef0123456789abcdef01234567";
        let s = normalize(&json!({
            "url": format!("magnet:?xt=urn:btih:{}&tr=udp%3A%2F%2Ftracker.example.test%3A80", hash.to_uppercase()),
            "fileIdx": 2
        }))
        .unwrap();
        assert_eq!(s.info_hash.as_deref(), Some(hash));
        assert_eq!(s.url, format!("magnet:?xt=urn:btih:{hash}&so=2"));
        assert_eq!(s.sources, vec!["tracker:udp://tracker.example.test:80".to_string()]);
        let bare = normalize(&json!({ "infoHash": hash })).unwrap();
        assert_eq!(bare.url, format!("magnet:?xt=urn:btih:{hash}"));
    }

    #[test]
    fn junk_is_dropped() {
        assert!(normalize(&json!({ "url": "javascript:alert(1)" })).is_none());
        assert!(normalize(&json!({ "url": "file:///etc/passwd" })).is_none());
        assert!(normalize(&json!("https://a.example.test")).is_none());
        assert!(normalize(&json!({ "name": "no url" })).is_none());
    }

    #[test]
    fn quality_and_size() {
        assert_eq!(quality_label("1080p").as_deref(), Some("1080p"));
        assert_eq!(quality_label("4K HDR").as_deref(), Some("2160p"));
        assert_eq!(quality_label("720").as_deref(), Some("720p"));
        assert_eq!(quality_label("Auto"), None);
        assert_eq!(size_bytes("1.5 GB"), Some(1_610_612_736));
        assert_eq!(size_bytes("700MB"), Some(734_003_200));
        assert_eq!(size_bytes("12345"), Some(12345));
        assert_eq!(size_bytes("big"), None);
    }
}
