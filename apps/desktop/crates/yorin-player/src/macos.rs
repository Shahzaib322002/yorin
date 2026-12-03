//! macOS video surface (plan §3.1 option A): a layer-hosting `NSView` with a `CAOpenGLLayer` subclass, inserted
//! *below* the `WKWebView` in the same window. mpv draws each frame through its render API into the layer's
//! framebuffer; the webview above it is non-opaque, so the Svelte controls composite over the video in Core
//! Animation. OpenGL is deprecated on macOS but is what libmpv's render API offers today (IINA does the same).
#![allow(deprecated)]

use std::ffi::{c_char, c_int, c_void};
use std::ptr::null_mut;
use std::sync::atomic::{AtomicBool, AtomicPtr, AtomicU64, Ordering};
use std::sync::Arc;

use objc2::rc::Retained;
use objc2::runtime::AnyObject;
use objc2::{define_class, msg_send, AnyThread, DefinedClass, MainThreadMarker, MainThreadOnly};
use objc2_app_kit::{NSAutoresizingMaskOptions, NSView, NSWindowOrderingMode};
use objc2_core_foundation::CFTimeInterval;
use objc2_core_video::CVTimeStamp;
use objc2_open_gl::{CGLContextObj, CGLPixelFormatObj};
use objc2_quartz_core::{CALayer, CAOpenGLLayer};

use crate::ffi::{self, MpvRenderContext};
use crate::{Error, Mpv, Result};

#[link(name = "OpenGL", kind = "framework")]
extern "C" {
    fn CGLChoosePixelFormat(attribs: *const c_int, pix: *mut CGLPixelFormatObj, npix: *mut c_int) -> c_int;
    fn CGLSetCurrentContext(ctx: CGLContextObj) -> c_int;
    fn CGLLockContext(ctx: CGLContextObj) -> c_int;
    fn CGLUnlockContext(ctx: CGLContextObj) -> c_int;
    fn glGetIntegerv(pname: u32, data: *mut c_int);
    fn glClearColor(r: f32, g: f32, b: f32, a: f32);
    fn glClear(mask: u32);
}

extern "C" {
    fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
}

const RTLD_DEFAULT: *mut c_void = -2isize as *mut c_void;
const GL_DRAW_FRAMEBUFFER_BINDING: u32 = 0x8CA6;
const GL_VIEWPORT: u32 = 0x0BA2;
const GL_COLOR_BUFFER_BIT: u32 = 0x4000;

// CGL pixel format attributes (CGLTypes.h).
const PFA_DOUBLE_BUFFER: c_int = 5;
const PFA_ACCELERATED: c_int = 73;
const PFA_BACKING_STORE: c_int = 76;
const PFA_ALLOW_OFFLINE_RENDERERS: c_int = 96;
const PFA_OPENGL_PROFILE: c_int = 99;
const PFA_SUPPORTS_AUTOMATIC_GRAPHICS_SWITCHING: c_int = 101;
const OGL_VERSION_3_2_CORE: c_int = 0x3200;

unsafe extern "C" fn get_proc_address(_ctx: *mut c_void, name: *const c_char) -> *mut c_void {
    dlsym(RTLD_DEFAULT, name)
}

unsafe extern "C" fn on_render_update(ctx: *mut c_void) {
    (*(ctx as *const AtomicBool)).store(true, Ordering::Release);
}

pub struct LayerIvars {
    mpv: Arc<Mpv>,
    render: AtomicPtr<MpvRenderContext>,
    gl: AtomicPtr<c_void>,
    dirty: Arc<AtomicBool>,
    frames: AtomicU64,
}

define_class!(
    // SAFETY: CAOpenGLLayer may be subclassed; the overrides keep the superclass contracts (the draw override
    // calls super, which flushes). No Drop impl.
    #[unsafe(super(CAOpenGLLayer, CALayer))]
    #[name = "YorinMpvLayer"]
    #[ivars = LayerIvars]
    pub struct MpvLayer;

    impl MpvLayer {
        #[unsafe(method(copyCGLPixelFormatForDisplayMask:))]
        fn copy_pixel_format(&self, _mask: u32) -> CGLPixelFormatObj {
            let attrs = [
                PFA_OPENGL_PROFILE,
                OGL_VERSION_3_2_CORE,
                PFA_DOUBLE_BUFFER,
                PFA_ACCELERATED,
                PFA_BACKING_STORE,
                PFA_ALLOW_OFFLINE_RENDERERS,
                PFA_SUPPORTS_AUTOMATIC_GRAPHICS_SWITCHING,
                0,
            ];
            let mut pf: CGLPixelFormatObj = null_mut();
            let mut n = 0;
            // SAFETY: a zero-terminated attribute list and out-pointers.
            unsafe { CGLChoosePixelFormat(attrs.as_ptr(), &mut pf, &mut n) };
            pf
        }

        #[unsafe(method(canDrawInCGLContext:pixelFormat:forLayerTime:displayTime:))]
        fn can_draw(
            &self,
            _ctx: CGLContextObj,
            _pf: CGLPixelFormatObj,
            _t: CFTimeInterval,
            _ts: *const CVTimeStamp,
        ) -> bool {
            let iv = self.ivars();
            let render = iv.render.load(Ordering::Acquire);
            if render.is_null() {
                // Draw once to create the render context on this layer's GL context.
                iv.gl.load(Ordering::Acquire).is_null()
            } else if !iv.dirty.swap(false, Ordering::AcqRel) {
                false
            } else {
                // SAFETY: called on the layer's render thread, the same thread that renders.
                let flags = unsafe { (iv.mpv.api().render_context_update)(render) };
                flags & ffi::RENDER_UPDATE_FRAME != 0
            }
        }

        #[unsafe(method(drawInCGLContext:pixelFormat:forLayerTime:displayTime:))]
        fn draw(&self, ctx: CGLContextObj, pf: CGLPixelFormatObj, t: CFTimeInterval, ts: *const CVTimeStamp) {
            let iv = self.ivars();
            let api = iv.mpv.api();
            // SAFETY: CAOpenGLLayer hands us its context, locked, for the duration of this call.
            unsafe {
                CGLSetCurrentContext(ctx);
                let mut render = iv.render.load(Ordering::Acquire);
                if render.is_null() && iv.gl.load(Ordering::Acquire).is_null() {
                    iv.gl.store(ctx.cast(), Ordering::Release);
                    let mut init = ffi::MpvOpenGlInitParams { get_proc_address, get_proc_address_ctx: null_mut() };
                    let mut params = [
                        ffi::MpvRenderParam { kind: ffi::RENDER_PARAM_API_TYPE, data: c"opengl".as_ptr() as *mut c_void },
                        ffi::MpvRenderParam {
                            kind: ffi::RENDER_PARAM_OPENGL_INIT_PARAMS,
                            data: (&mut init as *mut ffi::MpvOpenGlInitParams).cast(),
                        },
                        ffi::MpvRenderParam { kind: ffi::RENDER_PARAM_INVALID, data: null_mut() },
                    ];
                    let mut created: *mut MpvRenderContext = null_mut();
                    let h = iv.mpv.raw();
                    if !h.is_null() && (api.render_context_create)(&mut created, h, params.as_mut_ptr()) >= 0 {
                        (api.render_context_set_update_callback)(
                            created,
                            Some(on_render_update),
                            Arc::as_ptr(&iv.dirty) as *mut c_void,
                        );
                        iv.render.store(created, Ordering::Release);
                        render = created;
                    }
                }
                if render.is_null() {
                    glClearColor(0.0, 0.0, 0.0, 1.0);
                    glClear(GL_COLOR_BUFFER_BIT);
                } else {
                    let mut fbo: c_int = 0;
                    let mut vp: [c_int; 4] = [0; 4];
                    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &mut fbo);
                    glGetIntegerv(GL_VIEWPORT, vp.as_mut_ptr());
                    let mut target = ffi::MpvOpenGlFbo { fbo, w: vp[2], h: vp[3], internal_format: 0 };
                    let mut flip: c_int = 1;
                    let mut params = [
                        ffi::MpvRenderParam {
                            kind: ffi::RENDER_PARAM_OPENGL_FBO,
                            data: (&mut target as *mut ffi::MpvOpenGlFbo).cast(),
                        },
                        ffi::MpvRenderParam {
                            kind: ffi::RENDER_PARAM_FLIP_Y,
                            data: (&mut flip as *mut c_int).cast(),
                        },
                        ffi::MpvRenderParam { kind: ffi::RENDER_PARAM_INVALID, data: null_mut() },
                    ];
                    (api.render_context_render)(render, params.as_mut_ptr());
                    iv.frames.fetch_add(1, Ordering::Relaxed);
                }
                let _: () = msg_send![
                    super(self),
                    drawInCGLContext: ctx,
                    pixelFormat: pf,
                    forLayerTime: t,
                    displayTime: ts
                ];
                if !render.is_null() {
                    (api.render_context_report_swap)(render);
                }
            }
        }
    }
);

impl MpvLayer {
    fn new(mpv: Arc<Mpv>) -> Retained<Self> {
        let this = Self::alloc().set_ivars(LayerIvars {
            mpv,
            render: AtomicPtr::new(null_mut()),
            gl: AtomicPtr::new(null_mut()),
            dirty: Arc::new(AtomicBool::new(true)),
            frames: AtomicU64::new(0),
        });
        // SAFETY: CAOpenGLLayer's designated initialiser.
        unsafe { msg_send![super(this), init] }
    }
}

/// The video view under the webview. Create and drop it on the main thread.
pub struct VideoSurface {
    view: Retained<NSView>,
    layer: Retained<MpvLayer>,
}

impl VideoSurface {
    /// Inserts the surface below `webview` (a `WKWebView*`, from Tauri's `with_webview`), filling its parent.
    ///
    /// # Safety
    /// `webview` must be a live `WKWebView` pointer and this must run on the main thread.
    pub unsafe fn attach(mpv: Arc<Mpv>, webview: *mut c_void) -> Result<VideoSurface> {
        let mtm = MainThreadMarker::new().ok_or_else(|| Error::Mpv("not on the main thread".into()))?;
        let webview: &NSView = (webview as *const NSView)
            .as_ref()
            .ok_or_else(|| Error::Mpv("no webview".into()))?;
        let parent = webview
            .superview()
            .ok_or_else(|| Error::Mpv("the webview has no parent view".into()))?;
        let layer = MpvLayer::new(mpv);
        layer.setAsynchronous(true);
        layer.setNeedsDisplayOnBoundsChange(true);
        let scale = webview.window().map(|w| w.backingScaleFactor()).unwrap_or(2.0);
        layer.setContentsScale(scale);
        let view = NSView::initWithFrame(NSView::alloc(mtm), parent.bounds());
        view.setLayer(Some(&layer));
        view.setWantsLayer(true);
        view.setAutoresizingMask(
            NSAutoresizingMaskOptions::ViewWidthSizable | NSAutoresizingMaskOptions::ViewHeightSizable,
        );
        parent.addSubview_positioned_relativeTo(&view, NSWindowOrderingMode::Below, Some(webview));
        Ok(VideoSurface { view, layer })
    }

    /// Frames mpv has drawn into the layer so far (for the stats overlay and the spike numbers).
    pub fn frames(&self) -> u64 {
        self.layer.ivars().frames.load(Ordering::Relaxed)
    }

    /// Puts the video into `rect` (points in the page's coordinates, origin top left: the corner mini player) or,
    /// with `None`, fills the window again. The page keeps that rectangle transparent.
    ///
    /// # Safety
    /// `webview` must be the live `WKWebView` this surface was attached under; main thread.
    pub unsafe fn set_frame(&self, webview: *mut c_void, rect: Option<(f64, f64, f64, f64)>) {
        use objc2_foundation::{NSPoint, NSRect, NSSize};
        let (Some(webview), Some(parent)) = ((webview as *const NSView).as_ref(), self.view.superview()) else {
            return;
        };
        match rect {
            None => {
                self.view.setAutoresizingMask(
                    NSAutoresizingMaskOptions::ViewWidthSizable | NSAutoresizingMaskOptions::ViewHeightSizable,
                );
                self.view.setFrame(parent.bounds());
            }
            Some((x, y, w, h)) => {
                let y = if webview.isFlipped() {
                    y
                } else {
                    webview.bounds().size.height - y - h
                };
                let frame = webview.convertRect_toView(
                    NSRect::new(NSPoint::new(x, y), NSSize::new(w.max(1.0), h.max(1.0))),
                    Some(&parent),
                );
                self.view.setAutoresizingMask(NSAutoresizingMaskOptions::empty());
                self.view.setFrame(frame);
            }
        }
        self.layer.setNeedsDisplay();
    }

    /// Removes the view and frees mpv's render context (before the mpv core is destroyed). Main thread.
    pub fn detach(self) {
        self.layer.setAsynchronous(false);
        self.view.removeFromSuperview();
        let iv = self.layer.ivars();
        let render = iv.render.swap(null_mut(), Ordering::AcqRel);
        let gl: CGLContextObj = iv.gl.load(Ordering::Acquire).cast();
        if !render.is_null() {
            // SAFETY: the render context was made on `gl`; locking it keeps a late draw from racing the free.
            unsafe {
                CGLLockContext(gl);
                CGLSetCurrentContext(gl);
                (iv.mpv.api().render_context_free)(render);
                CGLSetCurrentContext(null_mut());
                CGLUnlockContext(gl);
            }
        }
    }
}

// SAFETY: only moved between threads to be detached on the main thread (the app crate enforces this).
unsafe impl Send for VideoSurface {}

/// Turns the webview's own background off (the video shows through transparent page areas) or back on.
///
/// # Safety
/// `webview` must be a live `WKWebView` pointer; main thread.
pub unsafe fn set_webview_draws_background(webview: *mut c_void, draws: bool) {
    let Some(obj) = (webview as *const AnyObject).as_ref() else {
        return;
    };
    let value = objc2_foundation::NSNumber::new_bool(draws);
    let _: () = msg_send![obj, setValue: &*value, forKey: objc2_foundation::ns_string!("drawsBackground")];
}
