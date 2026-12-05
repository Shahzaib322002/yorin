//! The `net` module: HTTP for one source through the app's client, so cookies (including a passed Cloudflare
//! check), the User-Agent, the network guard and rate limits are shared with every other source (iOS
//! `AixImports+Net`). WebAssembly calls are synchronous, so a request blocks the source's worker thread until it
//! finishes.

use std::{cell::RefCell, rc::Rc, sync::Arc, time::Duration};

use wasmi::Caller;

use crate::{
    error::AixError,
    host::{arg_string, read, read_i32_at, ret, write, Args, Handler, Host, Object, Services},
    html::HtmlDoc,
};

pub const METHODS: [&str; 9] = [
    "GET", "POST", "PUT", "HEAD", "DELETE", "PATCH", "OPTIONS", "CONNECT", "TRACE",
];

/// A request the source is building, and its response once sent.
#[derive(Debug, Clone)]
pub struct NetRequest {
    pub method: String,
    pub url: Option<String>,
    pub headers: Vec<(String, String)>,
    pub body: Option<Vec<u8>>,
    pub timeout: Option<f64>,
    pub response: Option<yorin_net::Response>,
}

impl NetRequest {
    pub fn new(method: &str) -> Self {
        Self {
            method: method.into(),
            url: None,
            headers: vec![],
            body: None,
            timeout: None,
            response: None,
        }
    }

    /// The request for the app's client.
    pub fn to_request(&self, site: Option<String>) -> Option<yorin_net::Request> {
        let url = self.url.clone()?;
        let mut req = yorin_net::Request::get(url);
        req.method = self.method.clone();
        req.headers = self.headers.clone();
        req.body = self.body.clone();
        req.site = site;
        if let Some(t) = self.timeout.filter(|t| *t > 0.0) {
            req.timeout = Some(Duration::from_secs_f64(t.min(300.0)));
        }
        Some(req)
    }

    /// A URL as given, or percent-encoded when it has spaces and the like.
    pub fn parse_url(text: &str) -> Option<String> {
        let trimmed = text.trim();
        url::Url::parse(trimmed).ok().map(|u| u.to_string())
    }
}

/// `net` result codes (`RequestError` in aidoku-rs).
mod code {
    pub const INVALID_DESCRIPTOR: i32 = -1;
    pub const INVALID_METHOD: i32 = -3;
    pub const INVALID_URL: i32 = -4;
    pub const INVALID_HTML: i32 = -5;
    pub const MISSING_DATA: i32 = -7;
    pub const MISSING_RESPONSE: i32 = -8;
    pub const REQUEST_ERROR: i32 = -10;
    pub const FAILED_MEMORY_WRITE: i32 = -11;
    pub const NOT_AN_IMAGE: i32 = -12;
}

impl Services {
    /// Sends one request on the app's runtime, waiting for it (and for the source's rate limit).
    pub fn send(&self, req: yorin_net::Request) -> Result<yorin_net::Response, AixError> {
        let net = self.net.clone();
        let limiter = self.limiter.lock().ok().and_then(|l| l.clone());
        self.runtime.block_on(async move {
            if let Some(l) = limiter {
                l.acquire().await;
            }
            net.send(req).await.map_err(AixError::Net)
        })
    }

    /// Sends requests in parallel, waiting for all of them.
    pub fn send_all(&self, reqs: Vec<yorin_net::Request>) -> Vec<Result<yorin_net::Response, AixError>> {
        let limiter = self.limiter.lock().ok().and_then(|l| l.clone());
        let handles: Vec<_> = reqs
            .into_iter()
            .map(|req| {
                let net = self.net.clone();
                let limiter = limiter.clone();
                self.runtime.spawn(async move {
                    if let Some(l) = limiter {
                        l.acquire().await;
                    }
                    net.send(req).await
                })
            })
            .collect();
        self.runtime.block_on(async move {
            let mut out = Vec::with_capacity(handles.len());
            for h in handles {
                out.push(match h.await {
                    Ok(r) => r.map_err(AixError::Net),
                    Err(e) => Err(AixError::Aborted(e.to_string())),
                });
            }
            out
        })
    }

    pub fn set_rate_limit(&self, permits: i32, period_secs: i64) {
        if !self.rate_limits_enabled || permits <= 0 || period_secs <= 0 {
            return;
        }
        let limiter = yorin_net::RateLimiter::new(yorin_net::RateLimitRule {
            permits: permits as u32,
            period_ms: period_secs as u64 * 1000,
            interval_ms: 0,
        });
        if let Ok(mut l) = self.limiter.lock() {
            *l = Some(Arc::new(limiter));
        }
    }
}

fn request_mut<'a>(c: &'a mut Caller<'_, Host>, rid: i32) -> Option<&'a mut NetRequest> {
    match c.data_mut().descriptors.get_mut(rid) {
        Some(Object::Request(r)) => Some(r),
        _ => None,
    }
}

/// The response of the request `rid`, or the error code to return.
fn response<'a>(c: &'a Caller<'_, Host>, rid: i32) -> Result<&'a yorin_net::Response, i32> {
    match c.data().descriptors.get(rid) {
        Some(Object::Request(r)) => r.response.as_ref().ok_or(code::MISSING_RESPONSE),
        _ => Err(code::INVALID_DESCRIPTOR),
    }
}

fn send(c: &mut Caller<'_, Host>, rid: i32) -> i32 {
    let site = c.data().services.site.clone();
    let req = match c.data().descriptors.get(rid) {
        Some(Object::Request(r)) => r.to_request(site),
        _ => return code::INVALID_DESCRIPTOR,
    };
    let Some(req) = req else { return code::INVALID_URL };
    let url = req.url.clone();
    let result = c.data().services.send(req);
    match result {
        Ok(resp) => {
            if let Some(r) = request_mut(c, rid) {
                r.response = Some(resp);
            }
            0
        }
        Err(e) => {
            (c.data().services.log)(&format!("Request failed: {url} {e}"));
            c.data_mut().last_host_error = Some(e);
            code::REQUEST_ERROR
        }
    }
}

pub fn handler(name: &str) -> Option<Handler> {
    let h: Handler = match name {
        "init" => |c, a| {
            let Some(method) = METHODS.get(a.size(0)) else {
                return ret(code::INVALID_METHOD);
            };
            ret(c
                .data_mut()
                .descriptors
                .add(Object::Request(Box::new(NetRequest::new(method)))))
        },
        "set_url" => |c, a| {
            let text = arg_string(c, a, 1)?;
            let Some(url) = NetRequest::parse_url(&text) else {
                return ret(code::INVALID_URL);
            };
            match request_mut(c, a.i32(0)) {
                Some(r) => {
                    r.url = Some(url);
                    ret(0)
                }
                None => ret(code::INVALID_DESCRIPTOR),
            }
        },
        "set_header" => |c, a| {
            let name = arg_string(c, a, 1)?;
            let value = arg_string(c, a, 3)?;
            match request_mut(c, a.i32(0)) {
                Some(r) => {
                    r.headers.retain(|(k, _)| !k.eq_ignore_ascii_case(&name));
                    r.headers.push((name, value));
                    ret(0)
                }
                None => ret(code::INVALID_DESCRIPTOR),
            }
        },
        "set_body" => |c, a| {
            let body = read(c, a.u32(1), a.size(2))?;
            match request_mut(c, a.i32(0)) {
                Some(r) => {
                    r.body = Some(body);
                    ret(0)
                }
                None => ret(code::INVALID_DESCRIPTOR),
            }
        },
        "set_timeout" => |c, a| {
            let t = a.f64(1);
            match request_mut(c, a.i32(0)) {
                Some(r) => {
                    r.timeout = Some(t);
                    ret(0)
                }
                None => ret(code::INVALID_DESCRIPTOR),
            }
        },
        "send" => |c, a| ret(send(c, a.i32(0))),
        "send_all" => |c, a| {
            let pointer = a.u32(0);
            let rids = (0..a.size(1))
                .map(|i| read_i32_at(c, pointer + i as u32 * 4))
                .collect::<Result<Vec<_>, _>>()?;
            let site = c.data().services.site.clone();
            let reqs: Vec<Option<yorin_net::Request>> = rids
                .iter()
                .map(|rid| match c.data().descriptors.get(*rid) {
                    Some(Object::Request(r)) => r.to_request(site.clone()),
                    _ => None,
                })
                .collect();
            let codes: Vec<i32> = if reqs.iter().any(Option::is_none) {
                rids.iter().map(|_| code::INVALID_DESCRIPTOR).collect()
            } else {
                let results = c.data().services.send_all(reqs.into_iter().flatten().collect());
                rids.iter()
                    .zip(results)
                    .map(|(rid, result)| match result {
                        Ok(resp) => {
                            if let Some(r) = request_mut(c, *rid) {
                                r.response = Some(resp);
                            }
                            0
                        }
                        Err(e) => {
                            c.data_mut().last_host_error = Some(e);
                            code::REQUEST_ERROR
                        }
                    })
                    .collect()
            };
            let bytes: Vec<u8> = codes.iter().flat_map(|c| c.to_le_bytes()).collect();
            write(c, pointer, &bytes)?;
            ret(if codes.iter().all(|c| *c == 0) {
                0
            } else {
                code::REQUEST_ERROR
            })
        },
        "set_rate_limit" => |c, a| {
            let unit = [1, 60, 3600][a.i32(2).clamp(0, 2) as usize];
            c.data().services.set_rate_limit(a.i32(0), a.i32(1) as i64 * unit);
            Ok(vec![])
        },
        "data_len" => |c, a| match response(c, a.i32(0)) {
            Ok(r) => ret(r.body.len().min(i32::MAX as usize) as i32),
            Err(e) => ret(e),
        },
        "read_data" => |c, a| {
            let body = match response(c, a.i32(0)) {
                Ok(r) => r.body.clone(),
                Err(e) => return ret(e),
            };
            let size = a.size(2);
            if size > body.len() {
                return ret(code::FAILED_MEMORY_WRITE);
            }
            write(c, a.u32(1), &body[..size])?;
            ret(0)
        },
        "get_image" => |c, a| {
            let body = match response(c, a.i32(0)) {
                Ok(r) => r.body.to_vec(),
                Err(e) => return ret(e),
            };
            match crate::canvas::HostImage::validating(body) {
                Some(image) => ret(c.data_mut().descriptors.add(Object::Image(Box::new(image)))),
                None => ret(code::NOT_AN_IMAGE),
            }
        },
        "get_status_code" => |c, a| match response(c, a.i32(0)) {
            Ok(r) => ret(r.status as i32),
            Err(e) => ret(e),
        },
        "get_url" => |c, a| {
            let url = match response(c, a.i32(0)) {
                Ok(r) => r.url.clone(),
                Err(e) => return ret(e),
            };
            if url.is_empty() {
                return ret(-9);
            }
            ret(c.data_mut().descriptors.add_string(&url))
        },
        "get_header" => |c, a| {
            let name = arg_string(c, a, 1)?;
            let value = match response(c, a.i32(0)) {
                Ok(r) => r.header(&name).map(String::from),
                Err(e) => return ret(e),
            };
            match value {
                Some(v) => ret(c.data_mut().descriptors.add_string(&v)),
                None => ret(code::MISSING_DATA),
            }
        },
        "html" => |c, a| {
            let (text, url) = match response(c, a.i32(0)) {
                Ok(r) => (decode_text(r), r.url.clone()),
                Err(e) => return ret(e),
            };
            if text.is_empty() && url.is_empty() {
                return ret(code::INVALID_HTML);
            }
            let doc = Rc::new(RefCell::new(HtmlDoc::parse(&text, &url)));
            ret(c.data_mut().descriptors.add(Object::Node(doc, 0)))
        },
        _ => return None,
    };
    Some(h)
}

/// The body as text (invalid UTF-8 replaced).
pub fn decode_text(r: &yorin_net::Response) -> String {
    String::from_utf8_lossy(&r.body).into_owned()
}
