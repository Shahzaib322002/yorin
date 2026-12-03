//! Player commands (plan §3, spike §3.1). One mpv session per app; the video surface sits under the webview of the
//! window that plays (the main window or the pop-out) and the page draws the controls over it. In the main window the
//! surface can shrink to the corner mini player (`player_surface`) while the page around it is browsed.
//!
//! **Pop-out** (plan §1.5): `player_popout` opens the always-on-top `player` window on `/watch`; the main window hands
//! over the episode and position, and back again on "expand". Only one window plays: opening the player elsewhere
//! moves the mpv session there.

use std::collections::HashMap;
use std::sync::{Arc, Mutex};

use serde::Serialize;
use specta::Type;
use tauri::ipc::Channel;
use tauri::{AppHandle, Emitter, Manager, Runtime, State, WebviewWindow};
use yorin_player::{AudioDevice, PlayRequest, Player, PlayerCommand, PlayerEvent, Support};

use crate::commands::AppError;

type Sink = Arc<Mutex<Option<Channel<PlayerEvent>>>>;

struct Session {
    player: Player,
    /// The label of the window whose webview the video is under.
    host: String,
    #[cfg(target_os = "macos")]
    surface: Option<yorin_player::macos::VideoSurface>,
}

#[derive(Default)]
pub struct PlayerState {
    session: Mutex<Option<Session>>,
    sink: Sink,
}

impl From<yorin_player::Error> for AppError {
    fn from(e: yorin_player::Error) -> Self {
        AppError::Player(e.to_string())
    }
}

/// Whether libmpv loaded and a native surface exists here; otherwise the page uses hls.js.
#[tauri::command]
#[specta::specta]
pub fn player_support() -> Support {
    yorin_player::support()
}

/// Runs `f` with the window's native webview on the main thread and waits for its result.
#[cfg(target_os = "macos")]
fn on_webview<R: Runtime, T: Send + 'static>(
    window: &WebviewWindow<R>,
    f: impl FnOnce(*mut std::ffi::c_void) -> T + Send + 'static,
) -> Result<T, AppError> {
    let (tx, rx) = std::sync::mpsc::channel();
    window
        .with_webview(move |w| {
            let _ = tx.send(f(w.inner()));
        })
        .map_err(|e| AppError::Player(e.to_string()))?;
    rx.recv().map_err(|e| AppError::Player(e.to_string()))
}

/// Starts (or reuses) the mpv session, puts the video under the page and loads `request`. Events stream to
/// `on_event` until the next open or close.
#[tauri::command]
#[specta::specta]
pub async fn player_open<R: Runtime>(
    window: WebviewWindow<R>,
    state: State<'_, PlayerState>,
    request: PlayRequest,
    on_event: Channel<PlayerEvent>,
) -> Result<(), AppError> {
    let label = window.label().to_string();
    // The sink changes only under the session lock, so a close racing this open can't clear the new channel
    // afterwards (the video would play with no events reaching the page).
    let mut session = state.session.lock().unwrap();
    *state.sink.lock().unwrap() = Some(on_event);
    // Playing in another window now (pop-out ↔ main): the old window lets go of the video first.
    if session.as_ref().is_some_and(|s| s.host != label) {
        if let Some(old) = session.take() {
            teardown(window.app_handle(), old);
        }
    }
    if session.is_none() {
        let sink = state.sink.clone();
        let on_ev = move |ev: PlayerEvent| {
            if let Some(ch) = sink.lock().unwrap().as_ref() {
                let _ = ch.send(ev);
            }
        };
        // Windows: mpv draws into a child of this window, under its transparent WebView2.
        #[cfg(windows)]
        let player = {
            let hwnd = window.hwnd().map_err(|e| AppError::Player(e.to_string()))?;
            Player::start_embedded(hwnd.0 as isize as i64, on_ev)?
        };
        #[cfg(not(windows))]
        let player = Player::start(false, on_ev)?;
        #[cfg(target_os = "macos")]
        let surface = {
            let mpv = player.mpv().clone();
            Some(on_webview(&window, move |webview| unsafe {
                yorin_player::macos::set_webview_draws_background(webview, false);
                yorin_player::macos::VideoSurface::attach(mpv, webview)
            })??)
        };
        #[cfg(not(any(target_os = "macos", windows)))]
        let _ = &window;
        *session = Some(Session {
            player,
            host: label,
            #[cfg(target_os = "macos")]
            surface,
        });
    }
    session.as_ref().expect("session").player.load(&request)?;
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub fn player_command(state: State<'_, PlayerState>, command: PlayerCommand) -> Result<(), AppError> {
    let session = state.session.lock().unwrap();
    let session = session
        .as_ref()
        .ok_or_else(|| AppError::Player("nothing is playing".into()))?;
    session.player.send(&command)?;
    Ok(())
}

/// The audio outputs mpv can play to (Settings › Audio output and the player's output menu): from the playing core
/// when there is one, otherwise from a short-lived one off the main thread.
#[tauri::command]
#[specta::specta]
pub async fn player_audio_devices(state: State<'_, PlayerState>) -> Result<Vec<AudioDevice>, AppError> {
    let playing = state.session.lock().unwrap().as_ref().map(|s| s.player.audio_devices());
    if let Some(devices) = playing {
        return Ok(devices);
    }
    tauri::async_runtime::spawn_blocking(yorin_player::list_audio_devices)
        .await
        .map_err(|e| AppError::Player(e.to_string()))?
        .map_err(AppError::from)
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct PlayerStats {
    pub mpv: HashMap<String, String>,
    /// Frames drawn into the native surface since it was attached.
    pub frames: u32,
    /// This process's resident memory in MB (the whole app: webview processes are separate on macOS).
    pub rss_mb: f64,
}

#[tauri::command]
#[specta::specta]
pub fn player_stats(state: State<'_, PlayerState>) -> Result<PlayerStats, AppError> {
    let session = state.session.lock().unwrap();
    let session = session
        .as_ref()
        .ok_or_else(|| AppError::Player("nothing is playing".into()))?;
    #[cfg(target_os = "macos")]
    let frames = session.surface.as_ref().map(|s| s.frames()).unwrap_or(0) as u32;
    #[cfg(not(target_os = "macos"))]
    let frames = 0;
    Ok(PlayerStats {
        mpv: session.player.stats(),
        frames,
        rss_mb: rss_mb(),
    })
}

/// Stops playback, removes the video surface and gives the page its background back. Only the window that plays
/// can close the session (a pop-out closing after the main window took over leaves it alone).
#[tauri::command]
#[specta::specta]
pub async fn player_close<R: Runtime>(window: WebviewWindow<R>, state: State<'_, PlayerState>) -> Result<(), AppError> {
    let session = {
        let mut slot = state.session.lock().unwrap();
        if slot.as_ref().is_some_and(|s| s.host != window.label()) {
            return Ok(());
        }
        let taken = slot.take();
        if taken.is_some() {
            *state.sink.lock().unwrap() = None;
        }
        taken
    };
    let Some(session) = session else { return Ok(()) };
    teardown(window.app_handle(), session);
    Ok(())
}

/// Detaches the surface from its window (on the main thread, waiting for it), restores the page background, and
/// stops mpv.
fn teardown<R: Runtime>(app: &AppHandle<R>, session: Session) {
    #[cfg(target_os = "macos")]
    {
        let surface = session.surface;
        let window = app.get_webview_window(&session.host);
        let done = match &window {
            Some(w) => on_webview(w, move |webview| unsafe {
                if let Some(s) = surface {
                    s.detach();
                }
                yorin_player::macos::set_webview_draws_background(webview, true);
            })
            .is_ok(),
            None => {
                let (tx, rx) = std::sync::mpsc::channel();
                let sent = app
                    .run_on_main_thread(move || {
                        if let Some(s) = surface {
                            s.detach();
                        }
                        let _ = tx.send(());
                    })
                    .is_ok();
                sent && rx.recv().is_ok()
            }
        };
        if !done {
            eprintln!("player: couldn't detach the video surface");
        }
    }
    #[cfg(not(target_os = "macos"))]
    let _ = app;
    session.player.shutdown();
}

/// A rectangle in the page's CSS pixels (origin top left). Read by the mpv surface on macOS and Windows.
#[derive(Debug, Clone, Copy, serde::Deserialize, Type)]
#[cfg_attr(not(any(target_os = "macos", windows)), allow(dead_code))]
pub struct SurfaceRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

/// Moves the video into `rect` (the corner mini player, which keeps that area of the page transparent) or back to
/// the whole window with `None`. Only for the window that plays.
#[tauri::command]
#[specta::specta]
pub async fn player_surface<R: Runtime>(
    window: WebviewWindow<R>,
    state: State<'_, PlayerState>,
    rect: Option<SurfaceRect>,
) -> Result<(), AppError> {
    let session = state.session.lock().unwrap();
    let Some(session) = session.as_ref().filter(|s| s.host == window.label()) else {
        return Ok(());
    };
    #[cfg(target_os = "macos")]
    if let Some(surface) = session.surface.as_ref() {
        // The surface is only touched on the main thread; it outlives this call (the lock is held).
        let ptr = surface as *const yorin_player::macos::VideoSurface as usize;
        let rect = rect.map(|r| (r.x, r.y, r.width, r.height));
        on_webview(&window, move |webview| unsafe {
            (*(ptr as *const yorin_player::macos::VideoSurface)).set_frame(webview, rect);
        })?;
    }
    // Windows: mpv draws into the whole window; the mini player is its video margins (fractions of the page).
    #[cfg(windows)]
    {
        let scale = window.scale_factor().map_err(|e| AppError::Player(e.to_string()))?;
        let size = window
            .inner_size()
            .map_err(|e| AppError::Player(e.to_string()))?
            .to_logical::<f64>(scale);
        if size.width > 0.0 && size.height > 0.0 {
            let rect = rect.map(|r| {
                (
                    r.x / size.width,
                    r.y / size.height,
                    r.width / size.width,
                    r.height / size.height,
                )
            });
            session.player.set_video_rect(rect)?;
        }
    }
    #[cfg(not(any(target_os = "macos", windows)))]
    let _ = (session, rect);
    Ok(())
}

pub const POPOUT: &str = "player";
/// Asks the pop-out's page to close itself (write progress, stop), so the window never vanishes mid-write.
pub const EVENT_POPOUT_CLOSE: &str = "popout-close";

/// Pops the player out into its own always-on-top window on `/watch?<query>` (the episode, stream and position
/// the main window hands over). An open pop-out is reused and navigated.
#[tauri::command]
#[specta::specta]
pub async fn player_popout<R: Runtime>(app: AppHandle<R>, query: String) -> Result<(), AppError> {
    let path = format!("watch?{query}");
    if let Some(w) = app.get_webview_window(POPOUT) {
        let url = w.url().map_err(|e| AppError::Player(e.to_string()))?;
        let next = url
            .join(&format!("/{path}"))
            .map_err(|e| AppError::Player(e.to_string()))?;
        w.navigate(next).map_err(|e| AppError::Player(e.to_string()))?;
        let _ = w.set_focus();
        return Ok(());
    }
    let mut builder = tauri::WebviewWindowBuilder::new(&app, POPOUT, tauri::WebviewUrl::App(path.into()))
        .title("Yorin")
        .inner_size(640.0, 360.0)
        .min_inner_size(320.0, 180.0)
        .always_on_top(true)
        .resizable(true);
    // Windows: transparent like the main window, so mpv (drawing into this window under the WebView2) shows through.
    #[cfg(windows)]
    {
        builder = builder.transparent(true);
    }
    #[cfg(not(windows))]
    {
        builder = builder.background_color(tauri::window::Color(0, 0, 0, 255));
    }
    #[cfg(target_os = "macos")]
    {
        builder = builder
            .title_bar_style(tauri::TitleBarStyle::Overlay)
            .hidden_title(true)
            // Where the main window has them, so the player's top bar clears them the same way.
            .traffic_light_position(tauri::LogicalPosition::new(20.0, 26.0));
    }
    // Bottom right of the screen the main window is on, the first time (the window-state plugin restores it later).
    if let Some(monitor) = app
        .get_webview_window("main")
        .and_then(|m| m.current_monitor().ok().flatten())
    {
        let scale = monitor.scale_factor();
        let size = monitor.size().to_logical::<f64>(scale);
        let origin = monitor.position().to_logical::<f64>(scale);
        builder = builder.position(
            origin.x + size.width - 640.0 - 32.0,
            origin.y + size.height - 360.0 - 80.0,
        );
    }
    let window = builder.build().map_err(|e| AppError::Player(e.to_string()))?;
    let handle = app.clone();
    window.on_window_event(move |event| match event {
        tauri::WindowEvent::CloseRequested { api, .. } => {
            // The page writes progress and stops first, then closes the window itself.
            api.prevent_close();
            let _ = handle.emit_to(POPOUT, EVENT_POPOUT_CLOSE, ());
            let handle = handle.clone();
            tauri::async_runtime::spawn(async move {
                tokio::time::sleep(std::time::Duration::from_secs(3)).await;
                if let Some(w) = handle.get_webview_window(POPOUT) {
                    let _ = w.destroy();
                }
            });
        }
        tauri::WindowEvent::Destroyed => {
            // Closed without the page's help: stop the video it was showing. Off the main thread: a command may
            // hold the session while it waits for the main thread.
            let handle = handle.clone();
            std::thread::spawn(move || {
                let state = handle.state::<PlayerState>();
                let session = {
                    let mut slot = state.session.lock().unwrap();
                    if slot.as_ref().is_some_and(|s| s.host == POPOUT) {
                        slot.take()
                    } else {
                        None
                    }
                };
                if let Some(s) = session {
                    teardown(&handle, s);
                }
            });
        }
        _ => {}
    });
    Ok(())
}

/// Closes the pop-out. `now`: the pop-out's own page is done (it closes its window); otherwise the page is asked to
/// finish first (progress, stop) and the call returns once the window is gone (at most a few seconds).
#[tauri::command]
#[specta::specta]
pub async fn player_popout_close<R: Runtime>(app: AppHandle<R>, now: bool) -> Result<(), AppError> {
    let Some(w) = app.get_webview_window(POPOUT) else {
        return Ok(());
    };
    if now {
        let _ = w.destroy();
        return Ok(());
    }
    let _ = app.emit_to(POPOUT, EVENT_POPOUT_CLOSE, ());
    for _ in 0..30 {
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        if app.get_webview_window(POPOUT).is_none() {
            return Ok(());
        }
    }
    if let Some(w) = app.get_webview_window(POPOUT) {
        let _ = w.destroy();
    }
    Ok(())
}

/// Whether the pop-out window is open.
#[tauri::command]
#[specta::specta]
pub fn player_popout_open<R: Runtime>(app: AppHandle<R>) -> bool {
    app.get_webview_window(POPOUT).is_some()
}

/// The pop-out hands playback back to the main window ("expand"): the main window opens `/watch?<query>`.
#[tauri::command]
#[specta::specta]
pub fn player_expand<R: Runtime>(app: AppHandle<R>, query: String) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
    let _ = app.emit_to("main", "player-expand", query);
}

#[cfg(target_os = "macos")]
fn rss_mb() -> f64 {
    // mach_task_basic_info via the libc-free route: `ps` would fork; task_info is a stable Mach call.
    #[repr(C)]
    #[derive(Default)]
    struct MachTaskBasicInfo {
        virtual_size: u64,
        resident_size: u64,
        resident_size_max: u64,
        user_time: [i32; 2],
        system_time: [i32; 2],
        policy: i32,
        suspend_count: i32,
    }
    extern "C" {
        static mach_task_self_: u32;
        fn task_info(task: u32, flavor: i32, info: *mut MachTaskBasicInfo, count: *mut u32) -> i32;
    }
    const MACH_TASK_BASIC_INFO: i32 = 20;
    let mut info = MachTaskBasicInfo::default();
    let mut count = (std::mem::size_of::<MachTaskBasicInfo>() / 4) as u32;
    // SAFETY: a correctly sized out-struct for MACH_TASK_BASIC_INFO.
    let ok = unsafe { task_info(mach_task_self_, MACH_TASK_BASIC_INFO, &mut info, &mut count) } == 0;
    if ok {
        info.resident_size as f64 / 1_048_576.0
    } else {
        0.0
    }
}

#[cfg(not(target_os = "macos"))]
fn rss_mb() -> f64 {
    0.0
}
