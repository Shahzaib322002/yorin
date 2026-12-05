//! Server addresses, the server and source ids, Basic auth and absolute URLs (`docs/SUWAYOMI.md`, "Shared rules").

use base64::Engine;

/// The GraphQL endpoint under a server's base URL.
pub const GRAPHQL_PATH: &str = "/api/graphql";

/// `<base>/api/graphql`.
pub fn graphql_url(base: &str) -> String {
    format!("{base}{GRAPHQL_PATH}")
}

/// A server's id: `md5("suwayomi/<url>/<user>")`, first 8 bytes big-endian, sign bit cleared (the Stremio rule,
/// shared with the WebDAV share ids).
pub fn server_id(url: &str, user: &str) -> i64 {
    yorin_shares::source_id("suwayomi", url, user)
}

/// The Yorin source id of a source on a server: `md5("suwayomi/<serverId>/<remote source id>")`, same rule.
pub fn source_id(server_id: i64, remote_source_id: &str) -> i64 {
    yorin_shares::source_id("suwayomi", &server_id.to_string(), remote_source_id)
}

/// `Basic base64(user:password)` (UTF-8), or `None` without a user name.
pub fn basic_auth(user: &str, password: &str) -> Option<String> {
    if user.is_empty() {
        return None;
    }
    Some(format!(
        "Basic {}",
        base64::engine::general_purpose::STANDARD.encode(format!("{user}:{password}"))
    ))
}

/// A typed server address as the base URL every request starts from: trimmed; no scheme → `http://` for localhost,
/// private IPv4 (10/8, 172.16/12, 192.168/16, 127/8), Tailscale IPv4 (100.64/10), `*.local`, `*.lan` and port 4567,
/// else `https://`; http(s) only; scheme and host lower-cased; `user:password@`, the query and the fragment dropped; a
/// pasted `/api/…` path cut off; no trailing slash; a base path is kept.
pub fn normalize_url(input: &str) -> Option<String> {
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
    if authority.is_empty() || authority.contains(char::is_whitespace) || host_of(&authority).is_empty() {
        return None;
    }
    let scheme = match scheme.as_str() {
        "" if is_home(&authority) => "http",
        "" => "https",
        "http" => "http",
        "https" => "https",
        _ => return None,
    };
    let mut kept = String::new();
    for segment in path.split('/').filter(|s| !s.is_empty()) {
        if segment.eq_ignore_ascii_case("api") {
            break;
        }
        kept.push('/');
        kept.push_str(segment);
    }
    Some(format!("{scheme}://{authority}{kept}"))
}

fn host_of(authority: &str) -> &str {
    match authority.rsplit_once(':') {
        Some((h, p)) if p.chars().all(|c| c.is_ascii_digit()) => h,
        _ => authority,
    }
}

fn port_of(authority: &str) -> Option<&str> {
    match authority.rsplit_once(':') {
        Some((_, p)) if !p.is_empty() && p.chars().all(|c| c.is_ascii_digit()) => Some(p),
        _ => None,
    }
}

/// A home-network or Tailscale address, or Suwayomi's default port: plain `http://` when no scheme was typed.
fn is_home(authority: &str) -> bool {
    if port_of(authority) == Some("4567") {
        return true;
    }
    let host = host_of(authority);
    if host == "localhost" || host.ends_with(".local") || host.ends_with(".lan") {
        return true;
    }
    let parts: Vec<u8> = host.split('.').filter_map(|p| p.parse().ok()).collect();
    if parts.len() != 4 || host.split('.').count() != 4 {
        return false;
    }
    matches!(parts[..], [10, ..] | [192, 168, ..] | [127, ..])
        || (parts[0] == 172 && (16..=31).contains(&parts[1]))
        || (parts[0] == 100 && (64..=127).contains(&parts[1]))
}

/// A server path (`/api/v1/manga/412/thumbnail`) made absolute on the base; absolute URLs stay; empty → `None`.
pub fn absolute(base: &str, path: &str) -> Option<String> {
    let p = path.trim();
    if p.is_empty() {
        return None;
    }
    if p.starts_with("http://") || p.starts_with("https://") {
        return Some(p.to_string());
    }
    Some(format!("{}/{}", base.trim_end_matches('/'), p.trim_start_matches('/')))
}
