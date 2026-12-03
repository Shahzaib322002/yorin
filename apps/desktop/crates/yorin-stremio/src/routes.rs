//! Add-on URLs (iOS `StremioRoutes.swift`): `<base>/<resource>/<type>/<id>[/<extra>].json`, the configure page and
//! install-link normalisation.

use serde::{Deserialize, Serialize};

const MANIFEST_SUFFIX: &str = "/manifest.json";

/// The file a stream plays, as its add-on described it; sent to subtitle add-ons to match a release.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct FileHints {
    pub filename: Option<String>,
    pub video_size: Option<i64>,
    pub video_hash: Option<String>,
}

impl FileHints {
    pub fn is_empty(&self) -> bool {
        self.filename.is_none() && self.video_size.is_none() && self.video_hash.is_none()
    }
}

/// The base every resource hangs off: the manifest URL without its query and `/manifest.json`. Idempotent.
pub fn transport_base(manifest_url: &str) -> String {
    let mut base = match manifest_url.find('?') {
        Some(q) => &manifest_url[..q],
        None => manifest_url,
    }
    .to_string();
    if base.to_lowercase().ends_with(MANIFEST_SUFFIX) {
        base.truncate(base.len() - MANIFEST_SUFFIX.len());
    }
    while base.ends_with('/') {
        base.pop();
    }
    base
}

/// `<base>/configure`, the add-on's own settings page.
pub fn configure_url(manifest_url: &str) -> String {
    format!("{}/configure", transport_base(manifest_url))
}

/// Like `encodeURIComponent` (with `%20`), keeping `:` readable.
pub fn encode(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for b in value.bytes() {
        if b.is_ascii_alphanumeric() || b"-_.*~:".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// A resource request. Extras with an empty value are dropped; the rest go in one path segment as
/// `name=value&name=value`.
pub fn url(base: &str, resource: &str, kind: &str, id: &str, extras: &[(&str, &str)]) -> String {
    let segment = extras
        .iter()
        .filter(|(_, v)| !v.is_empty())
        .map(|(n, v)| format!("{}={}", encode(n), encode(v)))
        .collect::<Vec<_>>()
        .join("&");
    let tail = if segment.is_empty() {
        String::new()
    } else {
        format!("/{segment}")
    };
    format!(
        "{}/{resource}/{}/{}{tail}.json",
        transport_base(base),
        encode(kind),
        encode(id)
    )
}

pub fn catalog(manifest_url: &str, catalog: &crate::manifest::Catalog, extras: &[(&str, &str)]) -> String {
    url(manifest_url, "catalog", &catalog.kind, &catalog.id, extras)
}

pub fn meta(manifest_url: &str, kind: &str, id: &str) -> String {
    url(manifest_url, "meta", kind, id, &[])
}

pub fn stream(manifest_url: &str, kind: &str, video_id: &str) -> String {
    url(manifest_url, "stream", kind, video_id, &[])
}

/// Subtitles for a video, with the file hints add-ons use to match a release when known.
pub fn subtitles(manifest_url: &str, kind: &str, video_id: &str, hints: Option<&FileHints>) -> String {
    let size = hints.and_then(|h| h.video_size).map(|s| s.to_string());
    let mut extras: Vec<(&str, &str)> = vec![];
    if let Some(hash) = hints.and_then(|h| h.video_hash.as_deref()) {
        extras.push(("videoHash", hash));
    }
    if let Some(size) = size.as_deref() {
        extras.push(("videoSize", size));
    }
    if let Some(name) = hints.and_then(|h| h.filename.as_deref()) {
        extras.push(("filename", name));
    }
    url(manifest_url, "subtitles", kind, video_id, &extras)
}

/// The manifest URL for what the user pasted: trimmed, `stremio://` → `https://`, no scheme → `https://`, and
/// `/manifest.json` added when missing (a query string is kept after it). `None` for anything else.
pub fn normalize_install_link(input: &str) -> Option<String> {
    let mut text = input.trim().to_string();
    if text.is_empty() {
        return None;
    }
    let lower = text.to_lowercase();
    if lower.starts_with("stremio://") {
        text = format!("https://{}", &text["stremio://".len()..]);
    } else if !(lower.starts_with("http://") || lower.starts_with("https://")) {
        if text.contains("://") {
            return None;
        }
        text = format!("https://{text}");
    }
    let host_ok = url::Url::parse(&text)
        .ok()
        .and_then(|u| u.host_str().map(|h| !h.is_empty()))
        .unwrap_or(false);
    if !host_ok {
        return None;
    }
    if let Some(hash) = text.find('#') {
        text.truncate(hash);
    }
    let (mut path, mut query) = match text.find('?') {
        Some(m) => (text[..m].to_string(), text[m..].to_string()),
        None => (text.clone(), String::new()),
    };
    if query == "?" {
        query.clear();
    }
    while path.ends_with('/') {
        path.pop();
    }
    if !path.to_lowercase().ends_with(MANIFEST_SUFFIX) {
        path.push_str(MANIFEST_SUFFIX);
    }
    Some(path + &query)
}
