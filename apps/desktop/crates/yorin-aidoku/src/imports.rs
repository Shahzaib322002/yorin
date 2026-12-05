//! The host functions sources import, by module and name (iOS `AixImports`). Signatures and result codes follow
//! the `extern "C"` declarations in aidoku-rs (`crates/lib/src/imports`), which are the ABI. Descriptors are
//! positive; negative results are each module's error codes.

use wasmi::Val;

use crate::{
    defaults::{Kind, Value},
    error::AixError,
    host::{arg_string, read_result_bytes, ret, write, Args, Handler, Object},
};

pub fn handler(module: &str, name: &str) -> Option<Handler> {
    match module {
        "env" => env(name),
        "std" => std(name),
        "defaults" => defaults(name),
        "net" => crate::net::handler(name),
        "html" => crate::html::handler(name),
        "js" => crate::js::handler(name),
        "canvas" => crate::canvas::handler(name),
        _ => None,
    }
}

fn env(name: &str) -> Option<Handler> {
    let h: Handler = match name {
        "print" => |c, a| {
            let message = arg_string(c, a, 0)?;
            (c.data().services.log)(&message);
            c.data_mut().last_print = Some(message);
            Ok(vec![])
        },
        "abort" => |c, _| {
            let host = c.data_mut();
            host.aborted = true;
            let message = host.last_print.clone().unwrap_or_else(|| "abort".into());
            host.last_host_error = Some(AixError::Aborted(message.clone()));
            Err(wasmi::Error::new(message))
        },
        "sleep" => |_, a| {
            let seconds = a.i32(0).clamp(0, 30);
            std::thread::sleep(std::time::Duration::from_secs(seconds as u64));
            Ok(vec![])
        },
        // Partial results let Aidoku show a listing before it finishes; the final result is the same data.
        "send_partial_result" => |_, _| Ok(vec![]),
        _ => return None,
    };
    Some(h)
}

fn std(name: &str) -> Option<Handler> {
    let h: Handler = match name {
        "destroy" => |c, a| {
            c.data_mut().descriptors.remove(a.i32(0));
            Ok(vec![])
        },
        "buffer_len" => |c, a| match c.data().descriptors.get(a.i32(0)) {
            Some(Object::Bytes(b)) => ret(b.len() as i32),
            _ => ret(-1),
        },
        "read_buffer" => |c, a| {
            let bytes = match c.data().descriptors.get(a.i32(0)) {
                Some(Object::Bytes(b)) => b.clone(),
                _ => return ret(-1),
            };
            let size = a.size(2);
            if size > bytes.len() {
                return ret(-2);
            }
            write(c, a.u32(1), &bytes[..size])?;
            ret(0)
        },
        "current_date" => |_, _| {
            let now = chrono::Utc::now().timestamp() as f64;
            Ok(vec![Val::F64(wasmi::F64::from_float(now))])
        },
        "utc_offset" => |_, _| {
            use chrono::Offset;
            let offset = chrono::Local::now().offset().fix().local_minus_utc() as i64;
            Ok(vec![Val::I64(-offset)])
        },
        "parse_date" => |c, a| {
            let string = arg_string(c, a, 0)?;
            let format = arg_string(c, a, 2)?;
            let locale = arg_string(c, a, 4)?;
            let timezone = arg_string(c, a, 6)?;
            let seconds = crate::dates::parse(&string, &format, &locale, &timezone).unwrap_or(-5.0);
            Ok(vec![Val::F64(wasmi::F64::from_float(seconds))])
        },
        _ => return None,
    };
    Some(h)
}

fn defaults(name: &str) -> Option<Handler> {
    let h: Handler = match name {
        "get" => |c, a| {
            let key = arg_string(c, a, 0)?;
            match c.data().services.defaults.get(&key) {
                Some(value) => {
                    let encoded = value.encoded();
                    ret(c.data_mut().descriptors.add_bytes(encoded))
                }
                None => ret(-2),
            }
        },
        "set" => |c, a| {
            let key = arg_string(c, a, 0)?;
            let Some(kind) = Kind::from_raw(a.u32(2) as u8) else {
                return ret(-2);
            };
            if kind == Kind::Null {
                c.data().services.defaults.set(&key, None);
                return ret(0);
            }
            let bytes = read_result_bytes(c, a.u32(3))?;
            let Some(value) = Value::decode(kind, &bytes) else {
                return ret(-4);
            };
            c.data().services.defaults.set(&key, Some(&value));
            ret(0)
        },
        _ => return None,
    };
    Some(h)
}
