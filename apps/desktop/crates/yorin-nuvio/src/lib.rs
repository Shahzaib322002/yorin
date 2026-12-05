//! Nuvio-format stream plugins ("providers", formerly "local scrapers"): repositories (`manifest.json` listing
//! JavaScript providers) and the runtime that turns a movie or episode (TMDB id, type, season, episode) into the
//! provider's streams. The format and every limit are in `docs/NUVIO_PLUGINS.md`; the shared fixtures in
//! `contracts/fixtures/nuvio` are what every platform tests against.
//!
//! - **One fresh QuickJS-NG runtime per provider run, on its own thread** (`engine.rs`): the same engine as
//!   `yorin-js` and `yorin-media-src`, never shared between providers or runs. Load order: the native bridge, the
//!   prelude (`prelude.js`: fetch, timers, console, URL, atob/btoa, a cheerio subset, axios, require), the bundled
//!   crypto-js 4.2.0, then the provider as a CommonJS module; then `getStreams(tmdbId, mediaType, season, episode)`.
//! - **Sandbox:** no filesystem, no Node built-ins, no host objects but the prelude's; the network only through
//!   [`Transport`] (the guarded `yorin_net::Net` in the app: no loopback or private addresses). A time limit per run
//!   (synchronous code included, through QuickJS's interrupt handler), a memory limit per runtime, a cap on requests,
//!   response size and streams.
//! - **Many providers** run in parallel under an overall deadline ([`run_all`]); a provider that fails, hangs or
//!   returns junk adds an error to its own row and nothing else.

mod engine;
pub mod manifest;
pub mod skystream;
pub mod streams;

use std::{
    future::Future,
    pin::Pin,
    sync::{atomic::AtomicBool, Arc},
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

pub use manifest::{Manifest, ProviderEntry};
pub use streams::PluginStream;

/// The prelude every provider runs on.
pub const PRELUDE: &str = include_str!("prelude.js");
/// crypto-js 4.2.0 (MIT, `vendor/crypto-js.LICENSE`), unmodified.
pub const CRYPTO_JS: &str = include_str!("vendor/crypto-js.js");
/// Its SHA-256, checked by a test so the bundled copy never drifts.
pub const CRYPTO_JS_SHA256: &str = "ee02257ffbaf0a9b481c7039b0f3bb20c360c9674fe4be8b38ae709b2ea59bbe";

pub type BoxFuture<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// Where a provider's requests go: the guarded `yorin_net::Net` in the app, a local test server in tests.
pub trait Transport: Send + Sync + 'static {
    fn send(&self, request: yorin_net::Request) -> BoxFuture<Result<yorin_net::Response, yorin_net::NetError>>;
}

impl Transport for Arc<yorin_net::Net> {
    fn send(&self, request: yorin_net::Request) -> BoxFuture<Result<yorin_net::Response, yorin_net::NetError>> {
        let net = self.clone();
        Box::pin(async move { yorin_net::Net::send(&net, request).await })
    }
}

/// The sandbox limits (`docs/NUVIO_PLUGINS.md`, "Limits").
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Limits {
    /// One provider run, from loading the script to the answer (synchronous code is interrupted there too).
    pub provider_timeout: Duration,
    /// Every provider of one stream list together; providers still running then are stopped and left out.
    pub overall_timeout: Duration,
    /// QuickJS heap per run.
    pub memory_bytes: usize,
    /// `fetch` calls per run.
    pub max_requests: u32,
    /// One request (also never longer than the run has left).
    pub request_timeout: Duration,
    /// Response bodies larger than this fail the fetch.
    pub max_response_bytes: usize,
    /// Streams kept per provider (the first ones).
    pub max_streams: usize,
    /// Providers running at once.
    pub concurrency: usize,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            provider_timeout: Duration::from_secs(15),
            overall_timeout: Duration::from_secs(16),
            memory_bytes: 64 * 1024 * 1024,
            max_requests: 50,
            request_timeout: Duration::from_secs(10),
            max_response_bytes: 8 * 1024 * 1024,
            max_streams: 100,
            concurrency: 6,
        }
    }
}

pub type LogFn = Arc<dyn Fn(&str, &str, &str) + Send + Sync>;

/// What a run needs from the app.
#[derive(Clone)]
pub struct HostEnv {
    pub transport: Arc<dyn Transport>,
    pub runtime: tokio::runtime::Handle,
    pub limits: Limits,
    /// `(provider id, level, message)`: the provider's console.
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
                    eprintln!("[nuvio.{id}] {level}: {message}");
                }
            }),
        }
    }
}

/// `movie` or `tv`, as providers take it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum MediaType {
    Movie,
    Tv,
}

impl MediaType {
    pub fn as_str(self) -> &'static str {
        match self {
            MediaType::Movie => "movie",
            MediaType::Tv => "tv",
        }
    }

    /// `movie`, `tv` (also `series`, `show`).
    pub fn parse(text: &str) -> Option<MediaType> {
        match text.trim().to_ascii_lowercase().as_str() {
            "movie" | "movies" | "film" => Some(MediaType::Movie),
            "tv" | "series" | "show" | "shows" => Some(MediaType::Tv),
            _ => None,
        }
    }
}

/// What to find streams for: `getStreams(tmdbId, mediaType, season, episode)`.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StreamRequest {
    pub tmdb_id: String,
    pub media_type: MediaType,
    /// TV only (movies get `null`).
    pub season: Option<u32>,
    pub episode: Option<u32>,
}

impl StreamRequest {
    pub fn movie(tmdb_id: impl Into<String>) -> Self {
        Self {
            tmdb_id: tmdb_id.into(),
            media_type: MediaType::Movie,
            season: None,
            episode: None,
        }
    }

    pub fn episode(tmdb_id: impl Into<String>, season: u32, episode: u32) -> Self {
        Self {
            tmdb_id: tmdb_id.into(),
            media_type: MediaType::Tv,
            season: Some(season),
            episode: Some(episode),
        }
    }
}

#[derive(Debug, Clone, thiserror::Error, PartialEq, Eq)]
pub enum PluginError {
    /// The provider threw or rejected: its message.
    #[error("{0}")]
    Script(String),
    #[error("The provider could not be started: {0}")]
    Load(String),
    #[error("The provider took longer than {0} s")]
    Timeout(u64),
    #[error("Stopped: the other providers had already answered")]
    Cancelled,
    #[error("The provider returned unexpected data: {0}")]
    InvalidResult(String),
}

/// A provider ready to run: its id (for logs) and its code.
#[derive(Debug, Clone)]
pub struct Provider {
    pub id: String,
    pub name: String,
    pub code: Arc<str>,
    /// Its manifest lists `series`: episodes are asked for as `"series"` instead of `"tv"`.
    pub wants_series: bool,
}

impl Provider {
    /// A provider from its manifest entry and stored script: a Nuvio script as it is, a SkyStream `plugin.js`
    /// behind the adapter (`skystream::compose`).
    pub fn from_entry(id: String, entry: &ProviderEntry, script: &str) -> Provider {
        let code: Arc<str> = match &entry.skystream {
            Some(manifest) => skystream::compose(manifest, script).into(),
            None => script.into(),
        };
        Provider {
            id,
            name: entry.name.clone(),
            code,
            wants_series: entry.wants_series,
        }
    }
}

/// Globals a provider gets besides the prelude's: the user's TMDB key when they gave one (`TMDB_API_KEY`), the
/// provider's own id (`SCRAPER_ID`) and settings (`SCRAPER_SETTINGS`), and for SkyStream providers the title to
/// search for (`YORIN_TITLE`).
#[derive(Debug, Clone, Default)]
pub struct RunGlobals {
    pub tmdb_api_key: Option<String>,
    pub settings: Map<String, Value>,
    pub title: Option<skystream::TitleHint>,
}

impl RunGlobals {
    fn to_map(&self, provider_id: &str) -> Map<String, Value> {
        let mut map = Map::new();
        if let Some(key) = self.tmdb_api_key.as_deref().filter(|k| !k.trim().is_empty()) {
            map.insert("TMDB_API_KEY".into(), Value::String(key.trim().to_string()));
        }
        map.insert("SCRAPER_ID".into(), Value::String(provider_id.to_string()));
        map.insert("SCRAPER_SETTINGS".into(), Value::Object(self.settings.clone()));
        if let Some(title) = self.title.as_ref().filter(|t| !t.title.trim().is_empty()) {
            map.insert("YORIN_TITLE".into(), serde_json::to_value(title).unwrap_or(Value::Null));
        }
        map
    }
}

/// Runs one provider: its streams (normalised, at most `limits.max_streams`), or why there are none.
pub async fn run(
    env: &HostEnv,
    provider: &Provider,
    request: &StreamRequest,
    globals: &RunGlobals,
) -> Result<Vec<PluginStream>, PluginError> {
    let cancel = Arc::new(AtomicBool::new(false));
    run_cancellable(env, provider, request, globals, cancel).await
}

/// Stops the run's thread when the future is dropped (an overall deadline, a closed stream list).
struct CancelOnDrop(Arc<AtomicBool>);

impl Drop for CancelOnDrop {
    fn drop(&mut self) {
        self.0.store(true, std::sync::atomic::Ordering::Relaxed);
    }
}

async fn run_cancellable(
    env: &HostEnv,
    provider: &Provider,
    request: &StreamRequest,
    globals: &RunGlobals,
    cancel: Arc<AtomicBool>,
) -> Result<Vec<PluginStream>, PluginError> {
    let _guard = CancelOnDrop(cancel.clone());
    let rx = engine::spawn(engine::Job {
        code: provider.code.clone(),
        provider_id: provider.id.clone(),
        request: request.clone(),
        media_type: if provider.wants_series && request.media_type == MediaType::Tv {
            "series"
        } else {
            request.media_type.as_str()
        },
        globals: globals.to_map(&provider.id),
        env: env.clone(),
        cancel,
    });
    // The thread answers by its own deadline; this is a backstop a little later.
    let backstop = env.limits.provider_timeout + Duration::from_secs(2);
    let started = Instant::now();
    let timeout = PluginError::Timeout(env.limits.provider_timeout.as_secs());
    let json = match tokio::time::timeout(backstop, rx).await {
        Err(_) => return Err(timeout),
        Ok(Err(_)) => return Err(PluginError::Load("the provider stopped".into())),
        // Code stopped by the interrupt handler throws "interrupted": that is the time limit.
        Ok(Ok(Err(PluginError::Script(m))))
            if m == "interrupted" || started.elapsed() >= env.limits.provider_timeout =>
        {
            return Err(timeout)
        }
        Ok(Ok(Err(PluginError::Script(m)))) if m.contains("out of memory") => {
            return Err(PluginError::Script(format!(
                "out of memory (the limit is {} MB)",
                env.limits.memory_bytes / (1024 * 1024)
            )))
        }
        Ok(Ok(result)) => result?,
    };
    let list: Vec<Value> = serde_json::from_str(&json).map_err(|e| PluginError::InvalidResult(e.to_string()))?;
    Ok(list
        .iter()
        .filter_map(streams::normalize)
        .take(env.limits.max_streams)
        .collect())
}

/// One provider's outcome in [`run_all`].
#[derive(Debug, Clone)]
pub struct Outcome {
    pub provider_id: String,
    pub result: Result<Vec<PluginStream>, PluginError>,
    pub elapsed: Duration,
}

/// Runs every provider in parallel (at most `limits.concurrency` at once) under `limits.overall_timeout`; providers
/// still running at the deadline are stopped and answer [`PluginError::Timeout`]. Outcomes keep the input order.
pub async fn run_all(env: &HostEnv, providers: &[(Provider, RunGlobals)], request: &StreamRequest) -> Vec<Outcome> {
    use futures_util::StreamExt;
    let started = Instant::now();
    let overall = env.limits.overall_timeout;
    let concurrency = env.limits.concurrency.max(1);
    // Each task owns what it needs (cheap clones), so the futures are `Send + 'static` whatever the caller holds.
    let tasks: Vec<_> = providers
        .iter()
        .cloned()
        .enumerate()
        .map(|(i, (provider, globals))| {
            let env = env.clone();
            let request = request.clone();
            async move {
                let begun = Instant::now();
                let left = overall.saturating_sub(started.elapsed());
                let result = if left.is_zero() {
                    Err(PluginError::Timeout(overall.as_secs()))
                } else {
                    match tokio::time::timeout(left, run(&env, &provider, &request, &globals)).await {
                        Ok(r) => r,
                        Err(_) => Err(PluginError::Timeout(overall.as_secs())),
                    }
                };
                (
                    i,
                    Outcome {
                        provider_id: provider.id,
                        result,
                        elapsed: begun.elapsed(),
                    },
                )
            }
        })
        .collect();
    let mut outcomes: Vec<(usize, Outcome)> = futures_util::stream::iter(tasks)
        .buffer_unordered(concurrency)
        .collect()
        .await;
    outcomes.sort_by_key(|(i, _)| *i);
    outcomes.into_iter().map(|(_, o)| o).collect()
}

pub fn sha256_hex(data: &[u8]) -> String {
    use sha2::Digest;
    sha2::Sha256::digest(data).iter().map(|b| format!("{b:02x}")).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bundled_crypto_js_is_unmodified() {
        assert_eq!(sha256_hex(CRYPTO_JS.as_bytes()), CRYPTO_JS_SHA256);
    }

    #[test]
    fn media_types_parse() {
        assert_eq!(MediaType::parse("series"), Some(MediaType::Tv));
        assert_eq!(MediaType::parse("Movie"), Some(MediaType::Movie));
        assert_eq!(MediaType::parse("anime"), None);
    }
}
