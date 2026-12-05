//! Server URLs, kinds and the synthetic source id.

use serde_json::Value;

use crate::{auth::ServerKind, models::text};

/// What `GET /System/Info/Public` says about a server.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ServerInfo {
    pub id: String,
    pub name: String,
    pub version: Option<String>,
    pub kind: ServerKind,
}

impl ServerInfo {
    /// `None` when the answer isn't a Jellyfin or Emby server (no `Id`).
    pub fn parse(v: &Value) -> Option<Self> {
        let id = text(v, "Id")?;
        let product = text(v, "ProductName").unwrap_or_default();
        Some(Self {
            name: text(v, "ServerName").unwrap_or_else(|| "Media server".into()),
            version: text(v, "Version"),
            kind: if product.to_lowercase().contains("jellyfin") {
                ServerKind::Jellyfin
            } else {
                ServerKind::Emby
            },
            id,
        })
    }
}

/// `md5("jellyfin/<serverId>/<userId>")` as a Tachiyomi source id (first 8 bytes, big endian, sign bit cleared), the
/// rule the Stremio source id follows. Emby servers use the same prefix.
pub fn source_id(server_id: &str, user_id: &str) -> i64 {
    id_of_key(&format!("jellyfin/{server_id}/{user_id}"))
}

/// The id the desktop keeps its server list under (`desktop_media_setting`).
pub fn registry_id() -> i64 {
    id_of_key("jellyfin/servers")
}

fn id_of_key(key: &str) -> i64 {
    use md5::{Digest, Md5};
    let d = Md5::digest(key.as_bytes());
    let mut b = [0u8; 8];
    b.copy_from_slice(&d[..8]);
    (u64::from_be_bytes(b) & i64::MAX as u64) as i64
}

/// A typed server address as the base URL every request starts from (`docs/MEDIA_SERVERS.md`, Server URL): trimmed;
/// no scheme → `http://` on a home network (localhost, private IPv4, `.local`, `.lan`, port 8096), else `https://`;
/// http(s) only; scheme and host lower-cased; query and fragment dropped; a pasted web-app URL cut at `/web`; no
/// trailing slash.
pub fn normalize_server_url(input: &str) -> Option<String> {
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
    let authority = authority.to_lowercase();
    if authority.is_empty() || authority.contains(char::is_whitespace) {
        return None;
    }
    let scheme = if scheme.is_empty() {
        if is_home_network(&authority) {
            "http".to_string()
        } else {
            "https".to_string()
        }
    } else {
        scheme
    };
    if scheme != "http" && scheme != "https" {
        return None;
    }
    let mut path = path.to_string();
    if let Some(i) = path.find("/web/") {
        path.truncate(i);
    } else if path.ends_with("/web") {
        path.truncate(path.len() - 4);
    }
    let path = path.trim_end_matches('/');
    Some(format!("{scheme}://{authority}{path}"))
}

fn is_home_network(authority: &str) -> bool {
    let (host, port) = match authority.rsplit_once(':') {
        Some((h, p)) if p.chars().all(|c| c.is_ascii_digit()) => (h, Some(p)),
        _ => (authority, None),
    };
    if port == Some("8096") || host == "localhost" || host.ends_with(".local") || host.ends_with(".lan") {
        return true;
    }
    let parts: Vec<u8> = host.split('.').filter_map(|p| p.parse().ok()).collect();
    if parts.len() != 4 || host.split('.').count() != 4 {
        return false;
    }
    matches!(parts[..], [10, ..] | [192, 168, ..] | [127, ..]) || (parts[0] == 172 && (16..=31).contains(&parts[1]))
}
