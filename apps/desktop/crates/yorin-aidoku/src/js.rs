//! The `js` module: a QuickJS context behind a descriptor (`JsContext` in aidoku-rs; JavaScriptCore on iOS). Web
//! views are not offered: those functions return "invalid context", as on iOS.

use rquickjs::{CatchResultExt, Coerced, Context, Promise, Runtime, Value};

use crate::host::{arg_string, ret, Args, Handler, Object};

pub struct HostJs {
    // Dropped after the context.
    context: Context,
    _runtime: Runtime,
}

impl HostJs {
    pub fn new() -> Option<Self> {
        let runtime = Runtime::new().ok()?;
        runtime.set_memory_limit(64 * 1024 * 1024);
        runtime.set_max_stack_size(1024 * 1024);
        let context = Context::full(&runtime).ok()?;
        Some(Self {
            context,
            _runtime: runtime,
        })
    }

    /// Evaluates `script` and returns its value as a string ("" for undefined and null), or `None` on an exception.
    pub fn evaluate(&self, script: &str, await_promise: bool) -> Option<String> {
        self.context.with(|ctx| {
            let mut value: Value = ctx.eval(script).catch(&ctx).ok()?;
            if await_promise && value.is_promise() {
                let promise: Promise = value.get().ok()?;
                value = settle(promise)?;
            }
            string(value)
        })
    }

    pub fn get(&self, name: &str) -> Option<String> {
        self.context.with(|ctx| {
            let value: Value = ctx.globals().get(name).ok()?;
            if value.is_undefined() {
                return None;
            }
            string(value)
        })
    }
}

fn settle<'js>(promise: Promise<'js>) -> Option<Value<'js>> {
    promise.finish::<Value>().ok()
}

fn string(value: Value<'_>) -> Option<String> {
    if value.is_undefined() || value.is_null() {
        return Some(String::new());
    }
    value.get::<Coerced<String>>().ok().map(|s| s.0)
}

/// `js` result codes (`JsError` in aidoku-rs).
mod code {
    pub const MISSING_RESULT: i32 = -1;
    pub const INVALID_CONTEXT: i32 = -2;
}

fn evaluate(
    c: &mut wasmi::Caller<'_, crate::host::Host>,
    a: &[wasmi::Val],
    await_promise: bool,
) -> Result<Vec<wasmi::Val>, wasmi::Error> {
    let script = arg_string(c, a, 1)?;
    let value = match c.data().descriptors.get(a.i32(0)) {
        Some(Object::Js(js)) => js.evaluate(&script, await_promise),
        _ => return ret(code::INVALID_CONTEXT),
    };
    match value {
        Some(v) => ret(c.data_mut().descriptors.add_string(&v)),
        None => ret(code::MISSING_RESULT),
    }
}

pub fn handler(name: &str) -> Option<Handler> {
    let h: Handler = match name {
        "context_create" => |c, _| match HostJs::new() {
            Some(js) => ret(c.data_mut().descriptors.add(Object::Js(Box::new(js)))),
            None => ret(code::INVALID_CONTEXT),
        },
        "context_eval" => |c, a| evaluate(c, a, false),
        "context_eval_async" => |c, a| evaluate(c, a, true),
        "context_get" => |c, a| {
            let name = arg_string(c, a, 1)?;
            let value = match c.data().descriptors.get(a.i32(0)) {
                Some(Object::Js(js)) => js.get(&name),
                _ => return ret(code::INVALID_CONTEXT),
            };
            match value {
                Some(v) => ret(c.data_mut().descriptors.add_string(&v)),
                None => ret(code::MISSING_RESULT),
            }
        },
        "webview_create"
        | "webview_set_rule_list"
        | "webview_load"
        | "webview_load_html"
        | "webview_wait_for_load"
        | "webview_eval"
        | "webview_eval_async"
        | "webview_add_user_script"
        | "webview_get_cookies"
        | "webview_delete_cookie" => |c, _| {
            (c.data().services.log)("WebView functions are not supported for Aidoku sources");
            ret(code::INVALID_CONTEXT)
        },
        _ => return None,
    };
    Some(h)
}
