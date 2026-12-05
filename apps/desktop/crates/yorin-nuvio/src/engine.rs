//! One provider run: a fresh rquickjs runtime + context on its own thread, an event loop over a channel (fetch
//! completions, timers), and a single deadline for everything the run does. The thread ends with the run; nothing
//! is kept between runs, so a provider can never see another provider's (or its own earlier) state.

use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    rc::Rc,
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc, Arc,
    },
    time::{Duration, Instant},
};

use base64::Engine as _;
use rquickjs::{
    function::{Func, This},
    prelude::Opt,
    Coerced, Context, Ctx, FromJs, Function, Object, Persistent, Runtime, Value,
};
use serde_json::{json, Map};
use tokio::sync::oneshot;
use yorin_html::Document;
use yorin_net::NetError;

use crate::{HostEnv, PluginError, StreamRequest, CRYPTO_JS, PRELUDE};

enum Msg {
    HttpDone { id: u64, result: Result<String, String> },
}

type Reply = Result<String, PluginError>;
type ReplySlot = Rc<RefCell<Option<oneshot::Sender<Reply>>>>;

/// HTML documents a run parsed (cheerio's `load`), dropped with the run.
#[derive(Default)]
struct Docs {
    next: u32,
    map: HashMap<u32, Document>,
}

struct Shared {
    provider_id: String,
    env: HostEnv,
    tx: mpsc::Sender<Msg>,
    next_id: Cell<u64>,
    requests: Cell<u32>,
    deadline: Instant,
    http_callbacks: RefCell<HashMap<u64, Persistent<Function<'static>>>>,
    timers: RefCell<HashMap<u64, (Instant, Persistent<Function<'static>>)>>,
    docs: RefCell<Docs>,
}

/// One run's inputs.
pub(crate) struct Job {
    pub code: Arc<str>,
    pub provider_id: String,
    pub request: StreamRequest,
    pub media_type: &'static str,
    pub globals: Map<String, serde_json::Value>,
    pub env: HostEnv,
    pub cancel: Arc<AtomicBool>,
}

/// Starts a run and returns its answer: the JSON text of what `getStreams` resolved to.
///
/// The thread stops itself at `deadline` (synchronous code is interrupted there too); `cancel` stops it early.
pub(crate) fn spawn(job: Job) -> oneshot::Receiver<Reply> {
    let (reply, rx) = oneshot::channel();
    let name = format!("nuvio.{}", job.provider_id);
    let spawned = std::thread::Builder::new()
        .name(name)
        .stack_size(16 * 1024 * 1024)
        .spawn(move || run_thread(job, reply));
    if let Err(e) = spawned {
        let (tx, rx) = oneshot::channel();
        let _ = tx.send(Err(PluginError::Load(e.to_string())));
        return rx;
    }
    rx
}

fn run_thread(job: Job, reply: oneshot::Sender<Reply>) {
    let Job {
        code,
        provider_id,
        request,
        media_type,
        globals,
        env,
        cancel,
    } = job;
    let started = Instant::now();
    let deadline = started + env.limits.provider_timeout;
    let rt = match Runtime::new() {
        Ok(rt) => rt,
        Err(e) => {
            let _ = reply.send(Err(PluginError::Load(e.to_string())));
            return;
        }
    };
    rt.set_memory_limit(env.limits.memory_bytes);
    rt.set_max_stack_size(4 * 1024 * 1024);
    {
        let cancel = cancel.clone();
        rt.set_interrupt_handler(Some(Box::new(move || {
            Instant::now() > deadline || cancel.load(Ordering::Relaxed)
        })));
    }
    let context = match Context::full(&rt) {
        Ok(c) => c,
        Err(e) => {
            let _ = reply.send(Err(PluginError::Load(e.to_string())));
            return;
        }
    };
    let (tx, rx) = mpsc::channel::<Msg>();
    let shared = Rc::new(Shared {
        provider_id: provider_id.clone(),
        env: env.clone(),
        tx,
        next_id: Cell::new(1),
        requests: Cell::new(0),
        deadline,
        http_callbacks: RefCell::new(HashMap::new()),
        timers: RefCell::new(HashMap::new()),
        docs: RefCell::new(Docs::default()),
    });
    let slot: ReplySlot = Rc::new(RefCell::new(Some(reply)));

    let loaded = context.with(|ctx| load_and_start(&ctx, &shared, &code, &request, media_type, &globals, slot.clone()));
    if let Err(e) = loaded {
        finish(&slot, Err(e));
    }
    drain(&context, &shared);

    while slot.borrow().is_some() {
        if cancel.load(Ordering::Relaxed) {
            finish(&slot, Err(PluginError::Cancelled));
            break;
        }
        let now = Instant::now();
        if now >= deadline {
            finish(&slot, Err(PluginError::Timeout(env.limits.provider_timeout.as_secs())));
            break;
        }
        let next_timer = shared.timers.borrow().values().map(|(at, _)| *at).min();
        // Wake at least every 250 ms to notice a cancel.
        let wake = [Some(deadline), next_timer, Some(now + Duration::from_millis(250))]
            .into_iter()
            .flatten()
            .min()
            .unwrap_or(deadline);
        match rx.recv_timeout(wake.saturating_duration_since(now)) {
            Ok(Msg::HttpDone { id, result }) => {
                let callback = shared.http_callbacks.borrow_mut().remove(&id);
                if let Some(callback) = callback {
                    context.with(|ctx| call_back(&ctx, &shared, callback, result));
                }
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {}
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
        }
        // Timers that are due, oldest first.
        loop {
            let now = Instant::now();
            let due = {
                let timers = shared.timers.borrow();
                timers
                    .iter()
                    .filter(|(_, (at, _))| *at <= now)
                    .min_by_key(|(id, (at, _))| (*at, **id))
                    .map(|(id, _)| *id)
            };
            let Some(id) = due else { break };
            let Some((_, callback)) = shared.timers.borrow_mut().remove(&id) else {
                break;
            };
            context.with(|ctx| {
                if let Ok(f) = callback.restore(&ctx) {
                    if f.call::<_, ()>(()).is_err() {
                        let message = describe_exception(&ctx);
                        log(&shared, "error", &format!("timer: {message}"));
                    }
                }
            });
            drain(&context, &shared);
            if slot.borrow().is_none() {
                break;
            }
        }
        drain(&context, &shared);
    }
    if Instant::now() > deadline && slot.borrow().is_some() {
        finish(&slot, Err(PluginError::Timeout(env.limits.provider_timeout.as_secs())));
    }
    shared.http_callbacks.borrow_mut().clear();
    shared.timers.borrow_mut().clear();
    shared.docs.borrow_mut().map.clear();
    drop(context);
    drop(rt);
}

fn log(shared: &Shared, level: &str, message: &str) {
    let message: String = message.chars().take(2000).collect();
    (shared.env.log)(&shared.provider_id, level, &message);
}

/// Runs promise jobs until none are left (a job that throws is logged; the rest continue).
fn drain(context: &Context, shared: &Shared) {
    context.with(|ctx| {
        for _ in 0..100_000 {
            match ctx.drain_jobs() {
                Ok(()) => break,
                Err(_) => {
                    let message = describe_exception(&ctx);
                    if message.contains("interrupted") {
                        break;
                    }
                    log(shared, "error", &format!("unhandled job error: {message}"));
                }
            }
        }
    });
}

fn finish(slot: &ReplySlot, result: Reply) {
    if let Some(reply) = slot.borrow_mut().take() {
        let _ = reply.send(result);
    }
}

fn describe_exception(ctx: &Ctx<'_>) -> String {
    let value = ctx.catch();
    if let Some(ex) = value.as_exception() {
        let message = ex.message().unwrap_or_default();
        if message.is_empty() {
            return "Unknown JavaScript error".into();
        }
        return message;
    }
    if value.is_undefined() || value.is_null() {
        return "The provider was interrupted (time or memory limit)".into();
    }
    Coerced::<String>::from_js(ctx, value)
        .map(|c| c.0)
        .unwrap_or_else(|_| "Unknown JavaScript error".into())
}

fn js_err<T>(ctx: &Ctx<'_>, message: &str) -> rquickjs::Result<T> {
    Err(rquickjs::Exception::throw_message(ctx, message))
}

fn load_and_start(
    ctx: &Ctx<'_>,
    shared: &Rc<Shared>,
    code: &str,
    request: &StreamRequest,
    media_type: &str,
    globals: &Map<String, serde_json::Value>,
    slot: ReplySlot,
) -> Result<(), PluginError> {
    install_bridge(ctx, shared).map_err(|e| PluginError::Load(format!("bridge: {e}")))?;
    let g = ctx.globals();
    let config = json!({ "providerId": shared.provider_id, "globals": globals });
    let config = ctx
        .json_parse(config.to_string())
        .map_err(|e| PluginError::Load(e.to_string()))?;
    g.set("__nuvioConfig", config)
        .map_err(|e| PluginError::Load(e.to_string()))?;
    ctx.eval::<(), _>(PRELUDE)
        .map_err(|_| PluginError::Load(format!("prelude: {}", describe_exception(ctx))))?;
    ctx.eval::<(), _>(CRYPTO_JS)
        .map_err(|_| PluginError::Load(format!("crypto-js: {}", describe_exception(ctx))))?;
    // The provider runs as a CommonJS module; a provider that declares a global `getStreams` works too.
    let wrapped = format!(
        "(function (module, exports, require, __filename, __dirname) {{\n{code}\n;\
         if (typeof getStreams === 'function' && !module.exports.getStreams && !exports.getStreams) \
         {{ module.exports.getStreams = getStreams; }}\n}})"
    );
    let factory: Function = ctx
        .eval(wrapped)
        .map_err(|_| PluginError::Script(describe_exception(ctx)))?;
    let nuvio: Object = g
        .get("__nuvio")
        .map_err(|_| PluginError::Load("the prelude did not load".into()))?;
    let load: Function = nuvio
        .get("load")
        .map_err(|_| PluginError::Load("the prelude has no load()".into()))?;
    load.call::<_, ()>((This(nuvio.clone()), factory))
        .map_err(|_| PluginError::Script(describe_exception(ctx)))?;

    let run: Function = nuvio
        .get("run")
        .map_err(|_| PluginError::Load("the prelude has no run()".into()))?;
    let callback = Function::new(ctx.clone(), move |error: Opt<Value<'_>>, result: Opt<Value<'_>>| {
        let error = error.0.filter(|v| !v.is_null() && !v.is_undefined());
        let reply = match error {
            Some(e) => Err(PluginError::Script(
                e.as_string()
                    .and_then(|s| s.to_string().ok())
                    .unwrap_or_else(|| "Unknown error".into()),
            )),
            None => Ok(result
                .0
                .and_then(|v| v.as_string().and_then(|s| s.to_string().ok()))
                .unwrap_or_else(|| "[]".into())),
        };
        finish(&slot, reply);
    })
    .map_err(|e| PluginError::Load(e.to_string()))?;
    let season = request.season.map(|s| s as f64);
    let episode = request.episode.map(|e| e as f64);
    run.call::<_, ()>((
        This(nuvio),
        request.tmdb_id.as_str(),
        media_type,
        season,
        episode,
        callback,
    ))
    .map_err(|_| PluginError::Script(describe_exception(ctx)))
}

fn call_back(ctx: &Ctx<'_>, shared: &Shared, callback: Persistent<Function<'static>>, result: Result<String, String>) {
    let Ok(f) = callback.restore(ctx) else { return };
    let null = Value::new_null(ctx.clone());
    let text = |t: String| {
        rquickjs::String::from_str(ctx.clone(), &t)
            .map(|s| s.into_value())
            .unwrap_or(null.clone())
    };
    let (err, ok) = match result {
        Ok(json) => (null.clone(), text(json)),
        Err(e) => (text(e), null.clone()),
    };
    if f.call::<_, ()>((err, ok)).is_err() {
        let message = describe_exception(ctx);
        log(shared, "error", &message);
    }
}

/// `__native`: what the prelude builds the provider globals from. The prelude hides it afterwards.
fn install_bridge(ctx: &Ctx<'_>, shared: &Rc<Shared>) -> rquickjs::Result<()> {
    let n = Object::new(ctx.clone())?;
    {
        let s = shared.clone();
        n.set(
            "fetch",
            Func::from(
                move |ctx: Ctx<'_>, json: String, callback: Persistent<Function<'static>>| -> rquickjs::Result<()> {
                    let count = s.requests.get() + 1;
                    if count > s.env.limits.max_requests {
                        return js_err(
                            &ctx,
                            &format!("fetch refused: more than {} requests", s.env.limits.max_requests),
                        );
                    }
                    s.requests.set(count);
                    let id = s.next_id.get();
                    s.next_id.set(id + 1);
                    s.http_callbacks.borrow_mut().insert(id, callback);
                    start_http(&s, id, &json);
                    Ok(())
                },
            ),
        )?;
    }
    {
        let s = shared.clone();
        n.set(
            "setTimer",
            Func::from(move |ms: Opt<f64>, callback: Persistent<Function<'static>>| -> f64 {
                let id = s.next_id.get();
                s.next_id.set(id + 1);
                let ms = ms.0.filter(|m| m.is_finite()).unwrap_or(0.0).clamp(0.0, 3_600_000.0);
                let at = Instant::now() + Duration::from_micros((ms * 1000.0) as u64);
                s.timers.borrow_mut().insert(id, (at, callback));
                id as f64
            }),
        )?;
    }
    {
        let s = shared.clone();
        n.set(
            "clearTimer",
            Func::from(move |id: Opt<Value<'_>>| {
                if let Some(n) = id.0.and_then(|v| v.as_number()) {
                    s.timers.borrow_mut().remove(&(n as u64));
                }
            }),
        )?;
    }
    {
        let s = shared.clone();
        n.set(
            "log",
            Func::from(move |level: Coerced<String>, message: Coerced<String>| log(&s, &level.0, &message.0)),
        )?;
    }
    n.set(
        "randomBytes",
        Func::from(|count: f64| -> Vec<u8> {
            let mut buf = vec![0u8; (count.max(0.0) as usize).min(65_536)];
            let _ = getrandom::fill(&mut buf);
            buf
        }),
    )?;
    n.set(
        "btoa",
        Func::from(|ctx: Ctx<'_>, text: String| -> rquickjs::Result<String> {
            let mut bytes = Vec::with_capacity(text.len());
            for c in text.chars() {
                let code = c as u32;
                if code > 0xFF {
                    return js_err(&ctx, "btoa: the string contains characters outside of Latin1");
                }
                bytes.push(code as u8);
            }
            Ok(base64::engine::general_purpose::STANDARD.encode(bytes))
        }),
    )?;
    n.set(
        "atob",
        Func::from(|ctx: Ctx<'_>, text: String| -> rquickjs::Result<String> {
            let cleaned: String = text.chars().filter(|c| !c.is_ascii_whitespace()).collect();
            let trimmed = cleaned.trim_end_matches('=');
            match base64::engine::general_purpose::STANDARD_NO_PAD.decode(trimmed) {
                Ok(bytes) => Ok(bytes.into_iter().map(char::from).collect()),
                Err(_) => js_err(&ctx, "atob: the string is not correctly encoded"),
            }
        }),
    )?;
    n.set(
        "parseUrl",
        Func::from(|href: String, base: Opt<String>| -> Option<String> {
            let parsed = match base.0.filter(|b| !b.is_empty()) {
                Some(base) => url::Url::parse(&base).ok()?.join(&href).ok()?,
                None => url::Url::parse(&href).ok()?,
            };
            let port = parsed.port().map(|p| p.to_string()).unwrap_or_default();
            let host = parsed.host_str().unwrap_or_default().to_string();
            Some(
                json!({
                    "href": parsed.as_str(),
                    "protocol": format!("{}:", parsed.scheme()),
                    "username": parsed.username(),
                    "password": parsed.password().unwrap_or_default(),
                    "hostname": host,
                    "port": port,
                    "pathname": parsed.path(),
                    "search": parsed.query().map(|q| format!("?{q}")).unwrap_or_default(),
                    "hash": parsed.fragment().map(|f| format!("#{f}")).unwrap_or_default(),
                    "origin": parsed.origin().ascii_serialization(),
                })
                .to_string(),
            )
        }),
    )?;
    install_html(ctx, &n, shared)?;
    ctx.globals().set("__native", n)?;
    Ok(())
}

/// The HTML half of the bridge, behind the prelude's cheerio subset: documents and node ids, as `yorin-js`.
fn install_html<'js>(ctx: &Ctx<'js>, n: &Object<'js>, shared: &Rc<Shared>) -> rquickjs::Result<()> {
    macro_rules! doc_fn {
        ($name:literal, |$doc:ident, $node:ident $(, $arg:ident : $ty:ty)*| $body:expr) => {{
            let s = shared.clone();
            n.set(
                $name,
                Func::from(move |ctx: Ctx<'_>, d: u32, $node: u32 $(, $arg: $ty)*| -> rquickjs::Result<_> {
                    let docs = s.docs.borrow();
                    let Some($doc) = docs.map.get(&d) else { return js_err(&ctx, "This HTML document is no longer available") };
                    Ok($body)
                }),
            )?;
        }};
    }
    let _ = ctx;
    {
        let s = shared.clone();
        n.set(
            "parseHtml",
            Func::from(move |ctx: Ctx<'_>, html: String| -> rquickjs::Result<u32> {
                let mut docs = s.docs.borrow_mut();
                if docs.map.len() >= 64 {
                    return js_err(&ctx, "too many HTML documents in one run");
                }
                let doc = Document::parse(&html, "");
                docs.next = docs.next.wrapping_add(1).max(1);
                let id = docs.next;
                docs.map.insert(id, doc);
                Ok(id)
            }),
        )?;
    }
    {
        let s = shared.clone();
        n.set(
            "select",
            Func::from(
                move |ctx: Ctx<'_>, d: u32, node: u32, css: String| -> rquickjs::Result<Vec<u32>> {
                    let docs = s.docs.borrow();
                    let Some(doc) = docs.map.get(&d) else {
                        return js_err(&ctx, "This HTML document is no longer available");
                    };
                    doc.select(node, &css).or_else(|e| js_err(&ctx, &e.to_string()))
                },
            ),
        )?;
    }
    doc_fn!("text", |doc, node| doc.text(node));
    doc_fn!("html", |doc, node| doc.html(node));
    doc_fn!("outerHtml", |doc, node| doc.outer_html(node));
    doc_fn!("attr", |doc, node, name: String| doc
        .has_attr(node, &name)
        .then(|| doc.attr(node, &name)));
    doc_fn!("attributes", |doc, node| doc
        .attributes(node)
        .into_iter()
        .map(|(k, v)| vec![k, v])
        .collect::<Vec<_>>());
    doc_fn!("tagName", |doc, node| doc.tag_name(node));
    doc_fn!("data", |doc, node| doc.data(node));
    doc_fn!("val", |doc, node| doc.val(node));
    doc_fn!("parent", |doc, node| doc.parent(node).map(i64::from).unwrap_or(-1));
    doc_fn!("children", |doc, node| doc.children(node));
    doc_fn!("next", |doc, node| doc
        .next_element_sibling(node)
        .map(i64::from)
        .unwrap_or(-1));
    doc_fn!("prev", |doc, node| doc
        .previous_element_sibling(node)
        .map(i64::from)
        .unwrap_or(-1));
    doc_fn!("root", |doc, node| {
        let _ = node;
        doc.root()
    });
    Ok(())
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct HttpRequest {
    url: String,
    #[serde(default)]
    method: Option<String>,
    #[serde(default)]
    headers: Vec<(String, String)>,
    #[serde(default)]
    body: Option<String>,
    #[serde(default)]
    timeout_ms: Option<f64>,
    #[serde(default)]
    follow_redirects: Option<bool>,
}

fn start_http(shared: &Rc<Shared>, id: u64, json: &str) {
    let tx = shared.tx.clone();
    let request: HttpRequest = match serde_json::from_str(json) {
        Ok(r) => r,
        Err(e) => {
            let _ = tx.send(Msg::HttpDone {
                id,
                result: Err(format!("Invalid request: {e}")),
            });
            return;
        }
    };
    // Never longer than the run has left.
    let left = shared.deadline.saturating_duration_since(Instant::now());
    let asked = request
        .timeout_ms
        .filter(|m| m.is_finite() && *m >= 1.0)
        .map(|m| Duration::from_millis(m as u64))
        .unwrap_or(shared.env.limits.request_timeout);
    let timeout = asked.min(shared.env.limits.request_timeout).min(left);
    let max_bytes = shared.env.limits.max_response_bytes;
    let net_request = yorin_net::Request {
        url: request.url.clone(),
        method: request.method.unwrap_or_else(|| "GET".into()).to_ascii_uppercase(),
        headers: request.headers,
        body: request.body.map(String::into_bytes),
        fetch: None,
        initiator: None,
        site: None,
        cookies: vec![],
        follow_redirects: request.follow_redirects.unwrap_or(true),
        timeout: Some(timeout),
        ensure_success: false,
    };
    let transport = shared.env.transport.clone();
    shared.env.runtime.spawn(async move {
        let sent = tokio::time::timeout(timeout, transport.send(net_request)).await;
        let result = match sent {
            Err(_) | Ok(Err(NetError::Timeout)) => Err(format!("timed out after {} ms", timeout.as_millis())),
            Ok(Ok(response)) if response.body.len() > max_bytes => {
                Err(format!("response larger than {} MB", max_bytes / (1024 * 1024)))
            }
            Ok(Ok(response)) => Ok(response_json(&response)),
            // A bot check is a page like any other; nothing is solved here.
            Ok(Err(NetError::Challenge { url, .. })) => Ok(json!({
                "status": 403,
                "url": url,
                "headers": [["content-type", "text/html"]],
                "body": "",
            })
            .to_string()),
            Ok(Err(NetError::Blocked(host))) => Err(format!("refused: {host} is a local or private address")),
            Ok(Err(e)) => Err(e.to_string()),
        };
        let _ = tx.send(Msg::HttpDone { id, result });
    });
}

fn response_json(response: &yorin_net::Response) -> String {
    let headers: Vec<(String, String)> = response
        .headers
        .iter()
        .filter(|(k, _)| k != "set-cookie")
        .map(|(k, v)| (k.to_ascii_lowercase(), v.clone()))
        .collect();
    json!({
        "status": response.status,
        "url": response.url,
        "headers": headers,
        "body": response.text(),
    })
    .to_string()
}
