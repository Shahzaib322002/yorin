//! Folder sync with the phones (plan §2.7) over `yorin-sync`: the user picks a folder (iCloud Drive, Dropbox,
//! OneDrive, Syncthing…), `Shiori Sync/` inside it holds one file per device. A pass runs at launch, every five
//! minutes, a few seconds after a file in the folder changes (a `notify` watcher), and after reading or watching
//! (`nudge`). iCloud placeholders (`.<name>.icloud`) are skipped and counted as pending.

use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Duration,
};

use notify::Watcher;
use serde::Serialize;
use specta::Type;
use tauri::{AppHandle, Emitter, Manager, Runtime, State};

use crate::{commands::AppError, manga::MangaState, prefs::Prefs};

pub const EVENT_SYNC: &str = "sync-changed";

#[derive(Debug, Clone, Default, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SyncDeviceInfo {
    /// Its install id (the file name in the folder).
    pub id: String,
    pub name: String,
    pub model: String,
    pub app: String,
    pub written_at: f64,
    pub library_count: u32,
}

#[derive(Debug, Clone, Default, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SyncStatus {
    pub enabled: bool,
    pub folder: Option<String>,
    pub device_name: String,
    pub running: bool,
    pub last_sync: Option<f64>,
    pub last_error: Option<String>,
    /// iCloud files not downloaded yet.
    pub pending: u32,
    /// Files from newer app versions, skipped, with the reason.
    pub skipped: Vec<String>,
    pub devices: Vec<SyncDeviceInfo>,
    /// Changes taken from other devices in the last pass.
    pub received: u32,
}

#[derive(Default)]
pub struct SyncService {
    wake: tokio::sync::Notify,
    status: Mutex<SyncStatus>,
    watcher: Mutex<Option<notify::RecommendedWatcher>>,
}

fn service<R: Runtime>(app: &AppHandle<R>) -> Option<Arc<SyncService>> {
    app.try_state::<Arc<SyncService>>().map(|s| s.inner().clone())
}

/// Asks for a sync soon (after reading or watching), debounced by the loop.
pub fn nudge<R: Runtime>(app: &AppHandle<R>) {
    if let Some(s) = service(app) {
        s.wake.notify_one();
    }
}

/// The folder or the switch changed: watch the new folder and sync now.
pub fn restart<R: Runtime>(app: &AppHandle<R>) {
    watch(app);
    nudge(app);
}

fn sync_dir(prefs: &Prefs) -> Option<PathBuf> {
    let p = prefs.get().sync;
    (p.enabled).then_some(p.folder).flatten().map(PathBuf::from)
}

fn watch<R: Runtime>(app: &AppHandle<R>) {
    let (Some(s), Some(prefs)) = (service(app), app.try_state::<Arc<Prefs>>()) else {
        return;
    };
    let mut slot = s.watcher.lock().unwrap_or_else(|e| e.into_inner());
    *slot = None;
    let Some(folder) = sync_dir(&prefs) else { return };
    let dir = folder.join(yorin_sync::DIRECTORY_NAME);
    let _ = std::fs::create_dir_all(&dir);
    let handle = app.clone();
    let watcher = notify::recommended_watcher(move |event: notify::Result<notify::Event>| {
        let Ok(event) = event else { return };
        // Our own temp files and writes come back as events too; the pass after them finds nothing new.
        if event.kind.is_access() {
            return;
        }
        nudge(&handle);
    });
    if let Ok(mut w) = watcher {
        if w.watch(&dir, notify::RecursiveMode::Recursive).is_ok() {
            *slot = Some(w);
        }
    }
}

pub fn start<R: Runtime>(app: AppHandle<R>) {
    let s = Arc::new(SyncService::default());
    app.manage(s.clone());
    watch(&app);
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(Duration::from_secs(5)).await;
        loop {
            let _ = run_once(&app).await;
            // Every five minutes, or a few seconds after a nudge (more nudges in that window fold into one pass).
            if tokio::time::timeout(Duration::from_secs(300), s.wake.notified())
                .await
                .is_ok()
            {
                tokio::time::sleep(Duration::from_secs(4)).await;
            }
        }
    });
}

fn device(prefs: &Prefs, version: String) -> yorin_sync::Device {
    let p = prefs.get().sync;
    yorin_sync::Device {
        install_id: p.install_id,
        name: p.device_name,
        brand: "Yorin".into(),
        model: match std::env::consts::OS {
            "macos" => "Mac".into(),
            "windows" => "Windows".into(),
            other => other.to_string(),
        },
        app_version: version,
    }
}

async fn run_once<R: Runtime>(app: &AppHandle<R>) -> Result<SyncStatus, AppError> {
    let (Some(s), Some(prefs), Some(manga)) = (
        service(app),
        app.try_state::<Arc<Prefs>>().map(|p| p.inner().clone()),
        app.try_state::<Arc<MangaState>>().map(|m| m.inner().clone()),
    ) else {
        return Ok(SyncStatus::default());
    };
    let Some(folder) = sync_dir(&prefs) else {
        let status = status_from(&prefs, &s);
        let _ = app.emit(EVENT_SYNC, ());
        return Ok(status);
    };
    {
        let mut st = s.status.lock().unwrap_or_else(|e| e.into_inner());
        if st.running {
            return Ok(st.clone());
        }
        st.running = true;
    }
    let _ = app.emit(EVENT_SYNC, ());
    let dev = device(&prefs, app.package_info().version.to_string());
    let db = manga.db.clone();
    let result = tauri::async_runtime::spawn_blocking(move || {
        let mut conn = db.lock().unwrap_or_else(|e| e.into_inner());
        yorin_sync::run(&mut conn, &folder, &dev, yorin_db::manga::now_ms())
    })
    .await
    .map_err(|e| AppError::Io(e.to_string()))?;
    {
        let mut st = s.status.lock().unwrap_or_else(|e| e.into_inner());
        st.running = false;
        if let Ok(report) = &result {
            st.pending = report.pending_placeholders;
            st.skipped = report.skipped_newer.clone();
            st.devices = report
                .devices_read
                .iter()
                .map(|d| SyncDeviceInfo {
                    id: d.id.clone(),
                    name: d.name.clone(),
                    model: d.model.clone(),
                    app: format!("{} {}", d.brand, d.app_version).trim().to_string(),
                    written_at: d.written_at as f64,
                    library_count: d.library_count,
                })
                .collect();
            st.received = u32::from(report.changed_local);
        }
    }
    match result {
        Ok(report) => {
            let error = report.errors.first().cloned();
            let _ = prefs.update(|p| {
                p.sync.last_sync = yorin_db::manga::now_ms() as f64;
                p.sync.last_error = error;
            });
            if report.changed_local {
                let _ = app.emit(crate::manga::commands::EVENT_LIBRARY_CHANGED, ());
                let _ = app.emit(crate::media::commands::EVENT_MEDIA_CHANGED, ());
            }
        }
        Err(e) => {
            let _ = prefs.update(|p| p.sync.last_error = Some(e.to_string()));
        }
    }
    let _ = app.emit(EVENT_SYNC, ());
    Ok(status_from(&prefs, &s))
}

fn status_from(prefs: &Prefs, s: &SyncService) -> SyncStatus {
    let p = prefs.get().sync;
    let mut st = s.status.lock().unwrap_or_else(|e| e.into_inner()).clone();
    st.enabled = p.enabled;
    st.folder = p.folder;
    st.device_name = p.device_name;
    st.last_sync = (p.last_sync > 0.0).then_some(p.last_sync);
    st.last_error = p.last_error;
    st
}

#[tauri::command]
#[specta::specta]
pub async fn sync_status(prefs: State<'_, Arc<Prefs>>, s: State<'_, Arc<SyncService>>) -> Result<SyncStatus, AppError> {
    Ok(status_from(&prefs, &s))
}

#[tauri::command]
#[specta::specta]
pub async fn sync_now<R: Runtime>(app: AppHandle<R>) -> Result<SyncStatus, AppError> {
    run_once(&app).await
}

/// "Forget this device" (Settings › Sync & Backup, after the user confirms): removes another device's files from the
/// sync folder. Never this device's own files. Returns the fresh status.
#[tauri::command]
#[specta::specta]
pub async fn sync_forget_device<R: Runtime>(
    app: AppHandle<R>,
    prefs: State<'_, Arc<Prefs>>,
    s: State<'_, Arc<SyncService>>,
    install_id: String,
) -> Result<SyncStatus, AppError> {
    let p = prefs.get().sync;
    let folder = p
        .folder
        .clone()
        .ok_or_else(|| AppError::NotFound("sync folder".into()))?;
    let own = p.install_id.clone();
    let id = install_id.clone();
    tauri::async_runtime::spawn_blocking(move || yorin_sync::forget_device(std::path::Path::new(&folder), &id, &own))
        .await
        .map_err(|e| AppError::Io(e.to_string()))?
        .map_err(|e| AppError::Io(e.to_string()))?;
    s.status
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .devices
        .retain(|d| d.id != install_id);
    let _ = app.emit(EVENT_SYNC, ());
    Ok(status_from(&prefs, &s))
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ContinueHint {
    pub target_id: u32,
    pub name: String,
    /// "Continue from page 23 · iPhone" / "Continue at 12:31 · iPad".
    pub label: String,
    pub position: f64,
    pub device_name: String,
    pub updated_at: f64,
}

/// Device attribution for a title: the position another device left ("Continue at 12:31 · iPhone").
/// `kind` is `manga` or `media`.
#[tauri::command]
#[specta::specta]
pub async fn sync_hint(
    manga: State<'_, Arc<MangaState>>,
    prefs: State<'_, Arc<Prefs>>,
    kind: String,
    id: u32,
) -> Result<Option<ContinueHint>, AppError> {
    let own = prefs.get().sync.install_id;
    let conn = manga.conn();
    let hint = if kind == "manga" {
        yorin_sync::manga_position_hint(&conn, id as i64, &own)
    } else {
        yorin_sync::media_position_hint(&conn, id as i64, &own)
    }
    .map_err(|e| AppError::Db(e.to_string()))?;
    Ok(hint.map(|h| ContinueHint {
        target_id: h.chapter_or_episode_id as u32,
        name: h.name,
        label: h.label,
        position: h.position as f64,
        device_name: h.device_name,
        updated_at: h.updated_at_ms as f64,
    }))
}
