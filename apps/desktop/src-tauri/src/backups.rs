//! Automatic backups (iOS `AutomaticBackups`, J2K `BackupCreatorJob`): every 6/12/24/168 hours (default 12) into
//! a folder (default `<app data>/backups`, or one the user picks, e.g. in iCloud Drive), keeping the newest N
//! (default 2) of our own `tachiyomi_<date>.tachibk` files. Checked at launch and every half hour.

use std::{path::PathBuf, sync::Arc, time::Duration};

use serde::Serialize;
use specta::Type;
use tauri::{AppHandle, Manager, Runtime, State};

use crate::{commands::AppError, manga::MangaState, prefs::Prefs};

/// iOS `Backup.fileName()`: `tachiyomi_yyyy-MM-dd_HH-mm.tachibk`, local time.
pub fn file_name(now: chrono::DateTime<chrono::Local>) -> String {
    format!("tachiyomi_{}.tachibk", now.format("%Y-%m-%d_%H-%M"))
}

/// Our backups beyond the newest `keep`, by name (names sort by date). Other files are left alone.
pub fn to_prune(names: &[String], keep: usize) -> Vec<String> {
    let mut ours: Vec<&String> = names
        .iter()
        .filter(|n| n.starts_with("tachiyomi_") && n.ends_with(".tachibk"))
        .collect();
    ours.sort_by(|a, b| b.cmp(a));
    ours.into_iter().skip(keep).cloned().collect()
}

pub fn is_due(interval_hours: u32, last_ms: f64, now_ms: f64) -> bool {
    interval_hours > 0 && (last_ms <= 0.0 || now_ms - last_ms >= interval_hours as f64 * 3_600_000.0)
}

fn folder<R: Runtime>(app: &AppHandle<R>, prefs: &Prefs) -> Result<PathBuf, AppError> {
    Ok(match prefs.get().backups.folder {
        Some(f) => PathBuf::from(f),
        None => app
            .path()
            .app_data_dir()
            .map_err(|e| AppError::Io(e.to_string()))?
            .join("backups"),
    })
}

/// Writes a backup now (everything, lean episode lists) and prunes old ones. Returns the file.
pub async fn back_up_now<R: Runtime>(app: &AppHandle<R>) -> Result<String, AppError> {
    let prefs = app.state::<Arc<Prefs>>().inner().clone();
    let state = app.state::<Arc<MangaState>>().inner().clone();
    let dir = folder(app, &prefs)?;
    std::fs::create_dir_all(&dir)?;
    let names: Vec<(i64, String)> = state
        .sources
        .read()
        .unwrap_or_else(|e| e.into_inner())
        .iter()
        .map(|(id, (e, i))| (*id, e.ext.sources[*i].info.name.clone()))
        .collect();
    let db = state.db.clone();
    let bytes = tauri::async_runtime::spawn_blocking(move || -> Result<Vec<u8>, AppError> {
        let conn = db.lock().unwrap_or_else(|e| e.into_inner());
        let ctx = yorin_backup::ExportContext {
            source_names: names,
            ..Default::default()
        };
        Ok(yorin_backup::export_with(
            &conn,
            &yorin_backup::ExportOptions::default(),
            &ctx,
        )?)
    })
    .await
    .map_err(|e| AppError::Backup(e.to_string()))??;
    let path = dir.join(file_name(chrono::Local::now()));
    let tmp = dir.join(".tachiyomi-backup.tmp");
    tokio::fs::write(&tmp, bytes).await?;
    tokio::fs::rename(&tmp, &path).await?;
    let keep = prefs.get().backups.keep.max(1) as usize;
    let existing: Vec<String> = std::fs::read_dir(&dir)?
        .flatten()
        .filter_map(|e| e.file_name().into_string().ok())
        .collect();
    for old in to_prune(&existing, keep) {
        let _ = std::fs::remove_file(dir.join(old));
    }
    prefs.update(|p| {
        p.backups.last_backup = yorin_db::manga::now_ms() as f64;
        p.backups.last_error = None;
    })?;
    Ok(path.display().to_string())
}

pub fn start<R: Runtime>(app: AppHandle<R>) {
    tauri::async_runtime::spawn(async move {
        tokio::time::sleep(Duration::from_secs(60)).await;
        loop {
            let prefs = app.state::<Arc<Prefs>>().inner().clone();
            let b = prefs.get().backups;
            if is_due(b.interval_hours, b.last_backup, yorin_db::manga::now_ms() as f64) {
                if let Err(e) = back_up_now(&app).await {
                    let _ = prefs.update(|p| p.backups.last_error = Some(e.to_string()));
                }
            }
            tokio::time::sleep(Duration::from_secs(30 * 60)).await;
        }
    });
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct BackupFile {
    pub name: String,
    pub path: String,
    pub bytes: f64,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct BackupStatus {
    pub folder: String,
    pub files: Vec<BackupFile>,
    pub next_backup: Option<f64>,
}

#[tauri::command]
#[specta::specta]
pub async fn backups_status<R: Runtime>(
    app: AppHandle<R>,
    prefs: State<'_, Arc<Prefs>>,
) -> Result<BackupStatus, AppError> {
    let dir = folder(&app, &prefs)?;
    let mut files: Vec<BackupFile> = std::fs::read_dir(&dir)
        .map(|r| {
            r.flatten()
                .filter_map(|e| {
                    let name = e.file_name().into_string().ok()?;
                    (name.ends_with(".tachibk") || name.ends_with(".proto.gz")).then(|| BackupFile {
                        path: e.path().display().to_string(),
                        bytes: e.metadata().map(|m| m.len() as f64).unwrap_or(0.0),
                        name,
                    })
                })
                .collect()
        })
        .unwrap_or_default();
    files.sort_by(|a, b| b.name.cmp(&a.name));
    let b = prefs.get().backups;
    Ok(BackupStatus {
        folder: dir.display().to_string(),
        files,
        next_backup: (b.interval_hours > 0).then(|| {
            let base = if b.last_backup > 0.0 {
                b.last_backup
            } else {
                yorin_db::manga::now_ms() as f64
            };
            base + b.interval_hours as f64 * 3_600_000.0
        }),
    })
}

#[tauri::command]
#[specta::specta]
pub async fn backup_now<R: Runtime>(app: AppHandle<R>) -> Result<String, AppError> {
    back_up_now(&app).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_pruning_and_schedule_like_ios() {
        use chrono::TimeZone;
        let t = chrono::Local.with_ymd_and_hms(2026, 11, 30, 9, 5, 0).unwrap();
        assert_eq!(file_name(t), "tachiyomi_2026-11-30_09-05.tachibk");
        let names: Vec<String> = [
            "tachiyomi_2026-11-28_10-00.tachibk",
            "tachiyomi_2026-11-30_10-00.tachibk",
            "tachiyomi_2026-11-29_10-00.tachibk",
            "mine.tachibk",
        ]
        .map(String::from)
        .to_vec();
        assert_eq!(to_prune(&names, 2), ["tachiyomi_2026-11-28_10-00.tachibk"]);
        assert!(is_due(12, 0.0, 1.0));
        assert!(!is_due(0, 0.0, 1.0));
        assert!(!is_due(12, 1000.0, 1000.0 + 11.0 * 3_600_000.0));
        assert!(is_due(12, 1000.0, 1000.0 + 12.0 * 3_600_000.0));
    }
}
