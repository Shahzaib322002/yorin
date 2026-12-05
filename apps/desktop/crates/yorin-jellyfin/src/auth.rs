//! The auth headers: Jellyfin's `Authorization: MediaBrowser …, Token="…"`, Emby's `X-Emby-Authorization` plus
//! `X-Emby-Token`.

use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ServerKind {
    #[default]
    Jellyfin,
    Emby,
}

impl ServerKind {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Jellyfin => "jellyfin",
            Self::Emby => "emby",
        }
    }

    pub fn name(self) -> &'static str {
        match self {
            Self::Jellyfin => "Jellyfin",
            Self::Emby => "Emby",
        }
    }
}

/// Who is asking: a fixed device name per platform ("Yorin Desktop"), so no machine name leaves the computer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ClientInfo {
    pub client: String,
    pub device: String,
    pub device_id: String,
    pub version: String,
}

impl ClientInfo {
    fn describe(&self) -> String {
        format!(
            "MediaBrowser Client=\"{}\", Device=\"{}\", DeviceId=\"{}\", Version=\"{}\"",
            clean(&self.client),
            clean(&self.device),
            clean(&self.device_id),
            clean(&self.version)
        )
    }
}

/// Quotes and commas would break the header's own syntax.
fn clean(v: &str) -> String {
    v.chars().filter(|c| *c != '"' && *c != ',').collect()
}

/// The headers for a request (and for the player's stream requests).
pub fn headers(kind: ServerKind, client: &ClientInfo, token: Option<&str>) -> Vec<(String, String)> {
    let base = client.describe();
    match (kind, token) {
        (ServerKind::Jellyfin, Some(t)) => vec![("Authorization".into(), format!("{base}, Token=\"{}\"", clean(t)))],
        (ServerKind::Jellyfin, None) => vec![("Authorization".into(), base)],
        (ServerKind::Emby, Some(t)) => vec![
            ("X-Emby-Authorization".into(), base),
            ("X-Emby-Token".into(), t.to_string()),
        ],
        (ServerKind::Emby, None) => vec![("X-Emby-Authorization".into(), base)],
    }
}
