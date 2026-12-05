//! TorBox (`docs/TORBOX.md`): the API key in the OS keychain, Settings › Anime, Movies & TV › Debrid › TorBox, the
//! cache check the stream list runs over the add-ons' torrents, and the link a TorBox stream plays.
//!
//! The key never leaves the keychain except into TorBox requests (`yorin-torbox` keeps it out of logs and errors).

use std::{collections::BTreeSet, sync::Arc, time::Duration};

use serde::Serialize;
use specta::Type;
use tauri::State;
use yorin_net::{Net, Request};
use yorin_torbox::{self as tb, TorBoxClient, TorBoxError};

use super::MediaState;
use crate::commands::AppError;

type St<'a> = State<'a, Arc<MediaState>>;

/// The keychain account (service `keychain_service()`).
const KEY_ACCOUNT: &str = "torbox/api-key";

/// The streams' label: "TorBox · Example Torrents". Provider ids are `torbox:<add-on key>`.
pub fn label(addon_name: &str) -> String {
    format!("TorBox · {addon_name}")
}

pub const PROVIDER_PREFIX: &str = "torbox:";
/// The debrid code the chips show ("TB ⚡").
pub const DEBRID_CODE: &str = "TB";

impl From<TorBoxError> for AppError {
    fn from(e: TorBoxError) -> Self {
        match e {
            TorBoxError::TimedOut => AppError::Timeout(e.to_string()),
            TorBoxError::Network => AppError::Network(e.to_string()),
            _ => AppError::Source(e.to_string()),
        }
    }
}

/// TorBox's HTTP over the app's client. Transport errors keep only their kind (the URL may carry the key).
struct NetHttp(Arc<Net>);

impl tb::Http for NetHttp {
    fn send(&self, r: tb::HttpRequest) -> tb::BoxFuture<Result<(u16, Vec<u8>), String>> {
        let net = self.0.clone();
        let mut request = Request::get(r.url);
        request.method = match r.method {
            tb::Method::Get => "GET".into(),
            tb::Method::Post => "POST".into(),
        };
        request.headers = r.headers;
        request.body = r.body;
        request.timeout = Some(r.timeout);
        Box::pin(async move {
            net.send(request)
                .await
                .map(|resp| (resp.status, resp.body.to_vec()))
                .map_err(|_| "network".to_string())
        })
    }
}

impl MediaState {
    /// The client for the stored key (one per key, so the torrents it found are remembered), `None` without a key.
    pub fn torbox(&self) -> Option<Arc<TorBoxClient>> {
        let mut slot = self.torbox.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(cached) = slot.as_ref() {
            return cached.clone();
        }
        let client = self
            .secrets
            .get(KEY_ACCOUNT)
            .filter(|k| !k.trim().is_empty())
            .map(|key| Arc::new(TorBoxClient::new(Arc::new(NetHttp(self.net.clone())), key)));
        *slot = Some(client.clone());
        client
    }

    fn set_torbox_key(&self, key: Option<&str>) {
        self.secrets.set(KEY_ACCOUNT, key);
        *self.torbox.lock().unwrap_or_else(|e| e.into_inner()) = None;
    }
}

/// The hashes among `hashes` TorBox has cached; empty without a key or when TorBox doesn't answer in time (the list
/// is then the one without TorBox).
pub async fn cached(state: &MediaState, hashes: &[String]) -> BTreeSet<String> {
    let Some(client) = state.torbox() else {
        return BTreeSet::new();
    };
    if hashes.is_empty() {
        return BTreeSet::new();
    }
    let check = client.cached(hashes.iter().map(String::as_str));
    match tokio::time::timeout(tb::client::CHECK_TIMEOUT + Duration::from_secs(1), check).await {
        Ok(Ok(set)) => set,
        _ => BTreeSet::new(),
    }
}

/// The link a TorBox stream plays.
pub async fn link(
    state: &MediaState,
    hash: &str,
    file_idx: Option<i64>,
    filename: Option<&str>,
    episode: Option<(u32, u32)>,
) -> Result<String, AppError> {
    let client = state
        .torbox()
        .ok_or_else(|| AppError::Source("TorBox isn't connected (Settings › Anime, Movies & TV › TorBox)".into()))?;
    Ok(client.link(hash, file_idx, filename, episode).await?)
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TorBoxStatus {
    /// A key is stored.
    pub connected: bool,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TorBoxAccount {
    /// "Pro", "Essential"…; `None` for a plan Yorin doesn't know.
    pub plan: Option<String>,
    /// ISO 8601, when the plan ends.
    pub premium_expires_at: Option<String>,
}

impl From<tb::Account> for TorBoxAccount {
    fn from(a: tb::Account) -> Self {
        Self {
            plan: a.plan_name,
            premium_expires_at: a.premium_expires_at,
        }
    }
}

/// Whether a key is stored (no network).
#[tauri::command]
#[specta::specta]
pub fn torbox_status(state: St<'_>) -> TorBoxStatus {
    TorBoxStatus {
        connected: state.torbox().is_some(),
    }
}

/// The account behind the stored key (Settings shows the plan).
#[tauri::command]
#[specta::specta]
pub async fn torbox_account(state: St<'_>) -> Result<TorBoxAccount, AppError> {
    let client = state
        .torbox()
        .ok_or_else(|| AppError::NotFound("No TorBox API key".into()))?;
    Ok(client.account().await?.into())
}

/// Checks `key` with TorBox and stores it when TorBox accepts it.
#[tauri::command]
#[specta::specta]
pub async fn torbox_connect(state: St<'_>, key: String) -> Result<TorBoxAccount, AppError> {
    let key = key.trim().to_string();
    if key.is_empty() || key.chars().any(char::is_whitespace) {
        return Err(AppError::Source("Paste the API key from torbox.app › Settings".into()));
    }
    let client = TorBoxClient::new(Arc::new(NetHttp(state.net.clone())), key.clone());
    let account = client.account().await?;
    state.set_torbox_key(Some(&key));
    Ok(account.into())
}

/// Removes the key.
#[tauri::command]
#[specta::specta]
pub fn torbox_disconnect(state: St<'_>) {
    state.set_torbox_key(None);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn labels_follow_the_answer_key() {
        let e: serde_json::Value =
            serde_json::from_str(include_str!("../../../../../contracts/fixtures/torbox/expected.json")).unwrap();
        let s = &e["stream"];
        assert_eq!(label(s["addonName"].as_str().unwrap()), s["label"].as_str().unwrap());
        assert_eq!(DEBRID_CODE, s["debrid"].as_str().unwrap());
    }
}
