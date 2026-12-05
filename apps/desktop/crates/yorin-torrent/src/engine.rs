//! The BitTorrent session (librqbit): one per app, started on the first torrent play.
//!
//! - **No listening port, no UPnP, no LSD**: the session only makes outgoing connections, so nothing is opened on the
//!   router and nothing is announced on the local network. DHT runs without persistence.
//! - **Upload**: off by default (rqbit's `disable_upload`: no bitfield or `have` is sent and piece requests are
//!   refused), or a small cap chosen in Settings.
//! - **One file**: the magnet is resolved first (`list_only`), the file is chosen ([`crate::select`]), then the
//!   torrent is added with only that file selected, into `<cache>/<info hash>/`.
//! - **Streaming**: rqbit's file streams prioritise the pieces at each reader's position, so a range request at a
//!   seek point fetches from there first.
//! - **Closing** deletes the torrent and its data (or pauses it when the data is kept until quit). Nothing is seeded
//!   after playback.

use std::{
    collections::HashMap,
    num::NonZeroU32,
    path::PathBuf,
    str::FromStr,
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};

use librqbit::{
    api::TorrentIdOrHash, AddTorrent, AddTorrentOptions, AddTorrentResponse, DhtSessionConfig, ManagedTorrent, Session,
    SessionOptions,
};
use librqbit_core::hash_id::Id20;
use tokio::{
    io::{AsyncRead, AsyncSeekExt, ReadBuf},
    sync::{watch, OwnedSemaphorePermit, Semaphore},
};

use crate::{
    cache,
    magnet::TorrentSpec,
    select::{select_file, FileEntry},
};

/// What the engine is started with.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EngineConfig {
    /// `<app cache>/torrents`.
    pub cache_dir: PathBuf,
    /// `None`: upload disabled. `Some(bytes per second)`: a cap.
    pub upload_bps: Option<u32>,
    /// The cache cap ([`cache::evict_to_cap`]).
    pub cap_bytes: u64,
    /// Connected peers per torrent.
    pub peer_limit: usize,
}

impl EngineConfig {
    pub fn new(cache_dir: PathBuf) -> Self {
        Self {
            cache_dir,
            upload_bps: None,
            cap_bytes: cache::DEFAULT_CAP_BYTES,
            peer_limit: 80,
        }
    }
}

/// rqbit's blocking permits (its `runtime_worker_threads`, 8 by default). Every open file reader holds one for its
/// whole life, and every piece written to disk (and every torrent added) needs one for a moment: with all of them held
/// by readers nothing downloads again and no torrent can be added, for good.
pub const BLOCKING_PERMITS: usize = 64;

/// Open file readers across the engine ([`TorrentStream::reader`] waits beyond this). Kept under
/// [`BLOCKING_PERMITS`] so piece writes always find a permit.
pub const MAX_READERS: usize = 48;

/// How long resolving a magnet may take before the stream fails ("No peers found").
pub const RESOLVE_TIMEOUT: Duration = Duration::from_secs(60);

#[derive(Clone)]
pub struct Ready {
    handle: Arc<ManagedTorrent>,
    torrent_id: usize,
    pub file_id: usize,
    pub len: u64,
    /// The chosen file's path inside the torrent.
    pub path: String,
}

impl Ready {
    pub fn name(&self) -> &str {
        self.path.rsplit('/').next().unwrap_or(&self.path)
    }
}

#[derive(Clone)]
enum State {
    Resolving,
    Ready(Ready),
    Failed(String),
}

/// Where a stream is, for the UI.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Phase {
    /// Resolving the magnet or waiting for the first peer ("Finding peers…").
    FindingPeers,
    /// Peers connected, data arriving.
    Streaming,
    /// The whole file is here.
    Complete,
    /// Paused (the VPN dropped).
    Paused,
    Failed,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Status {
    pub phase: Phase,
    pub peers: u32,
    pub seeders: u32,
    pub down_bps: u64,
    pub up_bps: u64,
    /// Bytes of the chosen file on disk and its length (0 until resolved).
    pub have: u64,
    pub len: u64,
    pub uploaded: u64,
    pub error: Option<String>,
    pub name: Option<String>,
}

/// One playing torrent file.
pub struct TorrentStream {
    pub id: u64,
    pub spec: TorrentSpec,
    state: watch::Sender<State>,
    /// The engine's reader slots ([`MAX_READERS`]).
    readers: Arc<Semaphore>,
    task: Mutex<Option<tokio::task::JoinHandle<()>>>,
}

impl TorrentStream {
    fn current(&self) -> State {
        self.state.borrow().clone()
    }

    /// Waits until the file is chosen and the torrent is live (or failed).
    pub async fn ready(&self, timeout: Duration) -> Result<Ready, String> {
        let mut rx = self.state.subscribe();
        let wait = async {
            loop {
                match rx.borrow_and_update().clone() {
                    State::Ready(r) => return Ok(r),
                    State::Failed(e) => return Err(e),
                    State::Resolving => {}
                }
                if rx.changed().await.is_err() {
                    return Err("The torrent was closed".to_string());
                }
            }
        };
        tokio::time::timeout(timeout, wait)
            .await
            .unwrap_or_else(|_| Err("No peers found for this torrent".into()))
    }

    /// A reader of the chosen file from `start` (waits for pieces as it goes; seeking moves the priority).
    ///
    /// Each reader holds one of rqbit's blocking permits until it is dropped, so it takes one of the engine's
    /// [`MAX_READERS`] slots first: readers wait for a slot instead of taking the permits piece writes need.
    pub async fn reader(&self, start: u64) -> std::io::Result<Box<dyn tokio::io::AsyncRead + Send + Unpin>> {
        let ready = self.ready(RESOLVE_TIMEOUT).await.map_err(std::io::Error::other)?;
        let slot = self
            .readers
            .clone()
            .acquire_owned()
            .await
            .map_err(std::io::Error::other)?;
        let mut stream = ready
            .handle
            .clone()
            .stream(ready.file_id)
            .await
            .map_err(std::io::Error::other)?;
        stream.seek(std::io::SeekFrom::Start(start)).await?;
        Ok(Box::new(Reader {
            inner: stream,
            _slot: slot,
        }))
    }

    pub fn status(&self) -> Status {
        let mut status = Status {
            phase: Phase::FindingPeers,
            peers: 0,
            seeders: 0,
            down_bps: 0,
            up_bps: 0,
            have: 0,
            len: 0,
            uploaded: 0,
            error: None,
            name: None,
        };
        match self.current() {
            State::Resolving => status,
            State::Failed(e) => Status {
                phase: Phase::Failed,
                error: Some(e),
                ..status
            },
            State::Ready(r) => {
                let stats = r.handle.stats();
                status.len = r.len;
                status.name = Some(r.name().to_string());
                status.have = stats.file_progress.get(r.file_id).copied().unwrap_or(0).min(r.len);
                status.uploaded = stats.uploaded_bytes;
                if let Some(live) = &stats.live {
                    status.peers = live.snapshot.peer_stats.live;
                    status.seeders = live.snapshot.peer_stats.live_seeders;
                    status.down_bps = live.download_speed.as_bytes();
                    status.up_bps = live.upload_speed.as_bytes();
                }
                status.error = stats.error.clone();
                status.phase = if status.error.is_some() {
                    Phase::Failed
                } else if r.len > 0 && status.have >= r.len {
                    Phase::Complete
                } else if r.handle.is_paused() {
                    Phase::Paused
                } else if status.peers == 0 && status.have == 0 {
                    Phase::FindingPeers
                } else {
                    Phase::Streaming
                };
                status
            }
        }
    }
}

/// A file reader holding one of the engine's reader slots until it is dropped.
struct Reader<R> {
    inner: R,
    _slot: OwnedSemaphorePermit,
}

impl<R: AsyncRead + Unpin> AsyncRead for Reader<R> {
    fn poll_read(
        mut self: std::pin::Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> std::task::Poll<std::io::Result<()>> {
        std::pin::Pin::new(&mut self.inner).poll_read(cx, buf)
    }
}

pub struct Engine {
    session: Arc<Session>,
    pub config: EngineConfig,
    streams: Mutex<HashMap<u64, Arc<TorrentStream>>>,
    next: AtomicU64,
    /// Set by [`Engine::pause_all`] until [`Engine::resume_all`]: a torrent that finishes resolving meanwhile is
    /// paused at once, so a VPN drop while a stream is starting can't leave it downloading.
    paused: AtomicBool,
    readers: Arc<Semaphore>,
}

fn session_options(config: &EngineConfig) -> SessionOptions {
    let mut opts = SessionOptions {
        dht: Some(DhtSessionConfig {
            persistence: None,
            ..Default::default()
        }),
        listen: None,
        persistence: None,
        fastresume: false,
        disable_local_service_discovery: true,
        peer_limit: Some(config.peer_limit),
        runtime_worker_threads: Some(BLOCKING_PERMITS),
        ..Default::default()
    };
    opts.disable_upload = config.upload_bps.is_none();
    opts.ratelimits.upload_bps = config.upload_bps.and_then(NonZeroU32::new);
    opts
}

impl Engine {
    /// Starts a session. Must run on a multi-threaded tokio runtime (rqbit reads pieces with `block_in_place`).
    pub async fn start(config: EngineConfig) -> anyhow::Result<Arc<Engine>> {
        std::fs::create_dir_all(&config.cache_dir)?;
        let session = Session::new_with_opts(config.cache_dir.clone(), session_options(&config)).await?;
        Ok(Arc::new(Engine {
            session,
            config,
            streams: Mutex::new(HashMap::new()),
            next: AtomicU64::new(1),
            paused: AtomicBool::new(false),
            readers: Arc::new(Semaphore::new(MAX_READERS)),
        }))
    }

    fn streams(&self) -> std::sync::MutexGuard<'_, HashMap<u64, Arc<TorrentStream>>> {
        self.streams.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Torrents open now (playing or starting).
    pub fn active(&self) -> usize {
        self.streams().len()
    }

    pub fn get(&self, id: u64) -> Option<Arc<TorrentStream>> {
        self.streams().get(&id).cloned()
    }

    /// Starts resolving `spec` in the background and returns at once; [`TorrentStream::ready`] waits for it.
    pub fn open(self: &Arc<Self>, spec: TorrentSpec) -> Arc<TorrentStream> {
        let (tx, _) = watch::channel(State::Resolving);
        let stream = Arc::new(TorrentStream {
            id: self.next.fetch_add(1, Ordering::Relaxed),
            spec,
            state: tx,
            readers: self.readers.clone(),
            task: Mutex::new(None),
        });
        self.streams().insert(stream.id, stream.clone());
        let engine = self.clone();
        let s = stream.clone();
        let task = tokio::spawn(async move {
            let result = tokio::time::timeout(RESOLVE_TIMEOUT, engine.resolve(&s.spec)).await;
            let state = match result {
                Ok(Ok(ready)) => State::Ready(ready),
                Ok(Err(e)) => State::Failed(e),
                Err(_) => State::Failed("No peers found for this torrent".into()),
            };
            let ready = matches!(state, State::Ready(_));
            s.state.send_replace(state);
            // After publishing Ready, so either this sees the flag or pause_all sees the stream (both SeqCst).
            if ready && engine.paused.load(Ordering::SeqCst) {
                engine.pause_all().await;
            }
        });
        *stream.task.lock().unwrap_or_else(|e| e.into_inner()) = Some(task);
        stream
    }

    async fn resolve(&self, spec: &TorrentSpec) -> Result<Ready, String> {
        let text = |e: anyhow::Error| format!("{e:#}");
        let listed = self
            .session
            .add_torrent(
                AddTorrent::from_url(spec.magnet()),
                Some(AddTorrentOptions {
                    list_only: true,
                    ..Default::default()
                }),
            )
            .await
            .map_err(text)?;
        let pick = |files: &[FileEntry]| {
            select_file(files, spec.file_idx, spec.filename.as_deref(), spec.episode)
                .ok_or_else(|| "This torrent has no video file".to_string())
        };
        let (torrent_id, handle, file_id) = match listed {
            AddTorrentResponse::ListOnly(list) => {
                let files: Vec<FileEntry> = list
                    .info
                    .iter_file_details()
                    .map(|fd| FileEntry::new(fd.filename.to_vec().join("/"), fd.len))
                    .collect();
                let file_id = pick(&files)?;
                let keep = [spec.info_hash.as_str()];
                cache::evict_to_cap(&self.config.cache_dir, self.config.cap_bytes, &keep);
                // The cap can't limit the file that plays (it downloads in full), so it has to fit on the disk.
                let len = files.get(file_id).map_or(0, |f| f.len);
                let free = cache::free_bytes(&self.config.cache_dir);
                if !cache::fits(len, free) {
                    return Err(cache::no_space_message(len, free));
                }
                let out = self.config.cache_dir.join(&spec.info_hash);
                let added = self
                    .session
                    .add_torrent(
                        AddTorrent::from_bytes(list.torrent_bytes),
                        Some(AddTorrentOptions {
                            only_files: Some(vec![file_id]),
                            output_folder: Some(out.to_string_lossy().into_owned()),
                            overwrite: true,
                            initial_peers: Some(list.seen_peers),
                            trackers: Some(spec.trackers.clone()),
                            peer_limit: Some(self.config.peer_limit),
                            ..Default::default()
                        }),
                    )
                    .await
                    .map_err(text)?;
                match added {
                    AddTorrentResponse::Added(id, h) | AddTorrentResponse::AlreadyManaged(id, h) => (id, h, file_id),
                    AddTorrentResponse::ListOnly(_) => return Err("The torrent could not be added".into()),
                }
            }
            // Kept from an earlier play (or playing in another window): select the file again and resume.
            AddTorrentResponse::AlreadyManaged(id, h) | AddTorrentResponse::Added(id, h) => {
                let files: Vec<FileEntry> = h
                    .with_metadata(|m| {
                        m.file_infos
                            .iter()
                            .map(|fi| FileEntry::new(fi.relative_filename.to_string_lossy().replace('\\', "/"), fi.len))
                            .collect()
                    })
                    .map_err(text)?;
                let file_id = pick(&files)?;
                let mut only = h.only_files().unwrap_or_default();
                if !only.contains(&file_id) {
                    only.push(file_id);
                    let set = only.into_iter().collect();
                    self.session.update_only_files(&h, &set).await.map_err(text)?;
                }
                if h.is_paused() && !self.paused.load(Ordering::SeqCst) {
                    self.session.unpause(&h).await.map_err(text)?;
                }
                (id, h, file_id)
            }
        };
        handle.wait_until_initialized().await.map_err(text)?;
        let (len, path) = handle
            .with_metadata(|m| {
                m.file_infos
                    .get(file_id)
                    .map(|fi| (fi.len, fi.relative_filename.to_string_lossy().replace('\\', "/")))
            })
            .map_err(text)?
            .ok_or_else(|| "The file is missing from the torrent".to_string())?;
        Ok(Ready {
            handle,
            torrent_id,
            file_id,
            len,
            path,
        })
    }

    /// Ends a stream: the torrent is removed with its data (`keep_data`: paused, data kept until quit). Never seeds.
    pub async fn close(&self, id: u64, keep_data: bool) {
        let Some(stream) = self.streams().remove(&id) else {
            return;
        };
        if let Some(task) = stream.task.lock().unwrap_or_else(|e| e.into_inner()).take() {
            task.abort();
        }
        // Another open stream on the same torrent keeps it.
        let shared = self
            .streams()
            .values()
            .any(|s| s.spec.info_hash == stream.spec.info_hash);
        if shared {
            return;
        }
        let target = match stream.current() {
            State::Ready(r) => Some(TorrentIdOrHash::Id(r.torrent_id)),
            // Aborted while adding: remove whatever got added under this hash.
            _ => Id20::from_str(&stream.spec.info_hash).ok().map(TorrentIdOrHash::Hash),
        };
        let Some(target) = target else { return };
        match self.session.get(target) {
            Some(h) if keep_data => {
                let _ = self.session.pause(&h).await;
            }
            Some(_) => {
                let _ = self.session.delete(target, true).await;
                cache::remove(&self.config.cache_dir.join(&stream.spec.info_hash));
            }
            None if !keep_data => {
                cache::remove(&self.config.cache_dir.join(&stream.spec.info_hash));
            }
            None => {}
        }
    }

    /// Pauses every torrent (the VPN went away). Streams show [`Phase::Paused`].
    pub async fn pause_all(&self) {
        self.paused.store(true, Ordering::SeqCst);
        let ready: Vec<Ready> = self
            .streams()
            .values()
            .filter_map(|s| match s.current() {
                State::Ready(r) => Some(r),
                _ => None,
            })
            .collect();
        for r in ready {
            if !r.handle.is_paused() {
                let _ = self.session.pause(&r.handle).await;
            }
        }
    }

    /// Resumes paused torrents of open streams (the VPN is back).
    pub async fn resume_all(&self) {
        self.paused.store(false, Ordering::SeqCst);
        let ready: Vec<Ready> = self
            .streams()
            .values()
            .filter_map(|s| match s.current() {
                State::Ready(r) => Some(r),
                _ => None,
            })
            .collect();
        for r in ready {
            if r.handle.is_paused() {
                let _ = self.session.unpause(&r.handle).await;
            }
        }
    }

    /// Stops the session: every torrent is paused and the network tasks end. Kept data is left for
    /// [`cache::clear`].
    pub async fn shutdown(&self) {
        let ids: Vec<u64> = self.streams().keys().copied().collect();
        for id in ids {
            self.close(id, false).await;
        }
        self.session.stop().await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sessions_never_listen_and_upload_is_off_unless_capped() {
        let mut config = EngineConfig::new(PathBuf::from("/tmp/x"));
        let opts = session_options(&config);
        assert!(opts.listen.is_none());
        assert!(opts.disable_upload);
        assert!(opts.disable_local_service_discovery);
        assert!(opts.dht.as_ref().is_some_and(|d| d.persistence.is_none()));
        assert!(opts.persistence.is_none());
        assert_eq!(opts.ratelimits.upload_bps, None);
        assert_eq!(opts.runtime_worker_threads, Some(BLOCKING_PERMITS));
        const { assert!(MAX_READERS + 8 <= BLOCKING_PERMITS, "piece writes keep permits") };
        config.upload_bps = Some(2048);
        let capped = session_options(&config);
        assert!(!capped.disable_upload);
        assert_eq!(capped.ratelimits.upload_bps.map(|b| b.get()), Some(2048));
    }
}
