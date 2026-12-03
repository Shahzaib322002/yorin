//! The add-on client (iOS `StremioClient.swift`) over an abstract [`Fetch`]: catalogs cached on disk for 6 h and
//! metas for 24 h, a failed request falling back to a stale cached answer, 404 = "nothing here". Streams and
//! subtitles are always fetched fresh (their URLs expire) under a timeout (15 s / 12 s per add-on), every answering
//! add-on asked in parallel. Cache file names are SHA-256 hashes of the URL, so configured URLs never appear in them.

use std::{
    future::Future,
    path::{Path, PathBuf},
    pin::Pin,
    sync::Arc,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use sha2::{Digest, Sha256};
use yorin_media_core::SubtitleRef;

use crate::{
    addons::{answering, AddonRef},
    manifest::{Catalog, Manifest},
    models::{self, Meta, MetaPreview, Ref, Stream, Subtitle},
    routes::{self, FileHints},
    streams::{self, StreamResult},
};

pub type BoxFuture<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// The one HTTP call the client makes: GET `url` (with `Accept: application/json`), giving the status and body.
/// `Err` is a transport failure. The app plugs in its own client (yorin-net); tests use stubs.
pub trait Fetch: Send + Sync {
    fn get(&self, url: &str, timeout: Duration) -> BoxFuture<Result<(u16, Vec<u8>), String>>;

    /// GET with another `Accept` (Kitsu's JSON:API answers 406 to `application/json`). Defaults to [`Fetch::get`].
    fn get_accepting(
        &self,
        url: &str,
        timeout: Duration,
        accept: &'static str,
    ) -> BoxFuture<Result<(u16, Vec<u8>), String>> {
        let _ = accept;
        self.get(url, timeout)
    }
}

pub const CATALOG_TTL_MS: i64 = 6 * 60 * 60 * 1000;
pub const META_TTL_MS: i64 = 24 * 60 * 60 * 1000;
pub const STREAM_TIMEOUT: Duration = Duration::from_secs(15);
pub const SUBTITLE_TIMEOUT: Duration = Duration::from_secs(12);
/// Catalogs, metas and manifests.
pub const REQUEST_TIMEOUT: Duration = Duration::from_secs(20);

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum StremioError {
    /// A non-2xx answer other than 404.
    Http(u16),
    TimedOut,
    /// The manifest URL didn't return a manifest.
    NotAnAddon,
    /// The transport failed (DNS, TLS, refused address…).
    Network(String),
}

impl std::fmt::Display for StremioError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Http(s) => write!(f, "HTTP {s}"),
            Self::TimedOut => f.write_str("Timed out"),
            Self::NotAnAddon => f.write_str("Not a Stremio add-on"),
            Self::Network(m) => f.write_str(m),
        }
    }
}

impl std::error::Error for StremioError {}

/// One add-on's part in a request asked of several: its value, or the error that made it add nothing. Record it in
/// source health under the add-on's manifest id.
#[derive(Debug, Clone)]
pub struct Outcome<T> {
    pub addon: AddonRef,
    pub value: Option<T>,
    pub error_text: Option<String>,
}

impl<T> Outcome<T> {
    pub fn succeeded(&self) -> bool {
        self.error_text.is_none()
    }

    pub fn manifest_id(&self) -> &str {
        &self.addon.manifest.id
    }
}

pub type Clock = Arc<dyn Fn() -> i64 + Send + Sync>;

#[derive(Clone)]
pub struct StremioClient {
    fetch: Arc<dyn Fetch>,
    cache_dir: Option<PathBuf>,
    now: Clock,
    pub stream_timeout: Duration,
    pub subtitle_timeout: Duration,
    /// Anime id lookups: one Kitsu request at a time, and until when Kitsu is skipped after it said "slow down"
    /// (`docs/stremio-anime.md`).
    pub(crate) kitsu_gate: Arc<tokio::sync::Mutex<()>>,
    pub(crate) kitsu_paused_until: Arc<std::sync::atomic::AtomicI64>,
}

fn system_now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// The cache file name for a URL: SHA-256 hex.
pub fn cache_key(url: &str) -> String {
    Sha256::digest(url.as_bytes())
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

async fn with_timeout<T>(
    timeout: Duration,
    fut: impl Future<Output = Result<T, StremioError>>,
) -> Result<T, StremioError> {
    tokio::time::timeout(timeout, fut)
        .await
        .unwrap_or(Err(StremioError::TimedOut))
}

impl StremioClient {
    /// `cache_dir` `None` disables the disk cache (and the stale fallback).
    pub fn new(fetch: Arc<dyn Fetch>, cache_dir: Option<PathBuf>) -> Self {
        Self {
            fetch,
            cache_dir,
            now: Arc::new(system_now),
            stream_timeout: STREAM_TIMEOUT,
            subtitle_timeout: SUBTITLE_TIMEOUT,
            kitsu_gate: Arc::default(),
            kitsu_paused_until: Arc::default(),
        }
    }

    pub(crate) fn now_ms(&self) -> i64 {
        (self.now)()
    }

    pub fn with_clock(mut self, now: Clock) -> Self {
        self.now = now;
        self
    }

    /// `None` for a 404.
    async fn get_or_none(&self, url: &str, timeout: Duration) -> Result<Option<Vec<u8>>, StremioError> {
        self.get_accepting(url, timeout, None).await
    }

    async fn get_accepting(
        &self,
        url: &str,
        timeout: Duration,
        accept: Option<&'static str>,
    ) -> Result<Option<Vec<u8>>, StremioError> {
        let (status, body) = with_timeout(timeout, async {
            match accept {
                Some(a) => self.fetch.get_accepting(url, timeout, a).await,
                None => self.fetch.get(url, timeout).await,
            }
            .map_err(StremioError::Network)
        })
        .await?;
        match status {
            404 => Ok(None),
            200..=299 => Ok(Some(body)),
            s => Err(StremioError::Http(s)),
        }
    }

    /// Fetches and parses a manifest (never cached).
    pub async fn manifest(&self, url: &str) -> Result<Manifest, StremioError> {
        let body = self
            .get_or_none(url, REQUEST_TIMEOUT)
            .await?
            .ok_or(StremioError::Http(404))?;
        Manifest::parse(&body).ok_or(StremioError::NotAnAddon)
    }

    pub async fn catalog(
        &self,
        manifest_url: &str,
        catalog: &Catalog,
        extras: &[(&str, &str)],
    ) -> Result<Vec<MetaPreview>, StremioError> {
        let url = routes::catalog(manifest_url, catalog, extras);
        Ok(self
            .cached(&url, CATALOG_TTL_MS)
            .await?
            .map(|b| models::parse_catalog(&b))
            .unwrap_or_default())
    }

    /// `None` when the add-on has no meta for this id.
    pub async fn meta(&self, manifest_url: &str, kind: &str, id: &str) -> Result<Option<Meta>, StremioError> {
        let url = routes::meta(manifest_url, kind, id);
        Ok(self
            .cached(&url, META_TTL_MS)
            .await?
            .and_then(|b| models::parse_meta(&b)))
    }

    pub async fn streams(&self, manifest_url: &str, kind: &str, video_id: &str) -> Result<Vec<Stream>, StremioError> {
        let url = routes::stream(manifest_url, kind, video_id);
        Ok(self
            .get_or_none(&url, self.stream_timeout)
            .await?
            .map(|b| models::parse_streams(&b))
            .unwrap_or_default())
    }

    pub async fn subtitles(
        &self,
        manifest_url: &str,
        kind: &str,
        video_id: &str,
        hints: Option<&FileHints>,
    ) -> Result<Vec<Subtitle>, StremioError> {
        let url = routes::subtitles(manifest_url, kind, video_id, hints);
        Ok(self
            .get_or_none(&url, self.subtitle_timeout)
            .await?
            .map(|b| models::parse_subtitles(&b))
            .unwrap_or_default())
    }

    /// Streams from every usable add-on that answers `stream/<kind>/<video_id>`, in parallel, merged in position
    /// order (duplicate URLs dropped). The outcomes are for source health.
    pub async fn streams_from(
        &self,
        addons: &[AddonRef],
        kind: &str,
        video_id: &str,
    ) -> (StreamResult, Vec<Outcome<StreamResult>>) {
        let targets: Vec<(AddonRef, Ref)> = answering(addons, "stream", kind, Some(video_id))
            .into_iter()
            .map(|a| (a.clone(), Ref::new(kind, video_id)))
            .collect();
        let outcomes = self.streams_for(targets).await;
        let merged = streams::merge(outcomes.iter().filter_map(|o| o.value.clone()).collect());
        (merged, outcomes)
    }

    /// Streams from each add-on for its own video ref (anime asks each add-on for the id it takes), in parallel, in
    /// the order given.
    pub async fn streams_for(&self, targets: Vec<(AddonRef, Ref)>) -> Vec<Outcome<StreamResult>> {
        futures_util::future::join_all(targets.into_iter().map(|(addon, r)| async move {
            match self.streams(&addon.manifest_url, &r.kind, &r.id).await {
                Ok(s) => Outcome {
                    value: Some(streams::map(&s, addon.name())),
                    error_text: None,
                    addon,
                },
                Err(e) => Outcome {
                    value: None,
                    error_text: Some(e.to_string()),
                    addon,
                },
            }
        }))
        .await
    }

    /// Subtitles from every usable add-on that answers `subtitles/<kind>/<video_id>`, in parallel, merged in position
    /// order and numbered per language ("English 2").
    pub async fn subtitles_from(
        &self,
        addons: &[AddonRef],
        kind: &str,
        video_id: &str,
        hints: Option<&FileHints>,
    ) -> (Vec<SubtitleRef>, Vec<Outcome<Vec<Subtitle>>>) {
        let targets: Vec<AddonRef> = answering(addons, "subtitles", kind, Some(video_id))
            .into_iter()
            .cloned()
            .collect();
        let outcomes = futures_util::future::join_all(targets.into_iter().map(|addon| async move {
            match self.subtitles(&addon.manifest_url, kind, video_id, hints).await {
                Ok(s) => Outcome {
                    value: Some(s),
                    error_text: None,
                    addon,
                },
                Err(e) => Outcome {
                    value: None,
                    error_text: Some(e.to_string()),
                    addon,
                },
            }
        }))
        .await;
        let all: Vec<Subtitle> = outcomes
            .iter()
            .flat_map(|o| o.value.clone().unwrap_or_default())
            .collect();
        (streams::subtitle_refs(&all), outcomes)
    }

    /// `None` for a 404. A fresh cache hit skips the network; a failure falls back to a stale hit, else errors.
    async fn cached(&self, url: &str, ttl: i64) -> Result<Option<Vec<u8>>, StremioError> {
        self.cached_by(url, |_| ttl, REQUEST_TIMEOUT, None).await
    }

    /// The cached body for `url`, however old, without the network.
    pub(crate) fn cached_only(&self, url: &str) -> Option<Vec<u8>> {
        let file = self.cache_dir.as_ref()?.join(cache_key(url));
        read_cache(&file).map(|(_, b)| b)
    }

    /// [`Self::cached`] with the time to live read from the cached body (a "no mapping" answer lives shorter), a
    /// timeout and an `Accept`.
    pub(crate) async fn cached_by(
        &self,
        url: &str,
        ttl: impl Fn(&[u8]) -> i64,
        timeout: Duration,
        accept: Option<&'static str>,
    ) -> Result<Option<Vec<u8>>, StremioError> {
        let file = self.cache_dir.as_ref().map(|d| d.join(cache_key(url)));
        let hit = file.as_deref().and_then(read_cache);
        if let Some((saved, body)) = &hit {
            if (self.now)() - saved < ttl(body) {
                return Ok(Some(body.clone()));
            }
        }
        match self.get_accepting(url, timeout, accept).await {
            Ok(body) => {
                if let (Some(b), Some(f)) = (&body, &file) {
                    write_cache(f, (self.now)(), b);
                }
                Ok(body)
            }
            Err(e) => hit.map(|(_, b)| Some(b)).ok_or(e),
        }
    }
}

/// File layout: the save time in ms, a newline, then the body (the iOS layout).
fn read_cache(file: &Path) -> Option<(i64, Vec<u8>)> {
    let data = std::fs::read(file).ok()?;
    let nl = data.iter().position(|b| *b == b'\n')?;
    let saved = std::str::from_utf8(&data[..nl]).ok()?.parse().ok()?;
    Some((saved, data[nl + 1..].to_vec()))
}

fn write_cache(file: &Path, saved_ms: i64, body: &[u8]) {
    if let Some(dir) = file.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    let mut data = format!("{saved_ms}\n").into_bytes();
    data.extend_from_slice(body);
    let tmp = file.with_extension("tmp");
    if std::fs::write(&tmp, &data).is_ok() {
        let _ = std::fs::rename(&tmp, file);
    }
}
