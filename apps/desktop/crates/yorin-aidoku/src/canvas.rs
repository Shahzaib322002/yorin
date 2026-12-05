//! The `canvas` module and images (iOS `AixImports+Canvas` on CoreGraphics): sources draw pieces of scrambled page
//! images into a canvas and hand back the result. Images, crops, scaling, translation and filled paths are drawn;
//! rotation, strokes and text are not (logged), as text is not on iOS either.

use std::cell::OnceCell;

use image::{imageops, Rgba, RgbaImage};

use crate::{
    host::{read, read_result_bytes, ret, Args, Handler, Object},
    postcard::Reader,
};

/// An image behind a descriptor: downloaded bytes, or what a canvas drew. Bytes are only decoded when drawn or
/// measured: a source may be handed bytes it still has to decrypt.
pub struct HostImage {
    data: Option<Vec<u8>>,
    decoded: OnceCell<Option<RgbaImage>>,
}

impl HostImage {
    pub fn from_bytes(data: Vec<u8>) -> Self {
        Self {
            data: Some(data),
            decoded: OnceCell::new(),
        }
    }

    /// `None` when `data` is not an image this host can read.
    pub fn validating(data: Vec<u8>) -> Option<Self> {
        let image = Self::from_bytes(data);
        image.image()?;
        Some(image)
    }

    pub fn from_image(image: RgbaImage) -> Self {
        let decoded = OnceCell::new();
        let _ = decoded.set(Some(image));
        Self { data: None, decoded }
    }

    pub fn image(&self) -> Option<&RgbaImage> {
        self.decoded
            .get_or_init(|| {
                let data = self.data.as_ref()?;
                image::load_from_memory(data).ok().map(|i| i.to_rgba8())
            })
            .as_ref()
    }

    pub fn width(&self) -> u32 {
        self.image().map(|i| i.width()).unwrap_or(0)
    }

    pub fn height(&self) -> u32 {
        self.image().map(|i| i.height()).unwrap_or(0)
    }

    /// The original bytes, or a PNG of what was drawn.
    pub fn encoded(&self) -> Option<Vec<u8>> {
        if let Some(d) = &self.data {
            return Some(d.clone());
        }
        let image = self.image()?;
        let mut out = std::io::Cursor::new(Vec::new());
        image.write_to(&mut out, image::ImageFormat::Png).ok()?;
        Some(out.into_inner())
    }
}

#[derive(Clone, Copy, Default)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

/// A bitmap a source draws into, origin at the top left.
pub struct HostCanvas {
    pub image: RgbaImage,
    /// translate x, y; scale x, y; rotation (radians).
    pub transform: [f32; 5],
}

impl HostCanvas {
    pub fn new(width: f32, height: f32) -> Option<Self> {
        let (w, h) = (width.ceil(), height.ceil());
        if !(w >= 1.0 && h >= 1.0 && w * h <= 64_000_000.0) {
            return None;
        }
        Some(Self {
            image: RgbaImage::new(w as u32, h as u32),
            transform: [0.0, 0.0, 1.0, 1.0, 0.0],
        })
    }

    fn apply(&self, r: Rect) -> Rect {
        let [tx, ty, sx, sy, _] = self.transform;
        Rect {
            x: r.x * sx + tx,
            y: r.y * sy + ty,
            w: r.w * sx,
            h: r.h * sy,
        }
    }

    /// Draws `image` scaled into `rect`.
    pub fn draw(&mut self, image: &RgbaImage, rect: Rect) {
        let r = self.apply(rect);
        let (w, h) = (r.w.round().abs() as u32, r.h.round().abs() as u32);
        if w == 0 || h == 0 || image.width() == 0 || image.height() == 0 {
            return;
        }
        let scaled;
        let src = if (w, h) == image.dimensions() {
            image
        } else {
            scaled = imageops::resize(image, w, h, imageops::FilterType::Triangle);
            &scaled
        };
        imageops::overlay(&mut self.image, src, r.x.round() as i64, r.y.round() as i64);
    }

    /// Fills a polygon (even-odd), blending `color`.
    pub fn fill(&mut self, polygons: &[Vec<(f32, f32)>], color: Rgba<u8>) {
        let [tx, ty, sx, sy, _] = self.transform;
        let polys: Vec<Vec<(f32, f32)>> = polygons
            .iter()
            .map(|p| p.iter().map(|(x, y)| (x * sx + tx, y * sy + ty)).collect())
            .collect();
        let (width, height) = self.image.dimensions();
        for row in 0..height {
            let y = row as f32 + 0.5;
            let mut xs = vec![];
            for poly in &polys {
                for i in 0..poly.len() {
                    let (a, b) = (poly[i], poly[(i + 1) % poly.len()]);
                    if (a.1 <= y && b.1 > y) || (b.1 <= y && a.1 > y) {
                        xs.push(a.0 + (y - a.1) / (b.1 - a.1) * (b.0 - a.0));
                    }
                }
            }
            xs.sort_by(|a, b| a.total_cmp(b));
            for pair in xs.chunks(2) {
                if let [from, to] = pair {
                    let start = from.round().max(0.0) as u32;
                    let end = (to.round().max(0.0) as u32).min(width);
                    for col in start..end {
                        blend(self.image.get_pixel_mut(col, row), color);
                    }
                }
            }
        }
    }
}

fn blend(dst: &mut Rgba<u8>, src: Rgba<u8>) {
    let a = src[3] as f32 / 255.0;
    for i in 0..3 {
        dst[i] = (src[i] as f32 * a + dst[i] as f32 * (1.0 - a)).round() as u8;
    }
    dst[3] = (src[3] as f32 + dst[3] as f32 * (1.0 - a)).round().min(255.0) as u8;
}

/// `aidoku::canvas::Path` as polygons (curves and arcs flattened).
pub fn read_path(bytes: &[u8]) -> Option<Vec<Vec<(f32, f32)>>> {
    let mut r = Reader::new(bytes);
    let mut polys: Vec<Vec<(f32, f32)>> = vec![];
    let mut current: Vec<(f32, f32)> = vec![];
    let n = r.length().ok()?;
    for _ in 0..n {
        let point = |r: &mut Reader| -> Option<(f32, f32)> { Some((r.f32().ok()?, r.f32().ok()?)) };
        match r.varint().ok()? {
            0 => {
                if current.len() > 1 {
                    polys.push(std::mem::take(&mut current));
                }
                current = vec![point(&mut r)?];
            }
            1 => current.push(point(&mut r)?),
            2 => {
                let to = point(&mut r)?;
                let _control = point(&mut r)?;
                current.push(to);
            }
            3 => {
                let to = point(&mut r)?;
                let _c1 = point(&mut r)?;
                let _c2 = point(&mut r)?;
                current.push(to);
            }
            4 => {
                let center = point(&mut r)?;
                let radius = r.f32().ok()?;
                let start = r.f32().ok()?;
                let sweep = r.f32().ok()?;
                for i in 0..=32 {
                    let angle = start + sweep * i as f32 / 32.0;
                    current.push((center.0 + radius * angle.cos(), center.1 + radius * angle.sin()));
                }
            }
            5 => {
                if current.len() > 1 {
                    polys.push(std::mem::take(&mut current));
                }
            }
            _ => return None,
        }
    }
    if current.len() > 1 {
        polys.push(current);
    }
    Some(polys)
}

/// `canvas` result codes (`CanvasError` in aidoku-rs).
mod code {
    pub const INVALID_CONTEXT: i32 = -1;
    pub const INVALID_IMAGE_POINTER: i32 = -2;
    pub const INVALID_IMAGE: i32 = -3;
    pub const INVALID_SRC_RECT: i32 = -4;
    pub const INVALID_PATH: i32 = -7;
}

fn rect(a: &[wasmi::Val], from: usize) -> Rect {
    Rect {
        x: a.f32(from),
        y: a.f32(from + 1),
        w: a.f32(from + 2),
        h: a.f32(from + 3),
    }
}

fn source_image(c: &wasmi::Caller<'_, crate::host::Host>, rid: i32) -> Option<RgbaImage> {
    match c.data().descriptors.get(rid) {
        Some(Object::Image(i)) => i.image().cloned(),
        _ => None,
    }
}

fn canvas_mut<'a>(c: &'a mut wasmi::Caller<'_, crate::host::Host>, rid: i32) -> Option<&'a mut HostCanvas> {
    match c.data_mut().descriptors.get_mut(rid) {
        Some(Object::Canvas(canvas)) => Some(canvas),
        _ => None,
    }
}

pub fn handler(name: &str) -> Option<Handler> {
    let h: Handler = match name {
        "new_context" => |c, a| match HostCanvas::new(a.f32(0), a.f32(1)) {
            Some(canvas) => ret(c.data_mut().descriptors.add(Object::Canvas(Box::new(canvas)))),
            None => ret(code::INVALID_CONTEXT),
        },
        "set_transform" => |c, a| {
            let t = [a.f32(1), a.f32(2), a.f32(3), a.f32(4), a.f32(5)];
            if t[4] != 0.0 {
                (c.data().services.log)("canvas rotation is not supported; drawing without it");
            }
            match canvas_mut(c, a.i32(0)) {
                Some(canvas) => {
                    canvas.transform = t;
                    ret(0)
                }
                None => ret(code::INVALID_CONTEXT),
            }
        },
        "copy_image" => |c, a| {
            let Some(image) = source_image(c, a.i32(1)) else {
                return ret(code::INVALID_IMAGE_POINTER);
            };
            let src = rect(a, 2);
            let (x, y) = (src.x.round().max(0.0) as u32, src.y.round().max(0.0) as u32);
            let (w, h) = (src.w.round().max(0.0) as u32, src.h.round().max(0.0) as u32);
            if w == 0 || h == 0 || x >= image.width() || y >= image.height() {
                return ret(code::INVALID_SRC_RECT);
            }
            let w = w.min(image.width() - x);
            let h = h.min(image.height() - y);
            let cropped = imageops::crop_imm(&image, x, y, w, h).to_image();
            match canvas_mut(c, a.i32(0)) {
                Some(canvas) => {
                    canvas.draw(&cropped, rect(a, 6));
                    ret(0)
                }
                None => ret(code::INVALID_CONTEXT),
            }
        },
        "draw_image" => |c, a| {
            let Some(image) = source_image(c, a.i32(1)) else {
                return ret(code::INVALID_IMAGE_POINTER);
            };
            match canvas_mut(c, a.i32(0)) {
                Some(canvas) => {
                    canvas.draw(&image, rect(a, 2));
                    ret(0)
                }
                None => ret(code::INVALID_CONTEXT),
            }
        },
        "fill" => |c, a| {
            let Some(path) = read_path(&read_result_bytes(c, a.u32(1))?) else {
                return ret(code::INVALID_PATH);
            };
            let color = Rgba([
                a.f32(2).clamp(0.0, 255.0) as u8,
                a.f32(3).clamp(0.0, 255.0) as u8,
                a.f32(4).clamp(0.0, 255.0) as u8,
                (a.f32(5).clamp(0.0, 1.0) * 255.0) as u8,
            ]);
            match canvas_mut(c, a.i32(0)) {
                Some(canvas) => {
                    canvas.fill(&path, color);
                    ret(0)
                }
                None => ret(code::INVALID_CONTEXT),
            }
        },
        "stroke" => |c, _| {
            (c.data().services.log)("canvas.stroke is not supported; nothing was drawn");
            ret(0)
        },
        "draw_text" => |c, _| {
            (c.data().services.log)("canvas.draw_text is not supported; text was not drawn");
            ret(0)
        },
        "get_image" => |c, a| {
            let image = match c.data().descriptors.get(a.i32(0)) {
                Some(Object::Canvas(canvas)) => canvas.image.clone(),
                _ => return ret(code::INVALID_CONTEXT),
            };
            ret(c
                .data_mut()
                .descriptors
                .add(Object::Image(Box::new(HostImage::from_image(image)))))
        },
        "new_font" | "system_font" | "load_font" => |c, _| ret(c.data_mut().descriptors.add(Object::Font)),
        "new_image" => |c, a| {
            let bytes = read(c, a.u32(0), a.size(1))?;
            match HostImage::validating(bytes) {
                Some(image) => ret(c.data_mut().descriptors.add(Object::Image(Box::new(image)))),
                None => ret(code::INVALID_IMAGE),
            }
        },
        "get_image_data" => |c, a| {
            let data = match c.data().descriptors.get(a.i32(0)) {
                Some(Object::Image(i)) => i.encoded(),
                _ => None,
            };
            match data {
                Some(d) => ret(c.data_mut().descriptors.add_bytes(d)),
                None => ret(code::INVALID_IMAGE_POINTER),
            }
        },
        "get_image_width" => |c, a| {
            let w = match c.data().descriptors.get(a.i32(0)) {
                Some(Object::Image(i)) => i.width(),
                _ => 0,
            };
            Ok(vec![wasmi::Val::F32(wasmi::F32::from_float(w as f32))])
        },
        "get_image_height" => |c, a| {
            let h = match c.data().descriptors.get(a.i32(0)) {
                Some(Object::Image(i)) => i.height(),
                _ => 0,
            };
            Ok(vec![wasmi::Val::F32(wasmi::F32::from_float(h as f32))])
        },
        _ => return None,
    };
    Some(h)
}
