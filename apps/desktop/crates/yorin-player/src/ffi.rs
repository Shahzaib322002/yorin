//! The slice of libmpv's C API (client.h + render.h + render_gl.h, API 2.x) the player uses, resolved with dlopen.
// The render API types are used by the macOS surface only until the Windows and Linux surfaces land.
#![cfg_attr(not(target_os = "macos"), allow(dead_code))]

use std::ffi::{c_char, c_int, c_void};
use std::path::{Path, PathBuf};

use libloading::Library;

#[repr(C)]
pub struct MpvHandle {
    _private: [u8; 0],
}

#[repr(C)]
pub struct MpvRenderContext {
    _private: [u8; 0],
}

#[repr(C)]
pub struct MpvEvent {
    pub event_id: c_int,
    pub error: c_int,
    pub reply_userdata: u64,
    pub data: *mut c_void,
}

#[repr(C)]
pub struct MpvEventProperty {
    pub name: *const c_char,
    pub format: c_int,
    pub data: *mut c_void,
}

#[repr(C)]
pub struct MpvEventEndFile {
    pub reason: c_int,
    pub error: c_int,
    pub playlist_entry_id: i64,
    pub playlist_insert_id: i64,
    pub playlist_insert_num_entries: c_int,
}

#[repr(C)]
pub struct MpvRenderParam {
    pub kind: c_int,
    pub data: *mut c_void,
}

#[repr(C)]
pub struct MpvOpenGlInitParams {
    pub get_proc_address: unsafe extern "C" fn(ctx: *mut c_void, name: *const c_char) -> *mut c_void,
    pub get_proc_address_ctx: *mut c_void,
}

#[repr(C)]
pub struct MpvOpenGlFbo {
    pub fbo: c_int,
    pub w: c_int,
    pub h: c_int,
    pub internal_format: c_int,
}

pub const FORMAT_STRING: c_int = 1;
pub const FORMAT_FLAG: c_int = 3;
pub const FORMAT_DOUBLE: c_int = 5;

pub const EVENT_SHUTDOWN: c_int = 1;
pub const EVENT_START_FILE: c_int = 6;
pub const EVENT_END_FILE: c_int = 7;
pub const EVENT_FILE_LOADED: c_int = 8;
pub const EVENT_SEEK: c_int = 20;
pub const EVENT_PLAYBACK_RESTART: c_int = 21;
pub const EVENT_PROPERTY_CHANGE: c_int = 22;

pub const END_FILE_REASON_ERROR: c_int = 4;

pub const RENDER_PARAM_INVALID: c_int = 0;
pub const RENDER_PARAM_API_TYPE: c_int = 1;
pub const RENDER_PARAM_OPENGL_INIT_PARAMS: c_int = 2;
pub const RENDER_PARAM_OPENGL_FBO: c_int = 3;
pub const RENDER_PARAM_FLIP_Y: c_int = 4;
pub const RENDER_UPDATE_FRAME: u64 = 1;

type WakeupFn = unsafe extern "C" fn(*mut c_void);

/// The resolved functions. The `Library` stays alive as long as this struct (it is kept in a `'static`).
pub struct Api {
    _lib: Library,
    pub path: PathBuf,
    pub client_api_version: unsafe extern "C" fn() -> u64,
    pub error_string: unsafe extern "C" fn(c_int) -> *const c_char,
    pub free: unsafe extern "C" fn(*mut c_void),
    pub create: unsafe extern "C" fn() -> *mut MpvHandle,
    pub initialize: unsafe extern "C" fn(*mut MpvHandle) -> c_int,
    pub terminate_destroy: unsafe extern "C" fn(*mut MpvHandle),
    pub set_option_string: unsafe extern "C" fn(*mut MpvHandle, *const c_char, *const c_char) -> c_int,
    pub command: unsafe extern "C" fn(*mut MpvHandle, *mut *const c_char) -> c_int,
    pub command_async: unsafe extern "C" fn(*mut MpvHandle, u64, *mut *const c_char) -> c_int,
    pub set_property_string: unsafe extern "C" fn(*mut MpvHandle, *const c_char, *const c_char) -> c_int,
    pub get_property_string: unsafe extern "C" fn(*mut MpvHandle, *const c_char) -> *mut c_char,
    pub observe_property: unsafe extern "C" fn(*mut MpvHandle, u64, *const c_char, c_int) -> c_int,
    pub wait_event: unsafe extern "C" fn(*mut MpvHandle, f64) -> *mut MpvEvent,
    pub wakeup: unsafe extern "C" fn(*mut MpvHandle),
    pub render_context_create:
        unsafe extern "C" fn(*mut *mut MpvRenderContext, *mut MpvHandle, *mut MpvRenderParam) -> c_int,
    pub render_context_set_update_callback: unsafe extern "C" fn(*mut MpvRenderContext, Option<WakeupFn>, *mut c_void),
    pub render_context_update: unsafe extern "C" fn(*mut MpvRenderContext) -> u64,
    pub render_context_render: unsafe extern "C" fn(*mut MpvRenderContext, *mut MpvRenderParam) -> c_int,
    pub render_context_report_swap: unsafe extern "C" fn(*mut MpvRenderContext),
    pub render_context_free: unsafe extern "C" fn(*mut MpvRenderContext),
}

macro_rules! sym {
    ($lib:expr, $name:literal) => {
        *$lib
            .get(concat!($name, "\0").as_bytes())
            .map_err(|e| format!("{}: {e}", $name))?
    };
}

impl Api {
    /// # Safety
    /// Loads and runs the initialisers of a native library.
    pub unsafe fn load(path: &Path) -> Result<Api, String> {
        let lib = Library::new(path).map_err(|e| e.to_string())?;
        let api = Api {
            path: path.to_path_buf(),
            client_api_version: sym!(lib, "mpv_client_api_version"),
            error_string: sym!(lib, "mpv_error_string"),
            free: sym!(lib, "mpv_free"),
            create: sym!(lib, "mpv_create"),
            initialize: sym!(lib, "mpv_initialize"),
            terminate_destroy: sym!(lib, "mpv_terminate_destroy"),
            set_option_string: sym!(lib, "mpv_set_option_string"),
            command: sym!(lib, "mpv_command"),
            command_async: sym!(lib, "mpv_command_async"),
            set_property_string: sym!(lib, "mpv_set_property_string"),
            get_property_string: sym!(lib, "mpv_get_property_string"),
            observe_property: sym!(lib, "mpv_observe_property"),
            wait_event: sym!(lib, "mpv_wait_event"),
            wakeup: sym!(lib, "mpv_wakeup"),
            render_context_create: sym!(lib, "mpv_render_context_create"),
            render_context_set_update_callback: sym!(lib, "mpv_render_context_set_update_callback"),
            render_context_update: sym!(lib, "mpv_render_context_update"),
            render_context_render: sym!(lib, "mpv_render_context_render"),
            render_context_report_swap: sym!(lib, "mpv_render_context_report_swap"),
            render_context_free: sym!(lib, "mpv_render_context_free"),
            _lib: lib,
        };
        let major = (api.client_api_version)() >> 16;
        if major != 2 {
            return Err(format!("libmpv client API {major}.x is not supported (need 2.x)"));
        }
        Ok(api)
    }
}
