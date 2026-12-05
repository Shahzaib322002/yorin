//! Torrent streaming in the app (opt-in, Settings › Anime, Movies & TV › Torrent streaming), on `yorin-torrent`.
//!
//! - The engine starts on the first torrent play and stops after [`IDLE_STOP`] with nothing open.
//! - A torrent plays through the loopback proxy (`/t/<token>/<name>`, [`TorrentSource`]), so mpv and hls.js see a
//!   plain HTTP file with ranges.
//! - The gate: torrent streaming on, and (when "Only when a VPN is connected" is on) a VPN detected. While torrents
//!   are open a watchdog re-checks the VPN every few seconds and pauses them when it goes away, and closes a torrent
//!   whose player stopped asking for its status (a closed or reloaded player never leaves a torrent running).
//! - Closing a stream removes the torrent and its data (or pauses it, with "keep until quit"); the cache folder is
//!   emptied at launch and at quit. Nothing is seeded after playback.

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use serde::Serialize;
use specta::Type;
use tauri::State;
use yorin_net::proxy::{RangeSource, SourceFuture};
use yorin_torrent::{cache, engine::RESOLVE_TIMEOUT, vpn, Engine, EngineConfig, Phase, TorrentSpec, TorrentStream};

use crate::{
    commands::AppError,
    prefs::{Prefs, TorrentPrefs},
};

/// The engine stops this long after the last torrent closed.
pub const IDLE_STOP: Duration = Duration::from_secs(60);
/// A torrent whose status nobody asked for in this long is closed (its player is gone).
const ORPHAN_AFTER: Duration = Duration::from_secs(45);
const WATCH_EVERY: Duration = Duration::from_secs(4);
const VPN_CACHE: Duration = Duration::from_secs(3);

pub const NEEDS_VPN: &str = "Needs a VPN";
pub const TURNED_OFF: &str = "Torrent streaming is off";
/// On by default, but no torrent starts before the explanation (your IP is visible) was read once; the stream list
/// opens it when such a row is clicked. Keep in sync with `TORRENT_NEEDS_OK` in `src/lib/media/StreamList.svelte`.
pub const NEEDS_OK: &str = "Read this once before your first torrent";

struct Open {
    stream: Arc<TorrentStream>,
    last_poll: Instant,
}

pub struct TorrentService {
    dir: PathBuf,
    prefs: Arc<Prefs>,
    engine: tokio::sync::Mutex<Option<Arc<Engine>>>,
    open: Mutex<HashMap<u64, Open>>,
    vpn: Mutex<Option<(Instant, vpn::VpnCheck)>>,
    /// Paused by the watchdog because the VPN went away.
    vpn_paused: Mutex<bool>,
    watching: Mutex<bool>,
    idle_since: Mutex<Option<Instant>>,
}

/// Why a torrent can't start with these prefs and this VPN state; `None` when it can.
pub fn gate(prefs: &TorrentPrefs, vpn_active: bool) -> Option<&'static str> {
    if !prefs.enabled {
        Some(TURNED_OFF)
    } else if !prefs.acknowledged {
        Some(NEEDS_OK)
    } else if prefs.require_vpn && !vpn_active {
        Some(NEEDS_VPN)
    } else {
        None
    }
}

fn engine_config(dir: PathBuf, prefs: &TorrentPrefs) -> EngineConfig {
    let mut c = EngineConfig::new(dir);
    c.upload_bps = (prefs.upload_kbps > 0).then_some(prefs.upload_kbps * 1024);
    c.cap_bytes = u64::from(prefs.cache_gb) * 1024 * 1024 * 1024;
    c
}

impl TorrentService {
    /// `dir` is `<app cache>/torrents`; whatever an earlier run left there is deleted now.
    pub fn new(dir: PathBuf, prefs: Arc<Prefs>) -> Self {
        let _ = cache::clear(&dir);
        Self {
            dir,
            prefs,
            engine: tokio::sync::Mutex::new(None),
            open: Mutex::new(HashMap::new()),
            vpn: Mutex::new(None),
            vpn_paused: Mutex::new(false),
            watching: Mutex::new(false),
            idle_since: Mutex::new(None),
        }
    }

    pub fn prefs(&self) -> TorrentPrefs {
        self.prefs.get().torrent
    }

    /// The VPN check, cached for a few seconds (`fresh` skips the cache).
    pub fn vpn(&self, fresh: bool) -> vpn::VpnCheck {
        let mut cached = self.vpn.lock().unwrap_or_else(|e| e.into_inner());
        if let Some((at, check)) = cached.as_ref() {
            if !fresh && at.elapsed() < VPN_CACHE {
                return check.clone();
            }
        }
        let check = vpn::check();
        *cached = Some((Instant::now(), check.clone()));
        check
    }

    /// Why torrents can't start now (off, or no VPN when one is required).
    pub fn blocked(&self) -> Option<&'static str> {
        let prefs = self.prefs();
        if !prefs.enabled {
            return Some(TURNED_OFF);
        }
        gate(&prefs, !prefs.require_vpn || self.vpn(false).active)
    }

    async fn engine(&self) -> Result<Arc<Engine>, AppError> {
        let mut slot = self.engine.lock().await;
        if let Some(e) = slot.as_ref() {
            return Ok(e.clone());
        }
        let engine = Engine::start(engine_config(self.dir.clone(), &self.prefs()))
            .await
            .map_err(|e| AppError::Source(format!("Couldn't start torrent streaming: {e:#}")))?;
        *slot = Some(engine.clone());
        Ok(engine)
    }

    /// Starts a torrent (after the gate). Returns at once; the proxy waits for the file.
    pub async fn open(self: &Arc<Self>, spec: TorrentSpec) -> Result<Arc<TorrentStream>, AppError> {
        if let Some(why) = self.blocked() {
            return Err(AppError::Source(why.into()));
        }
        let engine = self.engine().await?;
        let stream = engine.open(spec);
        self.open.lock().unwrap_or_else(|e| e.into_inner()).insert(
            stream.id,
            Open {
                stream: stream.clone(),
                last_poll: Instant::now(),
            },
        );
        *self.idle_since.lock().unwrap_or_else(|e| e.into_inner()) = None;
        self.watch();
        Ok(stream)
    }

    /// Ends a torrent: removed with its data, or paused when the data is kept until quit.
    pub async fn close(&self, id: u64) {
        let removed = self.open.lock().unwrap_or_else(|e| e.into_inner()).remove(&id);
        if removed.is_none() {
            return;
        }
        let engine = self.engine.lock().await.clone();
        if let Some(engine) = engine {
            engine.close(id, self.prefs().keep_until_quit).await;
            if engine.active() == 0 {
                *self.idle_since.lock().unwrap_or_else(|e| e.into_inner()) = Some(Instant::now());
            }
        }
    }

    /// Bytes free where the cache lives (its nearest existing folder: the cache folder comes and goes).
    pub fn free_space(&self) -> Option<u64> {
        let dir = self.dir.ancestors().find(|d| d.exists())?;
        cache::free_bytes(dir)
    }

    /// Status for the player chip; also tells the watchdog the player is alive.
    pub fn status(&self, id: u64) -> Option<TorrentStatus> {
        let stream = {
            let mut open = self.open.lock().unwrap_or_else(|e| e.into_inner());
            let o = open.get_mut(&id)?;
            o.last_poll = Instant::now();
            o.stream.clone()
        };
        let s = stream.status();
        let vpn_paused = *self.vpn_paused.lock().unwrap_or_else(|e| e.into_inner());
        Some(TorrentStatus {
            phase: match s.phase {
                Phase::FindingPeers => "finding-peers",
                Phase::Streaming => "streaming",
                Phase::Complete => "complete",
                Phase::Paused if vpn_paused => "vpn-lost",
                Phase::Paused => "paused",
                Phase::Failed => "failed",
            }
            .into(),
            peers: s.peers,
            seeders: s.seeders,
            down_bps: s.down_bps as f64,
            up_bps: s.up_bps as f64,
            have: s.have as f64,
            len: s.len as f64,
            buffered: if s.len > 0 { s.have as f64 / s.len as f64 } else { 0.0 },
            error: s.error,
            name: s.name,
        })
    }

    /// Prefs changed: turning it off closes everything now; other changes apply when the engine next starts.
    pub async fn prefs_changed(&self, old: &TorrentPrefs, new: &TorrentPrefs) {
        if old == new {
            return;
        }
        let open = self.open.lock().unwrap_or_else(|e| e.into_inner()).len();
        if !new.enabled || open == 0 {
            self.stop().await;
        }
    }

    /// Stops the engine and closes every torrent (deleting their data).
    pub async fn stop(&self) {
        let ids: Vec<u64> = self
            .open
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .drain()
            .map(|(k, _)| k)
            .collect();
        let engine = self.engine.lock().await.take();
        if let Some(engine) = engine {
            for id in ids {
                engine.close(id, false).await;
            }
            engine.shutdown().await;
        }
        let _ = cache::clear(&self.dir);
    }

    /// App quit: the data goes (the process ends the network tasks).
    pub fn quit(&self) {
        let _ = cache::clear(&self.dir);
    }

    /// The watchdog, while anything is open or the engine is idling: VPN loss pauses torrents (and its return
    /// resumes them), orphaned torrents close, an idle engine stops.
    fn watch(self: &Arc<Self>) {
        {
            let mut w = self.watching.lock().unwrap_or_else(|e| e.into_inner());
            if *w {
                return;
            }
            *w = true;
        }
        let svc = self.clone();
        tauri::async_runtime::spawn(async move {
            loop {
                tokio::time::sleep(WATCH_EVERY).await;
                if !svc.tick().await {
                    break;
                }
            }
            *svc.watching.lock().unwrap_or_else(|e| e.into_inner()) = false;
        });
    }

    /// One watchdog pass; `false` when there is nothing left to watch.
    async fn tick(&self) -> bool {
        let Some(engine) = self.engine.lock().await.clone() else {
            return false;
        };
        let orphans: Vec<u64> = self
            .open
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .iter()
            .filter(|(_, o)| o.last_poll.elapsed() > ORPHAN_AFTER)
            .map(|(id, _)| *id)
            .collect();
        for id in orphans {
            self.close(id).await;
        }
        let prefs = self.prefs();
        if engine.active() > 0 && prefs.require_vpn {
            let active = self.vpn(true).active;
            let mut paused = *self.vpn_paused.lock().unwrap_or_else(|e| e.into_inner());
            if !active && !paused {
                engine.pause_all().await;
                paused = true;
            } else if active && paused {
                engine.resume_all().await;
                paused = false;
            }
            *self.vpn_paused.lock().unwrap_or_else(|e| e.into_inner()) = paused;
        }
        let idle = *self.idle_since.lock().unwrap_or_else(|e| e.into_inner());
        if engine.active() == 0 && idle.is_some_and(|t| t.elapsed() >= IDLE_STOP) {
            let still_idle = self.open.lock().unwrap_or_else(|e| e.into_inner()).is_empty();
            if still_idle {
                let engine = self.engine.lock().await.take();
                if let Some(engine) = engine {
                    engine.shutdown().await;
                }
                if !prefs.keep_until_quit {
                    let _ = cache::clear(&self.dir);
                }
                *self.vpn_paused.lock().unwrap_or_else(|e| e.into_inner()) = false;
                return false;
            }
        }
        true
    }
}

/// A torrent file for the loopback proxy.
pub struct TorrentSource(pub Arc<TorrentStream>);

pub fn content_type(name: &str) -> &'static str {
    match name.rsplit('.').next().map(|e| e.to_ascii_lowercase()).as_deref() {
        Some("mp4" | "m4v") => "video/mp4",
        Some("webm") => "video/webm",
        Some("avi") => "video/x-msvideo",
        Some("mov") => "video/quicktime",
        Some("ts" | "m2ts") => "video/mp2t",
        _ => "video/x-matroska",
    }
}

impl RangeSource for TorrentSource {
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

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TorrentStatus {
    /// `finding-peers`, `streaming`, `complete`, `paused`, `vpn-lost`, `failed`.
    pub phase: String,
    pub peers: u32,
    pub seeders: u32,
    pub down_bps: f64,
    pub up_bps: f64,
    /// Bytes of the file downloaded, and its size.
    pub have: f64,
    pub len: f64,
    /// `have / len`, 0…1.
    pub buffered: f64,
    pub error: Option<String>,
    pub name: Option<String>,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct VpnStatus {
    pub active: bool,
    /// The interface that looked like a VPN ("utun4", "WireGuard Tunnel").
    pub interface: Option<String>,
}

type Svc<'a> = State<'a, Arc<TorrentService>>;

/// The VPN check for Settings (always fresh).
#[tauri::command]
#[specta::specta]
pub fn torrent_vpn_status(svc: Svc<'_>) -> VpnStatus {
    let check = svc.vpn(true);
    VpnStatus {
        active: check.active,
        interface: check.interface,
    }
}

/// Bytes free on the disk that holds the torrent cache (None: unknown). The player keeps a P2P torrent that can't
/// fit (its size + [`cache::FREE_SPACE_MARGIN`]) from being preferred or started on its own.
#[tauri::command]
#[specta::specta]
pub fn torrent_free_space(svc: Svc<'_>) -> Option<f64> {
    svc.free_space().map(|b| b as f64)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_gate() {
        let mut p = TorrentPrefs::default();
        assert_eq!(
            gate(&p, true),
            Some(NEEDS_OK),
            "on by default, but only after the explanation"
        );
        p.enabled = false;
        assert_eq!(gate(&p, true), Some(TURNED_OFF));
        p.enabled = true;
        p.acknowledged = true;
        assert_eq!(gate(&p, false), None, "no VPN rule by default");
        p.require_vpn = true;
        assert_eq!(gate(&p, false), Some(NEEDS_VPN));
        assert_eq!(gate(&p, true), None);
        p.require_vpn = false;
        assert_eq!(gate(&p, false), None);
    }

    #[test]
    fn engine_config_from_prefs() {
        let mut p = TorrentPrefs::default();
        let c = engine_config(PathBuf::from("/c"), &p);
        assert_eq!(c.upload_bps, None, "upload off by default");
        assert_eq!(c.cap_bytes, 2 * 1024 * 1024 * 1024);
        p.upload_kbps = 5;
        p.cache_gb = 10;
        let c = engine_config(PathBuf::from("/c"), &p);
        assert_eq!(c.upload_bps, Some(5 * 1024));
        assert_eq!(c.cap_bytes, 10 * 1024 * 1024 * 1024);
        assert_eq!(content_type("a/Sintel.MP4"), "video/mp4");
        assert_eq!(content_type("x"), "video/x-matroska");
    }
}
