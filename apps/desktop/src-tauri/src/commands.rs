//! IPC commands. Each is `#[tauri::command] #[specta::specta]` so `bindings.ts` stays typed (plan §2.12).

use std::{fs, path::PathBuf};

use serde::Serialize;
use specta::Type;
use tauri::{AppHandle, Manager, Runtime};

/// Errors that cross IPC as a tagged enum, so the UI can pick the right affordance.
#[derive(Debug, thiserror::Error, Serialize, Type)]
#[serde(tag = "kind", content = "message")]
pub enum AppError {
    #[error("io: {0}")]
    Io(String),
    #[error("invalid settings: {0}")]
    Settings(String),
    #[error("player: {0}")]
    Player(String),
    /// A Cloudflare check: the UI offers the visible challenge window for `url`.
    #[error("{host} is showing a Cloudflare check")]
    Challenge { host: String, url: String },
    #[error("{0}")]
    Source(String),
    #[error("{0}")]
    Timeout(String),
    #[error("{0}")]
    Network(String),
    #[error("{0}")]
    NotFound(String),
    #[error("{0}")]
    Integrity(String),
    #[error("{0}")]
    Db(String),
    #[error("{0}")]
    Backup(String),
}

impl From<yorin_db::Error> for AppError {
    fn from(e: yorin_db::Error) -> Self {
        AppError::Db(e.to_string())
    }
}

impl From<yorin_db::rusqlite::Error> for AppError {
    fn from(e: yorin_db::rusqlite::Error) -> Self {
        AppError::Db(e.to_string())
    }
}

impl From<yorin_net::NetError> for AppError {
    fn from(e: yorin_net::NetError) -> Self {
        use yorin_net::NetError as N;
        match e {
            N::Challenge { host, url } => AppError::Challenge { host, url },
            N::Timeout => AppError::Timeout(e.to_string()),
            other => AppError::Network(other.to_string()),
        }
    }
}

impl From<yorin_js::JsError> for AppError {
    fn from(e: yorin_js::JsError) -> Self {
        use yorin_js::JsError as J;
        match e {
            J::Challenge { host, url } => AppError::Challenge { host, url },
            J::Timeout => AppError::Timeout(e.to_string()),
            other => AppError::Source(other.to_string()),
        }
    }
}

impl From<yorin_backup::Error> for AppError {
    fn from(e: yorin_backup::Error) -> Self {
        AppError::Backup(e.to_string())
    }
}

impl From<std::io::Error> for AppError {
    fn from(e: std::io::Error) -> Self {
        AppError::Io(e.to_string())
    }
}

/// What the About page shows.
#[derive(Debug, Clone, Serialize, Type)]
pub struct AppInfo {
    pub name: String,
    pub version: String,
    pub os: String,
    pub arch: String,
    pub tauri: String,
    pub debug: bool,
}

/// The example command wired end to end: Rust → tauri-specta → `bindings.ts` → the About page.
#[tauri::command]
#[specta::specta]
pub fn app_info<R: Runtime>(app: AppHandle<R>) -> AppInfo {
    let pkg = app.package_info();
    AppInfo {
        name: pkg.name.clone(),
        version: pkg.version.to_string(),
        os: std::env::consts::OS.into(),
        arch: std::env::consts::ARCH.into(),
        tauri: tauri::VERSION.into(),
        debug: cfg!(debug_assertions),
    }
}

fn settings_path<R: Runtime>(app: &AppHandle<R>) -> Result<PathBuf, AppError> {
    let dir = app.path().app_data_dir().map_err(|e| AppError::Io(e.to_string()))?;
    fs::create_dir_all(&dir)?;
    Ok(dir.join("settings.json"))
}

/// The persisted UI settings as JSON, or null on first run. The webview validates and fills defaults.
#[tauri::command]
#[specta::specta]
pub fn settings_load<R: Runtime>(app: AppHandle<R>) -> Result<Option<String>, AppError> {
    let path = settings_path(&app)?;
    match fs::read_to_string(&path) {
        Ok(s) => Ok(Some(s)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.into()),
    }
}

/// The "English titles" setting (`englishTitles` in the webview's settings), for titles the core writes itself
/// (notifications). Off when unset or unreadable.
pub fn english_titles_on<R: Runtime>(app: &AppHandle<R>) -> bool {
    settings_load(app.clone())
        .ok()
        .flatten()
        .and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
        .and_then(|v| v["englishTitles"].as_bool())
        .unwrap_or(false)
}

/// Saves the settings atomically (write a temp file, then rename), so a crash never leaves half a file.
#[tauri::command]
#[specta::specta]
pub fn settings_save<R: Runtime>(app: AppHandle<R>, json: String) -> Result<(), AppError> {
    serde_json::from_str::<serde_json::Value>(&json).map_err(|e| AppError::Settings(e.to_string()))?;
    let path = settings_path(&app)?;
    let tmp = path.with_extension("json.tmp");
    fs::write(&tmp, json)?;
    fs::rename(tmp, path)?;
    Ok(())
}
