//! The extension thread: one rquickjs runtime + context, an event loop over a channel, the native bridge.

use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    rc::Rc,
    sync::{mpsc, Arc},
    time::{Duration, Instant},
};

use base64::Engine as _;
use rquickjs::{
    function::{Func, This},
    prelude::Opt,
    Array, Coerced, Context, Ctx, Exception, FromJs, Function, Object, Persistent, Runtime, Value,
};
use sha2::{Digest, Sha256};
use tokio::sync::oneshot;
use yorin_html::Document;
use yorin_net::{FetchKind, NetError, RateLimiter};

use crate::{generate_source_id, HostEnv, JsError, LoadedSource, SourceInfo, HOST_API_LEVEL};

/// Where a call's result goes, taken once.
type ReplySlot = Rc<RefCell<Option<oneshot::Sender<Result<String, JsError>>>>>;
/// Per source: id, base URL, rate limiters by rule index.
type SourceSlot = (i64, String, Vec<Arc<RateLimiter>>);

const PRELUDE: &str = include_str!("prelude.js");
const FAR: Duration = Duration::from_secs(60 * 60 * 24 * 365);

enum Msg {
    Invoke {
        index: usize,
        method: String,
        args: String,
        timeout: Duration,
        reply: oneshot::Sender<Result<String, JsError>>,
    },
    HttpDone {
        id: u64,
        result: Result<String, String>,
        challenge: Option<(String, String)>,
    },
    Shutdown,
}

/// A loaded extension. Dropping it stops its thread.
pub struct Extension {
    tx: mpsc::Sender<Msg>,
    pub name: String,
    pub api: i32,
    pub sources: Vec<LoadedSource>,
    call_timeout: Duration,
}

impl Drop for Extension {
    fn drop(&mut self) {
        let _ = self.tx.send(Msg::Shutdown);
    }
}

impl Extension {
    /// Evaluates `script` on a new thread and reads its sources. Blocks until the script is loaded.
    pub fn load(script: &str, name: &str, env: HostEnv) -> Result<Extension, JsError> {
        let (tx, rx) = mpsc::channel::<Msg>();
        let (ready_tx, ready_rx) = mpsc::channel::<Result<(i32, Vec<LoadedSource>), JsError>>();
        let script = script.to_string();
        let thread_name = name.to_string();
        let loop_tx = tx.clone();
        let call_timeout = env.limits.call_timeout;
        std::thread::Builder::new()
            .name(format!("extension.{name}"))
            .stack_size(16 * 1024 * 1024)
            .spawn(move || run_thread(script, thread_name, env, rx, loop_tx, ready_tx))
            .map_err(|e| JsError::Load(e.to_string()))?;
        let (api, sources) = ready_rx
            .recv()
            .map_err(|_| JsError::Load("the extension thread stopped".into()))??;
        Ok(Extension {
            tx,
            name: name.to_string(),
            api,
            sources,
            call_timeout,
        })
    }

    /// Calls `method` on source `index` through `__extension.default.invoke`, returning the result JSON.
    pub async fn invoke(&self, index: usize, method: &str, args: &serde_json::Value) -> Result<String, JsError> {
        self.invoke_with_timeout(index, method, args, self.call_timeout).await
    }

    pub async fn invoke_with_timeout(
        &self,
        index: usize,
        method: &str,
        args: &serde_json::Value,
        timeout: Duration,
    ) -> Result<String, JsError> {
        let (reply, rx) = oneshot::channel();
        self.tx
            .send(Msg::Invoke {
                index,
                method: method.to_string(),
                args: args.to_string(),
                timeout,
                reply,
            })
            .map_err(|_| JsError::Closed)?;
        rx.await.map_err(|_| JsError::Closed)?
    }

    /// `invoke`, then decode the JSON result.
    pub async fn call<T: serde::de::DeserializeOwned>(
        &self,
        index: usize,
        method: &str,
        args: &serde_json::Value,
    ) -> Result<T, JsError> {
        let json = self.invoke(index, method, args).await?;
        serde_json::from_str(&json).map_err(|e| JsError::Script(format!("{method} returned unexpected data: {e}")))
    }
}

struct Docs {
    next: u32,
    map: HashMap<u32, Document>,
}

struct PendingInvoke {
    deadline: Instant,
    reply: ReplySlot,
}

/// State the native bridge shares with the loop (all on the extension thread).
struct Shared {
    name: String,
    env: HostEnv,
    docs: RefCell<Docs>,
    http_callbacks: RefCell<HashMap<u64, Persistent<Function<'static>>>>,
    next_id: Cell<u64>,
    tx: mpsc::Sender<Msg>,
    sources: RefCell<Vec<SourceSlot>>,
    /// Challenge messages handed to the script → URL, newest last (the iOS `ChallengeLog`).
    challenges: RefCell<Vec<(String, String, String)>>,
}

fn run_thread(
    script: String,
    name: String,
    env: HostEnv,
    rx: mpsc::Receiver<Msg>,
    tx: mpsc::Sender<Msg>,
    ready: mpsc::Sender<Result<(i32, Vec<LoadedSource>), JsError>>,
) {
    let setup = || -> Result<(Runtime, Context), JsError> {
        let rt = Runtime::new().map_err(|e| JsError::Load(e.to_string()))?;
        rt.set_memory_limit(env.limits.memory_bytes);
        rt.set_max_stack_size(8 * 1024 * 1024);
        let ctx = Context::full(&rt).map_err(|e| JsError::Load(e.to_string()))?;
        Ok((rt, ctx))
    };
    let (rt, context) = match setup() {
        Ok(v) => v,
        Err(e) => {
            let _ = ready.send(Err(e));
            return;
        }
    };
    let deadline = Rc::new(Cell::new(Instant::now() + FAR));
    {
        let deadline = deadline.clone();
        rt.set_interrupt_handler(Some(Box::new(move || Instant::now() > deadline.get())));
    }
    let shared = Rc::new(Shared {
        name: name.clone(),
        env: env.clone(),
        docs: RefCell::new(Docs {
            next: 1,
            map: HashMap::new(),
        }),
        http_callbacks: RefCell::new(HashMap::new()),
        next_id: Cell::new(1),
        tx,
        sources: RefCell::new(Vec::new()),
        challenges: RefCell::new(Vec::new()),
    });

    deadline.set(Instant::now() + env.limits.call_timeout);
    let loaded = context.with(|ctx| load_script(&ctx, &shared, &script, &name));
    deadline.set(Instant::now() + FAR);
    match loaded {
        Ok(v) => {
            let _ = ready.send(Ok(v));
        }
        Err(e) => {
            let _ = ready.send(Err(e));
            return;
        }
    }

    let mut pending: HashMap<u64, PendingInvoke> = HashMap::new();
    let mut next_invoke = 0u64;
    loop {
        let wait = pending
            .values()
            .map(|p| p.deadline.saturating_duration_since(Instant::now()))
            .min()
            .unwrap_or(Duration::from_secs(3600))
            .max(Duration::from_millis(1));
        let msg = match rx.recv_timeout(wait) {
            Ok(m) => Some(m),
            Err(mpsc::RecvTimeoutError::Timeout) => None,
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
        };
        match msg {
            Some(Msg::Shutdown) => break,
            Some(Msg::Invoke {
                index,
                method,
                args,
                timeout,
                reply,
            }) => {
                next_invoke += 1;
                let slot = Rc::new(RefCell::new(Some(reply)));
                pending.insert(
                    next_invoke,
                    PendingInvoke {
                        deadline: Instant::now() + timeout,
                        reply: slot.clone(),
                    },
                );
                deadline.set(Instant::now() + timeout.min(Duration::from_secs(60)));
                let result = context.with(|ctx| start_invoke(&ctx, index, &method, &args, slot.clone(), &shared));
                if let Err(message) = result {
                    finish(&slot, Err(classify(&shared, message)));
                }
                deadline.set(Instant::now() + FAR);
            }
            Some(Msg::HttpDone { id, result, challenge }) => {
                if let (Some((host, url)), Err(message)) = (challenge, &result) {
                    let mut log = shared.challenges.borrow_mut();
                    log.retain(|(m, _, _)| m != message);
                    log.push((message.clone(), host, url));
                    if log.len() > 8 {
                        log.remove(0);
                    }
                }
                let callback = shared.http_callbacks.borrow_mut().remove(&id);
                if let Some(callback) = callback {
                    deadline.set(Instant::now() + Duration::from_secs(60));
                    context.with(|ctx| {
                        if let Ok(f) = callback.restore(&ctx) {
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
                                let message = describe_exception(&ctx);
                                (shared.env.log)(&shared.name, "error", &message);
                            }
                        }
                    });
                    deadline.set(Instant::now() + FAR);
                }
            }
            None => {}
        }
        // Drain promise jobs (a job that throws is logged; the rest continue).
        deadline.set(Instant::now() + Duration::from_secs(60));
        context.with(|ctx| loop {
            match ctx.drain_jobs() {
                Ok(()) => break,
                Err(_) => {
                    let message = describe_exception(&ctx);
                    (shared.env.log)(&shared.name, "error", &format!("unhandled job error: {message}"));
                }
            }
        });
        deadline.set(Instant::now() + FAR);
        // Settle finished and timed-out calls.
        let now = Instant::now();
        pending.retain(|_, p| {
            if p.reply.borrow().is_none() {
                return false;
            }
            if now >= p.deadline {
                finish(&p.reply, Err(JsError::Timeout));
                return false;
            }
            true
        });
        if pending.is_empty() {
            let mut docs = shared.docs.borrow_mut();
            docs.map.clear();
        }
    }
    // Drop callbacks before the context goes away.
    shared.http_callbacks.borrow_mut().clear();
    drop(context);
    drop(rt);
}

fn finish(slot: &ReplySlot, result: Result<String, JsError>) {
    if let Some(reply) = slot.borrow_mut().take() {
        let _ = reply.send(result);
    }
}

/// Turns a rethrown challenge message back into `JsError::Challenge`.
fn classify(shared: &Shared, message: String) -> JsError {
    let challenges = shared.challenges.borrow();
    if let Some((_, host, url)) = challenges.iter().rev().find(|(m, _, _)| message.contains(m.as_str())) {
        return JsError::Challenge {
            host: host.clone(),
            url: url.clone(),
        };
    }
    JsError::Script(message)
}

fn describe_exception(ctx: &Ctx<'_>) -> String {
    let value = ctx.catch();
    if let Some(ex) = value.as_exception() {
        let mut message = ex.message().unwrap_or_default();
        if let Some(stack) = ex.stack().filter(|s| !s.is_empty()) {
            message = format!("{message}\n{stack}");
        }
        if message.is_empty() {
            return "Unknown JavaScript error".into();
        }
        return message;
    }
    if value.is_undefined() || value.is_null() {
        return "The script was interrupted (time or memory limit)".into();
    }
    Coerced::<String>::from_js(ctx, value)
        .map(|c| c.0)
        .unwrap_or_else(|_| "Unknown JavaScript error".into())
}

fn js_err<T>(ctx: &Ctx<'_>, message: &str) -> rquickjs::Result<T> {
    Err(Exception::throw_message(ctx, message))
}

fn load_script(
    ctx: &Ctx<'_>,
    shared: &Rc<Shared>,
    script: &str,
    name: &str,
) -> Result<(i32, Vec<LoadedSource>), JsError> {
    install_bridge(ctx, shared).map_err(|e| JsError::Load(format!("bridge: {e}")))?;
    ctx.eval::<(), _>(PRELUDE)
        .map_err(|_| JsError::Load(describe_exception(ctx)))?;
    ctx.eval::<(), _>(script.as_bytes().to_vec())
        .map_err(|_| JsError::Load(describe_exception(ctx)))?;
    let ext: Object = ctx
        .globals()
        .get::<_, Object>("__extension")
        .and_then(|e| e.get::<_, Object>("default"))
        .map_err(|_| JsError::Load("The script does not define __extension.default".into()))?;
    let api: i32 = ext.get("api").unwrap_or(1);
    if api > HOST_API_LEVEL {
        return Err(JsError::UnsupportedApi {
            required: api,
            available: HOST_API_LEVEL,
        });
    }
    let count: usize = ext
        .get::<_, Array>("sources")
        .map(|a| a.len())
        .map_err(|_| JsError::Load("The script has no sources".into()))?;
    let describe: Function = ext.get("describe").map_err(|_| JsError::Load("no describe()".into()))?;
    let mut sources = Vec::with_capacity(count);
    for index in 0..count {
        let json: String = describe
            .call((This(ext.clone()), index as i32))
            .map_err(|_| JsError::Load(describe_exception(ctx)))?;
        let info: SourceInfo = serde_json::from_str(&json)
            .map_err(|e| JsError::Load(format!("Source {index} has an invalid description: {e}")))?;
        let id = match &info.id {
            Some(fixed) => fixed
                .parse::<i64>()
                .map_err(|_| JsError::Load(format!("Invalid source ID {fixed}")))?,
            None => generate_source_id(&info.name, &info.lang, info.version_id.unwrap_or(1)),
        };
        let limiters = if shared.env.rate_limits_enabled {
            info.client
                .rate_limits
                .iter()
                .map(|r| Arc::new(RateLimiter::new(*r)))
                .collect()
        } else {
            vec![]
        };
        shared.sources.borrow_mut().push((id, info.base_url.clone(), limiters));
        sources.push(LoadedSource { index, id, info });
    }
    let _ = name;
    Ok((api, sources))
}

fn start_invoke(
    ctx: &Ctx<'_>,
    index: usize,
    method: &str,
    args: &str,
    slot: ReplySlot,
    shared: &Rc<Shared>,
) -> Result<(), String> {
    let ext: Object = ctx
        .globals()
        .get::<_, Object>("__extension")
        .and_then(|e| e.get::<_, Object>("default"))
        .map_err(|_| "The script does not define __extension.default".to_string())?;
    let invoke: Function = ext.get("invoke").map_err(|_| "no invoke()".to_string())?;
    let shared_cb = shared.clone();
    let callback = Function::new(ctx.clone(), move |error: Opt<Value<'_>>, result: Opt<Value<'_>>| {
        let error = error.0.filter(|v| !v.is_null() && !v.is_undefined());
        let reply = match error {
            Some(e) => {
                let message = e
                    .as_string()
                    .and_then(|s| s.to_string().ok())
                    .unwrap_or_else(|| "Unknown error".to_string());
                Err(classify(&shared_cb, message))
            }
            None => {
                let json = result
                    .0
                    .and_then(|v| v.as_string().and_then(|s| s.to_string().ok()))
                    .unwrap_or_else(|| "null".into());
                Ok(json)
            }
        };
        finish(&slot, reply);
    })
    .map_err(|e| e.to_string())?;
    invoke
        .call::<_, ()>((This(ext), index as i32, method, args, callback))
        .map_err(|_| describe_exception(ctx))
}

/// The native functions behind `__host` (wrapped by prelude.js).
fn install_bridge(ctx: &Ctx<'_>, shared: &Rc<Shared>) -> rquickjs::Result<()> {
    let n = Object::new(ctx.clone())?;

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

    {
        let s = shared.clone();
        n.set(
            "parse",
            Func::from(move |html: String, base: String| -> Vec<u32> {
                let doc = Document::parse(&html, &base);
                let root = doc.root();
                let mut docs = s.docs.borrow_mut();
                let id = docs.next;
                docs.next = docs.next.wrapping_add(1).max(1);
                docs.map.insert(id, doc);
                vec![id, root]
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
    {
        let s = shared.clone();
        n.set(
            "selectFirst",
            Func::from(
                move |ctx: Ctx<'_>, d: u32, node: u32, css: String| -> rquickjs::Result<i64> {
                    let docs = s.docs.borrow();
                    let Some(doc) = docs.map.get(&d) else {
                        return js_err(&ctx, "This HTML document is no longer available");
                    };
                    match doc.select_first(node, &css) {
                        Ok(found) => Ok(found.map(i64::from).unwrap_or(-1)),
                        Err(e) => js_err(&ctx, &e.to_string()),
                    }
                },
            ),
        )?;
    }
    doc_fn!("text", |doc, node| doc.text(node));
    doc_fn!("ownText", |doc, node| doc.own_text(node));
    doc_fn!("wholeText", |doc, node| doc.whole_text(node));
    doc_fn!("html", |doc, node| doc.html(node));
    doc_fn!("outerHtml", |doc, node| doc.outer_html(node));
    doc_fn!("attr", |doc, node, name: String| doc.attr(node, &name));
    doc_fn!("hasAttr", |doc, node, name: String| doc.has_attr(node, &name));
    doc_fn!("absUrl", |doc, node, name: String| doc.abs_url(node, &name));
    doc_fn!("tagName", |doc, node| doc.tag_name(node));
    doc_fn!("id", |doc, node| doc.id(node));
    doc_fn!("hasClass", |doc, node, name: String| doc.has_class(node, &name));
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
    {
        let s = shared.clone();
        n.set(
            "location",
            Func::from(move |d: u32| -> String {
                s.docs
                    .borrow()
                    .map
                    .get(&d)
                    .map(|doc| doc.location().to_string())
                    .unwrap_or_default()
            }),
        )?;
    }

    // Preferences: index → source id.
    {
        let s = shared.clone();
        n.set(
            "prefGet",
            Func::from(move |index: f64, key: String| -> Option<String> {
                let id = s.sources.borrow().get(index as usize).map(|(id, _, _)| *id)?;
                s.env.prefs.get(id, &key)
            }),
        )?;
    }
    {
        let s = shared.clone();
        n.set(
            "prefSet",
            Func::from(move |index: f64, key: String, json: String| {
                let Some(id) = s.sources.borrow().get(index as usize).map(|(id, _, _)| *id) else {
                    return;
                };
                let value = (json != "null" && json != "undefined").then_some(json.as_str());
                s.env.prefs.set(id, &key, value);
            }),
        )?;
    }

    // Utilities.
    {
        let limit = shared.env.limits.evaluate_timeout;
        n.set(
            "evaluate",
            Func::from(
                move |ctx: Ctx<'_>, script: String| -> rquickjs::Result<Option<String>> {
                    evaluate_isolated(&script, limit).or_else(|e| js_err(&ctx, &e))
                },
            ),
        )?;
    }
    n.set(
        "md5",
        Func::from(|text: String| -> String { hex(&md5::Md5::digest(text.as_bytes())) }),
    )?;
    n.set(
        "sha256",
        Func::from(|text: String| -> String { hex(&Sha256::digest(text.as_bytes())) }),
    )?;
    n.set(
        "base64Encode",
        Func::from(|text: String| -> String { base64::engine::general_purpose::STANDARD.encode(text.as_bytes()) }),
    )?;
    n.set(
        "base64Decode",
        Func::from(|text: String| -> Option<String> {
            // Foundation's `.ignoreUnknownCharacters`.
            let cleaned: String = text
                .chars()
                .filter(|c| c.is_ascii_alphanumeric() || *c == '+' || *c == '/' || *c == '=')
                .collect();
            let trimmed = cleaned.trim_end_matches('=');
            let bytes = base64::engine::general_purpose::STANDARD_NO_PAD.decode(trimmed).ok()?;
            String::from_utf8(bytes).ok()
        }),
    )?;
    {
        let s = shared.clone();
        n.set(
            "log",
            Func::from(move |level: String, message: String| (s.env.log)(&s.name, &level, &message)),
        )?;
    }

    // HTTP and WebView: callback-based, completed on this thread by the loop.
    {
        let s = shared.clone();
        n.set(
            "http",
            Func::from(
                move |payload: String, callback: Persistent<Function<'static>>| -> rquickjs::Result<()> {
                    let id = s.next_id.get();
                    s.next_id.set(id + 1);
                    s.http_callbacks.borrow_mut().insert(id, callback);
                    start_http(&s, id, payload);
                    Ok(())
                },
            ),
        )?;
    }
    {
        let s = shared.clone();
        n.set(
            "webview",
            Func::from(
                move |payload: String, callback: Persistent<Function<'static>>| -> rquickjs::Result<()> {
                    let id = s.next_id.get();
                    s.next_id.set(id + 1);
                    s.http_callbacks.borrow_mut().insert(id, callback);
                    let tx = s.tx.clone();
                    match s.env.webview.clone() {
                        Some(runner) => {
                            s.env.runtime.spawn(async move {
                                let result = runner.run(payload).await;
                                let _ = tx.send(Msg::HttpDone {
                                    id,
                                    result,
                                    challenge: None,
                                });
                            });
                        }
                        None => {
                            let _ = tx.send(Msg::HttpDone {
                                id,
                                result: Err("This app has no WebView for extensions.".into()),
                                challenge: None,
                            });
                        }
                    }
                    Ok(())
                },
            ),
        )?;
    }

    ctx.globals().set("__native", n)?;
    Ok(())
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// `evaluate(script)`: a fresh, empty runtime per call (upstream's isolated QuickJS), with its own deadline.
fn evaluate_isolated(script: &str, limit: Duration) -> Result<Option<String>, String> {
    let rt = Runtime::new().map_err(|e| e.to_string())?;
    rt.set_memory_limit(64 * 1024 * 1024);
    let deadline = Instant::now() + limit;
    rt.set_interrupt_handler(Some(Box::new(move || Instant::now() > deadline)));
    let ctx = Context::full(&rt).map_err(|e| e.to_string())?;
    ctx.with(|ctx| match ctx.eval::<Value, _>(script.as_bytes().to_vec()) {
        Ok(v) if v.is_undefined() || v.is_null() => Ok(None),
        Ok(v) => Coerced::<String>::from_js(&ctx, v)
            .map(|c| Some(c.0))
            .map_err(|e| e.to_string()),
        Err(_) => Err(describe_exception(&ctx)),
    })
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct HttpPayload {
    #[serde(default)]
    source: usize,
    url: String,
    #[serde(default = "get")]
    method: String,
    #[serde(default)]
    headers: HashMap<String, String>,
    #[serde(default)]
    body: Option<String>,
    #[serde(default)]
    body_base64: Option<String>,
    #[serde(default)]
    fetch: Option<String>,
    #[serde(default)]
    initiator: Option<String>,
    #[serde(default)]
    cookies: Vec<Vec<String>>,
    #[serde(default)]
    rate_limit: Option<usize>,
    #[serde(default = "yes")]
    ensure_success: bool,
    #[serde(default)]
    response_type: Option<String>,
}

fn get() -> String {
    "GET".into()
}
fn yes() -> bool {
    true
}

fn start_http(shared: &Rc<Shared>, id: u64, payload: String) {
    let tx = shared.tx.clone();
    let payload: HttpPayload = match serde_json::from_str(&payload) {
        Ok(p) => p,
        Err(e) => {
            let _ = tx.send(Msg::HttpDone {
                id,
                result: Err(format!("Invalid HTTP request: {e}")),
                challenge: None,
            });
            return;
        }
    };
    let (site, limiter) = {
        let sources = shared.sources.borrow();
        match sources.get(payload.source) {
            Some((_, base, limiters)) => (
                Some(base.clone()),
                payload.rate_limit.and_then(|i| limiters.get(i).cloned()),
            ),
            None => (None, None),
        }
    };
    let transport = shared.env.transport.clone();
    shared.env.runtime.spawn(async move {
        if let Some(l) = limiter {
            l.acquire().await;
        }
        let body = match (&payload.body_base64, &payload.body) {
            (Some(b64), _) => base64::engine::general_purpose::STANDARD.decode(b64).ok(),
            (None, Some(text)) => Some(text.clone().into_bytes()),
            _ => None,
        };
        let request = yorin_net::Request {
            url: payload.url.clone(),
            method: payload.method.clone(),
            headers: payload.headers.into_iter().collect(),
            body,
            fetch: payload.fetch.as_deref().and_then(FetchKind::parse),
            initiator: payload.initiator.clone(),
            site,
            cookies: payload
                .cookies
                .iter()
                .filter(|c| c.len() == 2)
                .map(|c| (c[0].clone(), c[1].clone()))
                .collect(),
            follow_redirects: true,
            timeout: None,
            ensure_success: false,
        };
        let mut challenge = None;
        let result = match transport.send(request).await {
            Ok(resp) => {
                if payload.ensure_success && !(200..300).contains(&resp.status) {
                    let host = url::Url::parse(&resp.url)
                        .ok()
                        .and_then(|u| u.host_str().map(str::to_string))
                        .unwrap_or_else(|| resp.url.clone());
                    Err(format!("HTTP {} from {}", resp.status, host))
                } else {
                    let body = if payload.response_type.as_deref() == Some("base64") {
                        base64::engine::general_purpose::STANDARD.encode(&resp.body)
                    } else {
                        resp.text()
                    };
                    let mut headers: serde_json::Map<String, serde_json::Value> = resp
                        .headers
                        .iter()
                        .map(|(k, v)| (k.clone(), serde_json::Value::String(v.clone())))
                        .collect();
                    if !resp.set_cookie.is_empty() {
                        headers.insert("set-cookie".into(), resp.set_cookie.join(", ").into());
                    }
                    Ok(
                        serde_json::json!({ "status": resp.status, "url": resp.url, "headers": headers, "body": body })
                            .to_string(),
                    )
                }
            }
            Err(e @ NetError::Challenge { .. }) => {
                let message = e.to_string();
                if let NetError::Challenge { host, url } = &e {
                    challenge = Some((host.clone(), url.clone()));
                }
                Err(message)
            }
            Err(e) => Err(e.to_string()),
        };
        let _ = tx.send(Msg::HttpDone { id, result, challenge });
    });
}
