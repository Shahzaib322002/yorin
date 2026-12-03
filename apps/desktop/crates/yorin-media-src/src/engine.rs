//! The source thread: one rquickjs runtime + context, an event loop over a channel, timers, the `__mediaHost`
//! bridge.

use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    rc::Rc,
    sync::mpsc,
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
use yorin_net::NetError;

use crate::{CallOptions, HostEnv, MediaError, SourceDescription, MEDIA_API, PRELUDE};

type Reply = Result<String, MediaError>;
type ReplySlot = Rc<RefCell<Option<oneshot::Sender<Reply>>>>;

const FAR: Duration = Duration::from_secs(60 * 60 * 24 * 365);
/// The bridge's default and largest request timeouts (`MediaHTTPRequest`).
const DEFAULT_HTTP_MS: u64 = 20_000;
const MAX_HTTP_MS: u64 = 60_000;

enum Msg {
    Invoke {
        method: String,
        args: String,
        timeout: Duration,
        reply: oneshot::Sender<Reply>,
    },
    HttpDone {
        id: u64,
        result: Result<String, String>,
    },
    Settings(String),
    Shutdown,
}

/// A loaded media source. Dropping it stops its thread (timers and in-flight requests are dropped).
pub struct MediaSource {
    tx: mpsc::Sender<Msg>,
    /// `__SOURCE_ID`: the script id in its repo.
    pub script_id: String,
    pub description: SourceDescription,
    limits: crate::Limits,
}

impl Drop for MediaSource {
    fn drop(&mut self) {
        let _ = self.tx.send(Msg::Shutdown);
    }
}

impl MediaSource {
    /// Runs the load sequence on a new thread: bridge and globals, prelude, script, `describe()`.
    pub fn load(
        script: &str,
        name: &str,
        script_id: &str,
        settings: Map<String, serde_json::Value>,
        env: HostEnv,
    ) -> Result<MediaSource, MediaError> {
        let (tx, rx) = mpsc::channel::<Msg>();
        let (ready_tx, ready_rx) = mpsc::channel::<Result<SourceDescription, MediaError>>();
        let script = script.to_string();
        let id = script_id.to_string();
        let loop_tx = tx.clone();
        let limits = env.limits;
        let settings_json = settings_object(script_id, settings);
        std::thread::Builder::new()
            .name(format!("media.{name}"))
            .stack_size(16 * 1024 * 1024)
            .spawn(move || run_thread(script, id, settings_json, env, rx, loop_tx, ready_tx))
            .map_err(|e| MediaError::Load(e.to_string()))?;
        let description = ready_rx
            .recv()
            .map_err(|_| MediaError::Load("the source thread stopped".into()))??;
        Ok(MediaSource {
            tx,
            script_id: script_id.to_string(),
            description,
            limits,
        })
    }

    /// Replaces `__settings` (the whole object, as the host contract asks).
    pub fn set_settings(&self, settings: Map<String, serde_json::Value>) {
        let _ = self.tx.send(Msg::Settings(settings_object(&self.script_id, settings)));
    }

    /// `__mediaRuntime.invoke(method, args)`, returning the result as JSON.
    pub async fn invoke(&self, method: &str, args: serde_json::Value) -> Result<serde_json::Value, MediaError> {
        let timeout = if method == "getVideoSources" {
            self.limits.video_sources_timeout
        } else {
            self.limits.call_timeout
        };
        let (reply, rx) = oneshot::channel();
        self.tx
            .send(Msg::Invoke {
                method: method.to_string(),
                args: args.to_string(),
                timeout,
                reply,
            })
            .map_err(|_| MediaError::Closed)?;
        let json = rx.await.map_err(|_| MediaError::Closed)??;
        serde_json::from_str(&json).map_err(|e| MediaError::InvalidResult {
            method: method.to_string(),
            reason: e.to_string(),
        })
    }

    pub async fn get_info(&self) -> Result<serde_json::Value, MediaError> {
        self.invoke("getInfo", json!([])).await
    }

    pub async fn get_home(&self, options: &CallOptions) -> Result<serde_json::Value, MediaError> {
        self.invoke("getHome", json!([options.json()])).await
    }

    pub async fn get_home_page(
        &self,
        row: &str,
        page: u32,
        options: &CallOptions,
    ) -> Result<serde_json::Value, MediaError> {
        self.invoke("getHomePage", json!([row, page, options.json()])).await
    }

    pub async fn search(&self, query: &str, page: u32, options: &CallOptions) -> Result<serde_json::Value, MediaError> {
        self.invoke("search", json!([query, page, options.json()])).await
    }

    pub async fn get_detail(&self, url: &str, options: &CallOptions) -> Result<serde_json::Value, MediaError> {
        self.invoke("getDetail", json!([url, options.json()])).await
    }

    pub async fn get_episodes(&self, url: &str, options: &CallOptions) -> Result<serde_json::Value, MediaError> {
        self.invoke("getEpisodes", json!([url, options.json()])).await
    }

    pub async fn get_video_sources(
        &self,
        episode_url: &str,
        options: &CallOptions,
    ) -> Result<serde_json::Value, MediaError> {
        self.invoke("getVideoSources", json!([episode_url, options.json()]))
            .await
    }
}

fn settings_object(script_id: &str, settings: Map<String, serde_json::Value>) -> String {
    let mut outer = Map::new();
    outer.insert(script_id.to_string(), serde_json::Value::Object(settings));
    serde_json::Value::Object(outer).to_string()
}

struct PendingInvoke {
    deadline: Instant,
    method: String,
    timeout: Duration,
    reply: ReplySlot,
}

/// State the bridge shares with the loop (all on the source thread).
struct Shared {
    script_id: String,
    env: HostEnv,
    tx: mpsc::Sender<Msg>,
    next_id: Cell<u64>,
    http_callbacks: RefCell<HashMap<u64, Persistent<Function<'static>>>>,
    timers: RefCell<HashMap<u64, (Instant, Persistent<Function<'static>>)>>,
}

fn run_thread(
    script: String,
    script_id: String,
    settings_json: String,
    env: HostEnv,
    rx: mpsc::Receiver<Msg>,
    tx: mpsc::Sender<Msg>,
    ready: mpsc::Sender<Result<SourceDescription, MediaError>>,
) {
    let setup = || -> Result<(Runtime, Context), MediaError> {
        let rt = Runtime::new().map_err(|e| MediaError::Load(e.to_string()))?;
        rt.set_memory_limit(env.limits.memory_bytes);
        rt.set_max_stack_size(8 * 1024 * 1024);
        let ctx = Context::full(&rt).map_err(|e| MediaError::Load(e.to_string()))?;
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
        script_id: script_id.clone(),
        env: env.clone(),
        tx,
        next_id: Cell::new(1),
        http_callbacks: RefCell::new(HashMap::new()),
        timers: RefCell::new(HashMap::new()),
    });

    deadline.set(Instant::now() + env.limits.call_timeout);
    let loaded = context.with(|ctx| load(&ctx, &shared, &script, &settings_json));
    deadline.set(Instant::now() + FAR);
    match loaded {
        Ok(description) => {
            let _ = ready.send(Ok(description));
        }
        Err(e) => {
            let _ = ready.send(Err(e));
            return;
        }
    }

    let mut pending: HashMap<u64, PendingInvoke> = HashMap::new();
    let mut next_invoke = 0u64;
    loop {
        let now = Instant::now();
        let next_timer = shared.timers.borrow().values().map(|(at, _)| *at).min();
        let next_deadline = pending.values().map(|p| p.deadline).min();
        let wait = [next_timer, next_deadline]
            .into_iter()
            .flatten()
            .min()
            .map(|at| at.saturating_duration_since(now))
            .unwrap_or(Duration::from_secs(3600));
        let msg = if wait.is_zero() {
            match rx.try_recv() {
                Ok(m) => Some(m),
                Err(mpsc::TryRecvError::Empty) => None,
                Err(mpsc::TryRecvError::Disconnected) => break,
            }
        } else {
            match rx.recv_timeout(wait) {
                Ok(m) => Some(m),
                Err(mpsc::RecvTimeoutError::Timeout) => None,
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
            }
        };
        match msg {
            Some(Msg::Shutdown) => break,
            Some(Msg::Settings(json)) => {
                context.with(|ctx| {
                    if let Ok(value) = ctx.json_parse(json) {
                        let _ = ctx.globals().set("__settings", value);
                    }
                });
            }
            Some(Msg::Invoke {
                method,
                args,
                timeout,
                reply,
            }) => {
                next_invoke += 1;
                let slot: ReplySlot = Rc::new(RefCell::new(Some(reply)));
                pending.insert(
                    next_invoke,
                    PendingInvoke {
                        deadline: Instant::now() + timeout,
                        method: method.clone(),
                        timeout,
                        reply: slot.clone(),
                    },
                );
                deadline.set(Instant::now() + timeout.min(Duration::from_secs(60)));
                let started = context.with(|ctx| start_invoke(&ctx, &method, &args, slot.clone()));
                deadline.set(Instant::now() + FAR);
                if let Err(message) = started {
                    finish(&slot, Err(MediaError::from_invoke(&message, &method)));
                }
            }
            Some(Msg::HttpDone { id, result }) => {
                let callback = shared.http_callbacks.borrow_mut().remove(&id);
                if let Some(callback) = callback {
                    deadline.set(Instant::now() + Duration::from_secs(60));
                    context.with(|ctx| call_back(&ctx, &shared, callback, result));
                    deadline.set(Instant::now() + FAR);
                }
            }
            None => {}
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
            deadline.set(Instant::now() + Duration::from_secs(60));
            context.with(|ctx| {
                if let Ok(f) = callback.restore(&ctx) {
                    if f.call::<_, ()>(()).is_err() {
                        let message = describe_exception(&ctx);
                        (shared.env.log)(&shared.script_id, "error", &format!("timer: {message}"));
                    }
                }
            });
            deadline.set(Instant::now() + FAR);
            drain(&context, &shared, &deadline);
        }
        drain(&context, &shared, &deadline);
        // Settle finished and timed-out calls.
        let now = Instant::now();
        pending.retain(|_, p| {
            if p.reply.borrow().is_none() {
                return false;
            }
            if now >= p.deadline {
                finish(
                    &p.reply,
                    Err(MediaError::Timeout {
                        method: p.method.clone(),
                        seconds: p.timeout.as_secs(),
                    }),
                );
                return false;
            }
            true
        });
    }
    shared.http_callbacks.borrow_mut().clear();
    shared.timers.borrow_mut().clear();
    drop(context);
    drop(rt);
}

/// Runs promise jobs until none are left (a job that throws is logged; the rest continue).
fn drain(context: &Context, shared: &Shared, deadline: &Cell<Instant>) {
    deadline.set(Instant::now() + Duration::from_secs(60));
    context.with(|ctx| loop {
        match ctx.drain_jobs() {
            Ok(()) => break,
            Err(_) => {
                let message = describe_exception(&ctx);
                (shared.env.log)(&shared.script_id, "error", &format!("unhandled job error: {message}"));
            }
        }
    });
    deadline.set(Instant::now() + FAR);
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
        (shared.env.log)(&shared.script_id, "error", &message);
    }
}

fn finish(slot: &ReplySlot, result: Reply) {
    if let Some(reply) = slot.borrow_mut().take() {
        let _ = reply.send(result);
    }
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

fn load(
    ctx: &Ctx<'_>,
    shared: &Rc<Shared>,
    script: &str,
    settings_json: &str,
) -> Result<SourceDescription, MediaError> {
    install_bridge(ctx, shared).map_err(|e| MediaError::Load(format!("bridge: {e}")))?;
    let globals = ctx.globals();
    globals
        .set("__SOURCE_ID", shared.script_id.as_str())
        .map_err(|e| MediaError::Load(e.to_string()))?;
    let settings = ctx
        .json_parse(settings_json.to_string())
        .map_err(|e| MediaError::Load(e.to_string()))?;
    globals
        .set("__settings", settings)
        .map_err(|e| MediaError::Load(e.to_string()))?;
    ctx.eval::<(), _>(PRELUDE)
        .map_err(|_| MediaError::Load(format!("media-prelude.js: {}", describe_exception(ctx))))?;
    ctx.eval::<(), _>(script.as_bytes().to_vec())
        .map_err(|_| MediaError::Load(describe_exception(ctx)))?;
    let runtime: Object = globals
        .get("__mediaRuntime")
        .map_err(|_| MediaError::Load("the prelude did not load".into()))?;
    let describe: Function = runtime
        .get("describe")
        .map_err(|_| MediaError::Load("the prelude has no describe()".into()))?;
    let json: String = match describe.call((This(runtime.clone()),)) {
        Ok(json) => json,
        Err(_) => {
            let message = describe_exception(ctx);
            if let Some(required) = required_api(&message) {
                return Err(MediaError::UnsupportedApi {
                    required,
                    available: MEDIA_API,
                });
            }
            return Err(MediaError::Load(message));
        }
    };
    let description: SourceDescription = serde_json::from_str(&json)
        .map_err(|e| MediaError::Load(format!("describe() returned unexpected data: {e}")))?;
    if description.media_api > MEDIA_API {
        return Err(MediaError::UnsupportedApi {
            required: description.media_api,
            available: MEDIA_API,
        });
    }
    Ok(description)
}

/// The level in the prelude's "this source needs mediaApi N" refusal.
fn required_api(message: &str) -> Option<i64> {
    let rest = &message[message.find("needs mediaApi ")? + "needs mediaApi ".len()..];
    rest.chars()
        .take_while(char::is_ascii_digit)
        .collect::<String>()
        .parse()
        .ok()
}

fn start_invoke(ctx: &Ctx<'_>, method: &str, args: &str, slot: ReplySlot) -> Result<(), String> {
    let runtime: Object = ctx
        .globals()
        .get("__mediaRuntime")
        .map_err(|_| "the prelude did not load".to_string())?;
    let invoke: Function = runtime.get("invoke").map_err(|_| "no invoke()".to_string())?;
    let method_name = method.to_string();
    let callback = Function::new(ctx.clone(), move |error: Opt<Value<'_>>, result: Opt<Value<'_>>| {
        let error = error.0.filter(|v| !v.is_null() && !v.is_undefined());
        let reply = match error {
            Some(e) => {
                let message = match e.as_string() {
                    Some(s) => s.to_string().unwrap_or_default(),
                    None => e
                        .ctx()
                        .json_stringify(e.clone())
                        .ok()
                        .flatten()
                        .and_then(|s| s.to_string().ok())
                        .unwrap_or_else(|| "Unknown error".into()),
                };
                Err(MediaError::from_invoke(&message, &method_name))
            }
            None => Ok(result
                .0
                .and_then(|v| v.as_string().and_then(|s| s.to_string().ok()))
                .unwrap_or_else(|| "null".into())),
        };
        finish(&slot, reply);
    })
    .map_err(|e| e.to_string())?;
    invoke
        .call::<_, ()>((This(runtime), method, args, callback))
        .map_err(|_| describe_exception(ctx))
}

/// `__mediaHost`: apiLevel, http, setTimer, clearTimer, aes, log.
fn install_bridge(ctx: &Ctx<'_>, shared: &Rc<Shared>) -> rquickjs::Result<()> {
    let host = Object::new(ctx.clone())?;
    host.set("apiLevel", MEDIA_API as i32)?;
    {
        let s = shared.clone();
        host.set(
            "http",
            Func::from(move |json: String, callback: Persistent<Function<'static>>| {
                let id = s.next_id.get();
                s.next_id.set(id + 1);
                s.http_callbacks.borrow_mut().insert(id, callback);
                start_http(&s, id, &json);
            }),
        )?;
    }
    {
        let s = shared.clone();
        host.set(
            "setTimer",
            Func::from(move |ms: Opt<f64>, callback: Persistent<Function<'static>>| -> f64 {
                let id = s.next_id.get();
                s.next_id.set(id + 1);
                let ms = ms.0.filter(|m| m.is_finite()).unwrap_or(0.0).max(0.0);
                let at = Instant::now() + Duration::from_micros((ms * 1000.0) as u64);
                s.timers.borrow_mut().insert(id, (at, callback));
                id as f64
            }),
        )?;
    }
    {
        let s = shared.clone();
        host.set(
            "clearTimer",
            Func::from(move |id: Opt<Value<'_>>| {
                if let Some(n) = id.0.and_then(|v| v.as_number()) {
                    s.timers.borrow_mut().remove(&(n as u64));
                }
            }),
        )?;
    }
    host.set(
        "aes",
        Func::from(|json: String| -> String { crate::aes::handle(&json) }),
    )?;
    {
        let s = shared.clone();
        host.set(
            "log",
            Func::from(move |level: Coerced<String>, message: Coerced<String>| {
                (s.env.log)(&s.script_id, &level.0, &message.0)
            }),
        )?;
    }
    ctx.globals().set("__mediaHost", host)?;
    Ok(())
}

#[derive(serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct HttpRequest {
    url: String,
    #[serde(default)]
    method: Option<String>,
    #[serde(default)]
    headers: Map<String, serde_json::Value>,
    #[serde(default)]
    body: Option<String>,
    #[serde(default)]
    timeout_ms: Option<f64>,
    #[serde(default)]
    follow_redirects: Option<bool>,
    #[serde(default)]
    response_type: Option<String>,
}

fn start_http(shared: &Rc<Shared>, id: u64, json: &str) {
    let tx = shared.tx.clone();
    let request: HttpRequest = match serde_json::from_str(json) {
        Ok(r) => r,
        Err(e) => {
            let _ = tx.send(Msg::HttpDone {
                id,
                result: Err(format!("Invalid HTTP request: {e}")),
            });
            return;
        }
    };
    let ms = request
        .timeout_ms
        .filter(|m| m.is_finite() && *m >= 1.0)
        .map(|m| (m as u64).min(MAX_HTTP_MS))
        .unwrap_or(DEFAULT_HTTP_MS);
    let base64_body = request.response_type.as_deref() == Some("base64");
    let net_request = yorin_net::Request {
        url: request.url.clone(),
        method: request.method.unwrap_or_else(|| "GET".into()).to_ascii_uppercase(),
        headers: request
            .headers
            .into_iter()
            .map(|(k, v)| {
                let v = match v {
                    serde_json::Value::String(s) => s,
                    other => other.to_string(),
                };
                (k, v)
            })
            .collect(),
        body: request.body.map(String::into_bytes),
        fetch: None,
        initiator: None,
        site: None,
        cookies: vec![],
        follow_redirects: request.follow_redirects.unwrap_or(true),
        timeout: Some(Duration::from_millis(ms)),
        ensure_success: false,
    };
    let transport = shared.env.transport.clone();
    shared.env.runtime.spawn(async move {
        let sent = tokio::time::timeout(Duration::from_millis(ms), transport.send(net_request)).await;
        let result = match sent {
            Err(_) | Ok(Err(NetError::Timeout)) => Err(format!("timeout after {ms} ms")),
            Ok(Ok(response)) => Ok(response_json(&response, base64_body)),
            // The prelude recognises the check from the page itself (house rule: nothing is solved here).
            Ok(Err(NetError::Challenge { url, .. })) => Ok(json!({
                "status": 403,
                "statusText": "Forbidden",
                "url": url,
                "headers": { "cf-mitigated": "challenge", "content-type": "text/html" },
                "setCookie": [],
                "body": "<title>Just a moment...</title>",
            })
            .to_string()),
            Ok(Err(NetError::Blocked(host))) => Err(format!("refused: {host} is a local or private address")),
            Ok(Err(NetError::TooLarge)) => Err("response too large".into()),
            Ok(Err(e)) => Err(e.to_string()),
        };
        let _ = tx.send(Msg::HttpDone { id, result });
    });
}

fn response_json(response: &yorin_net::Response, base64_body: bool) -> String {
    let headers: Map<String, serde_json::Value> = response
        .headers
        .iter()
        .filter(|(k, _)| k != "set-cookie")
        .map(|(k, v)| (k.to_ascii_lowercase(), serde_json::Value::String(v.clone())))
        .collect();
    let body = if base64_body {
        base64::engine::general_purpose::STANDARD.encode(&response.body)
    } else {
        response.text()
    };
    json!({
        "status": response.status,
        "statusText": status_text(response.status),
        "url": response.url,
        "headers": headers,
        "setCookie": response.set_cookie,
        "body": body,
    })
    .to_string()
}

fn status_text(status: u16) -> &'static str {
    match status {
        200 => "OK",
        201 => "Created",
        204 => "No Content",
        206 => "Partial Content",
        301 => "Moved Permanently",
        302 => "Found",
        303 => "See Other",
        304 => "Not Modified",
        307 => "Temporary Redirect",
        308 => "Permanent Redirect",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        429 => "Too Many Requests",
        500 => "Internal Server Error",
        502 => "Bad Gateway",
        503 => "Service Unavailable",
        504 => "Gateway Timeout",
        _ => "",
    }
}
