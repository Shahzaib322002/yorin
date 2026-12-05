//! TorBox's v1 API as Yorin uses it: URLs, bodies, answers and errors (`docs/TORBOX.md`, API calls).

use std::collections::BTreeSet;

use serde::Serialize;
use serde_json::Value;

pub const BASE: &str = "https://api.torbox.app/v1/api";

/// A boundary that never appears in a magnet link.
pub const BOUNDARY: &str = "----yorin-torbox-7f3a9c";

/// 40 hex or 32 base32 characters → lower-case hex; anything else → `None`.
pub fn normalize_hash(raw: &str) -> Option<String> {
    yorin_torrent::magnet::normalize_info_hash(raw)
}

pub fn user_url() -> String {
    format!("{BASE}/user/me")
}

pub fn check_cached_url() -> String {
    format!("{BASE}/torrents/checkcached?format=list&list_files=false")
}

pub fn my_list_url() -> String {
    format!("{BASE}/torrents/mylist")
}

pub fn torrent_url(id: u64) -> String {
    format!("{BASE}/torrents/mylist?id={id}&bypass_cache=true")
}

pub fn create_url() -> String {
    format!("{BASE}/torrents/createtorrent")
}

/// The one URL that carries the key (TorBox takes it nowhere else for this call). Never stored or logged.
pub fn request_dl_url(key: &str, torrent_id: u64, file_id: u64) -> String {
    format!(
        "{BASE}/torrents/requestdl?token={}&torrent_id={torrent_id}&file_id={file_id}",
        encode(key)
    )
}

/// The hashes asked about: normalised, each once, in the order given; invalid ones are left out.
pub fn check_cached_hashes<'a>(hashes: impl IntoIterator<Item = &'a str>) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    for h in hashes.into_iter().filter_map(normalize_hash) {
        if !out.contains(&h) {
            out.push(h);
        }
    }
    out
}

/// `{"hashes": [...]}`.
pub fn check_cached_body(hashes: &[String]) -> Vec<u8> {
    serde_json::to_vec(&serde_json::json!({ "hashes": hashes })).unwrap_or_default()
}

/// The `createtorrent` form: the bare magnet, added only when it is cached.
pub fn create_form(hash: &str) -> Vec<(String, String)> {
    vec![
        ("magnet".into(), format!("magnet:?xt=urn:btih:{hash}")),
        ("add_only_if_cached".into(), "true".into()),
    ]
}

/// A `multipart/form-data` body for [`create_form`]'s fields (boundary [`BOUNDARY`]).
pub fn multipart(fields: &[(String, String)]) -> Vec<u8> {
    let mut out = String::new();
    for (name, value) in fields {
        out.push_str(&format!(
            "--{BOUNDARY}\r\nContent-Disposition: form-data; name=\"{name}\"\r\n\r\n{value}\r\n"
        ));
    }
    out.push_str(&format!("--{BOUNDARY}--\r\n"));
    out.into_bytes()
}

fn encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// Why a TorBox call failed. [`TorBoxError::kind`] is the name `expected.json › errors` uses.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TorBoxError {
    /// 401/403, `BAD_TOKEN`, `NO_AUTH`, `AUTH_ERROR`.
    Unauthorized,
    /// `PLAN_RESTRICTED_FEATURE`.
    Plan,
    /// `DOWNLOAD_NOT_CACHED`.
    NotCached,
    /// 429, `RATE_LIMIT_EXCEEDED`.
    RateLimited,
    /// The torrent has no video file the players open.
    NoVideo,
    Http(u16),
    /// `success: false` with another code; TorBox's own text.
    Api(String),
    TimedOut,
    /// Couldn't reach TorBox (the transport error is not kept: it could carry the URL).
    Network,
    /// An answer that doesn't parse.
    BadAnswer,
    /// Not a valid info hash.
    InvalidHash,
}

impl TorBoxError {
    pub fn kind(&self) -> &'static str {
        match self {
            Self::Unauthorized => "unauthorized",
            Self::Plan => "plan",
            Self::NotCached => "notCached",
            Self::RateLimited => "rateLimited",
            Self::NoVideo => "noVideo",
            Self::Http(_) => "http",
            Self::Api(_) => "api",
            Self::TimedOut => "timedOut",
            Self::Network => "network",
            Self::BadAnswer => "badAnswer",
            Self::InvalidHash => "invalidHash",
        }
    }
}

impl std::fmt::Display for TorBoxError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Unauthorized => f.write_str("TorBox didn't accept your API key"),
            Self::Plan => f.write_str("Your TorBox plan doesn't include the API"),
            Self::NotCached => f.write_str("No longer cached on TorBox"),
            Self::RateLimited => f.write_str("TorBox is busy, try again in a minute"),
            Self::NoVideo => f.write_str("TorBox has no video file for this stream"),
            Self::Http(s) => write!(f, "TorBox answered HTTP {s}"),
            Self::Api(detail) => write!(f, "TorBox: {detail}"),
            Self::TimedOut => f.write_str("TorBox didn't answer in time"),
            Self::Network => f.write_str("Couldn't reach TorBox"),
            Self::BadAnswer => f.write_str("TorBox answered something Yorin doesn't understand"),
            Self::InvalidHash => f.write_str("This torrent stream has no valid info hash"),
        }
    }
}

impl std::error::Error for TorBoxError {}

/// The error an answer is, if any: a non-2xx status or `success: false`, by TorBox's `error` code first.
pub fn error_of(status: u16, body: &[u8]) -> Option<TorBoxError> {
    let v: Option<Value> = serde_json::from_slice(body).ok();
    let failed = v.as_ref().and_then(|v| v.get("success")).and_then(Value::as_bool) == Some(false);
    if (200..300).contains(&status) && !failed {
        return None;
    }
    let code = v
        .as_ref()
        .and_then(|v| v.get("error"))
        .and_then(Value::as_str)
        .unwrap_or("");
    Some(match code {
        "BAD_TOKEN" | "NO_AUTH" | "AUTH_ERROR" => TorBoxError::Unauthorized,
        "PLAN_RESTRICTED_FEATURE" => TorBoxError::Plan,
        "DOWNLOAD_NOT_CACHED" => TorBoxError::NotCached,
        "RATE_LIMIT_EXCEEDED" => TorBoxError::RateLimited,
        _ => match status {
            401 | 403 => TorBoxError::Unauthorized,
            429 => TorBoxError::RateLimited,
            200..=299 => TorBoxError::Api(
                v.as_ref()
                    .and_then(|v| v.get("detail"))
                    .and_then(Value::as_str)
                    .unwrap_or(code)
                    .to_string(),
            ),
            s => TorBoxError::Http(s),
        },
    })
}

fn data(body: &[u8]) -> Result<Value, TorBoxError> {
    let v: Value = serde_json::from_slice(body).map_err(|_| TorBoxError::BadAnswer)?;
    Ok(v.get("data").cloned().unwrap_or(Value::Null))
}

/// `0` Free, `1` Essential, `2` Pro, `3` Standard.
pub fn plan_name(plan: i64) -> Option<&'static str> {
    match plan {
        0 => Some("Free"),
        1 => Some("Essential"),
        2 => Some("Pro"),
        3 => Some("Standard"),
        _ => None,
    }
}

/// What Settings shows: the plan and until when (the e-mail address in the same answer is never kept).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Account {
    pub plan: Option<i64>,
    pub plan_name: Option<String>,
    pub premium_expires_at: Option<String>,
}

pub fn account(body: &[u8]) -> Result<Account, TorBoxError> {
    let d = data(body)?;
    if !d.is_object() {
        return Err(TorBoxError::BadAnswer);
    }
    let plan = d.get("plan").and_then(Value::as_i64);
    Ok(Account {
        plan,
        plan_name: plan.and_then(plan_name).map(str::to_string),
        premium_expires_at: d
            .get("premium_expires_at")
            .and_then(Value::as_str)
            .filter(|s| !s.is_empty())
            .map(str::to_string),
    })
}

/// The cached hashes in a `checkcached` answer (`format=list` or `object`), normalised.
pub fn cached_hashes(body: &[u8]) -> Result<BTreeSet<String>, TorBoxError> {
    let d = data(body)?;
    let hash_of = |entry: &Value, key: Option<&str>| {
        entry
            .get("hash")
            .and_then(Value::as_str)
            .or(key)
            .and_then(normalize_hash)
    };
    Ok(match &d {
        Value::Array(list) => list.iter().filter_map(|e| hash_of(e, None)).collect(),
        Value::Object(map) => map.iter().filter_map(|(k, e)| hash_of(e, Some(k))).collect(),
        _ => BTreeSet::new(),
    })
}

/// A file of a torrent in the account.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct TbFile {
    pub id: u64,
    /// The path inside the torrent (`Torrent Name/Season/File.mkv`).
    pub name: String,
    pub size: u64,
}

impl TbFile {
    /// The file name without its folders.
    pub fn short_name(&self) -> &str {
        self.name.rsplit(['/', '\\']).next().unwrap_or(&self.name)
    }
}

/// A torrent in the account.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct TbTorrent {
    pub id: u64,
    /// Lower-case hex.
    pub hash: String,
    pub files: Vec<TbFile>,
}

fn torrent_of(v: &Value) -> Option<TbTorrent> {
    let id = v.get("id").and_then(Value::as_u64)?;
    let hash = v.get("hash").and_then(Value::as_str).and_then(normalize_hash)?;
    let files = v
        .get("files")
        .and_then(Value::as_array)
        .map(|files| {
            files
                .iter()
                .filter_map(|f| {
                    Some(TbFile {
                        id: f.get("id").and_then(Value::as_u64)?,
                        name: f
                            .get("name")
                            .and_then(Value::as_str)
                            .or_else(|| f.get("short_name").and_then(Value::as_str))?
                            .to_string(),
                        size: f.get("size").and_then(Value::as_u64).unwrap_or(0),
                    })
                })
                .collect()
        })
        .unwrap_or_default();
    Some(TbTorrent { id, hash, files })
}

/// `mylist`: the torrents in the account (one object with `?id=`, else a list).
pub fn torrents(body: &[u8]) -> Result<Vec<TbTorrent>, TorBoxError> {
    Ok(match data(body)? {
        Value::Array(list) => list.iter().filter_map(torrent_of).collect(),
        v @ Value::Object(_) => torrent_of(&v).into_iter().collect(),
        _ => vec![],
    })
}

/// The account's torrent with this hash (any case, hex or base32).
pub fn find<'a>(list: &'a [TbTorrent], hash: &str) -> Option<&'a TbTorrent> {
    let hash = normalize_hash(hash)?;
    list.iter().find(|t| t.hash == hash)
}

/// `createtorrent`: the new (or existing cached) torrent's id.
pub fn created_id(body: &[u8]) -> Result<u64, TorBoxError> {
    data(body)?
        .get("torrent_id")
        .and_then(Value::as_u64)
        .ok_or(TorBoxError::BadAnswer)
}

/// `requestdl`: the CDN link.
pub fn download_url(body: &[u8]) -> Result<String, TorBoxError> {
    match data(body)? {
        Value::String(url) if url.starts_with("https://") || url.starts_with("http://") => Ok(url),
        _ => Err(TorBoxError::BadAnswer),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_key_is_encoded_in_requestdl() {
        assert_eq!(
            request_dl_url("a b&c", 1, 2),
            format!("{BASE}/torrents/requestdl?token=a%20b%26c&torrent_id=1&file_id=2")
        );
    }

    #[test]
    fn the_multipart_body() {
        let body = String::from_utf8(multipart(&create_form("ab"))).unwrap();
        assert!(body.contains("name=\"magnet\"\r\n\r\nmagnet:?xt=urn:btih:ab\r\n"));
        assert!(body.contains("name=\"add_only_if_cached\"\r\n\r\ntrue\r\n"));
        assert!(body.ends_with(&format!("--{BOUNDARY}--\r\n")));
    }

    #[test]
    fn errors_without_a_body() {
        assert_eq!(error_of(200, b"{}"), None);
        assert_eq!(error_of(502, b"<html>"), Some(TorBoxError::Http(502)));
        assert_eq!(error_of(403, b""), Some(TorBoxError::Unauthorized));
        assert_eq!(
            error_of(200, br#"{"success": false, "error": "X", "detail": "Nope"}"#),
            Some(TorBoxError::Api("Nope".into()))
        );
    }
}
