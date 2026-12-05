//! The one torrent service of the app: a tokio runtime, the engine (started on the first play), the loopback server
//! and the open streams.
//!
//! - **Start**: the engine and the server start on the first [`Service::open`]. The cache folder is emptied by
//!   [`Service::init`] at launch (whatever a killed run left).
//! - **Close**: a stream's torrent is removed with its data as soon as it is closed (the player closed or moved to
//!   another stream). Nothing is seeded after playback.
//! - **Idle**: with nothing open for [`IDLE_STOP`] the engine shuts down (DHT and trackers stop) and the cache is
//!   emptied again. [`Service::stop`] does that at once (torrent streaming turned off).
//! - **VPN**: the app's watchdog calls [`Service::pause_all`] / [`Service::resume_all`].

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, Mutex, MutexGuard, OnceLock},
    time::Duration,
};

use tokio::runtime::Runtime;
use yorin_torrent::{cache, engine::RESOLVE_TIMEOUT, Engine, EngineConfig, Status, TorrentSpec, TorrentStream};

use crate::server::{content_type, Server, Source, SourceFuture};

/// The engine stops this long after the last stream closed.
pub const IDLE_STOP: Duration = Duration::from_secs(60);

/// The settings the engine starts with (Settings › Watching › Torrent streaming).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Settings {
    /// 0: no upload at all (rqbit's `disable_upload`). Otherwise a cap in KB/s while a stream plays.
    pub upload_kbps: u32,
    /// The cache cap in GB.
    pub cache_gb: u32,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            upload_kbps: 0,
            cache_gb: 2,
        }
    }
}

/// The engine config for `dir` and `settings` (the desktop's `engine_config`).
pub fn engine_config(dir: PathBuf, settings: Settings) -> EngineConfig {
    let mut c = EngineConfig::new(dir);
    c.upload_bps = (settings.upload_kbps > 0).then_some(settings.upload_kbps.saturating_mul(1024));
    c.cap_bytes = u64::from(settings.cache_gb.max(1)) * 1024 * 1024 * 1024;
    c
}

struct TorrentSource(Arc<TorrentStream>);

impl Source for TorrentSource {
    fn head(&self) -> SourceFuture<(u64, String)> {
        let stream = self.0.clone();
        Box::pin(async move {
            let ready = stream.ready(RESOLVE_TIMEOUT).await.map_err(std::io::Error::other)?;
            Ok((ready.len, content_type(ready.name()).to_string()))
        })
    }

    fn read_from(&self, start: u64) -> SourceFuture<Box<dyn tokio::io::AsyncRead + Send + Unpin>> {
        let stream = self.0.clone();
        Box::pin(async move { stream.reader(start).await })
    }
}

struct Open {
    token: String,
    stream: Arc<TorrentStream>,
}

#[derive(Default)]
struct Inner {
    cache_dir: Option<PathBuf>,
    settings: Settings,
    engine: Option<Arc<Engine>>,
    server: Option<Arc<Server>>,
    open: HashMap<u64, Open>,
    /// Bumped by every open and close; an idle stop only runs if nothing happened since it was scheduled.
    generation: u64,
}

#[derive(Default)]
pub struct Service {
    rt: OnceLock<Runtime>,
    inner: Mutex<Inner>,
}

static SERVICE: OnceLock<Service> = OnceLock::new();

pub fn service() -> &'static Service {
    SERVICE.get_or_init(Service::default)
}

impl Service {
    fn rt(&self) -> &Runtime {
        self.rt.get_or_init(|| {
            tokio::runtime::Builder::new_multi_thread()
                .worker_threads(2)
                .thread_name("yorin-torrent")
                .enable_all()
                .build()
                .expect("tokio runtime")
        })
    }

    fn inner(&self) -> MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Sets the cache folder (`<Caches>/torrents`) and empties it. Cheap: nothing starts.
    pub fn init(&self, cache_dir: PathBuf) {
        let _ = cache::clear(&cache_dir);
        self.inner().cache_dir = Some(cache_dir);
    }

    /// New settings. They apply when the engine next starts; with nothing open it stops now so that is the next play.
    pub fn configure(&self, settings: Settings) {
        let idle = {
            let mut inner = self.inner();
            let changed = inner.settings != settings;
            inner.settings = settings;
            changed && inner.open.is_empty() && inner.engine.is_some()
        };
        if idle {
            self.stop();
        }
    }

    fn engine(&self) -> Result<Arc<Engine>, String> {
        let (dir, settings) = {
            let inner = self.inner();
            if let Some(e) = &inner.engine {
                return Ok(e.clone());
            }
            let dir = inner.cache_dir.clone().ok_or("Torrent streaming isn't set up")?;
            (dir, inner.settings)
        };
        let started = self
            .rt()
            .block_on(Engine::start(engine_config(dir, settings)))
            .map_err(|e| format!("Couldn't start torrent streaming: {e:#}"))?;
        let mut inner = self.inner();
        if let Some(e) = &inner.engine {
            // Another call started one meanwhile: keep that.
            let extra = started;
            self.rt().spawn(async move { extra.shutdown().await });
            return Ok(e.clone());
        }
        inner.engine = Some(started.clone());
        Ok(started)
    }

    fn server(&self) -> Result<Arc<Server>, String> {
        let existing = self.inner().server.clone();
        if let Some(s) = existing {
            if s.reachable() {
                return Ok(s);
            }
            // Its socket went away while the app was suspended: a new server (new port) for this and later streams.
            s.stop();
            let mut inner = self.inner();
            if inner.server.as_ref().is_some_and(|current| Arc::ptr_eq(current, &s)) {
                inner.server = None;
            }
        }
        let server = Arc::new(
            self.rt()
                .block_on(Server::start())
                .map_err(|e| format!("Couldn't start the stream server: {e}"))?,
        );
        let mut inner = self.inner();
        if let Some(s) = &inner.server {
            server.stop();
            return Ok(s.clone());
        }
        inner.server = Some(server.clone());
        Ok(server)
    }

    /// Starts a torrent and returns its id and the loopback URL the player opens. Returns at once: the server waits
    /// for the file (resolving the magnet, finding peers).
    pub fn open(&self, spec: TorrentSpec, name: &str) -> Result<(u64, String), String> {
        // First, so a pending idle stop can't shut down the engine this open is about to use.
        self.inner().generation += 1;
        let engine = self.engine()?;
        let server = self.server()?;
        let stream = {
            let _guard = self.rt().enter();
            engine.open(spec)
        };
        let token = server.register(Arc::new(TorrentSource(stream.clone())));
        let url = server.url(&token, name);
        let mut inner = self.inner();
        inner.generation += 1;
        inner.open.insert(
            stream.id,
            Open {
                token,
                stream: stream.clone(),
            },
        );
        Ok((stream.id, url))
    }

    /// Ends a stream: its torrent is removed with its data.
    pub fn close(&self, id: u64) {
        let (open, engine, server, now_idle) = {
            let mut inner = self.inner();
            let open = inner.open.remove(&id);
            inner.generation += 1;
            (open, inner.engine.clone(), inner.server.clone(), inner.open.is_empty())
        };
        if let Some(open) = open {
            if let Some(server) = server {
                server.unregister(&open.token);
            }
            if let Some(engine) = engine {
                self.rt().block_on(engine.close(open.stream.id, false));
            }
        }
        if now_idle {
            self.schedule_idle_stop();
        }
    }

    /// Ends every stream (the player closed).
    pub fn close_all(&self) {
        let ids: Vec<u64> = self.inner().open.keys().copied().collect();
        for id in ids {
            self.close(id);
        }
        self.schedule_idle_stop();
    }

    fn schedule_idle_stop(&self) {
        let generation = {
            let inner = self.inner();
            if inner.engine.is_none() && inner.server.is_none() {
                return;
            }
            inner.generation
        };
        self.rt().spawn(async move {
            tokio::time::sleep(IDLE_STOP).await;
            let svc = service();
            let still_idle = {
                let inner = svc.inner();
                inner.generation == generation && inner.open.is_empty()
            };
            if still_idle {
                // Off the runtime's worker: stopping blocks on the engine's shutdown.
                std::thread::spawn(move || service().stop_unless_used(Some(generation)));
            }
        });
    }

    /// Stops everything now: every stream closes, the engine shuts down, the server stops, the cache is emptied.
    pub fn stop(&self) {
        self.stop_unless_used(None);
    }

    /// [`Service::stop`]; with `idle_since`, only if nothing opened or closed since that generation, checked under
    /// the lock that takes the engine.
    fn stop_unless_used(&self, idle_since: Option<u64>) {
        let (open, engine, server, dir) = {
            let mut inner = self.inner();
            if idle_since.is_some_and(|g| g != inner.generation || !inner.open.is_empty()) {
                return;
            }
            inner.generation += 1;
            let open: Vec<Open> = inner.open.drain().map(|(_, o)| o).collect();
            (open, inner.engine.take(), inner.server.take(), inner.cache_dir.clone())
        };
        if let Some(server) = server {
            server.stop();
        }
        if let Some(engine) = engine {
            self.rt().block_on(async {
                for o in &open {
                    engine.close(o.stream.id, false).await;
                }
                engine.shutdown().await;
            });
        }
        if let Some(dir) = dir {
            let _ = cache::clear(&dir);
        }
    }

    pub fn status(&self, id: u64) -> Option<Status> {
        let stream = self.inner().open.get(&id).map(|o| o.stream.clone())?;
        Some(stream.status())
    }

    /// Pauses every torrent (the VPN went away).
    pub fn pause_all(&self) {
        // The guard drops here, not after the block (an if-let scrutinee would hold it).
        let engine = self.inner().engine.clone();
        if let Some(engine) = engine {
            self.rt().block_on(engine.pause_all());
        }
    }

    /// Resumes the open streams' torrents (the VPN is back).
    pub fn resume_all(&self) {
        let engine = self.inner().engine.clone();
        if let Some(engine) = engine {
            self.rt().block_on(engine.resume_all());
        }
    }

    pub fn active(&self) -> usize {
        self.inner().open.len()
    }

    /// Bytes in the cache folder now.
    pub fn cache_bytes(&self) -> u64 {
        let dir = self.inner().cache_dir.clone();
        dir.map(|d| cache::entries(&d).iter().map(|e| e.bytes).sum())
            .unwrap_or(0)
    }

    /// Deletes the cache: everything when nothing plays (the engine stops too), else every torrent but the playing
    /// ones. Returns the bytes freed.
    pub fn clear_cache(&self) -> u64 {
        let (dir, playing) = {
            let inner = self.inner();
            let playing: Vec<String> = inner.open.values().map(|o| o.stream.spec.info_hash.clone()).collect();
            (inner.cache_dir.clone(), playing)
        };
        let Some(dir) = dir else { return 0 };
        if playing.is_empty() {
            let before = self.cache_bytes();
            self.stop();
            return before;
        }
        let keep: Vec<&str> = playing.iter().map(String::as_str).collect();
        cache::evict_to_cap(&dir, 0, &keep)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn engine_config_from_settings() {
        let c = engine_config(PathBuf::from("/c"), Settings::default());
        assert_eq!(c.upload_bps, None, "upload off by default");
        assert_eq!(c.cap_bytes, 2 * 1024 * 1024 * 1024);
        let c = engine_config(
            PathBuf::from("/c"),
            Settings {
                upload_kbps: 5,
                cache_gb: 0,
            },
        );
        assert_eq!(c.upload_bps, Some(5 * 1024));
        assert_eq!(c.cap_bytes, 1024 * 1024 * 1024, "at least 1 GB");
    }
}
