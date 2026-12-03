//! Media keys and Now Playing for the mpv path (an M2 leftover): `souvlaki` drives MPNowPlayingInfoCenter /
//! MPRemoteCommandCenter on macOS, SMTC on Windows and MPRIS on Linux. The webview's `navigator.mediaSession` only
//! works while an HTML video plays (hls.js), so the player also reports here and gets `media-key` events back.
//! The controls live on the main thread (Cocoa and SMTC want that).

use std::{cell::RefCell, time::Duration};

use serde::Deserialize;
use souvlaki::{MediaControlEvent, MediaControls, MediaMetadata, MediaPlayback, MediaPosition, PlatformConfig};
use specta::Type;
use tauri::{AppHandle, Emitter, Runtime};

pub const EVENT_MEDIA_KEY: &str = "media-key";

thread_local! {
    static CONTROLS: RefCell<Option<MediaControls>> = const { RefCell::new(None) };
}

/// Creates the controls on the main thread (call from `setup`).
pub fn init<R: Runtime>(app: &tauri::App<R>) {
    #[cfg(target_os = "windows")]
    let hwnd = {
        use tauri::Manager;
        app.get_webview_window("main").and_then(|w| w.hwnd().ok()).map(|h| h.0)
    };
    #[cfg(not(target_os = "windows"))]
    let hwnd = None;
    let config = PlatformConfig {
        dbus_name: "app.yorin.desktop",
        display_name: "Yorin",
        hwnd,
    };
    let Ok(mut controls) = MediaControls::new(config) else {
        return;
    };
    let handle = app.handle().clone();
    let attached = controls.attach(move |event: MediaControlEvent| {
        let name = match event {
            MediaControlEvent::Play => "play".to_string(),
            MediaControlEvent::Pause => "pause".into(),
            MediaControlEvent::Toggle => "toggle".into(),
            MediaControlEvent::Next => "next".into(),
            MediaControlEvent::Previous => "previous".into(),
            MediaControlEvent::Stop => "pause".into(),
            MediaControlEvent::Seek(souvlaki::SeekDirection::Forward) => "forward".into(),
            MediaControlEvent::Seek(souvlaki::SeekDirection::Backward) => "backward".into(),
            MediaControlEvent::SeekBy(souvlaki::SeekDirection::Forward, _) => "forward".into(),
            MediaControlEvent::SeekBy(souvlaki::SeekDirection::Backward, _) => "backward".into(),
            MediaControlEvent::SetPosition(MediaPosition(at)) => format!("seek:{}", at.as_secs_f64()),
            _ => return,
        };
        let _ = handle.emit(EVENT_MEDIA_KEY, name);
    });
    if attached.is_ok() {
        CONTROLS.with(|c| *c.borrow_mut() = Some(controls));
    }
}

#[derive(Debug, Clone, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct NowPlaying {
    pub title: String,
    pub artist: Option<String>,
    /// An http(s) image URL (the OS fetches it itself).
    pub cover_url: Option<String>,
    pub duration_s: Option<f64>,
    pub position_s: Option<f64>,
    pub playing: bool,
}

/// What's playing (on open, play/pause and seeks); `None` clears it when the player closes.
#[tauri::command]
#[specta::specta]
pub fn media_keys_update<R: Runtime>(app: AppHandle<R>, now: Option<NowPlaying>) {
    let _ = app.run_on_main_thread(move || {
        CONTROLS.with(|c| {
            let mut guard = c.borrow_mut();
            let Some(controls) = guard.as_mut() else { return };
            match &now {
                None => {
                    let _ = controls.set_playback(MediaPlayback::Stopped);
                }
                Some(n) => {
                    let cover = n
                        .cover_url
                        .as_deref()
                        .filter(|u| u.starts_with("http://") || u.starts_with("https://"));
                    let _ = controls.set_metadata(MediaMetadata {
                        title: Some(&n.title),
                        artist: n.artist.as_deref(),
                        album: None,
                        cover_url: cover,
                        duration: n.duration_s.filter(|d| *d > 0.0).map(Duration::from_secs_f64),
                    });
                    let progress = n.position_s.map(|p| MediaPosition(Duration::from_secs_f64(p.max(0.0))));
                    let _ = controls.set_playback(if n.playing {
                        MediaPlayback::Playing { progress }
                    } else {
                        MediaPlayback::Paused { progress }
                    });
                }
            }
        });
    });
}
