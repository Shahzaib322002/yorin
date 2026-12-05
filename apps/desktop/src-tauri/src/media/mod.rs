//! The anime / Movies & TV side of the app (M2): media sources (`yorin-media-src`), Stremio add-ons
//! (`yorin-stremio`), the media library over the shared database, stream resolution for "Where to watch", playback
//! sessions on the loopback proxy, and progress writes with the watched rule (`yorin-media-core`).
//! Commands are in `commands.rs`.

pub mod anilist;
pub mod anime_detect;
pub mod commands;
pub mod jellyfin;
pub mod nuvio;
pub mod people;
pub mod quick;
pub mod shares;
pub mod subfiles;
pub mod subtitlecat;
pub mod torbox;

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Duration,
};

use serde_json::Value;
use yorin_db::media as db;
use yorin_media_src::{
    manager::{Manager, RepoRecord, RepoStore},
    HostEnv, MediaError, SettingsStore,
};
use yorin_net::{Net, Request};
use yorin_stremio::{addons, defaults, AddonRef, Fetch, Manifest, StremioClient};

use crate::{commands::AppError, manga::Db};

/// The keychain service for media secrets (source `secret` settings, configured add-on URLs). Debug builds use their
/// own so dev runs never touch the release app's items.
pub fn keychain_service() -> &'static str {
    if cfg!(debug_assertions) {
        "app.yorin.desktop.dev"
    } else {
        "app.yorin.desktop"
    }
}

/// Secrets in the OS keychain (macOS Keychain, Windows Credential Manager, Linux kernel keyring).
pub trait Secrets: Send + Sync + 'static {
    fn get(&self, account: &str) -> Option<String>;
    fn set(&self, account: &str, value: Option<&str>);
}

pub struct Keychain;

impl Secrets for Keychain {
    fn get(&self, account: &str) -> Option<String> {
        keyring::Entry::new(keychain_service(), account)
            .ok()?
            .get_password()
            .ok()
    }

    fn set(&self, account: &str, value: Option<&str>) {
        let Ok(entry) = keyring::Entry::new(keychain_service(), account) else {
            return;
        };
        let _ = match value {
            Some(v) => entry.set_password(v),
            None => entry.delete_credential(),
        };
    }
}

impl From<MediaError> for AppError {
    fn from(e: MediaError) -> Self {
        match e {
            MediaError::Challenge { host, url } => AppError::Challenge { host, url },
            MediaError::Timeout { .. } => AppError::Timeout(e.to_string()),
            MediaError::Integrity { .. } => AppError::Integrity(e.to_string()),
            MediaError::NotInstalled(_) => AppError::NotFound(e.to_string()),
            other => AppError::Source(other.to_string()),
        }
    }
}

/// `media_source_repo` + flags in the database for the source manager.
struct DbRepoStore(Db);

impl DbRepoStore {
    fn conn(&self) -> std::sync::MutexGuard<'_, yorin_db::rusqlite::Connection> {
        self.0.lock().unwrap_or_else(|e| e.into_inner())
    }
}

impl RepoStore for DbRepoStore {
    fn repos(&self) -> Vec<RepoRecord> {
        db::source_repos(&self.conn())
            .unwrap_or_default()
            .into_iter()
            .map(|r| RepoRecord {
                url: r.url,
                name: r.name,
                kind: r.kind,
            })
            .collect()
    }
    fn save_repo(&self, repo: &RepoRecord) {
        let _ = db::save_source_repo(
            &self.conn(),
            &db::SourceRepoRow {
                url: repo.url.clone(),
                name: repo.name.clone(),
                kind: repo.kind.clone(),
            },
        );
    }
    fn remove_repo(&self, url: &str) {
        let _ = db::remove_source_repo(&self.conn(), url);
    }
    fn flag(&self, key: &str) -> bool {
        db::flag(&self.conn(), key).unwrap_or(false)
    }
    fn set_flag(&self, key: &str) {
        let _ = db::set_flag(&self.conn(), key);
    }
}

/// Plain values in the database, secrets in the keychain (`media-source/<id>/<key>`).
struct DbSettings {
    db: Db,
    secrets: Arc<dyn Secrets>,
}

impl SettingsStore for DbSettings {
    fn get(&self, source_id: i64, key: &str, secret: bool) -> Option<Value> {
        if secret {
            return self
                .secrets
                .get(&format!("media-source/{source_id}/{key}"))
                .map(Value::String);
        }
        let conn = self.db.lock().unwrap_or_else(|e| e.into_inner());
        db::setting(&conn, source_id, key)
            .ok()
            .flatten()
            .and_then(|j| serde_json::from_str(&j).ok())
    }

    fn set(&self, source_id: i64, key: &str, secret: bool, value: Option<&Value>) {
        if secret {
            let text = value.and_then(|v| v.as_str().map(str::to_string));
            self.secrets.set(
                &format!("media-source/{source_id}/{key}"),
                text.as_deref().filter(|t| !t.is_empty()),
            );
            return;
        }
        let conn = self.db.lock().unwrap_or_else(|e| e.into_inner());
        let _ = db::set_setting(&conn, source_id, key, value.map(|v| v.to_string()).as_deref());
    }
}

/// Stremio's HTTP over the guarded client.
struct NetFetch(Arc<Net>);

impl Fetch for NetFetch {
    fn get(&self, url: &str, timeout: Duration) -> yorin_stremio::BoxFuture<Result<(u16, Vec<u8>), String>> {
        self.get_accepting(url, timeout, "application/json")
    }

    fn get_accepting(
        &self,
        url: &str,
        timeout: Duration,
        accept: &'static str,
    ) -> yorin_stremio::BoxFuture<Result<(u16, Vec<u8>), String>> {
        let net = self.0.clone();
        let mut request = Request::get(url).header("Accept", accept);
        request.timeout = Some(timeout);
        Box::pin(async move {
            net.send(request)
                .await
                .map(|r| (r.status, r.body.to_vec()))
                .map_err(|e| e.to_string())
        })
    }
}

/// A stream the user can pick, resolved and kept in the core (the UI only sees its opaque id).
#[derive(Clone)]
pub struct Resolved {
    pub episode_id: i64,
    pub provider_id: String,
    pub provider_name: String,
    pub stream: yorin_media_core::MediaStream,
    pub binge_group: Option<String>,
    pub hints: Option<yorin_stremio::routes::FileHints>,
    /// The provider's own text (Stremio: `name` + `title`), shown under the chips.
    pub raw: Option<String>,
    /// What that text says: quality, size, debrid, codec, audio and subtitle languages.
    pub info: yorin_media_core::release::ReleaseInfo,
    /// A stream that starts only when it plays (a torrent); `stream.url` is then a `magnet:` id.
    pub offer: Option<Offer>,
}

/// A torrent the list offers and `media_play` starts: peer to peer on the torrent engine (only listed when torrent
/// streaming is on), or cached on TorBox, whose HTTPS link is fetched when it plays (`docs/TORBOX.md`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Offer {
    Torrent(yorin_stremio::streams::TorrentRef),
    TorBox(yorin_stremio::streams::TorrentRef),
}

impl Offer {
    /// The torrent behind it either way.
    pub fn torrent(&self) -> &yorin_stremio::streams::TorrentRef {
        match self {
            Offer::Torrent(t) | Offer::TorBox(t) => t,
        }
    }
}

impl Resolved {
    pub fn is_p2p(&self) -> bool {
        matches!(self.offer, Some(Offer::Torrent(_)))
    }

    /// A Nuvio or SkyStream plugin's stream (`plugin:…`): plugins scrape by title and can return the wrong video,
    /// so Play never picks one by itself while an add-on, source or server stream is there.
    pub fn is_plugin(&self) -> bool {
        self.provider_id.starts_with("plugin:")
    }

    /// The torrent behind a P2P or TorBox stream.
    pub fn torrent(&self) -> Option<&yorin_stremio::streams::TorrentRef> {
        self.offer.as_ref().map(Offer::torrent)
    }
}

/// A playback session: its proxy token and what progress writes need.
#[derive(Clone)]
pub struct Session {
    pub media_id: i64,
    pub episode_id: i64,
    pub token: String,
    pub ending_start_ms: Option<i64>,
    /// Stremio video to ask subtitle add-ons for.
    pub video: Option<(String, String)>,
    pub hints: Option<yorin_stremio::routes::FileHints>,
    pub last_written_ms: i64,
    pub seen: bool,
    /// The torrent this session plays (`TorrentService` id); closed with the session.
    pub torrent: Option<u64>,
    /// A title on the user's own server: what playback reports to it.
    pub jellyfin: Option<jellyfin::JellyfinPlay>,
}

pub struct MediaState {
    pub db: Db,
    pub net: Arc<Net>,
    pub cache_dir: PathBuf,
    pub sources: Manager,
    pub stremio: StremioClient,
    /// Nuvio-format plugins (Sources › Plugins).
    pub plugins: nuvio::Plugins,
    pub secrets: Arc<dyn Secrets>,
    proxy: tokio::sync::OnceCell<yorin_net::proxy::Proxy>,
    pub resolved: Mutex<HashMap<String, Resolved>>,
    /// The stream picked in "Download from…" for an episode: its download plans with it first.
    pub download_picks: Mutex<HashMap<i64, Resolved>>,
    pub sessions: Mutex<HashMap<String, Session>>,
    /// The audio language preference the webview last sent (Settings › Anime, Movies & TV); downloads use it.
    pub audio: Mutex<yorin_media_core::audio::AudioPrefs>,
    /// Settings › Preferred quality, as the webview last sent it.
    pub quality: Mutex<quick::QualityPref>,
    /// Media servers' play session ids by item id, from the last stream lookup.
    pub jellyfin_sessions: Mutex<HashMap<String, String>>,
    /// The TorBox client for the stored key: `None` until read from the keychain, `Some(None)` without a key.
    pub torbox: Mutex<Option<Option<Arc<yorin_torbox::TorBoxClient>>>>,
}

const DEFAULT_ADDONS_SEEDED: &str = "stremio.defaultsSeeded";

impl MediaState {
    pub fn new(db: Db, net: Arc<Net>, data_dir: PathBuf, cache_dir: PathBuf) -> Self {
        let secrets: Arc<dyn Secrets> = Arc::new(Keychain);
        let env = HostEnv::new(Arc::new(net.clone()), tauri::async_runtime::handle().inner().clone());
        let sources = Manager::new(
            data_dir.join("media-sources"),
            Arc::new(DbRepoStore(db.clone())),
            Arc::new(DbSettings {
                db: db.clone(),
                secrets: secrets.clone(),
            }),
            env,
        );
        let fetch: Arc<dyn Fetch> = Arc::new(NetFetch(net.clone()));
        #[cfg(debug_assertions)]
        let fetch: Arc<dyn Fetch> = Arc::new(yorin_stremio::fixture::FixtureFetch(fetch));
        let stremio = StremioClient::new(fetch, Some(cache_dir.join("stremio")));
        let plugins = nuvio::Plugins::new(net.clone(), tauri::async_runtime::handle().inner().clone());
        Self {
            db,
            net,
            cache_dir,
            sources,
            stremio,
            plugins,
            secrets,
            proxy: tokio::sync::OnceCell::new(),
            resolved: Mutex::new(HashMap::new()),
            download_picks: Mutex::new(HashMap::new()),
            sessions: Mutex::new(HashMap::new()),
            audio: Mutex::new(Default::default()),
            quality: Mutex::new(Default::default()),
            jellyfin_sessions: Mutex::new(HashMap::new()),
            torbox: Mutex::new(None),
        }
    }

    pub fn conn(&self) -> std::sync::MutexGuard<'_, yorin_db::rusqlite::Connection> {
        self.db.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Launch work: the default add-ons once per install, then the installed sources. No repo is built in.
    pub fn start(&self) {
        let _ = std::fs::create_dir_all(self.cache_dir.join("stremio"));
        self.seed_default_addons();
        self.sources.load_installed();
        jellyfin::start(self);
        shares::start(self);
    }

    fn seed_default_addons(&self) {
        let conn = self.conn();
        if db::flag(&conn, DEFAULT_ADDONS_SEEDED).unwrap_or(true) {
            return;
        }
        let existing = db::addons(&conn).unwrap_or_default();
        for snapshot in defaults::SNAPSHOTS.iter() {
            if existing.iter().any(|a| a.transport_url == snapshot.manifest_url) {
                continue;
            }
            let _ = db::save_addon(
                &conn,
                &db::AddonRow {
                    transport_url: snapshot.manifest_url.to_string(),
                    manifest_json: snapshot.manifest_json.to_string(),
                    position: snapshot.position,
                    enabled: true,
                    added_at: yorin_db::manga::now_ms(),
                },
            );
        }
        let _ = db::set_flag(&conn, DEFAULT_ADDONS_SEEDED);
        // Debug builds also get the in-process "Test Streams" add-on (docs/media-stremio.md, Debug fixture).
        #[cfg(debug_assertions)]
        if !existing
            .iter()
            .any(|a| a.transport_url == yorin_stremio::fixture::MANIFEST_URL)
        {
            let _ = db::save_addon(
                &conn,
                &db::AddonRow {
                    transport_url: yorin_stremio::fixture::MANIFEST_URL.into(),
                    manifest_json: yorin_stremio::fixture::MANIFEST_JSON.into(),
                    position: 2,
                    enabled: true,
                    added_at: yorin_db::manga::now_ms(),
                },
            );
        }
    }

    /// Installed add-ons with their real URLs (secrets read from the keychain; a missing secret → needs setup).
    pub fn addons(&self) -> Vec<AddonRef> {
        let rows = db::addons(&self.conn()).unwrap_or_default();
        rows.into_iter()
            .filter_map(|row| {
                let manifest = Manifest::parse_str(&row.manifest_json)?;
                let url = if addons::is_placeholder(&row.transport_url) {
                    self.secrets
                        .get(&format!("stremio/{}", row.transport_url))
                        .unwrap_or(row.transport_url.clone())
                } else {
                    row.transport_url.clone()
                };
                Some(AddonRef::new(url, manifest, row.enabled, row.position))
            })
            .collect()
    }

    /// The proxy, started on first use.
    pub async fn proxy(&self) -> Result<&yorin_net::proxy::Proxy, AppError> {
        self.proxy
            .get_or_try_init(|| async {
                let proxy = yorin_net::proxy::Proxy::start().await?;
                proxy.add_converter(
                    "vtt",
                    Arc::new(|body, query| {
                        let delay = query.get("delay").and_then(|d| d.parse().ok()).unwrap_or(0);
                        (
                            yorin_media_core::subtitles::to_webvtt(body, delay).into_bytes(),
                            "text/vtt; charset=utf-8".into(),
                        )
                    }),
                );
                Ok::<_, std::io::Error>(proxy)
            })
            .await
            .map_err(|e| AppError::Io(e.to_string()))
    }
}
