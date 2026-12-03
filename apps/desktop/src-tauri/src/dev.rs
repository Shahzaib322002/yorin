//! Debug builds only: test the real update pipeline against a local server (README "Testing updates").
//!
//! - `YORIN_UPDATER_ENDPOINT=http://127.0.0.1:8790/latest.json` replaces the configured endpoints (and allows
//!   plain HTTP, which release builds refuse).
//! - `YORIN_UPDATE_SELFTEST=1` checks, downloads, verifies the minisign signature and installs at launch,
//!   printing each step, then exits; the UI flow (update pill → sheet → restart) uses the same plugin.

use tauri::{AppHandle, Context, Runtime};

/// Debug builds are a separate app: their own identifier, so the data folder (`app.yorin.desktop.dev`), window
/// state and keychain items never touch the release app's. `tauri.dev.conf.json` gives the bundle the same id.
pub fn dev_identity<R: Runtime>(context: &mut Context<R>) {
    let config = context.config_mut();
    if !config.identifier.ends_with(".dev") {
        config.identifier = format!("{}.dev", config.identifier);
    }
}

pub fn override_endpoint<R: Runtime>(context: &mut Context<R>) {
    let Ok(url) = std::env::var("YORIN_UPDATER_ENDPOINT") else {
        return;
    };
    let plugins = &mut context.config_mut().plugins.0;
    let updater = plugins.entry("updater".into()).or_insert_with(|| serde_json::json!({}));
    if let Some(obj) = updater.as_object_mut() {
        obj.insert("endpoints".into(), serde_json::json!([url]));
        obj.insert("dangerousInsecureTransportProtocol".into(), serde_json::json!(true));
    }
    eprintln!("[dev-updater] endpoint overridden: {url}");
}

pub fn self_test<R: Runtime>(app: &AppHandle<R>) {
    if std::env::var_os("YORIN_UPDATE_SELFTEST").is_none() {
        return;
    }
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        let code = match run(&app).await {
            Ok(()) => 0,
            Err(e) => {
                eprintln!("[dev-updater] FAILED: {e}");
                1
            }
        };
        app.exit(code);
    });
}

async fn run<R: Runtime>(app: &AppHandle<R>) -> Result<(), String> {
    use tauri_plugin_updater::UpdaterExt;
    let current = app.package_info().version.to_string();
    eprintln!("[dev-updater] running {current}, checking…");
    let update = app
        .updater()
        .map_err(|e| e.to_string())?
        .check()
        .await
        .map_err(|e| e.to_string())?;
    let Some(update) = update else {
        eprintln!("[dev-updater] no update (already current)");
        return Ok(());
    };
    eprintln!(
        "[dev-updater] found {} (from {}), downloading…",
        update.version, update.current_version
    );
    let mut received = 0usize;
    update
        .download_and_install(
            |chunk, total| {
                received += chunk;
                if total.is_some_and(|t| received as u64 == t) {
                    eprintln!("[dev-updater] downloaded {received} bytes");
                }
            },
            || eprintln!("[dev-updater] download finished; verifying the signature and installing…"),
        )
        .await
        .map_err(|e| e.to_string())?;
    eprintln!("[dev-updater] installed {}", update.version);
    Ok(())
}

/// `YORIN_DEV_ROUTE=/dev/player?src=hls` opens that route at launch (scripted player checks and screenshots).
pub fn start_route(app: &tauri::App) {
    use tauri::Manager;
    let Ok(route) = std::env::var("YORIN_DEV_ROUTE") else {
        return;
    };
    if !route.starts_with('/') {
        return;
    }
    let Some(w) = app.get_webview_window("main") else {
        return;
    };
    // After the first page has loaded; an eval sent during setup can be dropped.
    std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(1500));
        let js = format!(
            "location.replace({})",
            serde_json::to_string(&route).unwrap_or_default()
        );
        let _ = w.eval(&js);
        eprintln!("[dev] opened {route}");
    });
}

/// `YORIN_DEV_IMPORT=<path>[:<path>…]` copies those CBZs/folders into the Local source at launch, and
/// `YORIN_DEV_SHOTS=<dir>` with `YORIN_DEV_SHOT_ROUTES=name=/route,…` opens each route and saves `<dir>/<name>.png`
/// (scripted screenshots of the real app), then quits. Debug builds only.
pub fn scripted(app: &tauri::App) {
    use tauri::Manager;
    let state = app
        .try_state::<std::sync::Arc<crate::manga::MangaState>>()
        .map(|s| s.inner().clone());
    if let (Ok(paths), Some(state)) = (std::env::var("YORIN_DEV_IMPORT"), state) {
        let paths: Vec<String> = paths.split(':').map(String::from).collect();
        match state.import_local(&paths) {
            Ok(r) => eprintln!("[dev] imported {:?}", r.titles),
            Err(e) => eprintln!("[dev] import failed: {e}"),
        }
    }
    let (Ok(dir), Ok(routes)) = (std::env::var("YORIN_DEV_SHOTS"), std::env::var("YORIN_DEV_SHOT_ROUTES")) else {
        return;
    };
    let Some(w) = app.get_webview_window("main") else {
        return;
    };
    let app = app.handle().clone();
    std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(2500));
        for item in routes.split(',') {
            let Some((name, route)) = item.split_once('=') else {
                continue;
            };
            let js = format!("location.replace({})", serde_json::to_string(route).unwrap_or_default());
            let _ = w.eval(&js);
            std::thread::sleep(std::time::Duration::from_millis(4000));
            let path = format!("{dir}/{name}.png");
            match crate::snapshot::capture_window(&w, &path) {
                Ok(()) => eprintln!("[dev] saved {path}"),
                Err(e) => eprintln!("[dev] snapshot {name} failed: {e}"),
            }
        }
        app.exit(0);
    });
}
