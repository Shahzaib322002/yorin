//! Yorin's source runtime (plan §2.3): manga extension scripts (host API level 2) on QuickJS-NG through
//! rquickjs, with the same contract as the iOS `ExtensionContext` (JavaScriptCore + SwiftSoup) and the Android
//! app (QuickJS).
//!
//! - **One runtime + context per extension, on its own thread** (`engine.rs`). Callers talk to it through a
//!   channel; the script's HTTP requests run on the tokio runtime and complete back on that thread, where the
//!   callback runs and pending jobs (promises) are drained. Contexts are never shared between extensions.
//! - **Limits:** a memory limit per runtime, an interrupt deadline for synchronous code, a wall-clock timeout per
//!   call (60 s), and 5 s for `evaluate`, which runs in a fresh, empty runtime of its own.
//! - **`__host`** is built in JavaScript (`prelude.js`) over a native bridge, and the bridge is then hidden, so a
//!   script sees only ECMAScript built-ins and `__host`. `parseHtml` returns a `HostElement` over a
//!   `yorin_html::Document` held on the Rust side; documents are dropped when no call is running.
//! - A Cloudflare challenge is handed to the script as an error message (it can rethrow it with context); if the
//!   call then fails with that message, the caller gets [`JsError::Challenge`] so the UI can offer the visible
//!   challenge window. Nothing is bypassed.

mod engine;
pub mod models;

use std::{collections::HashMap, future::Future, pin::Pin, sync::Arc, time::Duration};

use md5::{Digest, Md5};
use serde::{Deserialize, Serialize};
pub use yorin_net::{NetError, RateLimitRule};

pub use crate::engine::Extension;

/// The host API level this runtime implements (`extensionHostAPILevel` on iOS).
pub const HOST_API_LEVEL: i32 = 2;

/// Per-source runtime limits, matching the iOS `MediaSourceHost.Configuration`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub memory_bytes: usize,
    pub call_timeout: Duration,
    pub video_sources_timeout: Duration,
    pub evaluate_timeout: Duration,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            memory_bytes: 128 * 1024 * 1024,
            call_timeout: Duration::from_secs(60),
            video_sources_timeout: Duration::from_secs(90),
            evaluate_timeout: Duration::from_secs(5),
        }
    }
}

pub type BoxFuture<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// Where a script's HTTP requests go: the guarded `yorin_net::Net` in the app, fixtures in tests.
pub trait Transport: Send + Sync + 'static {
    fn send(&self, request: yorin_net::Request) -> BoxFuture<Result<yorin_net::Response, NetError>>;
}

impl Transport for Arc<yorin_net::Net> {
    fn send(&self, request: yorin_net::Request) -> BoxFuture<Result<yorin_net::Response, NetError>> {
        let net = self.clone();
        Box::pin(async move { yorin_net::Net::send(&net, request).await })
    }
}

/// Per-source preferences as JSON values (`prefGet` / `prefSet`). `None` removes the key.
pub trait Prefs: Send + Sync + 'static {
    fn get(&self, source_id: i64, key: &str) -> Option<String>;
    fn set(&self, source_id: i64, key: &str, json: Option<&str>);
}

/// In-memory preferences (tests, previews).
#[derive(Default)]
pub struct MemoryPrefs(std::sync::Mutex<HashMap<(i64, String), String>>);

impl Prefs for MemoryPrefs {
    fn get(&self, source_id: i64, key: &str) -> Option<String> {
        self.0.lock().ok()?.get(&(source_id, key.to_string())).cloned()
    }

    fn set(&self, source_id: i64, key: &str, json: Option<&str>) {
        if let Ok(mut map) = self.0.lock() {
            match json {
                Some(v) => map.insert((source_id, key.to_string()), v.to_string()),
                None => map.remove(&(source_id, key.to_string())),
            };
        }
    }
}

/// `__host.webview` (level 2): runs a page in a real browser and returns the requested data as JSON.
pub trait WebViewRunner: Send + Sync + 'static {
    fn run(&self, payload_json: String) -> BoxFuture<Result<String, String>>;
}

pub type LogFn = Arc<dyn Fn(&str, &str, &str) + Send + Sync>;

/// Everything an extension needs from the app.
#[derive(Clone)]
pub struct HostEnv {
    pub transport: Arc<dyn Transport>,
    pub prefs: Arc<dyn Prefs>,
    pub webview: Option<Arc<dyn WebViewRunner>>,
    /// The tokio runtime HTTP requests (and rate-limit waits) run on.
    pub runtime: tokio::runtime::Handle,
    pub rate_limits_enabled: bool,
    pub limits: Limits,
    /// `(extension name, level, message)`.
    pub log: LogFn,
}

impl HostEnv {
    pub fn new(transport: Arc<dyn Transport>, runtime: tokio::runtime::Handle) -> Self {
        Self {
            transport,
            prefs: Arc::new(MemoryPrefs::default()),
            webview: None,
            runtime,
            rate_limits_enabled: true,
            limits: Limits::default(),
            log: Arc::new(|name, level, message| {
                if level == "error" || level == "warn" {
                    eprintln!("[extension.{name}] {level}: {message}");
                }
            }),
        }
    }
}

#[derive(Debug, Clone, thiserror::Error, PartialEq, Eq)]
pub enum JsError {
    #[error("The extension could not be loaded: {0}")]
    Load(String),
    #[error("{0}")]
    Script(String),
    #[error("{host} is showing a Cloudflare check. Open it in the browser window to pass it.")]
    Challenge { host: String, url: String },
    #[error("The source took too long to answer")]
    Timeout,
    #[error("The extension needs host API {required}; this app provides {available}. Update the app.")]
    UnsupportedApi { required: i32, available: i32 },
    #[error("The extension stopped")]
    Closed,
}

/// What `describe(index)` returns.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct SourceInfo {
    pub name: String,
    pub lang: String,
    pub base_url: String,
    #[serde(default)]
    pub supports_latest: bool,
    #[serde(default)]
    pub version_id: Option<i64>,
    #[serde(default)]
    pub id: Option<String>,
    #[serde(default)]
    pub client: ClientInfo,
    #[serde(default)]
    pub preferences: Vec<serde_json::Value>,
    #[serde(default)]
    pub has_image_transform: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ClientInfo {
    #[serde(default)]
    pub user_agent: Option<String>,
    #[serde(default)]
    pub headers: HashMap<String, String>,
    #[serde(default)]
    pub rate_limits: Vec<RateLimitRule>,
}

/// One loaded source of an extension.
#[derive(Debug, Clone)]
pub struct LoadedSource {
    pub index: usize,
    pub id: i64,
    pub info: SourceInfo,
}

/// Kotlin's `generateId`: the first 8 bytes of MD5("<name lowercased>/<lang>/<versionId>"), big-endian, with the
/// sign bit cleared (`SourceID.swift`, `scripts/source-id.mjs`).
pub fn generate_source_id(name: &str, lang: &str, version_id: i64) -> i64 {
    let digest = Md5::digest(format!("{}/{}/{}", name.to_lowercase(), lang, version_id).as_bytes());
    let mut bytes = [0u8; 8];
    bytes.copy_from_slice(&digest[..8]);
    (u64::from_be_bytes(bytes) & i64::MAX as u64) as i64
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn defaults_follow_ios() {
        let l = Limits::default();
        assert_eq!(l.call_timeout.as_secs(), 60);
        assert_eq!(l.video_sources_timeout.as_secs(), 90);
    }

    #[test]
    fn source_ids_match_upstream() {
        // IDs published in the extensions repo's index.json.
        assert_eq!(generate_source_id("Aster Scans", "en", 1), 1931493862544259486);
        assert_eq!(generate_source_id("Comix", "en", 1), 7537715367149829912);
    }
}
