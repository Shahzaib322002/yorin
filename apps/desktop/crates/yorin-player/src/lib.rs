//! Yorin's player core (plan §3): libmpv, loaded at runtime, driven through its client API, with the video drawn
//! through the render API into a native surface under the webview (macOS: a `CAOpenGLLayer` below the
//! `WKWebView`, option A of §3.1). The Svelte controls sit on top in the webview and talk to this crate through
//! the app's commands. When libmpv can't be loaded the app falls back to hls.js in the webview (option D).
//!
//! Windows (option B without a second window): mpv draws with its own `vo=gpu` into a child of the main window's HWND
//! (`wid`), below the transparent WebView2 of that (already transparent, Mica) window; the corner mini player is the
//! `video-margin-ratio-*` properties rather than a moved surface (`Player::start_embedded`, `Player::set_video_rect`).

mod ffi;
#[cfg(target_os = "macos")]
pub mod macos;
#[cfg(any(windows, target_os = "macos", test))]
mod x509;

use std::collections::HashMap;
use std::ffi::{c_char, c_int, CStr, CString};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock, RwLock};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};

pub use ffi::Api;

#[derive(Debug, thiserror::Error)]
pub enum Error {
    #[error("libmpv is not available: {0}")]
    Unavailable(String),
    #[error("mpv: {0}")]
    Mpv(String),
    #[error("the player was closed")]
    Closed,
}

pub type Result<T> = std::result::Result<T, Error>;

// ---------------------------------------------------------------------------------------------------------------
// Loading libmpv

static API: OnceLock<std::result::Result<Api, String>> = OnceLock::new();

/// Where libmpv may be, most specific first: `YORIN_LIBMPV`, next to the app (bundle `Frameworks`, the exe folder),
/// the developer copy in `~/.yorin/dev-libmpv/<os>/`, then the system loader's search path.
pub fn libmpv_candidates() -> Vec<PathBuf> {
    let mut out = Vec::new();
    if let Some(p) = std::env::var_os("YORIN_LIBMPV") {
        out.push(PathBuf::from(p));
    }
    // Release builds bundle media-kit's LGPL build, which is named `libmpv.dylib` (scripts/fetch-libmpv.sh).
    let names: &[&str] = if cfg!(target_os = "macos") {
        &["libmpv.2.dylib", "libmpv.dylib"]
    } else if cfg!(windows) {
        &["libmpv-2.dll", "mpv-2.dll"]
    } else {
        &["libmpv.so.2"]
    };
    if let Some(dir) = std::env::current_exe()
        .ok()
        .and_then(|e| e.parent().map(Path::to_path_buf))
    {
        for n in names {
            out.push(dir.join("../Frameworks").join(n));
            out.push(dir.join(n));
            out.push(dir.join("lib").join(n));
        }
    }
    if let Some(home) = std::env::var_os("HOME").or_else(|| std::env::var_os("USERPROFILE")) {
        let os = if cfg!(target_os = "macos") {
            "macos"
        } else if cfg!(windows) {
            "windows"
        } else {
            "linux"
        };
        for n in names {
            out.push(Path::new(&home).join(".yorin/dev-libmpv").join(os).join(n));
        }
    }
    if cfg!(target_os = "macos") {
        out.push("/opt/homebrew/lib/libmpv.2.dylib".into());
        out.push("/usr/local/lib/libmpv.2.dylib".into());
    }
    for n in names {
        out.push(PathBuf::from(n));
    }
    out
}

/// The loaded libmpv, loading it on first use. The error says every place that was tried.
pub fn api() -> Result<&'static Api> {
    API.get_or_init(|| {
        let mut tried = Vec::new();
        for path in libmpv_candidates() {
            let bare = path.components().count() == 1;
            if !bare && !path.exists() {
                continue;
            }
            // SAFETY: loading libmpv runs its initialisers, which have no preconditions.
            match unsafe { Api::load(&path) } {
                Ok(api) => return Ok(api),
                Err(e) => tried.push(format!("{}: {e}", path.display())),
            }
        }
        Err(if tried.is_empty() {
            "libmpv not found".into()
        } else {
            tried.join("; ")
        })
    })
    .as_ref()
    .map_err(|e| Error::Unavailable(e.clone()))
}

/// What the UI needs to pick an engine.
#[derive(Debug, Clone, Serialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Support {
    pub mpv: bool,
    /// The native surface exists on this OS (macOS and Windows; Linux is a later spike step).
    pub surface: bool,
    pub library: Option<String>,
    pub mpv_version: Option<String>,
    pub reason: Option<String>,
}

pub fn support() -> Support {
    let surface = cfg!(any(target_os = "macos", windows));
    match api() {
        Ok(api) => {
            let version = Mpv::new(&[("vo", "null"), ("ao", "null")])
                .ok()
                .and_then(|m| m.get_property("mpv-version"));
            Support {
                mpv: true,
                surface,
                library: Some(api.path.display().to_string()),
                mpv_version: version,
                reason: (!surface).then(|| "no native video surface on this OS yet".into()),
            }
        }
        Err(e) => Support {
            mpv: false,
            surface,
            library: None,
            mpv_version: None,
            reason: Some(e.to_string()),
        },
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The mpv handle

/// One mpv core. The client API is thread-safe; the handle is nulled (under the write lock) when destroyed so a
/// late call is an error, not a use-after-free.
pub struct Mpv {
    api: &'static Api,
    handle: RwLock<*mut ffi::MpvHandle>,
}

// SAFETY: libmpv's client API may be called from any thread; destruction is serialised by the RwLock.
unsafe impl Send for Mpv {}
unsafe impl Sync for Mpv {}

/// `MPV_ERROR_OPTION_NOT_FOUND`.
const OPTION_NOT_FOUND: c_int = -5;
/// Options that only exist in some libmpv builds (script-backed ones are missing without Lua).
/// `background-color` is newer than the bundled Windows libmpv (0.36), whose background is black by default anyway.
const OPTIONAL: &[&str] = &["osc", "ytdl", "background-color"];

fn cstr(s: &str) -> CString {
    CString::new(s.replace('\0', "")).expect("no NULs")
}

impl Mpv {
    /// Creates and initialises a core with `options` (set before init, as mpv requires for some).
    pub fn new(options: &[(&str, &str)]) -> Result<Mpv> {
        let api = api()?;
        set_c_numeric_locale();
        // SAFETY: plain libmpv calls on a handle we own.
        unsafe {
            let handle = (api.create)();
            if handle.is_null() {
                return Err(Error::Mpv("mpv_create failed".into()));
            }
            let mpv = Mpv {
                api,
                handle: RwLock::new(handle),
            };
            for (k, v) in options {
                let name = *k;
                let (k, v) = (cstr(k), cstr(v));
                let code = (api.set_option_string)(handle, k.as_ptr(), v.as_ptr());
                // Builds without Lua (the bundled LGPL libmpv) have no OSC or ytdl hook: nothing to switch off.
                if code == OPTION_NOT_FOUND && OPTIONAL.contains(&name) {
                    continue;
                }
                mpv.check(code)
                    .map_err(|e| Error::Mpv(format!("option {}: {e}", k.to_string_lossy())))?;
            }
            mpv.check((api.initialize)(handle))?;
            Ok(mpv)
        }
    }

    fn check(&self, code: c_int) -> Result<()> {
        if code >= 0 {
            return Ok(());
        }
        // SAFETY: mpv_error_string returns a static string for any code.
        let msg = unsafe { CStr::from_ptr((self.api.error_string)(code)) };
        Err(Error::Mpv(msg.to_string_lossy().into_owned()))
    }

    fn with<T>(&self, f: impl FnOnce(*mut ffi::MpvHandle) -> Result<T>) -> Result<T> {
        let h = *self.handle.read().unwrap();
        if h.is_null() {
            return Err(Error::Closed);
        }
        f(h)
    }

    pub fn raw(&self) -> *mut ffi::MpvHandle {
        *self.handle.read().unwrap()
    }

    pub fn api(&self) -> &'static Api {
        self.api
    }

    pub fn command(&self, args: &[&str]) -> Result<()> {
        let owned: Vec<CString> = args.iter().map(|a| cstr(a)).collect();
        let mut ptrs: Vec<*const c_char> = owned.iter().map(|c| c.as_ptr()).collect();
        ptrs.push(std::ptr::null());
        // SAFETY: a NULL-terminated array of C strings that outlive the call.
        self.with(|h| self.check(unsafe { (self.api.command)(h, ptrs.as_mut_ptr()) }))
    }

    /// Runs a command without waiting for it (the reply is an `MPV_EVENT_COMMAND_REPLY`, which we ignore). For
    /// commands that can take long, such as `sub-add` of a URL: `mpv_command` blocks until the file is downloaded.
    pub fn command_async(&self, args: &[&str]) -> Result<()> {
        let owned: Vec<CString> = args.iter().map(|a| cstr(a)).collect();
        let mut ptrs: Vec<*const c_char> = owned.iter().map(|c| c.as_ptr()).collect();
        ptrs.push(std::ptr::null());
        // SAFETY: as in `command`; mpv copies the arguments before returning.
        self.with(|h| self.check(unsafe { (self.api.command_async)(h, 0, ptrs.as_mut_ptr()) }))
    }

    /// A numeric property read now (`None` when unavailable or not a number).
    pub fn get_f64(&self, name: &str) -> Option<f64> {
        self.get_property(name).and_then(|v| v.trim().parse().ok())
    }

    pub fn set_property(&self, name: &str, value: &str) -> Result<()> {
        let (n, v) = (cstr(name), cstr(value));
        // SAFETY: valid C strings for the duration of the call.
        self.with(|h| self.check(unsafe { (self.api.set_property_string)(h, n.as_ptr(), v.as_ptr()) }))
    }

    pub fn get_property(&self, name: &str) -> Option<String> {
        let n = cstr(name);
        self.with(|h| {
            // SAFETY: the returned string is owned by us and released with mpv_free.
            unsafe {
                let p = (self.api.get_property_string)(h, n.as_ptr());
                if p.is_null() {
                    return Ok(None);
                }
                let s = CStr::from_ptr(p).to_string_lossy().into_owned();
                (self.api.free)(p.cast());
                Ok(Some(s))
            }
        })
        .ok()
        .flatten()
    }

    fn observe(&self, id: u64, name: &str, format: c_int) -> Result<()> {
        let n = cstr(name);
        // SAFETY: valid handle and C string.
        self.with(|h| self.check(unsafe { (self.api.observe_property)(h, id, n.as_ptr(), format) }))
    }

    /// Destroys the core (blocking until mpv has shut down). Later calls fail with `Closed`.
    fn destroy(&self) {
        let mut h = self.handle.write().unwrap();
        if !h.is_null() {
            // SAFETY: no other call can be running: they hold the read lock.
            unsafe { (self.api.terminate_destroy)(*h) };
            *h = std::ptr::null_mut();
        }
    }
}

impl Drop for Mpv {
    fn drop(&mut self) {
        self.destroy();
    }
}

/// mpv refuses to start under a locale whose decimal separator isn't '.', so pin LC_NUMERIC to "C".
fn set_c_numeric_locale() {
    extern "C" {
        fn setlocale(category: c_int, locale: *const c_char) -> *mut c_char;
    }
    #[cfg(any(target_os = "macos", windows))]
    const LC_NUMERIC: c_int = 4;
    #[cfg(not(any(target_os = "macos", windows)))]
    const LC_NUMERIC: c_int = 1;
    // SAFETY: setlocale with a static C string.
    unsafe {
        setlocale(LC_NUMERIC, c"C".as_ptr());
    }
}

/// `video-margin-ratio-{left,top,right,bottom}` for a rectangle in window fractions; `None` when it's off the window.
fn video_margins(rect: Option<(f64, f64, f64, f64)>) -> Option<[f64; 4]> {
    let Some((x, y, w, h)) = rect else {
        return Some([0.0; 4]);
    };
    let (l, t, r, b) = (x.max(0.0), y.max(0.0), (x + w).min(1.0), (y + h).min(1.0));
    if r - l <= 0.001 || b - t <= 0.001 {
        return None;
    }
    Some([l, t, 1.0 - r, 1.0 - b])
}

// ---------------------------------------------------------------------------------------------------------------
// Requests, commands and events (the shapes the UI sees)

#[derive(Debug, Clone, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct SubtitleRef {
    pub url: String,
    pub title: Option<String>,
    pub lang: Option<String>,
}

/// One stream to play, with the request headers its host needs (sent on every request: playlist, segments, keys,
/// subtitles).
#[derive(Debug, Clone, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct PlayRequest {
    pub url: String,
    #[serde(default)]
    pub headers: HashMap<String, String>,
    pub user_agent: Option<String>,
    pub referrer: Option<String>,
    #[serde(default)]
    pub subtitles: Vec<SubtitleRef>,
    pub start: Option<f64>,
    /// The audio output (an `AudioDevice::id`); None, or one that isn't connected, plays to the system default.
    #[serde(default)]
    pub audio_device: Option<String>,
}

#[derive(Debug, Clone, Deserialize, specta::Type)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum PlayerCommand {
    Play,
    Pause,
    TogglePause,
    Seek {
        seconds: f64,
        relative: bool,
    },
    SetAudio {
        id: Option<i32>,
    },
    SetSubtitle {
        id: Option<i32>,
    },
    SetVolume {
        volume: f64,
    },
    SetSpeed {
        speed: f64,
    },
    SetSubtitleDelay {
        seconds: f64,
    },
    SetSubtitleStyle {
        style: SubtitleStyle,
    },
    /// Moves the sound to another output while playing (None: the system default).
    SetAudioDevice {
        id: Option<String>,
    },
}

/// An audio output mpv can play to: its `audio-device` value (`wasapi/{…}`, `coreaudio/…`) and the system's name.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct AudioDevice {
    pub id: String,
    pub name: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub enum SubtitleWeight {
    Regular,
    Medium,
    Semibold,
    Bold,
    Heavy,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub enum SubtitleColor {
    White,
    Yellow,
    Cyan,
    Green,
    Pink,
    Gray,
}

impl SubtitleColor {
    /// The iOS swatches (`SubtitleColor.color`), as in `src/lib/player/subtitles.ts`.
    fn rgb(self) -> &'static str {
        match self {
            Self::White => "FFFFFF",
            Self::Yellow => "FFEB4D",
            Self::Cyan => "73EBFF",
            Self::Green => "8CFF8C",
            Self::Pink => "FF99D9",
            Self::Gray => "CCCCCC",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub enum SubtitleEdge {
    None,
    Soft,
    Outline,
    Shadow,
}

/// The app's subtitle style (`src/lib/player/subtitles.ts`, iOS `SubtitleStyle`).
#[derive(Debug, Clone, Copy, PartialEq, Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct SubtitleStyle {
    /// Points at an 800 px wide video.
    pub size: f64,
    pub weight: SubtitleWeight,
    pub color: SubtitleColor,
    /// Box opacity, 0…1.
    pub background: f64,
    pub edge: SubtitleEdge,
    /// Bottom margin as a fraction of the height, 0…0.4.
    pub position: f64,
    /// Styled (ASS/SSA) subtitles take the style too; off keeps their own look.
    pub override_ass: bool,
}

/// mpv's `sub-*` options for `style`. They style every text subtitle (SRT, WebVTT: mpv draws them with a default
/// ASS style built from these) and, with `override_ass`, styled ASS too (`sub-ass-override=force`). mpv measures
/// sizes in pixels of a 720 px high frame: the app's points at 800 px wide (a 450 px high 16:9 frame) are ×1.6.
pub fn subtitle_options(style: &SubtitleStyle) -> Vec<(&'static str, String)> {
    const UNIT: f64 = 720.0 / 450.0;
    let fmt = |v: f64| format!("{:.2}", v);
    let size = style.size.clamp(12.0, 40.0);
    let back = (style.background.clamp(0.0, 1.0) * 255.0).round() as u8;
    // (border size, border colour, blur, shadow offset), in points like the iOS edge styles.
    let (border, border_color, blur, shadow) = match style.edge {
        SubtitleEdge::None => (0.0, "#FF000000", 0.0, 0.0),
        SubtitleEdge::Soft => (1.6, "#26000000", 2.5, 0.0),
        SubtitleEdge::Outline => (1.25, "#FF000000", 0.0, 0.0),
        SubtitleEdge::Shadow => (0.0, "#FF000000", 0.8, 1.6),
    };
    vec![
        ("sub-font-size", fmt(size * UNIT)),
        (
            "sub-bold",
            if matches!(
                style.weight,
                SubtitleWeight::Semibold | SubtitleWeight::Bold | SubtitleWeight::Heavy
            ) {
                "yes"
            } else {
                "no"
            }
            .into(),
        ),
        ("sub-color", format!("#FF{}", style.color.rgb())),
        ("sub-border-size", fmt(border * UNIT)),
        ("sub-border-color", border_color.into()),
        ("sub-blur", fmt(blur)),
        ("sub-shadow-offset", fmt(shadow * UNIT)),
        ("sub-shadow-color", "#E6000000".into()),
        ("sub-back-color", format!("#{back:02X}000000")),
        (
            "sub-border-style",
            if back > 0 {
                "background-box"
            } else {
                "outline-and-shadow"
            }
            .into(),
        ),
        (
            "sub-margin-y",
            format!("{}", (style.position.clamp(0.0, 0.4) * 720.0).round()),
        ),
        (
            "sub-ass-override",
            if style.override_ass { "force" } else { "scale" }.into(),
        ),
    ]
}

/// Options that older libmpv builds don't have (`sub-border-style` arrived in mpv 0.38): skipped there.
const OPTIONAL_SUB_OPTIONS: &[&str] = &["sub-border-style"];

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Track {
    pub id: i32,
    /// "video", "audio" or "sub".
    #[serde(rename = "type")]
    pub kind: String,
    pub title: Option<String>,
    pub lang: Option<String>,
    #[serde(default)]
    pub selected: bool,
    #[serde(default)]
    pub external: bool,
    pub codec: Option<String>,
}

#[derive(Debug, Clone, Serialize, specta::Type)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum PlayerEvent {
    Loading,
    Loaded {
        duration: f64,
    },
    /// Position at most 4 times a second (plan §2.12); the seek bar interpolates in between.
    Tick {
        position: f64,
        duration: f64,
        buffered: f64,
    },
    Paused {
        paused: bool,
    },
    Buffering {
        buffering: bool,
    },
    Tracks {
        tracks: Vec<Track>,
    },
    Ended {
        error: Option<String>,
    },
}

/// Parses mpv's `track-list` (JSON when read as a string).
pub fn parse_tracks(json: &str) -> Vec<Track> {
    serde_json::from_str::<Vec<Track>>(json).unwrap_or_default()
}

/// mpv's `http-header-fields`: a comma-separated list, so commas inside values are escaped.
pub fn header_fields(headers: &HashMap<String, String>) -> String {
    let mut pairs: Vec<_> = headers.iter().collect();
    pairs.sort();
    pairs
        .into_iter()
        .map(|(k, v)| format!("{}: {}", k.trim(), v.trim()).replace(',', "\\,"))
        .collect::<Vec<_>>()
        .join(",")
}

/// mpv's `audio-device-list` (JSON) as the outputs to offer. "auto" is left out (the app's "System default"), and
/// only the first driver's devices are kept: mpv lists the same speakers once per audio driver it was built with.
pub fn parse_audio_devices(json: &str) -> Vec<AudioDevice> {
    #[derive(Deserialize)]
    struct Entry {
        name: String,
        #[serde(default)]
        description: String,
    }
    let entries: Vec<Entry> = serde_json::from_str(json).unwrap_or_default();
    let driver = |id: &str| id.split_once('/').map(|(d, _)| d.to_owned());
    let Some(first) = entries.iter().find_map(|e| driver(&e.name)) else {
        return Vec::new();
    };
    entries
        .into_iter()
        .filter(|e| driver(&e.name).as_deref() == Some(first.as_str()))
        .map(|e| AudioDevice {
            name: match e.description.trim() {
                "" => e.name.clone(),
                d => d.to_owned(),
            },
            id: e.name,
        })
        .collect()
}

/// The `audio-device` value for a wanted output: itself while it's connected, otherwise "auto".
pub fn device_or_auto<'a>(devices: &[AudioDevice], wanted: Option<&'a str>) -> &'a str {
    match wanted {
        Some(id) if devices.iter().any(|d| d.id == id) => id,
        _ => "auto",
    }
}

/// The audio outputs, read from a short-lived core (for Settings while nothing plays).
pub fn list_audio_devices() -> Result<Vec<AudioDevice>> {
    let mpv = Mpv::new(&[("vo", "null"), ("idle", "yes"), ("terminal", "no")])?;
    Ok(mpv
        .get_property("audio-device-list")
        .map(|json| parse_audio_devices(&json))
        .unwrap_or_default())
}

// ---------------------------------------------------------------------------------------------------------------
// The player: one mpv core plus its event thread

const OBS_TIME: u64 = 1;
const OBS_DURATION: u64 = 2;
const OBS_PAUSE: u64 = 3;
const OBS_TRACKS: u64 = 4;
const OBS_CACHE_WAIT: u64 = 5;
const OBS_CACHE_TIME: u64 = 6;

pub struct Player {
    mpv: Arc<Mpv>,
    pending_subs: Arc<Mutex<Vec<SubtitleRef>>>,
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
}

/// A PEM bundle of the system's trusted roots for mpv's `tls-ca-file`, written once per run. The bundled Windows and
/// macOS libmpv use mbedtls, which has no root store: without this every https stream fails with "loading failed"
/// (macOS falls back to the system's /etc/ssl/cert.pem). Linux plays through the webview, so it returns None there.
/// Roots mbedtls can't load are left out: a single one fails every https stream (`x509.rs`).
fn ca_file() -> Option<&'static str> {
    #[cfg(any(windows, target_os = "macos"))]
    {
        static CA: OnceLock<Option<String>> = OnceLock::new();
        CA.get_or_init(|| {
            let certs = rustls_native_certs::load_native_certs().certs;
            let (kept, skipped): (Vec<_>, Vec<_>) = certs.iter().partition(|c| x509::mbedtls_accepts(c.as_ref()));
            if !skipped.is_empty() {
                let names: Vec<String> = skipped
                    .iter()
                    .map(|c| x509::common_name(c.as_ref()).unwrap_or_else(|| "?".into()))
                    .collect();
                eprintln!(
                    "player: {} of {} trusted roots left out of mpv's CA file (mbedtls can't load them): {}",
                    skipped.len(),
                    certs.len(),
                    names.join(", ")
                );
            }
            if kept.is_empty() {
                return system_bundle();
            }
            let mut pem = String::new();
            for c in &kept {
                pem.push_str("-----BEGIN CERTIFICATE-----\n");
                for line in base64(c.as_ref()).as_bytes().chunks(64) {
                    pem.push_str(std::str::from_utf8(line).ok()?);
                    pem.push('\n');
                }
                pem.push_str("-----END CERTIFICATE-----\n");
            }
            let path = std::env::temp_dir().join("yorin-mpv-roots.pem");
            match std::fs::write(&path, pem) {
                Ok(()) => path.to_str().map(str::to_owned),
                Err(_) => system_bundle(),
            }
        })
        .as_deref()
    }
    #[cfg(not(any(windows, target_os = "macos")))]
    {
        None
    }
}

/// The OS's own PEM bundle, when it has one (macOS ships /etc/ssl/cert.pem).
#[cfg(any(windows, target_os = "macos"))]
fn system_bundle() -> Option<String> {
    let path = std::path::Path::new("/etc/ssl/cert.pem");
    (cfg!(target_os = "macos") && path.is_file()).then(|| path.to_string_lossy().into_owned())
}

#[cfg_attr(not(any(windows, target_os = "macos", test)), allow(dead_code))]
fn base64(bytes: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for c in bytes.chunks(3) {
        let n = (c[0] as u32) << 16 | (*c.get(1).unwrap_or(&0) as u32) << 8 | *c.get(2).unwrap_or(&0) as u32;
        for i in 0..4 {
            out.push(if i <= c.len() {
                T[(n >> (18 - 6 * i)) as usize & 63] as char
            } else {
                '='
            });
        }
    }
    out
}

impl Player {
    /// Starts a core with the render API as its video output (`vo=libmpv`); `headless` uses no video at all (tests).
    pub fn start(headless: bool, on_event: impl Fn(PlayerEvent) + Send + 'static) -> Result<Player> {
        let vo = if headless { "null" } else { "libmpv" };
        Self::start_with(&[("vo", vo)], on_event)
    }

    /// Starts a core that draws with its own GPU output into a child of the native window `wid` (an HWND on
    /// Windows), which sits below a transparent webview.
    pub fn start_embedded(wid: i64, on_event: impl Fn(PlayerEvent) + Send + 'static) -> Result<Player> {
        let wid = wid.to_string();
        Self::start_with(
            &[("vo", "gpu"), ("wid", &wid), ("background-color", "#000000")],
            on_event,
        )
    }

    fn start_with(video: &[(&str, &str)], on_event: impl Fn(PlayerEvent) + Send + 'static) -> Result<Player> {
        let mut options = video.to_vec();
        options.extend_from_slice(&[
            ("hwdec", "auto-safe"),
            ("idle", "yes"),
            ("keep-open", "yes"),
            ("terminal", "no"),
            ("osc", "no"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            ("ytdl", "no"),
            ("cache", "yes"),
            ("demuxer-max-bytes", "150MiB"),
            ("demuxer-readahead-secs", "60"),
            ("volume-max", "200"),
            ("sub-auto", "no"),
        ]);
        // The Windows libmpv's FFmpeg uses mbedtls, which has no root certificates of its own: without a CA file
        // every https stream fails with "loading failed". Hand it the roots Windows trusts.
        match ca_file() {
            Some(path) => options.extend_from_slice(&[("tls-verify", "yes"), ("tls-ca-file", path)]),
            None if cfg!(windows) => options.push(("tls-verify", "no")),
            None => options.push(("tls-verify", "yes")),
        }
        // Debug builds: `YORIN_MPV_LOG=<file>` writes mpv's own log there (FFmpeg's network, TLS and demuxer errors
        // behind a bare "loading failed").
        let log_file = std::env::var("YORIN_MPV_LOG").ok().filter(|_| cfg!(debug_assertions));
        if let Some(path) = log_file.as_deref() {
            options.push(("log-file", path));
        }
        let mpv = Arc::new(Mpv::new(&options)?);
        mpv.observe(OBS_TIME, "time-pos", ffi::FORMAT_DOUBLE)?;
        mpv.observe(OBS_DURATION, "duration", ffi::FORMAT_DOUBLE)?;
        mpv.observe(OBS_PAUSE, "pause", ffi::FORMAT_FLAG)?;
        mpv.observe(OBS_TRACKS, "track-list", ffi::FORMAT_STRING)?;
        mpv.observe(OBS_CACHE_WAIT, "paused-for-cache", ffi::FORMAT_FLAG)?;
        mpv.observe(OBS_CACHE_TIME, "demuxer-cache-time", ffi::FORMAT_DOUBLE)?;

        let pending_subs = Arc::new(Mutex::new(Vec::<SubtitleRef>::new()));
        let stop = Arc::new(AtomicBool::new(false));
        let thread = {
            let (mpv, subs, stop) = (mpv.clone(), pending_subs.clone(), stop.clone());
            std::thread::Builder::new()
                .name("mpv-events".into())
                .spawn(move || event_loop(&mpv, &subs, &stop, on_event))
                .map_err(|e| Error::Mpv(e.to_string()))?
        };
        Ok(Player {
            mpv,
            pending_subs,
            stop,
            thread: Some(thread),
        })
    }

    pub fn mpv(&self) -> &Arc<Mpv> {
        &self.mpv
    }

    /// Puts the video of an embedded core (`start_embedded`) into `rect` (x, y, width, height as fractions of the
    /// window), or back to the whole window with `None`. A rectangle off the window changes nothing: the page covers
    /// the video there anyway.
    pub fn set_video_rect(&self, rect: Option<(f64, f64, f64, f64)>) -> Result<()> {
        let Some(margins) = video_margins(rect) else {
            return Ok(());
        };
        for (side, v) in ["left", "top", "right", "bottom"].into_iter().zip(margins) {
            self.mpv
                .set_property(&format!("video-margin-ratio-{side}"), &format!("{v:.5}"))?;
        }
        Ok(())
    }

    pub fn load(&self, req: &PlayRequest) -> Result<()> {
        let m = &self.mpv;
        m.set_property("http-header-fields", &header_fields(&req.headers))?;
        m.set_property("user-agent", req.user_agent.as_deref().unwrap_or("Yorin"))?;
        m.set_property("referrer", req.referrer.as_deref().unwrap_or(""))?;
        m.set_property(
            "start",
            &req.start.map(|s| format!("{s}")).unwrap_or_else(|| "none".into()),
        )?;
        *self.pending_subs.lock().unwrap() = req.subtitles.clone();
        self.set_audio_device(req.audio_device.as_deref())?;
        m.set_property("pause", "no")?;
        m.command(&["loadfile", &req.url, "replace"])
    }

    /// The audio outputs this core can play to.
    pub fn audio_devices(&self) -> Vec<AudioDevice> {
        self.mpv
            .get_property("audio-device-list")
            .map(|json| parse_audio_devices(&json))
            .unwrap_or_default()
    }

    /// Plays to `id` if it's connected, else to the system default. Unchanged values are left alone: setting
    /// `audio-device` reopens the output.
    fn set_audio_device(&self, id: Option<&str>) -> Result<()> {
        let target = device_or_auto(&self.audio_devices(), id);
        if self.mpv.get_property("audio-device").as_deref() == Some(target) {
            return Ok(());
        }
        self.mpv.set_property("audio-device", target)
    }

    pub fn send(&self, cmd: &PlayerCommand) -> Result<()> {
        let m = &self.mpv;
        let id = |id: &Option<i32>| id.map(|i| i.to_string()).unwrap_or_else(|| "no".into());
        match cmd {
            PlayerCommand::Play => m.set_property("pause", "no"),
            PlayerCommand::Pause => m.set_property("pause", "yes"),
            PlayerCommand::TogglePause => m.command(&["cycle", "pause"]),
            PlayerCommand::Seek { seconds, relative } => m.command(&[
                "seek",
                &seconds.to_string(),
                if *relative { "relative" } else { "absolute" },
            ]),
            PlayerCommand::SetAudio { id: i } => m.set_property("aid", &id(i)),
            PlayerCommand::SetSubtitle { id: i } => m.set_property("sid", &id(i)),
            PlayerCommand::SetVolume { volume } => m.set_property("volume", &volume.clamp(0.0, 200.0).to_string()),
            PlayerCommand::SetSpeed { speed } => m.set_property("speed", &speed.clamp(0.25, 4.0).to_string()),
            PlayerCommand::SetSubtitleDelay { seconds } => m.set_property("sub-delay", &seconds.to_string()),
            PlayerCommand::SetAudioDevice { id } => self.set_audio_device(id.as_deref()),
            PlayerCommand::SetSubtitleStyle { style } => {
                for (name, value) in subtitle_options(style) {
                    match m.set_property(name, &value) {
                        Err(_) if OPTIONAL_SUB_OPTIONS.contains(&name) => {}
                        other => other?,
                    }
                }
                Ok(())
            }
        }
    }

    /// Rough numbers for the stats overlay and the spike's measurements.
    pub fn stats(&self) -> HashMap<String, String> {
        [
            "hwdec-current",
            "video-codec",
            "width",
            "height",
            "estimated-vf-fps",
            "frame-drop-count",
            "decoder-frame-drop-count",
            "audio-codec-name",
            "file-format",
            "demuxer-cache-duration",
        ]
        .iter()
        .filter_map(|k| self.mpv.get_property(k).map(|v| (k.to_string(), v)))
        .collect()
    }

    /// Stops playback and destroys the core. Any render context on this core must be freed before.
    pub fn shutdown(mut self) {
        self.stop.store(true, Ordering::SeqCst);
        let h = self.mpv.raw();
        if !h.is_null() {
            // SAFETY: wakes mpv_wait_event so the thread sees `stop`.
            unsafe { (self.mpv.api.wakeup)(h) };
        }
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
        self.mpv.destroy();
    }
}

impl Drop for Player {
    fn drop(&mut self) {
        if let Some(t) = self.thread.take() {
            self.stop.store(true, Ordering::SeqCst);
            let h = self.mpv.raw();
            if !h.is_null() {
                // SAFETY: as in `shutdown`.
                unsafe { (self.mpv.api.wakeup)(h) };
            }
            let _ = t.join();
        }
    }
}

/// What the ticks report about the file playing now. The core is reused across files (next episode, failover,
/// another source, an added subtitle), so everything resets when a file starts or ends: a tick never carries the
/// runtime of the file before (which made a resumed episode look finished), and an unknown runtime is 0, never a
/// stale or non-finite number.
#[derive(Debug, Default, Clone, Copy, PartialEq)]
struct Timeline {
    duration: f64,
    buffered: f64,
}

impl Timeline {
    fn file_changed(&mut self) {
        *self = Self::default();
    }

    /// mpv's `duration` changed; `None` when it became unavailable.
    fn set_duration(&mut self, d: Option<f64>) {
        self.duration = d.filter(|d| d.is_finite() && *d > 0.0).unwrap_or(0.0);
    }

    fn set_buffered(&mut self, b: Option<f64>) {
        self.buffered = b.filter(|b| b.is_finite() && *b > 0.0).unwrap_or(0.0);
    }

    /// The tick for a `time-pos` (none for a position that isn't a number).
    fn tick(&self, position: f64) -> Option<PlayerEvent> {
        position.is_finite().then(|| PlayerEvent::Tick {
            position: position.max(0.0),
            duration: self.duration,
            buffered: self.buffered,
        })
    }
}

fn event_loop(mpv: &Mpv, subs: &Mutex<Vec<SubtitleRef>>, stop: &AtomicBool, emit: impl Fn(PlayerEvent)) {
    let mut timeline = Timeline::default();
    let mut last_tick = Instant::now() - Duration::from_secs(1);
    let mut tracks: Vec<Track> = Vec::new();
    while !stop.load(Ordering::SeqCst) {
        let h = mpv.raw();
        if h.is_null() {
            break;
        }
        // SAFETY: only this thread waits on the handle; it stays valid until `shutdown` joins us.
        let ev = unsafe { &*(mpv.api.wait_event)(h, 0.5) };
        match ev.event_id {
            ffi::EVENT_SHUTDOWN => break,
            ffi::EVENT_START_FILE => {
                timeline.file_changed();
                emit(PlayerEvent::Loading);
            }
            ffi::EVENT_FILE_LOADED => {
                // Asynchronously: a synchronous `sub-add` downloads the file before it returns, and while this thread
                // waits nothing reaches the page (no Loaded, no ticks, no runtime) though mpv already plays. A slow
                // or dead subtitle host left a resumed episode playing under a spinner with "--:--".
                for s in subs.lock().unwrap().drain(..) {
                    let title = s.title.unwrap_or_else(|| "External".into());
                    let lang = s.lang.unwrap_or_default();
                    let _ = mpv.command_async(&["sub-add", &s.url, "auto", &title, &lang]);
                }
                // Read the runtime now rather than wait for its change event (mpv sends one only when the value
                // changes, and it can arrive in any order with START_FILE's reset).
                timeline.set_duration(mpv.get_f64("duration"));
                emit(PlayerEvent::Loaded {
                    duration: timeline.duration,
                });
                if let Some(tick) = mpv.get_f64("time-pos").and_then(|t| timeline.tick(t)) {
                    last_tick = Instant::now();
                    emit(tick);
                }
            }
            ffi::EVENT_END_FILE => {
                // SAFETY: END_FILE carries an mpv_event_end_file.
                let end = unsafe { &*(ev.data as *const ffi::MpvEventEndFile) };
                timeline.file_changed();
                if end.reason == ffi::END_FILE_REASON_ERROR {
                    // SAFETY: static string.
                    let msg = unsafe { CStr::from_ptr((mpv.api.error_string)(end.error)) };
                    emit(PlayerEvent::Ended {
                        error: Some(msg.to_string_lossy().into_owned()),
                    });
                } else {
                    emit(PlayerEvent::Ended { error: None });
                }
            }
            ffi::EVENT_SEEK => {
                last_tick = Instant::now() - Duration::from_secs(1);
            }
            // Playing again after a load or a seek (the resume point): the position and runtime now, not after the
            // next change event.
            ffi::EVENT_PLAYBACK_RESTART => {
                if timeline.duration <= 0.0 {
                    timeline.set_duration(mpv.get_f64("duration"));
                }
                last_tick = Instant::now() - Duration::from_secs(1);
                if let Some(tick) = mpv.get_f64("time-pos").and_then(|t| timeline.tick(t)) {
                    last_tick = Instant::now();
                    emit(tick);
                }
            }
            ffi::EVENT_PROPERTY_CHANGE => {
                // SAFETY: PROPERTY_CHANGE carries an mpv_event_property whose data matches `format`.
                let prop = unsafe { &*(ev.data as *const ffi::MpvEventProperty) };
                let double = || (prop.format == ffi::FORMAT_DOUBLE).then(|| unsafe { *(prop.data as *const f64) });
                let flag = || (prop.format == ffi::FORMAT_FLAG).then(|| unsafe { *(prop.data as *const c_int) != 0 });
                match ev.reply_userdata {
                    OBS_TIME => {
                        if let Some(tick) = double().and_then(|t| timeline.tick(t)) {
                            if last_tick.elapsed() >= Duration::from_millis(250) {
                                last_tick = Instant::now();
                                emit(tick);
                            }
                        }
                    }
                    OBS_DURATION => timeline.set_duration(double()),
                    OBS_CACHE_TIME => timeline.set_buffered(double()),
                    OBS_PAUSE => {
                        if let Some(p) = flag() {
                            emit(PlayerEvent::Paused { paused: p });
                        }
                    }
                    OBS_CACHE_WAIT => {
                        if let Some(b) = flag() {
                            emit(PlayerEvent::Buffering { buffering: b });
                        }
                    }
                    OBS_TRACKS if prop.format == ffi::FORMAT_STRING => {
                        // SAFETY: a `char **` for FORMAT_STRING.
                        let s = unsafe { CStr::from_ptr(*(prop.data as *const *const c_char)) };
                        let next = parse_tracks(&s.to_string_lossy());
                        if next != tracks {
                            tracks = next;
                            emit(PlayerEvent::Tracks { tracks: tracks.clone() });
                        }
                    }
                    _ => {}
                }
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn audio_devices_skip_auto_and_other_drivers() {
        let json = r#"[
            {"name":"auto","description":"Autoselect device"},
            {"name":"wasapi/{a}","description":"Speakers (Realtek(R) Audio)"},
            {"name":"wasapi/{b}","description":"LG TV (NVIDIA High Definition Audio)"},
            {"name":"wasapi/{c}","description":" "},
            {"name":"openal/Speakers","description":"OpenAL: Speakers"}
        ]"#;
        let devices = parse_audio_devices(json);
        let ids: Vec<_> = devices.iter().map(|d| d.id.as_str()).collect();
        assert_eq!(ids, ["wasapi/{a}", "wasapi/{b}", "wasapi/{c}"]);
        assert_eq!(devices[1].name, "LG TV (NVIDIA High Definition Audio)");
        assert_eq!(devices[2].name, "wasapi/{c}", "no description: the id");
        assert!(parse_audio_devices("not json").is_empty());
        assert!(parse_audio_devices(r#"[{"name":"auto","description":"Autoselect"}]"#).is_empty());
    }

    #[test]
    fn a_missing_audio_device_plays_to_the_default() {
        let devices = parse_audio_devices(r#"[{"name":"coreaudio/tv","description":"TV"}]"#);
        assert_eq!(device_or_auto(&devices, Some("coreaudio/tv")), "coreaudio/tv");
        assert_eq!(device_or_auto(&devices, Some("coreaudio/gone")), "auto");
        assert_eq!(device_or_auto(&devices, None), "auto");
    }

    /// Runs only where libmpv is available. The list comes from the system; it may be empty on a machine without
    /// sound hardware, but every entry is a real `driver/…` id.
    #[test]
    fn audio_devices_list_when_libmpv_is_present() {
        if api().is_err() {
            eprintln!("libmpv not found; skipped");
            return;
        }
        let devices = list_audio_devices().expect("list");
        eprintln!("audio devices: {}", devices.len());
        assert!(devices.iter().all(|d| d.id.contains('/') && !d.name.is_empty()));
    }

    #[test]
    fn base64_pads_like_pem() {
        assert_eq!(super::base64(b""), "");
        assert_eq!(super::base64(b"f"), "Zg==");
        assert_eq!(super::base64(b"fo"), "Zm8=");
        assert_eq!(super::base64(b"foo"), "Zm9v");
        assert_eq!(super::base64(b"foobar"), "Zm9vYmFy");
    }

    #[test]
    fn video_margins_follow_the_rect() {
        assert_eq!(video_margins(None), Some([0.0; 4]));
        assert_eq!(
            video_margins(Some((0.5, 0.5, 0.25, 0.25))),
            Some([0.5, 0.5, 0.25, 0.25])
        );
        // Clipped to the window; off the window changes nothing.
        assert_eq!(video_margins(Some((-0.25, 0.0, 0.5, 1.0))), Some([0.0, 0.0, 0.75, 0.0]));
        assert_eq!(video_margins(Some((-2.0, -2.0, 1.0, 1.0))), None);
    }

    #[test]
    fn header_fields_escape_commas_and_sort() {
        let h = HashMap::from([
            ("X-Token".to_string(), "a,b".to_string()),
            ("Origin".to_string(), "https://example.org".to_string()),
        ]);
        assert_eq!(header_fields(&h), "Origin: https://example.org,X-Token: a\\,b");
    }

    fn tick_duration(e: Option<PlayerEvent>) -> Option<f64> {
        match e {
            Some(PlayerEvent::Tick { duration, .. }) => Some(duration),
            _ => None,
        }
    }

    /// A reused core: the next file's first ticks used to carry the previous file's runtime, so a resume at 5 min
    /// into a movie after a 5 min clip read as "the end".
    #[test]
    fn ticks_never_carry_the_previous_files_runtime() {
        let mut t = Timeline::default();
        t.set_duration(Some(300.0));
        t.set_buffered(Some(40.0));
        assert_eq!(tick_duration(t.tick(290.0)), Some(300.0));
        t.file_changed();
        assert_eq!(
            tick_duration(t.tick(300.0)),
            Some(0.0),
            "unknown until mpv reports the new runtime"
        );
        t.set_duration(Some(7200.0));
        assert_eq!(tick_duration(t.tick(301.0)), Some(7200.0));
        // Unavailable or garbage runtimes read as unknown, not the last value.
        t.set_duration(None);
        assert_eq!(t.duration, 0.0);
        t.set_duration(Some(f64::NAN));
        assert_eq!(t.duration, 0.0);
        t.set_duration(Some(f64::INFINITY));
        assert_eq!(t.duration, 0.0);
        assert!(t.tick(f64::NAN).is_none());
    }

    fn options(style: &SubtitleStyle) -> HashMap<&'static str, String> {
        subtitle_options(style).into_iter().collect()
    }

    const DEFAULT_STYLE: SubtitleStyle = SubtitleStyle {
        size: 20.0,
        weight: SubtitleWeight::Semibold,
        color: SubtitleColor::White,
        background: 0.0,
        edge: SubtitleEdge::Outline,
        position: 0.04,
        override_ass: false,
    };

    #[test]
    fn the_default_style_maps_to_mpv_options() {
        let o = options(&DEFAULT_STYLE);
        assert_eq!(o["sub-font-size"], "32.00");
        assert_eq!(o["sub-bold"], "yes");
        assert_eq!(o["sub-color"], "#FFFFFFFF");
        assert_eq!(o["sub-border-size"], "2.00");
        assert_eq!(o["sub-shadow-offset"], "0.00");
        assert_eq!(o["sub-back-color"], "#00000000");
        assert_eq!(o["sub-border-style"], "outline-and-shadow");
        assert_eq!(o["sub-margin-y"], "29");
        // Fansubs keep their own look unless asked.
        assert_eq!(o["sub-ass-override"], "scale");
    }

    #[test]
    fn style_choices_reach_mpv() {
        let o = options(&SubtitleStyle {
            size: 99.0,
            weight: SubtitleWeight::Regular,
            color: SubtitleColor::Yellow,
            background: 0.5,
            edge: SubtitleEdge::Shadow,
            position: 2.0,
            override_ass: true,
        });
        assert_eq!(o["sub-font-size"], "64.00", "clamped to 40 pt");
        assert_eq!(o["sub-bold"], "no");
        assert_eq!(o["sub-color"], "#FFFFEB4D");
        assert_eq!(o["sub-border-size"], "0.00");
        assert_eq!(o["sub-shadow-offset"], "2.56");
        assert_eq!(o["sub-back-color"], "#80000000");
        assert_eq!(o["sub-border-style"], "background-box");
        assert_eq!(o["sub-margin-y"], "288", "clamped to 0.4 of the height");
        assert_eq!(o["sub-ass-override"], "force");
        let none = options(&SubtitleStyle {
            edge: SubtitleEdge::None,
            ..DEFAULT_STYLE
        });
        assert_eq!(
            (none["sub-border-size"].as_str(), none["sub-shadow-offset"].as_str()),
            ("0.00", "0.00")
        );
    }

    #[test]
    fn the_style_command_parses_from_the_page() {
        let cmd: PlayerCommand = serde_json::from_str(
            r#"{"kind":"setSubtitleStyle","style":{"size":24,"weight":"heavy","color":"cyan","background":0,
                "edge":"soft","position":0.1,"overrideAss":false}}"#,
        )
        .unwrap();
        assert!(matches!(cmd, PlayerCommand::SetSubtitleStyle { style } if style.weight == SubtitleWeight::Heavy));
    }

    #[test]
    fn tracks_parse_from_mpv_json() {
        let json = r#"[{"id":1,"type":"video","src-id":0,"selected":true,"codec":"h264"},
            {"id":1,"type":"audio","lang":"eng","title":"Stereo","selected":true},
            {"id":2,"type":"sub","lang":"fr","external":true,"selected":false}]"#;
        let t = parse_tracks(json);
        assert_eq!(t.len(), 3);
        assert_eq!(t[1].lang.as_deref(), Some("eng"));
        assert!(t[2].external && !t[2].selected);
        assert!(parse_tracks("not json").is_empty());
    }

    /// The resume bug: external subtitles from a slow host blocked the event thread in a synchronous `sub-add`, so the
    /// page got no Loaded and no ticks (spinner, "--:--") while mpv played. A local server that holds every request
    /// for 6 s stands in for the host; an offline lavfi clip for the stream. Runs only where libmpv is available.
    #[test]
    fn a_slow_subtitle_host_never_holds_back_the_timeline() {
        use std::io::Read;
        use std::sync::mpsc;
        if api().is_err() {
            eprintln!("libmpv not found; skipped");
            return;
        }
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let port = listener.local_addr().unwrap().port();
        std::thread::spawn(move || {
            for mut conn in listener.incoming().flatten() {
                std::thread::spawn(move || {
                    let mut buf = [0u8; 1024];
                    let _ = conn.read(&mut buf);
                    std::thread::sleep(Duration::from_secs(6));
                });
            }
        });
        let (tx, rx) = mpsc::channel();
        let player = Player::start(true, move |e| {
            let _ = tx.send(e);
        })
        .expect("start");
        let sub = |i: usize| SubtitleRef {
            url: format!("http://127.0.0.1:{port}/{i}.srt"),
            title: Some(format!("Sub {i}")),
            lang: Some("en".into()),
        };
        player
            .load(&PlayRequest {
                url: "av://lavfi:testsrc=duration=60:size=64x64:rate=10".into(),
                headers: HashMap::new(),
                user_agent: None,
                referrer: None,
                subtitles: vec![sub(0), sub(1)],
                start: None,
                audio_device: None,
            })
            .expect("load");
        let deadline = Instant::now() + Duration::from_secs(3);
        let (mut loaded, mut timed) = (None, false);
        while Instant::now() < deadline && !(loaded.is_some() && timed) {
            match rx.recv_timeout(Duration::from_millis(100)) {
                Ok(PlayerEvent::Loaded { duration }) => loaded = Some(duration),
                Ok(PlayerEvent::Tick { duration, .. }) if duration > 0.0 => timed = true,
                _ => {}
            }
        }
        player.shutdown();
        assert!(loaded.is_some(), "Loaded within 3 s");
        assert!(timed, "a tick with the runtime within 3 s");
    }

    /// Runs only where libmpv is available (developer machines with `~/.yorin/dev-libmpv`, or `YORIN_LIBMPV`).
    #[test]
    fn headless_core_starts_when_libmpv_is_present() {
        if api().is_err() {
            eprintln!("libmpv not found; skipped");
            return;
        }
        let player = Player::start(true, |_| {}).expect("start");
        assert!(player.mpv().get_property("mpv-version").unwrap().starts_with("mpv"));
        // Every `sub-*` option the style sets exists in this libmpv and takes our values.
        let style = SubtitleStyle {
            background: 0.4,
            edge: SubtitleEdge::Shadow,
            override_ass: true,
            ..DEFAULT_STYLE
        };
        player
            .send(&PlayerCommand::SetSubtitleStyle { style })
            .expect("subtitle style");
        assert_eq!(player.mpv().get_property("sub-ass-override").as_deref(), Some("force"));
        assert_eq!(player.mpv().get_property("sub-margin-y").as_deref(), Some("29"));
        player.shutdown();
    }
}
