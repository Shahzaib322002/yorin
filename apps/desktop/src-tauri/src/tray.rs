//! The tray / menu bar icon (plan §1.6) with a small menu: Continue, Downloads, Check for updates, Quit. The
//! webview does the navigation: each item shows the window and sends `tray` with the action.

use tauri::{
    menu::{Menu, MenuItem, PredefinedMenuItem},
    tray::TrayIconBuilder,
    AppHandle, Emitter, Manager, Runtime,
};

pub const EVENT_TRAY: &str = "tray";
const ID: &str = "yorin-tray";

pub fn init<R: Runtime>(app: &AppHandle<R>, visible: bool) -> tauri::Result<()> {
    let continue_item = MenuItem::with_id(app, "continue", "Continue", true, None::<&str>)?;
    let downloads = MenuItem::with_id(app, "downloads", "Downloads", true, None::<&str>)?;
    let updates = MenuItem::with_id(app, "updates", "Check for Updates…", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Quit Yorin", true, None::<&str>)?;
    let menu = Menu::with_items(
        app,
        &[
            &continue_item,
            &downloads,
            &PredefinedMenuItem::separator(app)?,
            &updates,
            &PredefinedMenuItem::separator(app)?,
            &quit,
        ],
    )?;
    let mut builder = TrayIconBuilder::with_id(ID)
        .tooltip("Yorin")
        .menu(&menu)
        .show_menu_on_left_click(true)
        .on_menu_event(|app, event| match event.id().as_ref() {
            "quit" => app.exit(0),
            action => {
                show_main(app);
                let _ = app.emit(EVENT_TRAY, action.to_string());
            }
        });
    if let Some(icon) = app.default_window_icon() {
        builder = builder.icon(icon.clone());
    }
    let tray = builder.build(app)?;
    tray.set_visible(visible)?;
    Ok(())
}

pub fn show_main<R: Runtime>(app: &AppHandle<R>) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
}

pub fn set_visible<R: Runtime>(app: &AppHandle<R>, visible: bool) {
    if let Some(tray) = app.tray_by_id(ID) {
        let _ = tray.set_visible(visible);
    }
}
