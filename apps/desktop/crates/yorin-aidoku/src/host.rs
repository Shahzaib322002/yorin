//! A source's WebAssembly instance and everything its imports hand out (descriptors). iOS `AixInstance`.
//!
//! Not thread-safe: a source's worker thread (`source.rs`) owns it, and host functions run synchronously inside a
//! WebAssembly call on that thread, as on iOS (a serial queue per source).

use std::{
    cell::RefCell,
    collections::{BTreeMap, HashMap},
    rc::Rc,
    sync::{Arc, Mutex},
};

use wasmi::{Caller, Engine, Extern, ExternType, Func, Linker, Memory, Module, Store, Val};

use crate::{
    canvas::{HostCanvas, HostImage},
    defaults::Defaults,
    error::AixError,
    html::HtmlDoc,
    js::HostJs,
    models::*,
    net::NetRequest,
    postcard::{Reader, Writer},
    Network,
};

pub type LogFn = Arc<dyn Fn(&str) + Send + Sync>;

/// What host functions need from the app: HTTP, settings, logging.
#[derive(Clone)]
pub struct Services {
    pub net: Arc<dyn Network>,
    pub runtime: tokio::runtime::Handle,
    pub defaults: Arc<Defaults>,
    pub log: LogFn,
    /// The source's site: the default initiator of its requests.
    pub site: Option<String>,
    pub rate_limits_enabled: bool,
    /// The source's own limit, from `net.set_rate_limit`.
    pub limiter: Arc<Mutex<Option<Arc<yorin_net::RateLimiter>>>>,
}

/// Objects handed to the source by reference, as positive integer descriptors.
pub enum Object {
    /// Bytes (a string or postcard value) for `buffer_len` and `read_buffer`.
    Bytes(Vec<u8>),
    Request(Box<NetRequest>),
    /// A node of a document.
    Node(Rc<RefCell<HtmlDoc>>, u32),
    /// Several nodes (`Elements`, or a node list when `elements` is false).
    Nodes(Rc<RefCell<HtmlDoc>>, Vec<u32>, bool),
    Js(Box<HostJs>),
    Image(Box<HostImage>),
    Canvas(Box<HostCanvas>),
    Font,
}

#[derive(Default)]
pub struct Descriptors {
    next: i32,
    pub objects: HashMap<i32, Object>,
}

impl Descriptors {
    pub fn add(&mut self, object: Object) -> i32 {
        if self.next <= 0 {
            self.next = 1;
        }
        let rid = self.next;
        self.objects.insert(rid, object);
        self.next = if self.next == i32::MAX { 1 } else { self.next + 1 };
        rid
    }

    pub fn add_bytes(&mut self, bytes: Vec<u8>) -> i32 {
        self.add(Object::Bytes(bytes))
    }

    pub fn add_string(&mut self, s: &str) -> i32 {
        self.add_bytes(s.as_bytes().to_vec())
    }

    pub fn get(&self, rid: i32) -> Option<&Object> {
        self.objects.get(&rid)
    }

    pub fn get_mut(&mut self, rid: i32) -> Option<&mut Object> {
        self.objects.get_mut(&rid)
    }

    pub fn remove(&mut self, rid: i32) -> Option<Object> {
        self.objects.remove(&rid)
    }
}

/// The store's data.
pub struct Host {
    pub descriptors: Descriptors,
    pub services: Services,
    /// The last error a host function swallowed into an error code (a network failure, a Cloudflare check), so it
    /// can explain a failed call better than the code can.
    pub last_host_error: Option<AixError>,
    /// The last line the source printed: a panic prints its message just before `abort`.
    pub last_print: Option<String>,
    /// `env.abort` was called: the call is unwinding and the instance must not be reused.
    pub aborted: bool,
}

pub type Handler = fn(&mut Caller<'_, Host>, &[Val]) -> Result<Vec<Val>, wasmi::Error>;

pub struct Instance {
    pub store: Store<Host>,
    instance: wasmi::Instance,
}

impl Instance {
    pub fn new(engine: &Engine, module: &Module, services: Services) -> Result<Self, AixError> {
        let mut store = Store::new(
            engine,
            Host {
                descriptors: Descriptors::default(),
                services,
                last_host_error: None,
                last_print: None,
                aborted: false,
            },
        );
        let mut linker: Linker<Host> = Linker::new(engine);
        for import in module.imports() {
            let ExternType::Func(ty) = import.ty() else {
                return Err(AixError::Unsupported(format!(
                    "the module imports {}.{}, which is not a function",
                    import.module(),
                    import.name()
                )));
            };
            let module_name = import.module().to_string();
            let name = import.name().to_string();
            let handler = crate::imports::handler(&module_name, &name);
            let result_types: Vec<wasmi::ValType> = ty.results().to_vec();
            let label = format!("{module_name}.{name}");
            linker
                .func_new(&module_name, &name, ty.clone(), move |mut caller, params, results| {
                    let out = match handler {
                        Some(h) => h(&mut caller, params)?,
                        None => {
                            // A stand-in for an import this host does not know, so the module still loads: -1 (an
                            // error in every module), logged.
                            (caller.data().services.log)(&format!("Unsupported host function {label}"));
                            result_types.iter().map(minus_one).collect()
                        }
                    };
                    for (slot, value) in results.iter_mut().zip(out) {
                        *slot = value;
                    }
                    Ok(())
                })
                .map_err(|e| AixError::Unsupported(e.to_string()))?;
        }
        let instance = linker
            .instantiate_and_start(&mut store, module)
            .map_err(|e| AixError::Aborted(e.to_string()))?;
        if instance.get_memory(&store, "memory").is_none() {
            return Err(AixError::Unsupported("the module exports no memory".into()));
        }
        Ok(Self { store, instance })
    }

    pub fn host(&mut self) -> &mut Host {
        self.store.data_mut()
    }

    pub fn aborted(&self) -> bool {
        self.store.data().aborted
    }

    pub fn has_export(&self, name: &str) -> bool {
        self.instance.get_func(&self.store, name).is_some()
    }

    fn memory(&self) -> Memory {
        self.instance.get_memory(&self.store, "memory").expect("memory")
    }

    fn invoke(&mut self, func: Func, name: &str, args: &[Val], results: &mut [Val]) -> Result<(), AixError> {
        if let Err(e) = func.call(&mut self.store, args, results) {
            let host = self.store.data_mut();
            host.aborted = true;
            return Err(host.last_host_error.take().unwrap_or_else(|| {
                AixError::Aborted(format!(
                    "{name}: {}",
                    host.last_print.clone().unwrap_or_else(|| e.to_string())
                ))
            }));
        }
        Ok(())
    }

    /// Calls an export that returns nothing useful (`start`).
    pub fn call_void(&mut self, name: &str, args: &[Val]) -> Result<(), AixError> {
        let Some(func) = self.instance.get_func(&self.store, name) else {
            return Ok(());
        };
        let mut results = vec![Val::I32(0); func.ty(&self.store).results().len()];
        self.invoke(func, name, args, &mut results)
    }

    /// Calls an export that returns a result pointer and returns the postcard bytes it points at.
    pub fn call_result(&mut self, name: &str, args: &[Val]) -> Result<Vec<u8>, AixError> {
        let func = self
            .instance
            .get_func(&self.store, name)
            .ok_or_else(|| AixError::Unsupported(format!("the source has no {name}")))?;
        self.store.data_mut().last_host_error = None;
        let mut results = [Val::I32(0)];
        self.invoke(func, name, args, &mut results)?;
        let Val::I32(pointer) = results[0] else {
            return Err(AixError::InvalidResult(format!("{name} returned nothing")));
        };
        if pointer < 0 {
            let host = self.store.data_mut();
            return Err(host.last_host_error.take().unwrap_or(AixError::Code {
                code: pointer,
                function: name.into(),
            }));
        }
        let out = self.read_result(pointer as u32, name);
        let _ = self.call_void("free_result", &[Val::I32(pointer)]);
        out
    }

    fn read_result(&self, ptr: u32, name: &str) -> Result<Vec<u8>, AixError> {
        let data = self.memory().data(&self.store);
        let length = read_i32(data, ptr)?;
        if length == -1 {
            let total = read_i32(data, ptr + 8)?;
            let message = slice(data, ptr + 12, (total - 12).max(0) as usize)?;
            return Err(AixError::Message(String::from_utf8_lossy(message).into_owned()));
        }
        if length < 8 {
            return Err(AixError::InvalidResult(format!("{name} returned length {length}")));
        }
        Ok(slice(data, ptr + 8, length as usize - 8)?.to_vec())
    }

    // MARK: inputs

    /// Hands `bytes` to the source as an input descriptor for the duration of `body`.
    fn with_input<T>(
        &mut self,
        bytes: Vec<u8>,
        body: impl FnOnce(&mut Self, i32) -> Result<T, AixError>,
    ) -> Result<T, AixError> {
        let rid = self.host().descriptors.add_bytes(bytes);
        let out = body(self, rid);
        self.host().descriptors.remove(rid);
        out
    }

    fn with_context<T>(
        &mut self,
        context: Option<&BTreeMap<String, String>>,
        body: impl FnOnce(&mut Self, i32) -> Result<T, AixError>,
    ) -> Result<T, AixError> {
        match context {
            None => body(self, -1),
            Some(c) => self.with_input(Writer::encode(|w| w.map(c)), body),
        }
    }

    // MARK: calls

    pub fn search_manga_list(
        &mut self,
        query: Option<&str>,
        page: i32,
        filters: &[FilterValue],
    ) -> Result<MangaPage, AixError> {
        let encoded = Writer::encode(|w| {
            w.varint(filters.len() as u64);
            for f in filters {
                f.encode(w);
            }
        });
        let bytes = self.with_input(query.unwrap_or("").as_bytes().to_vec(), |me, q| {
            me.with_input(encoded, |me, f| {
                me.call_result("get_search_manga_list", &[Val::I32(q), Val::I32(page), Val::I32(f)])
            })
        })?;
        Ok(MangaPage::decode(&mut Reader::new(&bytes))?)
    }

    pub fn manga_list(&mut self, listing: &Listing, page: i32) -> Result<MangaPage, AixError> {
        let bytes = self.with_input(Writer::encode(|w| listing.encode(w)), |me, rid| {
            me.call_result("get_manga_list", &[Val::I32(rid), Val::I32(page)])
        })?;
        Ok(MangaPage::decode(&mut Reader::new(&bytes))?)
    }

    pub fn manga_update(&mut self, manga: &Manga, details: bool, chapters: bool) -> Result<Manga, AixError> {
        let bytes = self.with_input(Writer::encode(|w| manga.encode(w)), |me, rid| {
            me.call_result(
                "get_manga_update",
                &[Val::I32(rid), Val::I32(details as i32), Val::I32(chapters as i32)],
            )
        })?;
        Ok(Manga::decode(&mut Reader::new(&bytes))?)
    }

    pub fn page_list(&mut self, manga: &Manga, chapter: &Chapter) -> Result<Vec<Page>, AixError> {
        let m = Writer::encode(|w| manga.encode(w));
        let c = Writer::encode(|w| chapter.encode(w));
        let bytes = self.with_input(m, |me, mr| {
            me.with_input(c, |me, cr| {
                me.call_result("get_page_list", &[Val::I32(mr), Val::I32(cr)])
            })
        })?;
        Ok(Reader::new(&bytes).array(Page::decode)?)
    }

    pub fn listings(&mut self) -> Result<Vec<Listing>, AixError> {
        let bytes = self.call_result("get_listings", &[])?;
        Ok(Reader::new(&bytes).array(Listing::decode)?)
    }

    pub fn dynamic_filters(&mut self) -> Result<Vec<crate::filters::Filter>, AixError> {
        let bytes = self.call_result("get_filters", &[])?;
        Ok(Reader::new(&bytes).array(crate::filters::Filter::decode)?)
    }

    pub fn dynamic_settings(&mut self) -> Result<Vec<crate::settings::Setting>, AixError> {
        let bytes = self.call_result("get_settings", &[])?;
        Ok(Reader::new(&bytes)
            .array(crate::settings::Setting::decode)?
            .into_iter()
            .flatten()
            .collect())
    }

    /// The request the source wants an image fetched with (`get_image_request`).
    pub fn image_request(
        &mut self,
        url: &str,
        context: Option<&BTreeMap<String, String>>,
    ) -> Result<NetRequest, AixError> {
        let bytes = self.with_input(Writer::encode(|w| w.string(url)), |me, u| {
            me.with_context(context, |me, c| {
                me.call_result("get_image_request", &[Val::I32(u), Val::I32(c)])
            })
        })?;
        let rid = Reader::new(&bytes).i32()?;
        match self.host().descriptors.remove(rid) {
            Some(Object::Request(r)) => Ok(*r),
            _ => Err(AixError::InvalidResult("get_image_request returned no request".into())),
        }
    }

    /// Runs `process_page_image` on a downloaded image and returns the image to show.
    pub fn process_page_image(
        &mut self,
        data: Vec<u8>,
        code: u16,
        headers: BTreeMap<String, String>,
        request_url: Option<String>,
        request_headers: BTreeMap<String, String>,
        context: Option<&BTreeMap<String, String>>,
    ) -> Result<Vec<u8>, AixError> {
        let image = self
            .host()
            .descriptors
            .add(Object::Image(Box::new(HostImage::from_bytes(data))));
        let encoded = Writer::encode(|w| {
            ImageResponse {
                code,
                headers,
                request_url,
                request_headers,
                image,
            }
            .encode(w)
        });
        let out = self.with_input(encoded, |me, r| {
            me.with_context(context, |me, c| {
                me.call_result("process_page_image", &[Val::I32(r), Val::I32(c)])
            })
        });
        self.host().descriptors.remove(image);
        let rid = Reader::new(&out?).i32()?;
        self.take_image(rid)
            .ok_or_else(|| AixError::InvalidResult("process_page_image returned no image".into()))
    }

    /// The encoded image behind a `PageContent::Image` descriptor, which is then released.
    pub fn take_image(&mut self, rid: i32) -> Option<Vec<u8>> {
        match self.host().descriptors.remove(rid) {
            Some(Object::Image(image)) => image.encoded(),
            _ => None,
        }
    }
}

fn minus_one(kind: &wasmi::ValType) -> Val {
    match kind {
        wasmi::ValType::I32 => Val::I32(-1),
        wasmi::ValType::I64 => Val::I64(-1),
        wasmi::ValType::F32 => Val::F32(wasmi::F32::from_float(-1.0)),
        wasmi::ValType::F64 => Val::F64(wasmi::F64::from_float(-1.0)),
        _ => Val::I32(0),
    }
}

fn slice(data: &[u8], ptr: u32, count: usize) -> Result<&[u8], AixError> {
    let start = ptr as usize;
    data.get(start..start.saturating_add(count))
        .ok_or_else(|| AixError::Aborted("memory access out of bounds".into()))
}

fn read_i32(data: &[u8], ptr: u32) -> Result<i32, AixError> {
    let s = slice(data, ptr, 4)?;
    Ok(i32::from_le_bytes([s[0], s[1], s[2], s[3]]))
}

// MARK: guest memory, for host functions

fn caller_memory(caller: &Caller<'_, Host>) -> Result<Memory, wasmi::Error> {
    match caller.get_export("memory") {
        Some(Extern::Memory(m)) => Ok(m),
        _ => Err(wasmi::Error::new("the module exports no memory")),
    }
}

fn oob() -> wasmi::Error {
    wasmi::Error::new("memory access out of bounds")
}

pub fn read(caller: &Caller<'_, Host>, ptr: u32, count: usize) -> Result<Vec<u8>, wasmi::Error> {
    if count == 0 {
        return Ok(vec![]);
    }
    let memory = caller_memory(caller)?;
    let data = memory.data(caller);
    let start = ptr as usize;
    data.get(start..start.saturating_add(count))
        .map(|s| s.to_vec())
        .ok_or_else(oob)
}

/// Invalid UTF-8 is replaced rather than refused, as Rust strings never contain any.
pub fn read_string(caller: &Caller<'_, Host>, ptr: u32, count: usize) -> Result<String, wasmi::Error> {
    Ok(String::from_utf8_lossy(&read(caller, ptr, count)?).into_owned())
}

pub fn read_i32_at(caller: &Caller<'_, Host>, ptr: u32) -> Result<i32, wasmi::Error> {
    let b = read(caller, ptr, 4)?;
    Ok(i32::from_le_bytes([b[0], b[1], b[2], b[3]]))
}

pub fn write(caller: &mut Caller<'_, Host>, ptr: u32, bytes: &[u8]) -> Result<(), wasmi::Error> {
    if bytes.is_empty() {
        return Ok(());
    }
    let memory = caller_memory(caller)?;
    let data = memory.data_mut(&mut *caller);
    let start = ptr as usize;
    data.get_mut(start..start.saturating_add(bytes.len()))
        .ok_or_else(oob)?
        .copy_from_slice(bytes);
    Ok(())
}

/// Bytes a source passed as a result pointer (`[len][cap][postcard…]`), as `defaults.set` and `canvas.stroke`
/// receive.
pub fn read_result_bytes(caller: &Caller<'_, Host>, ptr: u32) -> Result<Vec<u8>, wasmi::Error> {
    let length = read_i32_at(caller, ptr)?;
    if length < 8 {
        return Ok(vec![]);
    }
    read(caller, ptr + 8, length as usize - 8)
}

// MARK: arguments

pub trait Args {
    fn u32(&self, i: usize) -> u32;
    fn i32(&self, i: usize) -> i32 {
        self.u32(i) as i32
    }
    /// A length or size argument (`usize` in the bindings).
    fn size(&self, i: usize) -> usize {
        self.u32(i) as usize
    }
    fn f32(&self, i: usize) -> f32;
    fn f64(&self, i: usize) -> f64;
}

impl Args for [Val] {
    fn u32(&self, i: usize) -> u32 {
        match self.get(i) {
            Some(Val::I32(v)) => *v as u32,
            Some(Val::I64(v)) => *v as u32,
            _ => 0,
        }
    }

    fn f32(&self, i: usize) -> f32 {
        match self.get(i) {
            Some(Val::F32(v)) => v.to_float(),
            _ => 0.0,
        }
    }

    fn f64(&self, i: usize) -> f64 {
        match self.get(i) {
            Some(Val::F64(v)) => v.to_float(),
            _ => 0.0,
        }
    }
}

pub fn ret(value: i32) -> Result<Vec<Val>, wasmi::Error> {
    Ok(vec![Val::I32(value)])
}

pub fn ret_bool(value: bool) -> Result<Vec<Val>, wasmi::Error> {
    Ok(vec![Val::I32(value as i32)])
}

/// Reads the string argument at `i` (pointer) and `i + 1` (length).
pub fn arg_string(caller: &Caller<'_, Host>, args: &[Val], i: usize) -> Result<String, wasmi::Error> {
    read_string(caller, args.u32(i), args.size(i + 1))
}
