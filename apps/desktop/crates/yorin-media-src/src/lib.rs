//! Yorin's media sources (plan §2.3, `docs/media-runtime.md`): the extension repo's media scripts (mediaApi 1, SDK
//! bundles and raw Zangetsu providers alike) on QuickJS-NG through rquickjs, with the same contract as the iOS
//! `MediaRuntime` (JavaScriptCore) and the Android app (QuickJS).
//!
//! - **One runtime + context per source, on its own thread** (`engine.rs`); contexts are never shared between
//!   sources nor with manga extensions. Load order per `MEDIA-HOST.md`: `__mediaHost` + `__SOURCE_ID` +
//!   `__settings`, then `media-prelude.js` (embedded, SHA-256 pinned: [`PRELUDE_SHA256`]), then the script, then
//!   `__mediaRuntime.describe()`. Calls go through `__mediaRuntime.invoke(method, argsJSON, cb)`.
//! - **`__mediaHost`**: `http` (through [`Transport`]: the guarded `yorin_net::Net` in the app, fixtures in tests;
//!   every status is a response, a Cloudflare check is handed to the prelude as the 403 page it is, so the prelude
//!   raises `challenge: <host> …`), `setTimer`/`clearTimer` on the source thread, `aes` (RustCrypto), `log`. No
//!   `parseHtml` (iOS has none either; the sources don't use it).
//! - **Limits** as iOS: 60 s per call, 90 s for `getVideoSources`; an interrupt deadline for synchronous code.
//! - **Repos** (`repo.rs`): our `media.json` (sha256 enforced, updates by `versionCode`) and Zangetsu
//!   `{sources:[…]}` (trust on first use, semver). **Installed sources** (`manager.rs`) live in
//!   `<dir>/<source id>/{source.js,source.json}`, re-hashed at every launch (a changed file lands in "broken").
//! - **Settings** are per source through [`SettingsStore`]; secrets are kept apart (the app puts them in the OS
//!   keychain) and injected into `__settings` at load and on change.

mod aes;
mod engine;
pub mod manager;
pub mod repo;

use std::{future::Future, pin::Pin, sync::Arc, time::Duration};

use md5::{Digest, Md5};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::Sha256;

pub use crate::engine::MediaSource;
pub use aes::handle as aes_handle;

/// The media API level this host implements.
pub const MEDIA_API: i64 = 1;
/// The prelude every source runs on, a byte copy of the extension repo's `sdk/media/media-prelude.js`.
pub const PRELUDE: &str = include_str!("media-prelude.js");
/// Its pin (`sdk/media/media-prelude.sha256`): the prelude must hash to this.
pub const PRELUDE_SHA256: &str = include_str!("media-prelude.sha256");

pub type BoxFuture<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// Where a script's HTTP requests go.
pub trait Transport: Send + Sync + 'static {
    fn send(&self, request: yorin_net::Request) -> BoxFuture<Result<yorin_net::Response, yorin_net::NetError>>;
}

impl Transport for Arc<yorin_net::Net> {
    fn send(&self, request: yorin_net::Request) -> BoxFuture<Result<yorin_net::Response, yorin_net::NetError>> {
        let net = self.clone();
        Box::pin(async move { yorin_net::Net::send(&net, request).await })
    }
}

/// Per-call limits (the iOS `MediaSourceHost.Configuration`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    pub memory_bytes: usize,
    pub call_timeout: Duration,
    pub video_sources_timeout: Duration,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            memory_bytes: 128 * 1024 * 1024,
            call_timeout: Duration::from_secs(60),
            video_sources_timeout: Duration::from_secs(90),
        }
    }
}

pub type LogFn = Arc<dyn Fn(&str, &str, &str) + Send + Sync>;

/// What a source needs from the app.
#[derive(Clone)]
pub struct HostEnv {
    pub transport: Arc<dyn Transport>,
    pub runtime: tokio::runtime::Handle,
    pub limits: Limits,
    /// `(source id, level, message)`.
    pub log: LogFn,
}

impl HostEnv {
    pub fn new(transport: Arc<dyn Transport>, runtime: tokio::runtime::Handle) -> Self {
        Self {
            transport,
            runtime,
            limits: Limits::default(),
            log: Arc::new(|id, level, message| {
                if level == "error" || level == "warn" {
                    eprintln!("[media.{id}] {level}: {message}");
                }
            }),
        }
    }
}

#[derive(Debug, Clone, thiserror::Error, PartialEq, Eq)]
pub enum MediaError {
    /// A Cloudflare/captcha page. The UI offers the visible challenge window at `url`; never solved here.
    #[error("{host} is showing a Cloudflare or captcha check. Open it in the browser window to continue.")]
    Challenge { host: String, url: String },
    /// The script failed: `message` is the first line after `<Source> <method> failed: `.
    #[error("{message}")]
    Source {
        method: String,
        message: String,
        details: Option<String>,
    },
    #[error("The media source could not be loaded: {0}")]
    Load(String),
    #[error("This source needs media API {required}; the app supports {available}. Update the app.")]
    UnsupportedApi { required: i64, available: i64 },
    #[error("The source's file does not match its repository (expected {expected}, got {actual}).")]
    Integrity { expected: String, actual: String },
    #[error("{method} took longer than {seconds} s.")]
    Timeout { method: String, seconds: u64 },
    #[error("{method} returned unexpected data: {reason}")]
    InvalidResult { method: String, reason: String },
    #[error("{0}")]
    Repository(String),
    #[error("Media source {0} is not installed.")]
    NotInstalled(i64),
    #[error("The media source stopped")]
    Closed,
}

impl MediaError {
    /// Maps an `invoke` error string (`MEDIA-HOST.md` "Errors") the way iOS `MediaErrorMapping` does.
    pub fn from_invoke(message: &str, method: &str) -> MediaError {
        if let Some(rest) = message.strip_prefix("challenge: ") {
            if let Some(host) = rest.split(' ').next().filter(|h| !h.is_empty()) {
                return MediaError::Challenge {
                    host: host.to_string(),
                    url: format!("https://{host}/"),
                };
            }
        }
        let (head, details) = match message.split_once('\n') {
            Some((h, d)) => (h, Some(d.to_string())),
            None => (message, None),
        };
        let marker = format!(" {method} failed: ");
        let message = match head.find(&marker) {
            Some(i) => head[i + marker.len()..].to_string(),
            None => head.to_string(),
        };
        MediaError::Source {
            method: method.to_string(),
            message,
            details,
        }
    }
}

/// `__mediaRuntime.describe()`.
#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct SourceDescription {
    #[serde(default = "one")]
    pub media_api: i64,
    /// `sdk` or `zangetsu`.
    #[serde(default)]
    pub format: String,
    #[serde(default)]
    pub info: Value,
    #[serde(default)]
    pub settings: Vec<SettingDef>,
    #[serde(default)]
    pub methods: Vec<String>,
}

fn one() -> i64 {
    1
}

/// A setting a source declares (`getSettings()`).
#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct SettingDef {
    pub key: String,
    #[serde(default)]
    pub label: String,
    /// `text`, `secret`, `bool`, `enum`.
    #[serde(default, rename = "type")]
    pub kind: String,
    #[serde(default)]
    pub default: Value,
    #[serde(default)]
    pub options: Vec<SettingOption>,
}

impl SettingDef {
    pub fn is_secret(&self) -> bool {
        self.kind == "secret"
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct SettingOption {
    #[serde(default, deserialize_with = "lenient_string")]
    pub value: String,
    #[serde(default)]
    pub label: String,
}

fn lenient_string<'de, D: serde::Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    Ok(match Value::deserialize(d)? {
        Value::String(s) => s,
        Value::Null => String::new(),
        other => other.to_string(),
    })
}

/// `options` of every call: `{category?: "sub" | "dub"}`.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct CallOptions {
    pub category: Option<String>,
}

impl CallOptions {
    pub fn json(&self) -> Value {
        match &self.category {
            Some(c) => serde_json::json!({ "category": c }),
            None => serde_json::json!({}),
        }
    }
}

/// Media source ids: the first 8 bytes of `md5("<repo URL>|<id>")`, big-endian, sign bit cleared
/// (`MediaSourceID.generate`).
pub fn media_source_id(repository: &str, script_id: &str) -> i64 {
    let digest = Md5::digest(format!("{repository}|{script_id}").as_bytes());
    let mut bytes = [0u8; 8];
    bytes.copy_from_slice(&digest[..8]);
    (u64::from_be_bytes(bytes) & i64::MAX as u64) as i64
}

pub fn sha256_hex(data: &[u8]) -> String {
    Sha256::digest(data).iter().map(|b| format!("{b:02x}")).collect()
}

/// Per-source setting values. The app keeps plain values in the database and secrets in the keychain.
pub trait SettingsStore: Send + Sync + 'static {
    fn get(&self, source_id: i64, key: &str, secret: bool) -> Option<Value>;
    fn set(&self, source_id: i64, key: &str, secret: bool, value: Option<&Value>);
}

/// In-memory settings (tests, previews).
#[derive(Default)]
pub struct MemorySettings(std::sync::Mutex<std::collections::HashMap<(i64, String), Value>>);

impl SettingsStore for MemorySettings {
    fn get(&self, source_id: i64, key: &str, _secret: bool) -> Option<Value> {
        self.0.lock().ok()?.get(&(source_id, key.to_string())).cloned()
    }

    fn set(&self, source_id: i64, key: &str, _secret: bool, value: Option<&Value>) {
        if let Ok(mut map) = self.0.lock() {
            match value {
                Some(v) => map.insert((source_id, key.to_string()), v.clone()),
                None => map.remove(&(source_id, key.to_string())),
            };
        }
    }
}

/// The values `__settings` gets for a source: stored values for the declared keys (unset keys are left out, so the
/// script's own defaults apply).
pub fn setting_values(
    store: &dyn SettingsStore,
    source_id: i64,
    definitions: &[SettingDef],
) -> serde_json::Map<String, Value> {
    definitions
        .iter()
        .filter_map(|d| store.get(source_id, &d.key, d.is_secret()).map(|v| (d.key.clone(), v)))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prelude_matches_its_pin() {
        assert_eq!(
            sha256_hex(PRELUDE.as_bytes()),
            PRELUDE_SHA256.split_whitespace().next().unwrap()
        );
    }

    #[test]
    fn prelude_is_the_ios_copy() {
        // The iOS app bundles the same file (apps/ios/scripts/sync-media-prelude.sh); both must move together.
        let ios = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../ios/Packages/MangaKit/Sources/MediaRuntime/Resources/media-prelude.js");
        if let Ok(text) = std::fs::read_to_string(ios) {
            assert_eq!(text, PRELUDE);
        }
    }

    #[test]
    fn source_ids_are_stable() {
        let a = media_source_id("https://example.com/index.json", "testmedia");
        assert!(a > 0);
        assert_eq!(a, media_source_id("https://example.com/index.json", "testmedia"));
        assert_ne!(a, media_source_id("https://example.com/media.json", "testmedia"));
        // md5("https://a.test/media.json|testmedia"), first 8 bytes big-endian, sign bit cleared.
        assert_eq!(
            media_source_id("https://a.test/media.json", "testmedia"),
            7_212_170_492_117_771_272
        );
    }

    #[test]
    fn invoke_errors_map_like_ios() {
        assert_eq!(
            MediaError::from_invoke(
                "challenge: media.example.test is showing a Cloudflare or captcha check",
                "search"
            ),
            MediaError::Challenge {
                host: "media.example.test".into(),
                url: "https://media.example.test/".into()
            }
        );
        assert_eq!(
            MediaError::from_invoke(
                "TestMedia getVideoSources failed: no episode id\n  at x",
                "getVideoSources"
            ),
            MediaError::Source {
                method: "getVideoSources".into(),
                message: "no episode id".into(),
                details: Some("  at x".into())
            }
        );
    }
}
