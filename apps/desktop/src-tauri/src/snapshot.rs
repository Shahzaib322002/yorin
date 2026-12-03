//! Debug builds only: a PNG of the main window as the screen shows it (native video layer + webview composited),
//! for screenshots of the player without screen-recording permission (an app may capture its own windows).

use tauri::{Runtime, WebviewWindow};

use crate::commands::AppError;

/// Writes the window's current pixels to `path` (PNG). Errors in release builds and on other OSes.
#[tauri::command]
#[specta::specta]
pub async fn dev_snapshot<R: Runtime>(window: WebviewWindow<R>, path: String) -> Result<(), AppError> {
    if !cfg!(debug_assertions) {
        return Err(AppError::Io("snapshots are a debug-build tool".into()));
    }
    capture_window(&window, &path)
}

/// Prints a line from the page to the app's stderr (scripted checks read it from the terminal). Debug builds.
#[tauri::command]
#[specta::specta]
pub fn dev_log(message: String) {
    if cfg!(debug_assertions) {
        eprintln!("[page] {message}");
    }
}

#[cfg(target_os = "macos")]
pub fn capture_window<R: Runtime>(window: &WebviewWindow<R>, path: &str) -> Result<(), AppError> {
    use std::ffi::{c_void, CString};

    #[repr(C)]
    #[derive(Clone, Copy)]
    struct CGRect {
        x: f64,
        y: f64,
        w: f64,
        h: f64,
    }
    #[link(name = "CoreGraphics", kind = "framework")]
    extern "C" {
        fn CGWindowListCreateImage(bounds: CGRect, list: u32, window: u32, image: u32) -> *mut c_void;
    }
    #[link(name = "ImageIO", kind = "framework")]
    extern "C" {
        fn CGImageDestinationCreateWithURL(
            url: *const c_void,
            ty: *const c_void,
            n: usize,
            o: *const c_void,
        ) -> *mut c_void;
        fn CGImageDestinationAddImage(dest: *mut c_void, image: *mut c_void, props: *const c_void);
        fn CGImageDestinationFinalize(dest: *mut c_void) -> bool;
    }
    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        fn CFURLCreateFromFileSystemRepresentation(
            a: *const c_void,
            p: *const u8,
            len: isize,
            dir: bool,
        ) -> *const c_void;
        fn CFStringCreateWithCString(a: *const c_void, s: *const i8, enc: u32) -> *const c_void;
        fn CFRelease(p: *const c_void);
    }
    const LIST_INCLUDING_WINDOW: u32 = 1 << 3;
    const IMAGE_BOUNDS_IGNORE_FRAMING: u32 = 1 << 0;
    const IMAGE_BEST_RESOLUTION: u32 = 1 << 3;
    const UTF8: u32 = 0x0800_0100;

    let ns_window = window.ns_window().map_err(|e| AppError::Io(e.to_string()))?;
    // SAFETY: a live NSWindow pointer from Tauri; windowNumber is a plain getter.
    let number: isize = unsafe {
        let w = &*(ns_window as *const objc2::runtime::AnyObject);
        objc2::msg_send![w, windowNumber]
    };
    let null_rect = CGRect {
        x: f64::INFINITY,
        y: f64::INFINITY,
        w: 0.0,
        h: 0.0,
    };
    // SAFETY: CoreGraphics/ImageIO calls with owned CF objects released below.
    unsafe {
        let image = CGWindowListCreateImage(
            null_rect,
            LIST_INCLUDING_WINDOW,
            number as u32,
            IMAGE_BOUNDS_IGNORE_FRAMING | IMAGE_BEST_RESOLUTION,
        );
        if image.is_null() {
            return Err(AppError::Io("CGWindowListCreateImage returned nothing".into()));
        }
        let url = CFURLCreateFromFileSystemRepresentation(std::ptr::null(), path.as_ptr(), path.len() as isize, false);
        let png = CString::new("public.png").unwrap();
        let ty = CFStringCreateWithCString(std::ptr::null(), png.as_ptr(), UTF8);
        let dest = CGImageDestinationCreateWithURL(url, ty, 1, std::ptr::null());
        let ok = !dest.is_null() && {
            CGImageDestinationAddImage(dest, image, std::ptr::null());
            CGImageDestinationFinalize(dest)
        };
        if !dest.is_null() {
            CFRelease(dest);
        }
        CFRelease(ty);
        CFRelease(url);
        CFRelease(image);
        if ok {
            Ok(())
        } else {
            Err(AppError::Io(format!("could not write {path}")))
        }
    }
}

#[cfg(not(target_os = "macos"))]
pub fn capture_window<R: Runtime>(_window: &WebviewWindow<R>, _path: &str) -> Result<(), AppError> {
    Err(AppError::Io("snapshots are implemented on macOS only".into()))
}
