//! One engine per process, on its own tokio runtime, plus the loopback server. Kotlin decides when it may run
//! (setting on, VPN gate) and when it stops; this side only does what it is told.

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, Mutex, MutexGuard},
    time::Duration,
};

use tokio::runtime::Runtime;
use yorin_torrent::{Engine, EngineConfig, Phase, TorrentSpec};

use crate::server::{self, Routes};

struct Running {
    runtime: Runtime,
    engine: Arc<Engine>,
    routes: Routes,
    port: u16,
    /// Stream id → its token in `routes`.
    tokens: HashMap<u64, String>,
}

static SERVICE: Mutex<Option<Running>> = Mutex::new(None);

fn service() -> MutexGuard<'static, Option<Running>> {
    SERVICE.lock().unwrap_or_else(|e| e.into_inner())
}

/// The engine settings. Upload stays off (`EngineConfig::new`): Android has no upload cap setting.
pub fn config(cache_dir: PathBuf, cap_bytes: u64) -> EngineConfig {
    let mut c = EngineConfig::new(cache_dir);
    c.cap_bytes = cap_bytes;
    c
}

/// Starts the engine and the server (or keeps the running ones). Returns the server's port.
pub fn start(config: EngineConfig) -> Result<u16, String> {
    let mut slot = service();
    if let Some(r) = slot.as_ref() {
        return Ok(r.port);
    }
    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(3)
        .thread_name("yorin-torrent")
        .enable_all()
        .build()
        .map_err(|e| e.to_string())?;
    let routes: Routes = Arc::default();
    let (engine, port) = runtime.block_on(async {
        let engine = Engine::start(config).await.map_err(|e| format!("{e:#}"))?;
        let port = server::serve(routes.clone())
            .await
            .map_err(|e| e.to_string())?;
        Ok::<_, String>((engine, port))
    })?;
    *slot = Some(Running {
        runtime,
        engine,
        routes,
        port,
        tokens: HashMap::new(),
    });
    Ok(port)
}

/// Starts resolving `spec`, served at `/t/<token>/…`. Returns the stream id.
pub fn open(spec: TorrentSpec, token: String) -> Result<u64, String> {
    let mut slot = service();
    let r = slot.as_mut().ok_or("Torrent streaming isn't running")?;
    let _guard = r.runtime.enter();
    let stream = r.engine.open(spec);
    let id = stream.id;
    r.runtime
        .block_on(r.routes.lock())
        .insert(token.clone(), stream);
    r.tokens.insert(id, token);
    Ok(id)
}

/// `[phase, peers, seeders, down B/s, up B/s, have, len, uploaded]`; phase −1 for an unknown id, then 0 finding
/// peers, 1 streaming, 2 complete, 3 paused, 4 failed. The error text, if any.
pub fn status(id: u64) -> ([i64; 8], Option<String>) {
    let slot = service();
    let Some(s) = slot.as_ref().and_then(|r| r.engine.get(id)) else {
        return ([-1, 0, 0, 0, 0, 0, 0, 0], None);
    };
    let st = s.status();
    let phase = match st.phase {
        Phase::FindingPeers => 0,
        Phase::Streaming => 1,
        Phase::Complete => 2,
        Phase::Paused => 3,
        Phase::Failed => 4,
    };
    let n = |v: u64| i64::try_from(v).unwrap_or(i64::MAX);
    (
        [
            phase,
            i64::from(st.peers),
            i64::from(st.seeders),
            n(st.down_bps),
            n(st.up_bps),
            n(st.have),
            n(st.len),
            n(st.uploaded),
        ],
        st.error,
    )
}

/// Ends a stream: its torrent is removed with its data (another stream on the same torrent keeps it).
pub fn close(id: u64) {
    let mut slot = service();
    let Some(r) = slot.as_mut() else { return };
    if let Some(token) = r.tokens.remove(&id) {
        r.runtime.block_on(r.routes.lock()).remove(&token);
    }
    r.runtime.block_on(r.engine.close(id, false));
}

pub fn pause_all() {
    if let Some(r) = service().as_ref() {
        r.runtime.block_on(r.engine.pause_all());
    }
}

pub fn resume_all() {
    if let Some(r) = service().as_ref() {
        r.runtime.block_on(r.engine.resume_all());
    }
}

/// Closes every stream (deleting their data), stops the session and the server.
pub fn stop() {
    let Some(r) = service().take() else { return };
    r.runtime.block_on(r.engine.shutdown());
    r.runtime.shutdown_timeout(Duration::from_secs(2));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn upload_is_off_and_the_cap_applies() {
        let c = config(PathBuf::from("/c"), 1 << 30);
        assert_eq!(c.upload_bps, None);
        assert_eq!(c.cap_bytes, 1 << 30);
    }

    #[test]
    fn unknown_streams_and_a_stopped_service() {
        assert_eq!(status(42).0[0], -1);
        assert!(open(
            TorrentSpec::new(&"a".repeat(40), None, &[]).unwrap(),
            "t".into()
        )
        .is_err());
        close(42);
        stop();
    }
}
