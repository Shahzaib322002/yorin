//! Download commands: the queue, per-title states for chapter and episode rows, storage and caches, and the core
//! prefs the background jobs read.

use std::sync::Arc;

use serde::Serialize;
use specta::Type;
use tauri::{AppHandle, Emitter, Manager, Runtime, State};
use yorin_db::{downloads as ddb, manga as mdb, media as medb};
use yorin_downloads::storage;

use super::{Downloads, EVENT_CHANGED};
use crate::{
    commands::AppError,
    manga::{protocol::img_url, MangaState},
    prefs::{CorePrefs, Prefs},
};

type Dl<'a> = State<'a, Arc<Downloads>>;

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct DownloadItem {
    pub id: u32,
    /// `chapter` or `episode`.
    pub kind: String,
    /// `manga`, `anime`, `tv` or `movie` (the accent).
    pub mode: String,
    pub owner_id: u32,
    pub target_id: u32,
    pub title: String,
    pub label: String,
    pub state: String,
    pub progress: f64,
    pub bytes: f64,
    pub total_bytes: Option<f64>,
    pub error: Option<String>,
    pub quality: Option<String>,
    pub cover: Option<String>,
    pub created_at: f64,
    pub finished_at: Option<f64>,
    /// Queued by automatic downloads (waits on battery / metered connections).
    pub auto: bool,
    /// Why this queued item waits instead of starting ("on battery", "on a metered connection"), if it does.
    pub waiting: Option<String>,
}

fn mode_of(conn: &yorin_db::rusqlite::Connection, d: &ddb::DownloadRow) -> (String, Option<String>) {
    if d.kind == "chapter" {
        return (
            "manga".into(),
            Some(format!("{}cover/{}", MangaState::asset_base(), d.owner_id)),
        );
    }
    match medb::media(conn, d.owner_id) {
        Ok(Some(m)) => (
            match m.kind {
                medb::MediaKind::Anime => "anime",
                medb::MediaKind::Tv => "tv",
                medb::MediaKind::Movie => "movie",
            }
            .into(),
            img_url(m.thumbnail_url.as_deref()),
        ),
        _ => ("anime".into(), None),
    }
}

fn item(conn: &yorin_db::rusqlite::Connection, d: ddb::DownloadRow, hold: Option<&str>) -> DownloadItem {
    let (mode, cover) = mode_of(conn, &d);
    let waiting = hold.filter(|_| super::is_held(&d, true)).map(str::to_string);
    DownloadItem {
        id: d.id as u32,
        kind: d.kind,
        mode,
        owner_id: d.owner_id as u32,
        target_id: d.target_id as u32,
        title: d.title,
        label: d.label,
        state: d.state,
        progress: d.progress,
        bytes: d.bytes as f64,
        total_bytes: d.total_bytes.map(|b| b as f64),
        error: d.error,
        quality: d.quality,
        cover,
        created_at: d.created_at as f64,
        finished_at: d.finished_at.map(|f| f as f64),
        auto: d.auto,
        waiting,
    }
}

fn changed<R: Runtime>(app: &AppHandle<R>, dl: &Downloads) {
    dl.wake();
    let _ = app.emit(EVENT_CHANGED, ());
}

#[tauri::command]
#[specta::specta]
pub async fn downloads_list(dl: Dl<'_>) -> Result<Vec<DownloadItem>, AppError> {
    let rows = ddb::all(&dl.conn())?;
    let hold = super::hold_reason(&dl, &rows);
    let conn = dl.conn();
    Ok(rows.into_iter().map(|d| item(&conn, d, hold)).collect())
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct DownloadStatus {
    pub id: u32,
    pub target_id: u32,
    pub state: String,
    pub progress: f64,
    pub bytes: f64,
    pub error: Option<String>,
}

/// The download state of every chapter (`kind = chapter`, owner = manga) or episode (`episode`, owner = media)
/// of one title, for the rows' buttons.
#[tauri::command]
#[specta::specta]
pub async fn downloads_for(dl: Dl<'_>, kind: String, owner_id: u32) -> Result<Vec<DownloadStatus>, AppError> {
    Ok(ddb::by_owner(&dl.conn(), &kind, owner_id as i64)?
        .into_iter()
        .map(|d| DownloadStatus {
            id: d.id as u32,
            target_id: d.target_id as u32,
            state: d.state,
            progress: d.progress,
            bytes: d.bytes as f64,
            error: d.error,
        })
        .collect())
}

/// Queues chapters (`chapter`) or episodes/movies (`episode`) by id. Already finished ones are left alone.
#[tauri::command]
#[specta::specta]
pub async fn downloads_enqueue<R: Runtime>(
    app: AppHandle<R>,
    dl: Dl<'_>,
    kind: String,
    ids: Vec<u32>,
) -> Result<u32, AppError> {
    let ids: Vec<i64> = ids.into_iter().map(i64::from).collect();
    let queued = {
        let conn = dl.conn();
        let quality = dl.prefs.get().downloads.quality;
        enqueue_ids(&conn, &kind, &ids, &quality, false)?
    };
    changed(&app, &dl);
    Ok(queued)
}

/// Queues items by id (see [`downloads_enqueue`]). `auto` rows come from automatic downloads and are only ever
/// added, never put back in the queue; the user's own request makes an automatic row theirs.
pub(crate) fn enqueue_ids(
    conn: &yorin_db::rusqlite::Connection,
    kind: &str,
    ids: &[i64],
    quality: &str,
    auto: bool,
) -> Result<u32, AppError> {
    let now = mdb::now_ms();
    let mut queued = 0;
    {
        let quality = Some(quality.to_string());
        for &id in ids {
            if let Some(existing) = ddb::by_target(conn, if kind == "chapter" { "chapter" } else { "episode" }, id)? {
                if auto {
                    continue;
                }
                if existing.auto {
                    ddb::claim(conn, existing.id)?;
                }
            }
            let row = if kind == "chapter" {
                let Some(c) = mdb::chapter(conn, id)? else { continue };
                let Some(m) = mdb::manga(conn, c.manga_id as i64)? else {
                    continue;
                };
                if m.source_id == "0" {
                    // Local chapters are already on disk.
                    continue;
                }
                ddb::DownloadRow {
                    kind: kind.to_string(),
                    target_id: id,
                    owner_id: m.id as i64,
                    source: format!("manga:{}", m.source_id),
                    title: m.title,
                    label: c.name,
                    auto,
                    ..Default::default()
                }
            } else {
                let Some(e) = medb::episode(conn, id)? else { continue };
                let Some(m) = medb::media(conn, e.media_id as i64)? else {
                    continue;
                };
                ddb::DownloadRow {
                    kind: "episode".into(),
                    target_id: id,
                    owner_id: m.id,
                    source: format!("media:{}", m.source_id),
                    label: if m.kind == medb::MediaKind::Movie {
                        "Movie".into()
                    } else {
                        medb::episode_label(e.season, e.number, &e.name)
                    },
                    title: m.title,
                    quality: quality.clone(),
                    auto,
                    ..Default::default()
                }
            };
            ddb::enqueue(conn, &row, now)?;
            queued += 1;
        }
    }
    Ok(queued)
}

#[tauri::command]
#[specta::specta]
pub async fn downloads_pause<R: Runtime>(app: AppHandle<R>, dl: Dl<'_>, ids: Vec<u32>) -> Result<(), AppError> {
    for id in ids {
        let id = id as i64;
        // Bound first: an `if let` keeps its scrutinee's temporaries (the lock) for the whole block.
        let found = ddb::get(&dl.conn(), id)?;
        if let Some(d) = found {
            if d.state != "done" {
                ddb::set_state(&dl.conn(), id, "paused", None)?;
            }
        }
        dl.stop(id);
    }
    changed(&app, &dl);
    Ok(())
}

/// Resume (paused), retry (failed, or one shown as running with no task behind it), or "Download now" for an
/// automatic item waiting on battery / a metered connection (the user's request makes it theirs, so it no longer
/// waits). Resuming one item while all are paused resumes the queue (iOS).
#[tauri::command]
#[specta::specta]
pub async fn downloads_resume<R: Runtime>(app: AppHandle<R>, dl: Dl<'_>, ids: Vec<u32>) -> Result<(), AppError> {
    for id in ids {
        let found = ddb::get(&dl.conn(), id as i64)?;
        if let Some(d) = found {
            let stale = matches!(d.state.as_str(), "preparing" | "downloading") && !dl.is_running(d.id);
            if stale || matches!(d.state.as_str(), "paused" | "failed" | "queued") {
                ddb::set_state(&dl.conn(), d.id, "queued", None)?;
            }
            if d.auto && d.state != "done" {
                ddb::claim(&dl.conn(), d.id)?;
            }
        }
    }
    if dl.prefs.get().downloads.paused {
        dl.prefs.update(|p| p.downloads.paused = false)?;
    }
    changed(&app, &dl);
    Ok(())
}

/// Cancels unfinished items and deletes finished ones, files included.
#[tauri::command]
#[specta::specta]
pub async fn downloads_delete<R: Runtime>(app: AppHandle<R>, dl: Dl<'_>, ids: Vec<u32>) -> Result<(), AppError> {
    for id in ids {
        dl.delete(id as i64)?;
    }
    changed(&app, &dl);
    Ok(())
}

/// Every download of one title (`chapter` + manga id, or `episode` + media id).
#[tauri::command]
#[specta::specta]
pub async fn downloads_delete_title<R: Runtime>(
    app: AppHandle<R>,
    dl: Dl<'_>,
    kind: String,
    owner_id: u32,
) -> Result<(), AppError> {
    let rows = ddb::by_owner(&dl.conn(), &kind, owner_id as i64)?;
    for d in rows {
        dl.delete(d.id)?;
    }
    changed(&app, &dl);
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn downloads_pause_all<R: Runtime>(app: AppHandle<R>, dl: Dl<'_>, paused: bool) -> Result<(), AppError> {
    dl.prefs.update(|p| p.downloads.paused = paused)?;
    if paused {
        let running: Vec<i64> = ddb::all(&dl.conn())?
            .into_iter()
            .filter(|d| dl.is_running(d.id))
            .map(|d| d.id)
            .collect();
        for id in running {
            ddb::set_state(&dl.conn(), id, "queued", None)?;
            dl.stop(id);
        }
    }
    changed(&app, &dl);
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn downloads_reorder<R: Runtime>(app: AppHandle<R>, dl: Dl<'_>, ids: Vec<u32>) -> Result<(), AppError> {
    let ids: Vec<i64> = ids.into_iter().map(i64::from).collect();
    ddb::reorder(&dl.conn(), &ids)?;
    changed(&app, &dl);
    Ok(())
}

/// Shows a download (or the downloads folder) in Finder / Explorer.
#[tauri::command]
#[specta::specta]
pub async fn downloads_reveal<R: Runtime>(app: AppHandle<R>, dl: Dl<'_>, id: Option<u32>) -> Result<(), AppError> {
    use tauri_plugin_opener::OpenerExt;
    let root = dl.root();
    std::fs::create_dir_all(&root)?;
    let path = match id {
        Some(id) => ddb::get(&dl.conn(), id as i64)?
            .and_then(|d| d.path)
            .map(|p| root.join(p))
            .filter(|p| p.exists())
            .unwrap_or(root),
        None => root,
    };
    app.opener()
        .reveal_item_in_dir(&path)
        .map_err(|e| AppError::Io(e.to_string()))
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TitleUsage {
    pub kind: String,
    pub mode: String,
    pub owner_id: u32,
    pub title: String,
    pub bytes: f64,
    pub count: u32,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct StorageInfo {
    pub folder: String,
    pub used_bytes: f64,
    pub limit_bytes: f64,
    pub titles: Vec<TitleUsage>,
    pub cache_bytes: f64,
}

#[tauri::command]
#[specta::specta]
pub async fn downloads_storage<R: Runtime>(app: AppHandle<R>, dl: Dl<'_>) -> Result<StorageInfo, AppError> {
    let dl = dl.inner().clone();
    let cache = app.path().app_cache_dir().map_err(|e| AppError::Io(e.to_string()))?;
    tauri::async_runtime::spawn_blocking(move || {
        let rows = ddb::all(&dl.conn())?;
        let mut titles: Vec<TitleUsage> = vec![];
        for d in rows.iter().filter(|d| d.state == "done") {
            let (mode, _) = mode_of(&dl.conn(), d);
            match titles
                .iter_mut()
                .find(|t| t.kind == d.kind && t.owner_id == d.owner_id as u32)
            {
                Some(t) => {
                    t.bytes += d.bytes as f64;
                    t.count += 1;
                }
                None => titles.push(TitleUsage {
                    kind: d.kind.clone(),
                    mode,
                    owner_id: d.owner_id as u32,
                    title: d.title.clone(),
                    bytes: d.bytes as f64,
                    count: 1,
                }),
            }
        }
        titles.sort_by(|a, b| b.bytes.total_cmp(&a.bytes));
        Ok(StorageInfo {
            folder: dl.root().display().to_string(),
            used_bytes: dl.used_bytes() as f64,
            limit_bytes: dl.prefs.get().downloads.limit_gb as f64 * 1e9,
            titles,
            cache_bytes: storage::size_of(&cache) as f64,
        })
    })
    .await
    .map_err(|e| AppError::Io(e.to_string()))?
}

/// Empties the caches (covers, pages, icons, media images, Stremio and show info answers). Downloads stay.
#[tauri::command]
#[specta::specta]
pub async fn cache_clear<R: Runtime>(app: AppHandle<R>) -> Result<f64, AppError> {
    let cache = app.path().app_cache_dir().map_err(|e| AppError::Io(e.to_string()))?;
    tauri::async_runtime::spawn_blocking(move || {
        let before = storage::size_of(&cache);
        if let Ok(entries) = std::fs::read_dir(&cache) {
            for e in entries.flatten() {
                let p = e.path();
                let _ = if p.is_dir() {
                    std::fs::remove_dir_all(&p)
                } else {
                    std::fs::remove_file(&p)
                };
            }
        }
        Ok((before.saturating_sub(storage::size_of(&cache))) as f64)
    })
    .await
    .map_err(|e| AppError::Io(e.to_string()))?
}

/// Why automatic downloads wait right now ("on battery", "on a metered connection"), if any are waiting.
#[tauri::command]
#[specta::specta]
pub async fn downloads_hold(dl: Dl<'_>) -> Result<Option<String>, AppError> {
    let rows = ddb::all(&dl.conn())?;
    Ok(super::hold_reason(&dl, &rows).map(str::to_string))
}

#[tauri::command]
#[specta::specta]
pub fn core_prefs_get(prefs: State<'_, Arc<Prefs>>) -> CorePrefs {
    prefs.get()
}

/// Saves the prefs; the background jobs pick them up (the tray is shown or hidden at once).
#[tauri::command]
#[specta::specta]
pub fn core_prefs_set<R: Runtime>(
    app: AppHandle<R>,
    prefs: State<'_, Arc<Prefs>>,
    value: CorePrefs,
) -> Result<CorePrefs, AppError> {
    let old = prefs.get();
    let next = prefs.update(|p| {
        // Values the app owns are never taken from the webview.
        let keep_sync = (p.sync.install_id.clone(), p.sync.last_sync, p.sync.last_error.clone());
        let keep_backup = (p.backups.last_backup, p.backups.last_error.clone());
        let keep_check = p.notifications.last_check;
        *p = value;
        (p.sync.install_id, p.sync.last_sync, p.sync.last_error) = keep_sync;
        (p.backups.last_backup, p.backups.last_error) = keep_backup;
        p.notifications.last_check = keep_check;
    })?;
    if old.tray != next.tray {
        crate::tray::set_visible(&app, next.tray);
    }
    if let Some(dl) = app.try_state::<Arc<Downloads>>() {
        dl.wake();
    }
    if old.sync.folder != next.sync.folder || old.sync.enabled != next.sync.enabled {
        crate::sync::restart(&app);
    }
    if old.torrent != next.torrent {
        if let Some(t) = app.try_state::<Arc<crate::torrent::TorrentService>>() {
            let (t, old, new) = (t.inner().clone(), old.torrent.clone(), next.torrent.clone());
            tauri::async_runtime::spawn(async move { t.prefs_changed(&old, &new).await });
        }
    }
    if old.auto != next.auto {
        super::auto::nudge(&app);
    }
    let _ = app.emit("core-prefs-changed", ());
    Ok(next)
}
