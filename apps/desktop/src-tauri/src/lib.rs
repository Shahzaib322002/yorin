//! Yorin desktop: the Tauri shell around the Svelte UI (plan §2). The Rust side owns state that matters;
//! M0 wires the window chrome, typed IPC, settings persistence and the updater.

mod account;
mod backups;
mod commands;
#[cfg(debug_assertions)]
mod dev;
mod downloads;
mod jobs;
mod manga;
mod media;
mod media_keys;
mod notify;
mod player;
mod power;
mod prefs;
mod snapshot;
mod sync;
mod torrent;
mod tracking;
mod tray;

use tauri_specta::{collect_commands, Builder};

/// The tauri-specta builder: every command the webview may call. `bindings.ts` is generated from it.
pub fn specta_builder() -> Builder<tauri::Wry> {
    Builder::<tauri::Wry>::new().commands(collect_commands![
        commands::app_info::<tauri::Wry>,
        commands::settings_load::<tauri::Wry>,
        commands::settings_save::<tauri::Wry>,
        player::player_support,
        player::player_open::<tauri::Wry>,
        player::player_command,
        player::player_audio_devices,
        player::player_stats,
        player::player_close::<tauri::Wry>,
        player::player_surface::<tauri::Wry>,
        player::player_popout::<tauri::Wry>,
        player::player_popout_close::<tauri::Wry>,
        player::player_popout_open::<tauri::Wry>,
        player::player_expand::<tauri::Wry>,
        snapshot::dev_snapshot::<tauri::Wry>,
        snapshot::dev_log,
        manga::commands::repos_list,
        manga::commands::repo_add,
        manga::commands::repo_remove,
        manga::commands::extensions_list,
        manga::commands::extension_install,
        manga::commands::extension_uninstall,
        manga::commands::sources_list,
        manga::commands::source_popular,
        manga::commands::source_latest,
        manga::commands::source_search,
        manga::commands::source_filters,
        manga::commands::manga_get,
        manga::commands::manga_refresh::<tauri::Wry>,
        manga::commands::manga_update_schedule,
        manga::commands::manga_set_fetch_interval,
        manga::commands::manga_chapters,
        manga::commands::manga_set_favorite::<tauri::Wry>,
        manga::commands::chapters_set_read::<tauri::Wry>,
        manga::commands::chapters_set_bookmark::<tauri::Wry>,
        manga::commands::chapters_mark_previous_read::<tauri::Wry>,
        manga::commands::library_list,
        manga::commands::library_search,
        manga::commands::categories_list,
        manga::commands::category_create,
        manga::commands::category_rename,
        manga::commands::category_delete,
        manga::commands::categories_reorder,
        manga::commands::manga_set_categories::<tauri::Wry>,
        manga::commands::library_remove::<tauri::Wry>,
        manga::commands::reader_open,
        manga::commands::reader_save_progress::<tauri::Wry>,
        manga::commands::reader_set_bookmarks,
        manga::commands::history_list,
        manga::commands::history_remove,
        manga::commands::history_clear,
        manga::commands::updates_list,
        manga::commands::library_update_status,
        manga::commands::library_update_start::<tauri::Wry>,
        manga::commands::backup_preview,
        manga::commands::backup_restore::<tauri::Wry>,
        manga::commands::backup_export,
        manga::commands::local_import::<tauri::Wry>,
        manga::commands::dialog_pick_file,
        manga::commands::dialog_pick_folder,
        manga::commands::dialog_save_file,
        manga::commands::open_external::<tauri::Wry>,
        manga::commands::challenge_open::<tauri::Wry>,
        media::commands::media_repos,
        media::commands::media_repo_add,
        media::commands::media_repo_remove,
        media::commands::media_extensions,
        media::commands::media_extension_install,
        media::commands::media_extension_uninstall,
        media::commands::media_source_settings,
        media::commands::media_source_set_setting,
        media::commands::media_source_home,
        media::commands::media_catalog_page,
        media::commands::media_search,
        media::commands::media_search_all::<tauri::Wry>,
        media::commands::stremio_addons,
        media::commands::stremio_preview,
        media::commands::stremio_install,
        media::commands::stremio_remove,
        media::commands::stremio_set_enabled,
        media::commands::stremio_reorder,
        media::jellyfin::media_servers,
        media::torbox::torbox_status,
        media::torbox::torbox_account,
        media::torbox::torbox_connect,
        media::torbox::torbox_disconnect,
        media::jellyfin::media_server_add,
        media::jellyfin::media_server_remove,
        media::jellyfin::media_server_home,
        media::jellyfin::media_server_status,
        media::jellyfin::media_server_library,
        media::shares::media_shares,
        media::shares::media_share_add,
        media::shares::media_share_remove,
        media::shares::media_share_folder,
        manga::aidoku::aidoku_settings,
        manga::aidoku::aidoku_setting_set,
        manga::suwayomi::suwayomi_servers,
        manga::suwayomi::suwayomi_test,
        manga::suwayomi::suwayomi_add::<tauri::Wry>,
        manga::suwayomi::suwayomi_remove::<tauri::Wry>,
        manga::suwayomi::suwayomi_refresh_sources::<tauri::Wry>,
        manga::suwayomi::suwayomi_extensions,
        manga::suwayomi::suwayomi_extension_action::<tauri::Wry>,
        media::nuvio::plugin_repos,
        media::nuvio::plugin_preview,
        media::nuvio::plugin_add,
        media::nuvio::plugin_update,
        media::nuvio::plugin_remove,
        media::nuvio::plugin_set_enabled,
        media::commands::media_open,
        media::commands::media_details,
        media::commands::media_refresh::<tauri::Wry>,
        media::commands::media_episodes,
        media::commands::media_similar,
        media::commands::media_set_favorite::<tauri::Wry>,
        media::commands::media_set_seen::<tauri::Wry>,
        media::commands::media_mark_previous_seen::<tauri::Wry>,
        media::commands::media_library,
        media::commands::media_continue,
        media::commands::media_categories,
        media::commands::media_category_create,
        media::commands::media_category_set_section::<tauri::Wry>,
        media::commands::media_category_rename,
        media::commands::media_category_delete,
        media::commands::media_categories_reorder,
        media::commands::media_set_categories::<tauri::Wry>,
        media::commands::media_library_remove::<tauri::Wry>,
        media::commands::media_streams,
        media::commands::media_streams_live,
        media::commands::media_play,
        media::commands::media_play_intro,
        media::commands::media_report_progress::<tauri::Wry>,
        media::commands::media_more_subtitles,
        media::commands::media_end_session,
        media::commands::media_torrent_status,
        torrent::torrent_vpn_status,
        torrent::torrent_free_space,
        media::commands::media_remember_stream,
        media::commands::media_pick_download_stream,
        media::commands::media_load_subtitle_file,
        media::commands::media_subtitlecat_search,
        media::commands::media_subtitlecat_files,
        media::commands::media_subtitlecat_load,
        media::commands::media_download_source,
        media::commands::media_forget_download_source,
        media::commands::media_hide_continue::<tauri::Wry>,
        media::commands::media_unhide_continue::<tauri::Wry>,
        media::commands::media_match_candidates,
        media::commands::media_set_match,
        media::commands::media_anilist_candidates,
        media::commands::media_link_anilist::<tauri::Wry>,
        media::commands::media_detect_anime::<tauri::Wry>,
        media::commands::media_move_to_anime::<tauri::Wry>,
        media::commands::media_watch_choices,
        media::commands::media_switch_source::<tauri::Wry>,
        tracking::commands::tracker_accounts,
        tracking::commands::tracker_login_start::<tauri::Wry>,
        tracking::commands::tracker_login_paste::<tauri::Wry>,
        tracking::commands::tracker_login_cancel,
        tracking::commands::tracker_login_password::<tauri::Wry>,
        tracking::commands::tracker_logout::<tauri::Wry>,
        tracking::commands::track_get,
        tracking::commands::track_pull::<tauri::Wry>,
        tracking::commands::track_search,
        tracking::commands::track_bind::<tauri::Wry>,
        tracking::commands::track_update::<tauri::Wry>,
        tracking::commands::track_unbind::<tauri::Wry>,
        tracking::commands::track_undo::<tauri::Wry>,
        tracking::commands::track_retry::<tauri::Wry>,
        tracking::commands::track_retry_all::<tauri::Wry>,
        tracking::commands::track_catch_up::<tauri::Wry>,
        tracking::commands::track_library_import::<tauri::Wry>,
        tracking::commands::tracking_dashboard,
        tracking::import::tracker_import_preview,
        tracking::import::tracker_import_run::<tauri::Wry>,
        tracking::discover::discover_rows,
        tracking::discover::discover_schedule,
        tracking::discover::discover_because,
        tracking::discover::discover_trending,
        tracking::discover::discover_tmdb_key_set,
        tracking::discover::discover_set_tmdb_key,
        tracking::titles::title_aliases,
        tracking::titles::title_aliases_refresh::<tauri::Wry>,
        downloads::commands::downloads_list,
        downloads::commands::downloads_for,
        downloads::commands::downloads_enqueue::<tauri::Wry>,
        downloads::commands::downloads_pause::<tauri::Wry>,
        downloads::commands::downloads_resume::<tauri::Wry>,
        downloads::commands::downloads_delete::<tauri::Wry>,
        downloads::commands::downloads_delete_title::<tauri::Wry>,
        downloads::commands::downloads_pause_all::<tauri::Wry>,
        downloads::commands::downloads_reorder::<tauri::Wry>,
        downloads::commands::downloads_reveal::<tauri::Wry>,
        downloads::commands::downloads_storage::<tauri::Wry>,
        downloads::commands::cache_clear::<tauri::Wry>,
        downloads::commands::downloads_hold,
        downloads::commands::core_prefs_get,
        downloads::commands::core_prefs_set::<tauri::Wry>,
        backups::backups_status::<tauri::Wry>,
        backups::backup_now::<tauri::Wry>,
        jobs::reminders_list,
        jobs::reminder_set,
        jobs::reminder_remove,
        jobs::notifications_test::<tauri::Wry>,
        sync::sync_status,
        sync::sync_now::<tauri::Wry>,
        sync::sync_hint,
        sync::sync_forget_device::<tauri::Wry>,
        media_keys::media_keys_update::<tauri::Wry>,
        account::account_status::<tauri::Wry>,
        account::account_set_enabled::<tauri::Wry>,
        account::account_sign_in::<tauri::Wry>,
        account::account_complete_link::<tauri::Wry>,
        account::account_cancel_sign_in::<tauri::Wry>,
        account::account_qr_start::<tauri::Wry>,
        account::account_approve,
        account::account_sign_out::<tauri::Wry>,
        account::account_delete::<tauri::Wry>,
        account::account_export,
        account::account_profile_update::<tauri::Wry>,
        account::account_devices,
        account::account_device_remove,
        account::account_sync_now::<tauri::Wry>,
        account::account_redeem_invite::<tauri::Wry>,
        account::account_friends,
        account::account_friend_request,
        account::account_friend_accept,
        account::account_friend_remove,
        account::account_inbox,
        account::account_recommendation_seen,
        account::account_feed,
        account::account_recommend,
        account::account_open_item,
    ])
}

/// Where the generated TypeScript bindings live. Anchored to this crate, not the working directory, so a
/// debug binary started from anywhere writes to the right file.
pub const BINDINGS_PATH: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../src/lib/ipc/bindings.ts");

pub fn export_bindings(builder: &Builder<tauri::Wry>) -> Result<(), String> {
    builder
        .export(
            specta_typescript::Typescript::default()
                .header("// Generated by tauri-specta from src-tauri. Do not edit.\n"),
            BINDINGS_PATH,
        )
        .map_err(|e| e.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let builder = specta_builder();
    // Dev convenience only: a debug app launched outside the source tree (e.g. from Finder) can't write
    // there, and that must never stop the app from starting.
    #[cfg(debug_assertions)]
    if let Err(e) = export_bindings(&builder) {
        eprintln!("skipped exporting TypeScript bindings: {e}");
    }

    #[allow(unused_mut)]
    let mut context = tauri::generate_context!();
    #[cfg(debug_assertions)]
    dev::dev_identity(&mut context);
    #[cfg(debug_assertions)]
    dev::override_endpoint(&mut context);

    tauri::Builder::default()
        // A second launch focuses the running window; with the deep-link feature its tachiyomi:// URL (Windows,
        // Linux) reaches `on_open_url` below.
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            use tauri::Manager;
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.unminimize();
                let _ = w.set_focus();
            }
        }))
        .plugin(tauri_plugin_deep_link::init())
        .plugin(tauri_plugin_window_state::Builder::default().build())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .plugin(tauri_plugin_process::init())
        .plugin(tauri_plugin_os::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_notification::init())
        .register_asynchronous_uri_scheme_protocol("yorin", |ctx, request, responder| {
            use tauri::Manager;
            let Some(state) = ctx.app_handle().try_state::<std::sync::Arc<manga::MangaState>>() else {
                responder.respond(
                    tauri::http::Response::builder()
                        .status(503)
                        .body(Vec::new())
                        .unwrap_or_default(),
                );
                return;
            };
            let state = state.inner().clone();
            let path = request.uri().path().to_string();
            let query = request.uri().query().unwrap_or_default().to_string();
            tauri::async_runtime::spawn(async move {
                responder.respond(manga::protocol::handle(state, path, query).await);
            });
        })
        .manage(player::PlayerState::default())
        .invoke_handler(builder.invoke_handler())
        .setup(move |app| {
            match_launch_background(app);
            builder.mount_events(app);
            init_manga(app)?;
            init_deep_links(app);
            init_background(app)?;
            notify::init(app);
            media_keys::init(app);
            apply_window_effects(app);
            #[cfg(debug_assertions)]
            dev::self_test(app.handle());
            #[cfg(debug_assertions)]
            dev::start_route(app);
            #[cfg(debug_assertions)]
            dev::scripted(app);
            Ok(())
        })
        .build(context)
        .expect("error while building Yorin")
        .run(|app, event| {
            // Torrent data never outlives the app (kept data included).
            if let tauri::RunEvent::Exit = event {
                use tauri::Manager;
                if let Some(t) = app.try_state::<std::sync::Arc<torrent::TorrentService>>() {
                    t.quit();
                }
            }
        });
}

/// Tracker logins come back as `tachiyomi://…` / `tachiyomi-ios://…`, Yorin account sign-ins and device approvals as
/// `yorin://auth-callback` / `yorin://login`.
///
/// Tracker logins come back as `tachiyomi://…` / `tachiyomi-ios://…` (the iOS app's public clients): macOS registers
/// the schemes from the bundle's Info.plist (`plugins.deep-link` in tauri.conf.json); Windows and Linux register
/// them at run time. Links arrive through `on_open_url` (and `get_current` when they launched the app).
fn init_deep_links(app: &tauri::App) {
    use tauri_plugin_deep_link::DeepLinkExt;
    #[cfg(any(windows, target_os = "linux"))]
    if let Err(e) = app.deep_link().register_all() {
        eprintln!("couldn't register the login URL schemes: {e}");
    }
    let handle = app.handle().clone();
    app.deep_link().on_open_url(move |event| {
        for url in event.urls() {
            open_link(&handle, url.as_str());
        }
    });
    if let Ok(Some(urls)) = app.deep_link().get_current() {
        for url in urls {
            open_link(app.handle(), url.as_str());
        }
    }
}

/// A deep link: the account's `yorin://` links first, then the trackers' login redirects.
fn open_link<R: tauri::Runtime>(app: &tauri::AppHandle<R>, url: &str) {
    if !account::deep_link(app, url) {
        tracking::commands::deep_link(app, url);
    }
}

/// Opens the database and network client, then loads installed extensions in the background.
fn init_manga(app: &tauri::App) -> Result<(), Box<dyn std::error::Error>> {
    use tauri::Manager;
    let data = app.path().app_data_dir()?;
    let cache = app.path().app_cache_dir()?;
    let state = std::sync::Arc::new(manga::MangaState::open(data, cache).map_err(|e| e.to_string())?);
    let media = std::sync::Arc::new(media::MediaState::new(
        state.db.clone(),
        state.net.clone(),
        state.data_dir.clone(),
        state.cache_dir.clone(),
    ));
    let tracking = std::sync::Arc::new(tracking::TrackingState::new(
        state.db.clone(),
        state.net.clone(),
        &app.path().app_config_dir()?,
    ));
    app.manage(state.clone());
    app.manage(media.clone());
    app.manage(tracking.clone());
    tracking::start_retry_loop(app.handle().clone(), tracking);
    std::thread::spawn(move || state.load_installed());
    std::thread::spawn(move || media.start());
    Ok(())
}

/// Downloads, the tray, notifications' background checks and automatic backups (M4).
fn init_background(app: &tauri::App) -> Result<(), Box<dyn std::error::Error>> {
    use tauri::Manager;
    let prefs = std::sync::Arc::new(prefs::Prefs::load(&app.path().app_data_dir()?));
    if prefs.get().sync.device_name.is_empty() {
        let _ = prefs.update(|p| p.sync.device_name = prefs::default_device_name());
    }
    let db = app.state::<std::sync::Arc<manga::MangaState>>().db.clone();
    let dl = std::sync::Arc::new(downloads::Downloads::new(db, prefs.clone(), app.path().app_data_dir()?));
    let _ = downloads::SHARED.set(dl.clone());
    app.manage(prefs.clone());
    app.manage(dl.clone());
    app.manage(std::sync::Arc::new(torrent::TorrentService::new(
        app.path().app_cache_dir()?.join("torrents"),
        prefs.clone(),
    )));
    if let Err(e) = tray::init(app.handle(), prefs.get().tray) {
        eprintln!("tray: {e}");
    }
    downloads::start(app.handle().clone(), dl);
    downloads::auto::start(app.handle().clone());
    jobs::start(app.handle().clone());
    backups::start(app.handle().clone());
    sync::start(app.handle().clone());
    account::start(app.handle());
    if let Some(window) = app.get_webview_window("main") {
        let handle = app.handle().clone();
        window.on_window_event(move |event| {
            if let tauri::WindowEvent::Focused(true) = event {
                account::focused(&handle);
            }
        });
    }
    Ok(())
}

/// The window's colour before the webview paints: night (`backgroundColor` in tauri.conf.json), or the light
/// cream when the system is light, so the launch intro (LaunchIntro.svelte) starts without a flash.
/// Windows keeps its transparent Mica window.
fn match_launch_background(app: &tauri::App) {
    #[cfg(not(target_os = "windows"))]
    {
        use tauri::{window::Color, Manager, Theme};
        let Some(window) = app.get_webview_window("main") else {
            return;
        };
        if matches!(window.theme(), Ok(Theme::Light)) {
            let _ = window.set_background_color(Some(Color(0xF6, 0xF1, 0xE6, 0xFF)));
        }
    }
    #[cfg(target_os = "windows")]
    let _ = app;
}

/// Translucent sidebar: Windows 11 Mica. macOS and Linux keep a solid window: a transparent WKWebView window
/// flickered in tiles of solid colour behind the content on macOS, so vibrancy is off there until it's solved.
fn apply_window_effects(app: &tauri::App) {
    #[cfg(target_os = "windows")]
    {
        use tauri::{
            window::{Effect, EffectState, EffectsBuilder},
            Manager,
        };
        let Some(window) = app.get_webview_window("main") else {
            return;
        };
        let effect = Effect::Mica;
        let _ = window.set_effects(
            EffectsBuilder::new()
                .effect(effect)
                .state(EffectState::FollowsWindowActiveState)
                .build(),
        );
    }
    #[cfg(not(target_os = "windows"))]
    let _ = app;
}

#[cfg(test)]
mod tests {
    /// `cargo test -p yorin-desktop export_bindings` regenerates `bindings.ts`; CI fails if it then differs.
    #[test]
    fn export_bindings() {
        super::export_bindings(&super::specta_builder()).expect("export bindings");
    }
}
