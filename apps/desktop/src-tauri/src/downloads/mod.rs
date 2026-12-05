//! Downloads in the app (plan §2.9): the persistent queue (`desktop_download`), the scheduler, chapters → CBZ
//! through the source, episodes and movies through `yorin-downloads` (HLS segment downloader or a resumable single
//! file, subtitles alongside), and the local copies the reader and the player prefer. Commands in `commands.rs`.

pub mod auto;
pub mod commands;

use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use serde::{Deserialize, Serialize};
use tauri::{AppHandle, Emitter, Manager, Runtime};
use yorin_db::{downloads as ddb, manga as mdb, media as medb};
use yorin_downloads::{
    cbz, files, hls,
    layout::{self, SIDECAR},
    queue::{self, Phase},
    storage, Body, BoxFuture, Cancel, DlError, Fetch, Fetched, Progress,
};
use yorin_net::{Net, Request};

use crate::{
    commands::AppError,
    manga::{Db, MangaState},
    media::MediaState,
    prefs::Prefs,
};

pub const EVENT_CHANGED: &str = "downloads-changed";
pub const EVENT_PROGRESS: &str = "downloads-progress";

/// Segments fetched at once inside one HLS item.
const SEGMENTS_AT_ONCE: usize = 4;
/// iOS saves up to 12 external subtitles.
const MAX_SUBTITLES: usize = 12;

#[derive(Debug, Clone, Serialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct ProgressEvent {
    pub id: u32,
    pub state: String,
    pub progress: f64,
    pub bytes: f64,
    pub total_bytes: Option<f64>,
}

/// What a finished media download says about itself (`yorin.json`), enough to play it without the database.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Sidecar {
    pub version: u32,
    pub kind: String,
    pub title: String,
    pub label: Option<String>,
    pub source_id: i64,
    pub media_url: String,
    pub episode_url: String,
    /// `index.m3u8` or `video.<ext>`.
    pub entry: String,
    pub height: Option<i64>,
    pub provider: String,
    pub stream_label: Option<String>,
    pub subtitles: Vec<SidecarSubtitle>,
    pub saved_at: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct SidecarSubtitle {
    pub file: String,
    pub label: String,
    pub lang: Option<String>,
    pub is_default: bool,
}

/// How an unfinished episode download was planned, so a restart continues the same files.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct PlanState {
    url: String,
    headers: Vec<(String, String)>,
    /// `hls` or `file`.
    kind: String,
    entry: String,
    provider: String,
    stream_label: Option<String>,
    height: Option<i64>,
    files: Vec<files::PlanFile>,
    subtitles: Vec<SidecarSubtitle>,
    /// HLS playlists to write (only right after planning; small, so not kept in `plan.json`).
    #[serde(skip)]
    playlists: Vec<(String, String)>,
}

/// The app's downloads, for code paths without an `AppHandle` (the reader and the player look for local copies).
pub static SHARED: std::sync::OnceLock<Arc<Downloads>> = std::sync::OnceLock::new();

pub fn shared() -> Option<&'static Arc<Downloads>> {
    SHARED.get()
}

pub struct Downloads {
    pub db: Db,
    pub prefs: Arc<Prefs>,
    pub data_dir: PathBuf,
    /// The items with a live task; a task's slot is released when it ends, however it ends.
    slots: queue::Slots,
    wake: tokio::sync::Notify,
    last_emit: Mutex<HashMap<i64, Instant>>,
}

impl Downloads {
    pub fn new(db: Db, prefs: Arc<Prefs>, data_dir: PathBuf) -> Self {
        {
            // Rows left running by the last run (killed, crashed, quit mid-download) go back to the queue.
            let conn = db.lock().unwrap_or_else(|e| e.into_inner());
            let _ = ddb::requeue_interrupted(&conn);
        }
        Self {
            db,
            prefs,
            data_dir,
            slots: queue::Slots::default(),
            wake: tokio::sync::Notify::new(),
            last_emit: Mutex::new(HashMap::new()),
        }
    }

    pub fn conn(&self) -> std::sync::MutexGuard<'_, yorin_db::rusqlite::Connection> {
        self.db.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// The downloads folder.
    pub fn root(&self) -> PathBuf {
        self.prefs
            .get()
            .downloads
            .folder
            .map(PathBuf::from)
            .unwrap_or_else(|| self.data_dir.join("downloads"))
    }

    pub fn wake(&self) {
        self.wake.notify_one();
    }

    /// The finished CBZ of a chapter, if any.
    pub fn local_chapter(&self, chapter_id: i64) -> Option<PathBuf> {
        let d = ddb::by_target(&self.conn(), "chapter", chapter_id).ok()??;
        let path = self.root().join(d.path?);
        (d.state == "done" && path.is_file()).then_some(path)
    }

    /// The finished copy of an episode: its folder and sidecar.
    pub fn local_episode(&self, episode_id: i64) -> Option<(PathBuf, Sidecar)> {
        let d = ddb::by_target(&self.conn(), "episode", episode_id).ok()??;
        if d.state != "done" {
            return None;
        }
        let dir = self.root().join(d.path?);
        let sidecar: Sidecar = serde_json::from_slice(&std::fs::read(dir.join(SIDECAR)).ok()?).ok()?;
        dir.join(&sidecar.entry).is_file().then_some((dir, sidecar))
    }

    /// Cancels a running item (Pause / Cancel / Delete). Its task stops at once (it is raced against the flag) and
    /// then frees its slot.
    pub fn stop(&self, id: i64) {
        self.slots.cancel(id);
    }

    pub fn is_running(&self, id: i64) -> bool {
        self.slots.contains(id)
    }

    /// Deletes an item's files and row.
    pub fn delete(&self, id: i64) -> Result<(), AppError> {
        self.stop(id);
        let row = ddb::get(&self.conn(), id)?;
        if let Some(d) = row {
            let root = self.root();
            if let Some(p) = &d.path {
                let path = root.join(p);
                if d.kind == "chapter" {
                    let _ = std::fs::remove_dir_all(cbz::staging_dir(&path));
                }
                let _ = storage::remove(&path, &root);
            }
            ddb::remove(&self.conn(), id)?;
        }
        Ok(())
    }

    fn emit_progress<R: Runtime>(&self, app: &AppHandle<R>, id: i64, state: &str, p: Progress) {
        let now = Instant::now();
        {
            let mut last = self.last_emit.lock().unwrap_or_else(|e| e.into_inner());
            if last
                .get(&id)
                .is_some_and(|t| now.duration_since(*t) < Duration::from_millis(250))
            {
                return;
            }
            last.insert(id, now);
        }
        let fraction = p.fraction();
        let _ = ddb::set_progress(&self.conn(), id, fraction, p.bytes as i64, p.total.map(|t| t as i64));
        let _ = app.emit(
            EVENT_PROGRESS,
            ProgressEvent {
                id: id as u32,
                state: state.into(),
                progress: fraction,
                bytes: p.bytes as f64,
                total_bytes: p.total.map(|t| t as f64),
            },
        );
    }

    /// Bytes used by finished and partial downloads.
    pub fn used_bytes(&self) -> u64 {
        storage::size_of(&self.root())
    }

    /// Applies the storage limit: removes watched/read downloads, oldest first. Returns whether there is room.
    fn make_room(&self) -> bool {
        let limit = self.prefs.get().downloads.limit_gb as u64 * 1_000_000_000;
        if limit == 0 {
            return true;
        }
        let used = self.used_bytes();
        if used < limit {
            return true;
        }
        let rows = ddb::all(&self.conn()).unwrap_or_default();
        let finished: Vec<storage::Finished> = rows
            .iter()
            .filter(|d| d.state == "done")
            .map(|d| storage::Finished {
                id: d.id,
                bytes: d.bytes.max(0) as u64,
                consumed: ddb::consumed(&self.conn(), d).unwrap_or(false),
                finished_at: d.finished_at.unwrap_or(0),
            })
            .collect();
        for id in storage::to_free(&finished, used, limit) {
            let _ = self.delete(id);
        }
        self.used_bytes() < limit
    }
}

/// The scheduler: starts queued items within the limits whenever something changes, and checks every few seconds.
pub fn start<R: Runtime>(app: AppHandle<R>, dl: Arc<Downloads>) {
    tauri::async_runtime::spawn(async move {
        loop {
            schedule(&app, &dl);
            let _ = tokio::time::timeout(Duration::from_secs(5), dl.wake.notified()).await;
        }
    });
}

/// Why automatic downloads wait right now (on battery, metered), when they do and any are queued.
pub fn hold_reason(dl: &Downloads, rows: &[ddb::DownloadRow]) -> Option<&'static str> {
    if !rows.iter().any(|d| d.auto && d.state == "queued") {
        return None;
    }
    let a = dl.prefs.get().auto;
    crate::power::hold_reason(a.pause_on_battery, a.pause_on_metered)
}

/// Whether an automatic row waits for the gate (on battery / metered) instead of starting.
pub fn is_held(d: &ddb::DownloadRow, hold: bool) -> bool {
    hold && d.auto && d.state == "queued"
}

fn schedule<R: Runtime>(app: &AppHandle<R>, dl: &Arc<Downloads>) {
    let prefs = dl.prefs.get().downloads;
    let mut rows = ddb::all(&dl.conn()).unwrap_or_default();
    // A row stored as running without a live task (its task died, or a late step wrote over Pause all) would show
    // "Downloading" forever and never start again: put it back in the queue.
    let mut recovered = false;
    for d in &mut rows {
        if let Some(phase) = queue::recover(Phase::parse(&d.state), dl.is_running(d.id)) {
            // Conditional, so a task that just finished (and freed its slot) keeps its final state.
            if ddb::requeue_stale(&dl.conn(), d.id).unwrap_or(false) {
                d.state = phase.as_str().into();
                recovered = true;
            }
        }
    }
    if recovered {
        let _ = app.emit(EVENT_CHANGED, ());
    }
    let hold = hold_reason(dl, &rows).is_some();
    let items: Vec<queue::QueueItem> = rows
        .iter()
        .map(|d| queue::QueueItem {
            id: d.id,
            phase: if dl.is_running(d.id) {
                // Still stopping after a Pause counts too: the slot is free only once its task has ended.
                Phase::Downloading
            } else {
                Phase::parse(&d.state)
            },
            source: d.source.clone(),
            position: d.position,
            // Automatic downloads wait for power / an unmetered connection; the row stays queued.
            held: is_held(d, hold),
        })
        .collect();
    let limits = queue::Limits {
        at_once: prefs.at_once as usize,
        per_source: prefs.per_source as usize,
        paused_all: prefs.paused,
    };
    for id in queue::to_start(&items, limits) {
        if !dl.make_room() {
            let _ = ddb::set_state(&dl.conn(), id, "failed", Some("Storage limit reached"));
            let _ = app.emit(EVENT_CHANGED, ());
            continue;
        }
        let Some(slot) = dl.slots.claim(id) else {
            continue;
        };
        let _ = ddb::set_running(&dl.conn(), id, "preparing");
        let _ = app.emit(EVENT_CHANGED, ());
        let (app, dl) = (app.clone(), dl.clone());
        tauri::async_runtime::spawn(async move {
            let cancel = slot.cancel().clone();
            // Raced against the flag: Pause / Cancel stop an item even inside a source call that never checks it.
            let result = tokio::select! {
                r = run_item(&app, &dl, id, &cancel) => r,
                _ = cancel.cancelled() => Err(DlError::Cancelled.into()),
            };
            let result = match result {
                Err(_) if cancel.is_cancelled() => Err(DlError::Cancelled.into()),
                r => r,
            };
            finish_item(&app, &dl, id, result);
            // The slot goes after the final state is written (the stale-row check relies on that).
            drop(slot);
            dl.wake();
        });
    }
}

fn finish_item<R: Runtime>(
    app: &AppHandle<R>,
    dl: &Downloads,
    id: i64,
    result: Result<(u64, Option<String>), AppError>,
) {
    let Ok(Some(row)) = ddb::get(&dl.conn(), id) else {
        let _ = app.emit(EVENT_CHANGED, ());
        return;
    };
    let notify = dl.prefs.get().notifications.downloads;
    let title = if notify {
        let conn = dl.conn();
        let kind = if row.kind == "chapter" {
            Some("manga")
        } else {
            conn.query_row("SELECT kind FROM media WHERE _id = ?1", [row.owner_id], |r| {
                r.get::<_, i64>(0)
            })
            .ok()
            .filter(|k| *k == 0)
            .map(|_| "anime")
        };
        match kind {
            Some(k) => crate::tracking::titles::shown(app, &conn, &row.title, k),
            None => row.title.clone(),
        }
    } else {
        row.title.clone()
    };
    match result {
        Ok((bytes, quality)) => {
            let _ = ddb::finish(&dl.conn(), id, bytes as i64, quality.as_deref(), mdb::now_ms());
            // Automatic downloads finish quietly; failures still say so.
            if notify && !row.auto {
                crate::notify::background(
                    app,
                    "Download finished",
                    &format!("{title} · {}", row.label),
                    Some(crate::notify::Route::to("/downloads")),
                );
            }
        }
        // Paused or cancelled: the command already set the state (or removed the row).
        Err(AppError::Source(m)) if m == DlError::Cancelled.to_string() => {}
        Err(e) => {
            let message = e.to_string();
            let _ = ddb::set_state(&dl.conn(), id, "failed", Some(&message));
            if notify {
                crate::notify::background(
                    app,
                    "Download failed",
                    &format!("{title} · {}: {message}", row.label),
                    Some(crate::notify::Route::to("/downloads")),
                );
            }
        }
    }
    let _ = app.emit(EVENT_CHANGED, ());
}

impl From<DlError> for AppError {
    fn from(e: DlError) -> Self {
        match e {
            DlError::Io(m) => AppError::Io(m),
            DlError::Network(m) => AppError::Network(m),
            other => AppError::Source(other.to_string()),
        }
    }
}

async fn run_item<R: Runtime>(
    app: &AppHandle<R>,
    dl: &Arc<Downloads>,
    id: i64,
    cancel: &Cancel,
) -> Result<(u64, Option<String>), AppError> {
    let row = ddb::get(&dl.conn(), id)?.ok_or_else(|| AppError::NotFound("download".into()))?;
    match row.kind.as_str() {
        "chapter" => {
            let manga = app.state::<Arc<MangaState>>().inner().clone();
            run_chapter(app, dl, &manga, &row, cancel).await
        }
        _ => {
            let media = app.state::<Arc<MediaState>>().inner().clone();
            run_episode(app, dl, &media, &row, cancel).await
        }
    }
}

// MARK: chapters

fn status_text(status: i32) -> Option<String> {
    Some(
        match status {
            1 => "Ongoing",
            2 => "Completed",
            3 => "Licensed",
            4 => "Publishing finished",
            5 => "Cancelled",
            6 => "On hiatus",
            _ => return None,
        }
        .into(),
    )
}

async fn run_chapter<R: Runtime>(
    app: &AppHandle<R>,
    dl: &Downloads,
    state: &Arc<MangaState>,
    row: &ddb::DownloadRow,
    cancel: &Cancel,
) -> Result<(u64, Option<String>), AppError> {
    let (manga, chapter) = {
        let conn = state.conn();
        let c = mdb::chapter(&conn, row.target_id)?.ok_or_else(|| AppError::NotFound("chapter".into()))?;
        let m = mdb::manga(&conn, c.manga_id as i64)?.ok_or_else(|| AppError::NotFound("manga".into()))?;
        (m, c)
    };
    let source_id: i64 = manga.source_id.parse().unwrap_or(-1);
    // A Suwayomi server's source, or an installed extension's.
    let aidoku = state.aidoku.get(source_id);
    let (source_name, source_lang, extension) = match (state.suwayomi.lookup(source_id), &aidoku) {
        (Some((_, s)), _) => (s.name, s.lang, None),
        (None, Some(s)) => (s.name.clone(), s.lang.clone(), None),
        (None, None) => {
            let (ext, idx) = state.source(source_id)?;
            let info = ext.ext.sources[idx].info.clone();
            (info.name, info.lang, Some((ext, idx)))
        }
    };
    let rel = format!(
        "{}/{}/{}.cbz",
        layout::source_dir(&source_name, &source_lang),
        layout::title_dir(&manga.title),
        layout::chapter_name(&chapter.name, chapter.scanlator.as_deref(), &chapter.url)
    );
    ddb::set_path(&dl.conn(), row.id, &rel)?;
    let root = dl.root();
    let cbz_path = root.join(&rel);
    if cbz_path.is_file() {
        return Ok((std::fs::metadata(&cbz_path)?.len(), None));
    }
    let sc = yorin_js::models::SChapter {
        url: chapter.url.clone(),
        name: chapter.name.clone(),
        date_upload: chapter.date_upload,
        chapter_number: chapter.chapter_number,
        scanlator: chapter.scanlator.clone(),
    };
    let pages = match &extension {
        Some((ext, idx)) => retry(cancel, || async { Ok(ext.ext.page_list(*idx, &sc).await?) }).await?,
        None if aidoku.is_some() => retry(cancel, || crate::manga::aidoku::pages(state, source_id, &sc)).await?,
        None => retry(cancel, || crate::manga::suwayomi::pages(state, source_id, &chapter.url)).await?,
    };
    if pages.is_empty() {
        return Err(AppError::Source("The chapter has no pages".into()));
    }
    ddb::set_running(&dl.conn(), row.id, "downloading")?;
    let _ = app.emit(EVENT_CHANGED, ());
    let staging = cbz::staging_dir(&cbz_path);
    let total = pages.len() as u32;
    let mut bytes = 0u64;
    for (i, page) in pages.into_iter().enumerate() {
        cancel.check()?;
        if let Some(existing) = cbz::staged_page(&staging, i) {
            bytes += std::fs::metadata(existing).map(|m| m.len()).unwrap_or(0);
        } else {
            let data = retry(cancel, || {
                let page = page.clone();
                async move { crate::manga::protocol::source_page(state, source_id, page).await }
            })
            .await?;
            bytes += data.len() as u64;
            cbz::stage_page(&staging, i, &data)?;
        }
        let done = i as u32 + 1;
        dl.emit_progress(
            app,
            row.id,
            "downloading",
            Progress {
                bytes,
                total: Some(bytes / done as u64 * total as u64),
                files_done: done,
                files_total: total,
            },
        );
    }
    let comic = cbz::ComicInfo {
        title: chapter.name.clone(),
        series: manga.title.clone(),
        number: Some(chapter.chapter_number),
        web: None,
        summary: manga.description.clone(),
        writer: manga.author.clone(),
        penciller: manga.artist.clone(),
        translator: chapter.scanlator.clone(),
        genre: manga.genre.clone(),
        status: status_text(manga.status),
        source: Some(source_name.clone()),
    };
    let size = tokio::task::spawn_blocking(move || cbz::pack(&staging, &cbz_path, &comic))
        .await
        .map_err(|e| AppError::Io(e.to_string()))??;
    Ok((size, None))
}

/// Retries a transient failure (network, timeout) three times with a short backoff.
async fn retry<T, F, Fut>(cancel: &Cancel, mut f: F) -> Result<T, AppError>
where
    F: FnMut() -> Fut,
    Fut: std::future::Future<Output = Result<T, AppError>>,
{
    let mut attempt = 0;
    loop {
        cancel.check()?;
        match f().await {
            Ok(v) => return Ok(v),
            Err(e @ (AppError::Network(_) | AppError::Timeout(_))) if attempt < 3 => {
                let _ = e;
                attempt += 1;
                tokio::time::sleep(Duration::from_millis(800 * attempt)).await;
            }
            Err(e) => return Err(e),
        }
    }
}

// MARK: episodes

/// The guarded client as the engine's transport: the stream's headers, `Range`, no size cap.
pub struct NetFetch(pub Arc<Net>);

struct NetBody(yorin_net::Streaming);

impl Body for NetBody {
    fn chunk(&mut self) -> BoxFuture<'_, Result<Option<bytes::Bytes>, DlError>> {
        Box::pin(async move { self.0.chunk().await.map_err(|e| DlError::Network(e.to_string())) })
    }
}

impl Fetch for NetFetch {
    fn open<'a>(
        &'a self,
        url: &'a str,
        headers: &'a [(String, String)],
        range: Option<(u64, Option<u64>)>,
    ) -> BoxFuture<'a, Result<Fetched, DlError>> {
        Box::pin(async move {
            let mut req = Request::get(url);
            req.headers = headers.to_vec();
            req.timeout = Some(Duration::from_secs(20));
            if let Some((start, end)) = range {
                let value = match end {
                    Some(e) => format!("bytes={start}-{e}"),
                    None => format!("bytes={start}-"),
                };
                req.headers.push(("Range".into(), value));
            }
            let r = self.0.open(req).await.map_err(|e| match e {
                yorin_net::NetError::Status { status, .. } => DlError::Status(status),
                yorin_net::NetError::Blocked(m) | yorin_net::NetError::InvalidUrl(m) => DlError::Invalid(m),
                other => DlError::Network(other.to_string()),
            })?;
            let total = r
                .header("content-range")
                .and_then(|v| v.rsplit('/').next())
                .and_then(|t| t.trim().parse().ok());
            Ok(Fetched {
                status: r.status,
                url: r.url.clone(),
                content_length: r.header("content-length").and_then(|v| v.parse().ok()),
                total,
                content_type: r.header("content-type").map(str::to_string),
                body: Box::new(NetBody(r)),
            })
        })
    }
}

fn quality_height(q: &str) -> Option<i32> {
    match q {
        "best" => None,
        other => other.trim_end_matches('p').parse().ok(),
    }
}

fn subtitle_ext(s: &yorin_media_core::SubtitleRef) -> String {
    if let Some(f) = s.format.as_deref().filter(|f| ["vtt", "srt", "ass", "ssa"].contains(f)) {
        return f.into();
    }
    let path = url::Url::parse(&s.url)
        .map(|u| u.path().to_lowercase())
        .unwrap_or_default();
    for ext in ["vtt", "srt", "ass", "ssa"] {
        if path.ends_with(&format!(".{ext}")) {
            return ext.into();
        }
    }
    "srt".into()
}

/// Tries the candidates in order until one can be planned (HLS playlist loads / a file answers a range).
async fn plan_episode(
    fetch: &NetFetch,
    media: &MediaState,
    episode_id: i64,
    height: Option<i32>,
    save_subtitles: bool,
) -> Result<PlanState, AppError> {
    let (candidates, torrents) = crate::media::commands::download_streams(media, episode_id, height).await?;
    let mut last_error = None;
    for r in candidates {
        // A TorBox stream's HTTPS link is fetched now; anything else without a web URL can't be downloaded.
        let url = match crate::media::commands::download_url(media, episode_id, &r).await {
            Ok(Some(url)) => url,
            Ok(None) => continue,
            Err(e) => {
                last_error = Some(e.to_string());
                continue;
            }
        };
        let mut stream = r.stream.clone();
        stream.url = url;
        let s = &stream;
        let headers: Vec<(String, String)> = s.headers.iter().map(|(k, v)| (k.clone(), v.clone())).collect();
        let mut kind = s.container;
        if kind == yorin_media_core::StreamContainer::Unknown {
            // Sniff: an HLS playlist starts with #EXTM3U.
            match fetch.open(&s.url, &headers, Some((0, Some(1023)))).await {
                Ok(f) if f.status < 300 => {
                    let head = f.bytes(64 * 1024).await.unwrap_or_default();
                    kind = if String::from_utf8_lossy(&head).trim_start().starts_with("#EXTM3U") {
                        yorin_media_core::StreamContainer::Hls
                    } else {
                        yorin_media_core::StreamContainer::Mp4
                    };
                }
                Ok(f) => {
                    last_error = Some(DlError::Status(f.status).to_string());
                    continue;
                }
                Err(e) => {
                    last_error = Some(e.to_string());
                    continue;
                }
            }
        }
        let mut subtitles = vec![];
        let mut sub_files = vec![];
        if save_subtitles {
            let mut refs = s.subtitles.clone();
            refs.extend(crate::media::commands::download_subtitles(media, episode_id, &r).await);
            for (i, sub) in refs.iter().take(MAX_SUBTITLES).enumerate() {
                let file = format!("subs/{i}.{}", subtitle_ext(sub));
                sub_files.push(files::PlanFile {
                    url: sub.url.clone(),
                    path: file.clone(),
                    range: None,
                    optional: true,
                });
                subtitles.push(SidecarSubtitle {
                    file,
                    label: sub.label.clone(),
                    lang: sub.lang.clone(),
                    is_default: sub.is_default.unwrap_or(false),
                });
            }
        }
        let base = PlanState {
            url: s.url.clone(),
            headers: headers.clone(),
            kind: String::new(),
            entry: String::new(),
            provider: r.provider_name.clone(),
            stream_label: s.label.clone().or(s.quality.clone()),
            height: None,
            files: sub_files,
            subtitles,
            playlists: vec![],
        };
        if kind == yorin_media_core::StreamContainer::Hls {
            match hls::plan(fetch, &s.url, &headers, height.map(i64::from)).await {
                Ok(plan) => {
                    let mut files = plan.files.clone();
                    files.extend(base.files.clone());
                    return Ok(PlanState {
                        kind: "hls".into(),
                        entry: hls::ENTRY.into(),
                        height: plan.height,
                        files,
                        playlists: plan.playlists,
                        ..base
                    });
                }
                Err(e) => last_error = Some(e.to_string()),
            }
        } else {
            match fetch.open(&s.url, &headers, Some((0, Some(0)))).await {
                Ok(f) if f.status < 300 => {
                    let ext = if kind == yorin_media_core::StreamContainer::Mkv {
                        "mkv"
                    } else {
                        "mp4"
                    };
                    return Ok(PlanState {
                        kind: "file".into(),
                        entry: format!("video.{ext}"),
                        height: s
                            .quality
                            .as_deref()
                            .and_then(|q| yorin_media_core::ranker::quality_height(Some(q)))
                            .map(i64::from),
                        ..base
                    });
                }
                Ok(f) => last_error = Some(DlError::Status(f.status).to_string()),
                Err(e) => last_error = Some(e.to_string()),
            }
        }
    }
    Err(AppError::NotFound(no_download_reason(last_error, torrents)))
}

/// Why nothing could be downloaded, in words the episode row and the movie page show.
fn no_download_reason(last_error: Option<String>, torrents: u32) -> String {
    match (last_error, torrents) {
        (Some(e), _) => format!("No stream could be downloaded ({e}). Choose another source."),
        (None, 0) => "No source has a stream to download. Choose a source or add one in Sources.".into(),
        (None, n) => format!(
            "Only torrent streams were found ({n}), and torrents can't be downloaded. Choose a web or TorBox stream."
        ),
    }
}

async fn run_episode<R: Runtime>(
    app: &AppHandle<R>,
    dl: &Downloads,
    media: &Arc<MediaState>,
    row: &ddb::DownloadRow,
    cancel: &Cancel,
) -> Result<(u64, Option<String>), AppError> {
    let (m, e) = {
        let conn = media.conn();
        let e = medb::episode(&conn, row.target_id)?.ok_or_else(|| AppError::NotFound("episode".into()))?;
        let m = medb::media(&conn, e.media_id as i64)?.ok_or_else(|| AppError::NotFound("media".into()))?;
        (m, e)
    };
    let kind = match m.kind {
        medb::MediaKind::Anime => "anime",
        medb::MediaKind::Tv => "tv",
        medb::MediaKind::Movie => "movie",
    }
    .to_string();
    let label = (m.kind != medb::MediaKind::Movie).then(|| medb::episode_label(e.season, e.number, &e.name));
    let rel = format!(
        "{}/{}/{}",
        layout::media_kind_dir(&kind),
        layout::title_dir(&m.title),
        layout::valid_filename(label.as_deref().unwrap_or("Movie"), layout::MAX_FILE_NAME_BYTES)
    );
    ddb::set_path(&dl.conn(), row.id, &rel)?;
    let dir = dl.root().join(&rel);
    if let Ok(bytes) = std::fs::read(dir.join(SIDECAR)) {
        if let Ok(s) = serde_json::from_slice::<Sidecar>(&bytes) {
            if dir.join(&s.entry).is_file() {
                return Ok((storage::size_of(&dir), s.height.map(|h| format!("{h}p"))));
            }
        }
    }
    tokio::fs::create_dir_all(&dir).await?;
    let prefs = dl.prefs.get().downloads;
    let fetch = NetFetch(media.net.clone());
    let plan_path = dir.join("plan.json");
    let mut fresh = false;
    let mut plan: PlanState = match tokio::fs::read(&plan_path)
        .await
        .ok()
        .and_then(|b| serde_json::from_slice(&b).ok())
    {
        Some(p) => p,
        None => {
            fresh = true;
            new_plan(&fetch, media, row.target_id, &prefs, &dir, &plan_path).await?
        }
    };
    ddb::set_running(&dl.conn(), row.id, "downloading")?;
    let _ = app.emit(EVENT_CHANGED, ());
    let report = |p: Progress| dl.emit_progress(app, row.id, "downloading", p);
    let mut attempt = 0;
    loop {
        cancel.check()?;
        let result = match plan.kind.as_str() {
            "hls" => files::download_all(
                &fetch,
                &dir,
                &plan.files,
                &plan.headers,
                SEGMENTS_AT_ONCE,
                cancel,
                &report,
            )
            .await
            .map(|_| ()),
            _ => {
                let dest = dir.join(&plan.entry);
                let on_bytes = |done: u64, total: Option<u64>| {
                    report(Progress {
                        bytes: done,
                        total,
                        files_done: 0,
                        files_total: 0,
                    })
                };
                let main = files::download_file(&fetch, &plan.url, &plan.headers, &dest, cancel, &on_bytes).await;
                match main {
                    Ok(_) => files::download_all(&fetch, &dir, &plan.files, &plan.headers, 2, cancel, &|_| {})
                        .await
                        .map(|_| ()),
                    Err(e) => Err(e),
                }
            }
        };
        match result {
            Ok(()) => break,
            // Expired stream URLs (a resumed download, tokens that aged out): resolve again once, keep what's saved.
            Err(e) if e.is_expired() && attempt == 0 && !fresh => {
                attempt += 1;
                plan = new_plan(&fetch, media, row.target_id, &prefs, &dir, &plan_path).await?;
            }
            Err(e) => return Err(e.into()),
        }
    }
    // Subtitles that failed are left out of the sidecar.
    let subtitles = plan
        .subtitles
        .iter()
        .filter(|s| dir.join(&s.file).is_file())
        .cloned()
        .collect();
    let sidecar = Sidecar {
        version: 1,
        kind,
        title: m.title.clone(),
        label,
        source_id: m.source_id,
        media_url: m.url.clone(),
        episode_url: e.url.clone(),
        entry: plan.entry.clone(),
        height: plan.height,
        provider: plan.provider.clone(),
        stream_label: plan.stream_label.clone(),
        subtitles,
        saved_at: mdb::now_ms(),
    };
    let json = serde_json::to_vec_pretty(&sidecar).map_err(|e| AppError::Io(e.to_string()))?;
    tokio::fs::write(dir.join(SIDECAR), json).await?;
    let _ = tokio::fs::remove_file(&plan_path).await;
    Ok((storage::size_of(&dir), plan.height.map(|h| format!("{h}p"))))
}

async fn new_plan(
    fetch: &NetFetch,
    media: &MediaState,
    episode_id: i64,
    prefs: &crate::prefs::DownloadPrefs,
    dir: &Path,
    plan_path: &Path,
) -> Result<PlanState, AppError> {
    let plan = plan_episode(
        fetch,
        media,
        episode_id,
        quality_height(&prefs.quality),
        prefs.save_subtitles,
    )
    .await?;
    for (path, text) in &plan.playlists {
        let dest = dir.join(path);
        if let Some(parent) = dest.parent() {
            tokio::fs::create_dir_all(parent).await?;
        }
        tokio::fs::write(dest, text).await?;
    }
    let json = serde_json::to_vec(&plan).map_err(|e| AppError::Io(e.to_string()))?;
    tokio::fs::write(plan_path, json).await?;
    Ok(plan)
}

/// "Delete after reading": a chapter just marked read loses its download.
pub fn chapter_finished<R: Runtime>(app: &AppHandle<R>, chapter_id: i64) {
    consumed(app, "chapter", chapter_id, |p| p.delete_after_reading);
}

/// "Delete after watching" (iOS): an episode that reached the watched mark loses its download once the player
/// closes or moves on.
pub fn episode_finished<R: Runtime>(app: &AppHandle<R>, episode_id: i64) {
    auto::nudge(app);
    consumed(app, "episode", episode_id, |p| p.delete_after_watching);
}

fn consumed<R: Runtime>(
    app: &AppHandle<R>,
    kind: &str,
    target: i64,
    wanted: impl Fn(&crate::prefs::DownloadPrefs) -> bool,
) {
    let Some(dl) = app.try_state::<Arc<Downloads>>() else {
        return;
    };
    if !wanted(&dl.prefs.get().downloads) {
        return;
    }
    let row = ddb::by_target(&dl.conn(), kind, target).ok().flatten();
    if let Some(d) = row.filter(|d| d.state == "done") {
        let _ = dl.delete(d.id);
        let _ = app.emit(EVENT_CHANGED, ());
    }
}

#[cfg(test)]
mod tests {
    use super::no_download_reason;

    #[test]
    fn no_download_reason_says_why() {
        assert!(no_download_reason(None, 3).starts_with("Only torrent streams were found (3)"));
        assert!(no_download_reason(None, 0).starts_with("No source has a stream"));
        assert!(no_download_reason(Some("HTTP 403".into()), 2).contains("(HTTP 403)"));
    }
}
