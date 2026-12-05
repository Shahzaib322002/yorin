//! Share URLs, the synthetic source id, Basic auth and file URLs.

use base64::Engine;

/// `md5("<kind>/<url>/<user>")` as a Tachiyomi source id (first 8 bytes, big endian, sign bit cleared), the rule the
/// Stremio and Jellyfin source ids follow. `kind` is `webdav` (or `smb` on the phones).
pub fn source_id(kind: &str, url: &str, user: &str) -> i64 {
    id_of_key(&format!("{kind}/{url}/{user}"))
}

/// The id the desktop keeps its share list under (`desktop_media_setting`).
pub fn registry_id() -> i64 {
    id_of_key("shares/list")
}

fn id_of_key(key: &str) -> i64 {
    use md5::{Digest, Md5};
    let d = Md5::digest(key.as_bytes());
    let mut b = [0u8; 8];
    b.copy_from_slice(&d[..8]);
    (u64::from_be_bytes(b) & i64::MAX as u64) as i64
}

/// A typed WebDAV address as the base URL every request starts from: trimmed; `dav(s)://` and `webdav(s)://` read as
/// http(s); no scheme → `http://` on a home network (localhost, private IPv4, `.local`, `.lan`), else `https://`;
/// http(s) only; scheme and host lower-cased; a `user:password@` part, the query and the fragment dropped; each path
/// segment percent-encoded once (typed with or without encoding); no trailing slash.
pub fn normalize_share_url(input: &str) -> Option<String> {
    let raw = input.trim();
    if raw.is_empty() {
        return None;
    }
    let (scheme, rest) = match raw.find("://") {
        Some(i) => (raw[..i].to_lowercase(), &raw[i + 3..]),
        None => (String::new(), raw),
    };
    let rest = rest.split(['?', '#']).next().unwrap_or("");
    let (authority, path) = match rest.find('/') {
        Some(i) => (&rest[..i], &rest[i..]),
        None => (rest, ""),
    };
    let authority = authority.rsplit('@').next().unwrap_or("").to_lowercase();
    if authority.is_empty() || authority.contains(char::is_whitespace) {
        return None;
    }
    let scheme = match scheme.as_str() {
        "" if is_home_network(&authority) => "http",
        "" => "https",
        "http" | "dav" | "webdav" => "http",
        "https" | "davs" | "webdavs" => "https",
        _ => return None,
    };
    let path: String = path
        .split('/')
        .filter(|s| !s.is_empty())
        .map(|s| format!("/{}", encode_segment(&decode_percent(s))))
        .collect();
    Some(format!("{scheme}://{authority}{path}"))
}

fn is_home_network(authority: &str) -> bool {
    let host = host_of_authority(authority);
    if host == "localhost" || host.ends_with(".local") || host.ends_with(".lan") {
        return true;
    }
    let parts: Vec<u8> = host.split('.').filter_map(|p| p.parse().ok()).collect();
    if parts.len() != 4 || host.split('.').count() != 4 {
        return false;
    }
    matches!(parts[..], [10, ..] | [192, 168, ..] | [127, ..]) || (parts[0] == 172 && (16..=31).contains(&parts[1]))
}

fn host_of_authority(authority: &str) -> &str {
    let authority = authority.rsplit('@').next().unwrap_or(authority);
    match authority.rsplit_once(':') {
        Some((h, p)) if p.chars().all(|c| c.is_ascii_digit()) => h,
        _ => authority,
    }
}

/// The name a new share gets: its host, without a port.
pub fn share_name(url: &str) -> String {
    let rest = url.split_once("://").map(|(_, r)| r).unwrap_or(url);
    let authority = rest.split('/').next().unwrap_or("");
    host_of_authority(authority).to_string()
}

/// `Authorization: Basic base64(user:password)` (UTF-8), or `None` for a share without an account.
pub fn basic_auth(user: &str, password: &str) -> Option<String> {
    if user.is_empty() && password.is_empty() {
        return None;
    }
    Some(format!(
        "Basic {}",
        base64::engine::general_purpose::STANDARD.encode(format!("{user}:{password}"))
    ))
}

/// The URL of a path inside the share: each segment percent-encoded (everything but `A-Z a-z 0-9 - . _ ~`, as UTF-8);
/// a folder ends with `/`.
pub fn file_url(base: &str, path: &str, folder: bool) -> String {
    let joined: Vec<String> = path.split('/').filter(|s| !s.is_empty()).map(encode_segment).collect();
    let mut url = format!("{base}/{}", joined.join("/"));
    if folder && !joined.is_empty() {
        url.push('/');
    }
    url
}

/// Percent-encodes one path segment (RFC 3986 unreserved characters stay).
pub fn encode_segment(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'.' | b'_' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// Decodes `%XX` escapes as UTF-8 (a `+` stays a `+`; a stray `%` stays as typed).
pub fn decode_percent(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let hex = |c: u8| (c as char).to_digit(16);
            if let (Some(h), Some(l)) = (hex(bytes[i + 1]), hex(bytes[i + 2])) {
                out.push((h * 16 + l) as u8);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}
