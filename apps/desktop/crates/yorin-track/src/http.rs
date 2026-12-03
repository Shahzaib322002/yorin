//! The one door to the network. The app implements [`Http`] over `yorin-net`; tests use [`MockHttp`], so every
//! tracker call, login and discovery query is checked offline.

use std::{future::Future, pin::Pin, sync::Mutex};

use serde_json::Value;

use crate::TrackError;

pub type BoxFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

#[derive(Debug, Clone, PartialEq)]
pub struct HttpRequest {
    pub method: String,
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: Option<Vec<u8>>,
}

impl HttpRequest {
    pub fn get(url: impl Into<String>) -> Self {
        Self {
            method: "GET".into(),
            url: url.into(),
            headers: vec![],
            body: None,
        }
    }

    pub fn new(method: &str, url: impl Into<String>) -> Self {
        Self {
            method: method.into(),
            ..Self::get(url)
        }
    }

    pub fn header(mut self, name: &str, value: impl Into<String>) -> Self {
        self.headers.push((name.into(), value.into()));
        self
    }

    pub fn bearer(self, token: &str) -> Self {
        self.header("Authorization", format!("Bearer {token}"))
    }

    /// A JSON body with `Content-Type: application/json`.
    pub fn json(mut self, body: &Value) -> Self {
        self.body = Some(body.to_string().into_bytes());
        self.header("Content-Type", "application/json")
    }

    /// An `application/x-www-form-urlencoded` body.
    pub fn form(mut self, fields: &[(&str, &str)]) -> Self {
        let body = url::form_urlencoded::Serializer::new(String::new())
            .extend_pairs(fields.iter())
            .finish();
        self.body = Some(body.into_bytes());
        self.header("Content-Type", "application/x-www-form-urlencoded")
    }

    pub fn header_value(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case(name))
            .map(|(_, v)| v.as_str())
    }

    pub fn body_text(&self) -> String {
        self.body
            .as_deref()
            .map(|b| String::from_utf8_lossy(b).into_owned())
            .unwrap_or_default()
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct HttpResponse {
    pub status: u16,
    /// Lower-cased names.
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl HttpResponse {
    pub fn ok(&self) -> bool {
        (200..300).contains(&self.status)
    }

    pub fn header(&self, name: &str) -> Option<&str> {
        let name = name.to_ascii_lowercase();
        self.headers.iter().find(|(k, _)| *k == name).map(|(_, v)| v.as_str())
    }

    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }

    /// The body as JSON (`Null` when it isn't).
    pub fn json(&self) -> Value {
        serde_json::from_slice(&self.body).unwrap_or(Value::Null)
    }
}

/// Sends a request. A transport failure (offline, DNS, timeout) is `TrackError::Network`; any HTTP status comes back
/// as a response for the tracker code to judge.
pub trait Http: Send + Sync {
    fn send(&self, req: HttpRequest) -> BoxFuture<'_, Result<HttpResponse, TrackError>>;
}

/// Sends and judges the common failures: 401 → `Unauthorized`, 429 → `RateLimited`, 5xx → `Network` (transient),
/// other non-2xx → `Api` with the tracker's message.
pub async fn send_checked(http: &dyn Http, tracker: &str, req: HttpRequest) -> Result<HttpResponse, TrackError> {
    let resp = http.send(req).await?;
    check(tracker, resp)
}

pub fn check(tracker: &str, resp: HttpResponse) -> Result<HttpResponse, TrackError> {
    match resp.status {
        200..=299 => Ok(resp),
        401 => Err(TrackError::Unauthorized),
        429 => Err(TrackError::RateLimited(tracker.to_string())),
        500..=599 => Err(TrackError::Network(format!("{tracker}: HTTP {}", resp.status))),
        status => Err(TrackError::Api(format!(
            "{tracker} refused the change (HTTP {status}){}",
            error_detail(&resp.json()).map(|m| format!(": {m}")).unwrap_or_default()
        ))),
    }
}

/// The message in the usual error shapes (`error_description`, `message`, `error`, `errors[0].message|detail`).
pub fn error_detail(v: &Value) -> Option<String> {
    for key in ["error_description", "message", "error"] {
        if let Some(s) = v.get(key).and_then(Value::as_str) {
            return Some(s.to_string());
        }
    }
    let first = v.get("errors")?.get(0)?;
    first
        .get("message")
        .or_else(|| first.get("detail"))
        .and_then(Value::as_str)
        .map(str::to_string)
}

/// A scripted HTTP for tests: the first route whose method matches and whose `url_contains` (and `body_contains`, if
/// set) are found answers. Every request is recorded.
#[derive(Default)]
pub struct MockHttp {
    routes: Mutex<Vec<MockRoute>>,
    pub requests: Mutex<Vec<HttpRequest>>,
}

#[derive(Clone)]
struct MockRoute {
    method: String,
    url_contains: String,
    body_contains: Option<String>,
    status: u16,
    body: String,
    headers: Vec<(String, String)>,
    /// Answers once, then the route is dropped (for "first 401, then 200").
    once: bool,
}

impl MockHttp {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn on(self, method: &str, url_contains: &str, status: u16, body: &str) -> Self {
        self.push(method, url_contains, None, status, body, false)
    }

    pub fn once(self, method: &str, url_contains: &str, status: u16, body: &str) -> Self {
        self.push(method, url_contains, None, status, body, true)
    }

    /// A route that also needs `body_contains` in the request body (GraphQL queries share one URL).
    pub fn on_body(self, method: &str, url_contains: &str, body_contains: &str, status: u16, body: &str) -> Self {
        self.push(method, url_contains, Some(body_contains), status, body, false)
    }

    pub fn with_header(self, name: &str, value: &str) -> Self {
        if let Some(r) = self.routes.lock().unwrap().last_mut() {
            r.headers.push((name.to_ascii_lowercase(), value.into()));
        }
        self
    }

    fn push(self, method: &str, url: &str, body: Option<&str>, status: u16, resp: &str, once: bool) -> Self {
        self.routes.lock().unwrap().push(MockRoute {
            method: method.into(),
            url_contains: url.into(),
            body_contains: body.map(str::to_string),
            status,
            body: resp.into(),
            headers: vec![],
            once,
        });
        self
    }

    pub fn sent(&self) -> Vec<HttpRequest> {
        self.requests.lock().unwrap().clone()
    }

    /// The last request whose URL contains `part`.
    pub fn last(&self, part: &str) -> Option<HttpRequest> {
        self.sent().into_iter().rev().find(|r| r.url.contains(part))
    }
}

impl Http for MockHttp {
    fn send(&self, req: HttpRequest) -> BoxFuture<'_, Result<HttpResponse, TrackError>> {
        self.requests.lock().unwrap().push(req.clone());
        let body = req.body_text();
        let mut routes = self.routes.lock().unwrap();
        let found = routes.iter().position(|r| {
            r.method.eq_ignore_ascii_case(&req.method)
                && req.url.contains(&r.url_contains)
                && r.body_contains.as_ref().is_none_or(|b| body.contains(b.as_str()))
        });
        let result = match found {
            Some(i) => {
                let r = routes[i].clone();
                if r.once {
                    routes.remove(i);
                }
                Ok(HttpResponse {
                    status: r.status,
                    headers: r.headers,
                    body: r.body.into_bytes(),
                })
            }
            None => Err(TrackError::Network(format!("no mock for {} {}", req.method, req.url))),
        };
        Box::pin(async move { result })
    }
}
