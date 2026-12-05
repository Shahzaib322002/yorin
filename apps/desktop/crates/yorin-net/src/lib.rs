//! Yorin networking (plan §2.4): one HTTP client for all source traffic, with
//!
//! - **one cookie jar** shared by every source and by the challenge window (cookies are attached and stored
//!   here, also on redirect hops, like the iOS `HTTPClient`, so the behaviour is explicit and testable);
//! - the **network guard** (`guard.rs`): URL check, a resolver that drops non-public addresses, and a check on
//!   every redirect hop, which is why redirects are followed by hand;
//! - **rate limits** (`ratelimit.rs`), acquired by the caller (the JS host knows which rule applies);
//! - browser-like **fetch metadata** (`fetch.rs`) and a per-host User-Agent recorded when the user passes a
//!   challenge in the visible challenge window (Cloudflare ties `cf_clearance` to the User-Agent).
//!
//! A Cloudflare challenge is never bypassed: it becomes [`NetError::Challenge`], the UI offers the challenge
//! window, the user completes it, its cookies are copied into this jar ([`Net::import_cookies`]) and the call
//! is retried.

pub mod fetch;
pub mod guard;
pub mod proxy;
pub mod ratelimit;
pub mod user;

use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex, RwLock,
    },
    time::Duration,
};

use bytes::Bytes;
use cookie_store::{CookieStore, RawCookie};
pub use fetch::FetchKind;
pub use guard::{is_blocked_host, is_public_ip};
pub use ratelimit::{RateLimitRule, RateLimiter};
use url::Url;

/// Largest body a source response may have (the iOS `URLSessionMediaTransport` cap).
pub const MAX_BODY: usize = 20 * 1024 * 1024;
const MAX_REDIRECTS: usize = 10;
pub const DEFAULT_TIMEOUT: Duration = Duration::from_secs(30);
pub const MAX_TIMEOUT: Duration = Duration::from_secs(60);

/// The browser this app passes for. Safari-like on macOS (the challenge window is WKWebView), Chrome-like
/// elsewhere (WebView2 / WebKitGTK windows get the same string, so clearance cookies stay valid).
pub fn default_user_agent() -> &'static str {
    if cfg!(target_os = "macos") {
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    } else if cfg!(target_os = "windows") {
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"
    } else {
        "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"
    }
}

#[derive(Debug, thiserror::Error, Clone, PartialEq, Eq)]
pub enum NetError {
    #[error("Invalid URL: {0}")]
    InvalidUrl(String),
    /// The guard refused the target (local network, loopback, odd scheme).
    #[error("{0} is not reachable for sources (local or private address)")]
    Blocked(String),
    /// A bot check the app does not get past by itself. The user opens the challenge window.
    #[error("{host} is showing a Cloudflare check. Open it in the browser window to pass it.")]
    Challenge { host: String, url: String },
    #[error("HTTP {status} from {host}")]
    Status { status: u16, host: String, url: String },
    #[error("The request timed out")]
    Timeout,
    #[error("The response is larger than 20 MB")]
    TooLarge,
    #[error("Too many redirects")]
    Redirects,
    #[error("{0}")]
    Network(String),
}

/// One request. Header names keep their case; lookups are case-insensitive.
#[derive(Debug, Clone)]
pub struct Request {
    pub url: String,
    pub method: String,
    pub headers: Vec<(String, String)>,
    pub body: Option<Vec<u8>>,
    pub fetch: Option<FetchKind>,
    /// The page the request is made from (Sec-Fetch-Site, Origin).
    pub initiator: Option<String>,
    /// The source's base URL, the default initiator.
    pub site: Option<String>,
    /// Cookies that override stored ones for this request and are stored for its host (keiyoushi `addCookie`).
    pub cookies: Vec<(String, String)>,
    pub follow_redirects: bool,
    pub timeout: Option<Duration>,
    /// Fail on a status outside 200–299.
    pub ensure_success: bool,
}

impl Request {
    pub fn get(url: impl Into<String>) -> Self {
        Self {
            url: url.into(),
            method: "GET".into(),
            headers: vec![],
            body: None,
            fetch: None,
            initiator: None,
            site: None,
            cookies: vec![],
            follow_redirects: true,
            timeout: None,
            ensure_success: false,
        }
    }

    pub fn header(mut self, name: &str, value: &str) -> Self {
        self.headers.push((name.into(), value.into()));
        self
    }
}

#[derive(Debug, Clone)]
pub struct Response {
    pub status: u16,
    /// The final URL after redirects.
    pub url: String,
    /// Lower-cased names; repeated headers joined with ", " (Set-Cookie kept separately).
    pub headers: Vec<(String, String)>,
    pub set_cookie: Vec<String>,
    pub body: Bytes,
}

impl Response {
    pub fn header(&self, name: &str) -> Option<&str> {
        let name = name.to_ascii_lowercase();
        self.headers.iter().find(|(k, _)| *k == name).map(|(_, v)| v.as_str())
    }

    /// The body decoded with the declared charset, then UTF-8, then Latin-1 (never fails), as iOS does.
    pub fn text(&self) -> String {
        decode_text(&self.body, self.header("content-type"))
    }
}

pub fn decode_text(body: &[u8], content_type: Option<&str>) -> String {
    if let Some(label) = content_type.and_then(charset_of) {
        if let Some(enc) = encoding_rs::Encoding::for_label(label.as_bytes()) {
            let (text, _, had_errors) = enc.decode(body);
            if !had_errors || enc != encoding_rs::UTF_8 {
                return text.into_owned();
            }
        }
    }
    match std::str::from_utf8(body) {
        Ok(s) => s.to_string(),
        Err(_) => encoding_rs::WINDOWS_1252.decode(body).0.into_owned(),
    }
}

fn charset_of(content_type: &str) -> Option<String> {
    content_type.split(';').skip(1).find_map(|p| {
        let (k, v) = p.split_once('=')?;
        (k.trim().eq_ignore_ascii_case("charset")).then(|| v.trim().trim_matches('"').to_string())
    })
}

/// The iOS `CloudflareChallenge.isChallenge`: 403/503 with `cf-mitigated: challenge` or a Cloudflare server.
pub fn is_challenge(status: u16, headers: &[(String, String)]) -> bool {
    if status != 403 && status != 503 {
        return false;
    }
    let get = |n: &str| {
        headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case(n))
            .map(|(_, v)| v.to_ascii_lowercase())
    };
    get("cf-mitigated").as_deref() == Some("challenge")
        || matches!(get("server").as_deref(), Some("cloudflare") | Some("cloudflare-nginx"))
}

/// A cookie as the challenge window reports it.
#[derive(Debug, Clone)]
pub struct WebCookie {
    pub name: String,
    pub value: String,
    pub domain: Option<String>,
    pub path: Option<String>,
    pub secure: bool,
    pub http_only: bool,
    /// Unix seconds; `None` = session cookie.
    pub expires: Option<i64>,
}

/// The shared cookie jar, persisted as JSON in the app data folder.
pub struct Jar {
    store: Mutex<CookieStore>,
    path: Option<PathBuf>,
    dirty: AtomicBool,
}

impl Jar {
    pub fn in_memory() -> Self {
        Self {
            store: Mutex::new(CookieStore::default()),
            path: None,
            dirty: AtomicBool::new(false),
        }
    }

    /// Loads the jar at `path` (a missing or unreadable file starts empty).
    pub fn load(path: impl AsRef<Path>) -> Self {
        let path = path.as_ref().to_path_buf();
        let store = std::fs::File::open(&path)
            .ok()
            .and_then(|f| cookie_store::serde::json::load(std::io::BufReader::new(f)).ok())
            .unwrap_or_default();
        Self {
            store: Mutex::new(store),
            path: Some(path),
            dirty: AtomicBool::new(false),
        }
    }

    /// Writes the jar if it changed since the last save (atomically: temp file, then rename).
    pub fn save(&self) -> std::io::Result<()> {
        let Some(path) = &self.path else { return Ok(()) };
        if !self.dirty.swap(false, Ordering::AcqRel) {
            return Ok(());
        }
        let tmp = path.with_extension("tmp");
        {
            let mut file = std::io::BufWriter::new(std::fs::File::create(&tmp)?);
            let store = self.store.lock().unwrap_or_else(|e| e.into_inner());
            cookie_store::serde::json::save(&store, &mut file).map_err(std::io::Error::other)?;
        }
        std::fs::rename(tmp, path)
    }

    fn store_set_cookies(&self, url: &Url, set_cookie: &[String]) {
        if set_cookie.is_empty() {
            return;
        }
        let cookies: Vec<RawCookie<'static>> = set_cookie
            .iter()
            .filter_map(|s| RawCookie::parse(s.clone()).ok())
            .collect();
        let mut store = self.store.lock().unwrap_or_else(|e| e.into_inner());
        store.store_response_cookies(cookies.into_iter(), url);
        self.dirty.store(true, Ordering::Release);
    }

    fn store_pairs(&self, url: &Url, pairs: &[(String, String)]) {
        if pairs.is_empty() {
            return;
        }
        let mut store = self.store.lock().unwrap_or_else(|e| e.into_inner());
        for (name, value) in pairs {
            let mut c = RawCookie::new(name.clone(), value.clone());
            c.set_path("/");
            let _ = store.insert_raw(&c, url);
        }
        self.dirty.store(true, Ordering::Release);
    }

    /// The `Cookie` header for `url`: stored cookies, then `overrides` replacing same-named ones.
    pub fn header_for(&self, url: &Url, overrides: &[(String, String)]) -> Option<String> {
        let mut pairs = self.cookies_for(url);
        for (n, v) in overrides {
            match pairs.iter_mut().find(|(k, _)| k == n) {
                Some(p) => p.1 = v.clone(),
                None => pairs.push((n.clone(), v.clone())),
            }
        }
        (!pairs.is_empty()).then(|| {
            pairs
                .iter()
                .map(|(n, v)| format!("{n}={v}"))
                .collect::<Vec<_>>()
                .join("; ")
        })
    }

    /// Cookies stored for `url` (name → value) in a stable order: longer paths first (RFC 6265 §5.4), then by name.
    /// The store keeps them in hash maps, so its own order changes from run to run.
    pub fn cookies_for(&self, url: &Url) -> Vec<(String, String)> {
        let store = self.store.lock().unwrap_or_else(|e| e.into_inner());
        let mut found: Vec<(usize, String, String)> = store
            .matches(url)
            .into_iter()
            .map(|c| {
                (
                    String::from(c.path.clone()).len(),
                    c.name().to_string(),
                    c.value().to_string(),
                )
            })
            .collect();
        found.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
        found.into_iter().map(|(_, n, v)| (n, v)).collect()
    }

    pub fn remove(&self, url: &Url, name: &str) {
        let mut store = self.store.lock().unwrap_or_else(|e| e.into_inner());
        let domain = url.host_str().unwrap_or_default().to_string();
        let found: Vec<(String, String)> = store
            .matches(url)
            .into_iter()
            .filter(|c| c.name() == name)
            .map(|c| {
                let d = match &c.domain {
                    cookie_store::CookieDomain::HostOnly(d) | cookie_store::CookieDomain::Suffix(d) => d.clone(),
                    _ => domain.clone(),
                };
                (d, String::from(c.path.clone()))
            })
            .collect();
        for (d, p) in found {
            store.remove(&d, &p, name);
        }
        self.dirty.store(true, Ordering::Release);
    }

    pub fn import(&self, url: &Url, cookies: &[WebCookie]) {
        let mut store = self.store.lock().unwrap_or_else(|e| e.into_inner());
        for wc in cookies {
            let mut c = RawCookie::new(wc.name.clone(), wc.value.clone());
            if let Some(d) = &wc.domain {
                c.set_domain(d.clone());
            }
            c.set_path(wc.path.clone().unwrap_or_else(|| "/".into()));
            c.set_secure(wc.secure);
            c.set_http_only(wc.http_only);
            if let Some(exp) = wc
                .expires
                .and_then(|e| cookie::time::OffsetDateTime::from_unix_timestamp(e).ok())
            {
                c.set_expires(exp);
            }
            let _ = store.insert_raw(&c, url);
        }
        self.dirty.store(true, Ordering::Release);
    }
}

/// The guarded client every source request goes through.
pub struct Net {
    http: reqwest::Client,
    pub jar: Arc<Jar>,
    /// User-Agent per host, recorded when the user passed a check in the challenge window.
    user_agents: RwLock<HashMap<String, String>>,
    pub default_user_agent: String,
    pub accept_language: String,
}

/// Installs ring as rustls' provider (idempotent); for other reqwest clients in the app.
pub fn install_crypto_provider() {
    install_crypto();
}

fn install_crypto() {
    // reqwest is built without a default provider (as Tauri's updater does); ring it is. Ignore "already set".
    let _ = rustls::crypto::ring::default_provider().install_default();
}

impl Net {
    pub fn new(jar: Arc<Jar>) -> Result<Self, NetError> {
        install_crypto();
        let http = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .dns_resolver(Arc::new(guard::GuardedResolver))
            .no_proxy()
            .connect_timeout(Duration::from_secs(15))
            .pool_idle_timeout(Duration::from_secs(60))
            .build()
            .map_err(|e| NetError::Network(e.to_string()))?;
        Ok(Self {
            http,
            jar,
            user_agents: RwLock::new(HashMap::new()),
            default_user_agent: default_user_agent().to_string(),
            accept_language: "en-US,en;q=0.9".into(),
        })
    }

    pub fn user_agent_for(&self, host: &str) -> String {
        self.user_agents
            .read()
            .ok()
            .and_then(|m| m.get(host).cloned())
            .unwrap_or_else(|| self.default_user_agent.clone())
    }

    /// After the user passed a check in the challenge window: keep its cookies and User-Agent for the host.
    pub fn import_cookies(&self, url: &Url, cookies: &[WebCookie], user_agent: Option<&str>) {
        self.jar.import(url, cookies);
        if let (Some(ua), Some(host)) = (user_agent, url.host_str()) {
            if let Ok(mut m) = self.user_agents.write() {
                m.insert(host.to_string(), ua.to_string());
            }
        }
    }

    /// Sends `req`, following redirects by hand (guard check, cookies stored and re-attached on every hop).
    pub async fn send(&self, req: Request) -> Result<Response, NetError> {
        let mut ex = self.exchange(&req, false).await?;
        let bytes = read_capped(&mut ex.resp).await?;
        ex.check(&req)?;
        Ok(Response {
            status: ex.status,
            url: ex.url.to_string(),
            headers: ex.headers,
            set_cookie: ex.set_cookie,
            body: bytes,
        })
    }

    /// Like [`Net::send`] but the body is streamed (downloads of any size): no 20 MB cap and no whole-request
    /// timeout; each chunk must arrive within [`STREAM_IDLE_TIMEOUT`].
    pub async fn open(&self, req: Request) -> Result<Streaming, NetError> {
        let ex = self.exchange(&req, true).await?;
        ex.check(&req)?;
        Ok(Streaming {
            status: ex.status,
            url: ex.url.to_string(),
            headers: ex.headers,
            resp: ex.resp,
        })
    }

    async fn exchange(&self, req: &Request, streaming: bool) -> Result<Exchange, NetError> {
        let mut url = Url::parse(&req.url).map_err(|_| NetError::InvalidUrl(req.url.clone()))?;
        let site = req.site.as_deref().and_then(|s| Url::parse(s).ok());
        let initiator = req.initiator.as_deref().and_then(|s| Url::parse(s).ok());
        let timeout = req.timeout.unwrap_or(DEFAULT_TIMEOUT).min(MAX_TIMEOUT);
        if let Some(host) = url.host_str() {
            if !req.cookies.is_empty() {
                let _ = host;
                self.jar.store_pairs(&url, &req.cookies);
            }
        }
        let mut method = req.method.to_ascii_uppercase();
        let mut body = req.body.clone();
        let mut overrides = req.cookies.clone();
        for _ in 0..=MAX_REDIRECTS {
            guard::check_url(&url)?;
            let mut headers = req.headers.clone();
            if let Some(kind) = req.fetch {
                fetch::apply(
                    kind,
                    &mut headers,
                    &url,
                    &method,
                    initiator.as_ref(),
                    site.as_ref(),
                    &self.accept_language,
                );
            }
            let host = url.host_str().unwrap_or_default().to_string();
            let mut rb = self.http.request(
                reqwest::Method::from_bytes(method.as_bytes()).map_err(|_| NetError::InvalidUrl(method.clone()))?,
                url.clone(),
            );
            let mut has_ua = false;
            for (k, v) in &headers {
                if k.eq_ignore_ascii_case("cookie") {
                    continue;
                }
                has_ua |= k.eq_ignore_ascii_case("user-agent");
                rb = rb.header(k.as_str(), v.as_str());
            }
            if !has_ua {
                rb = rb.header("User-Agent", self.user_agent_for(&host));
            }
            let explicit_cookie = headers
                .iter()
                .find(|(k, _)| k.eq_ignore_ascii_case("cookie"))
                .map(|(_, v)| v.clone());
            let jar_cookie = self.jar.header_for(&url, &overrides);
            let cookie = match (explicit_cookie, jar_cookie) {
                (Some(a), Some(b)) => Some(format!("{b}; {a}")),
                (a, b) => a.or(b),
            };
            if let Some(c) = cookie {
                rb = rb.header("Cookie", c);
            }
            if let Some(b) = &body {
                rb = rb.body(b.clone());
            }
            let resp = if streaming {
                tokio::time::timeout(timeout, rb.send())
                    .await
                    .map_err(|_| NetError::Timeout)?
                    .map_err(map_reqwest)?
            } else {
                rb.timeout(timeout).send().await.map_err(map_reqwest)?
            };
            let status = resp.status().as_u16();
            let mut headers_out: Vec<(String, String)> = Vec::new();
            let mut set_cookie = Vec::new();
            for (k, v) in resp.headers() {
                let name = k.as_str().to_ascii_lowercase();
                let value = String::from_utf8_lossy(v.as_bytes()).into_owned();
                if name == "set-cookie" {
                    set_cookie.push(value);
                    continue;
                }
                match headers_out.iter_mut().find(|(n, _)| *n == name) {
                    Some(h) => {
                        h.1.push_str(", ");
                        h.1.push_str(&value);
                    }
                    None => headers_out.push((name, value)),
                }
            }
            self.jar.store_set_cookies(&url, &set_cookie);
            let location = headers_out
                .iter()
                .find(|(k, _)| k == "location")
                .map(|(_, v)| v.clone());
            if req.follow_redirects && matches!(status, 301 | 302 | 303 | 307 | 308) {
                if let Some(loc) = location {
                    let next = url.join(&loc).map_err(|_| NetError::InvalidUrl(loc.clone()))?;
                    if status == 303 || ((status == 301 || status == 302) && method == "POST") {
                        method = "GET".into();
                        body = None;
                    }
                    // Overrides were for the first host only (iOS re-prepares the redirect from the jar).
                    if next.host_str() != url.host_str() {
                        overrides.clear();
                    }
                    url = next;
                    continue;
                }
            }
            return Ok(Exchange {
                resp,
                status,
                url,
                host,
                headers: headers_out,
                set_cookie,
            });
        }
        Err(NetError::Redirects)
    }
}

struct Exchange {
    resp: reqwest::Response,
    status: u16,
    url: Url,
    host: String,
    headers: Vec<(String, String)>,
    set_cookie: Vec<String>,
}

impl Exchange {
    fn check(&self, req: &Request) -> Result<(), NetError> {
        if is_challenge(self.status, &self.headers) {
            return Err(NetError::Challenge {
                host: self.host.clone(),
                url: self.url.to_string(),
            });
        }
        if req.ensure_success && !(200..300).contains(&self.status) {
            return Err(NetError::Status {
                status: self.status,
                host: self.host.clone(),
                url: self.url.to_string(),
            });
        }
        Ok(())
    }
}

/// How long a streamed body may stall before the download fails (and is retried or resumed).
pub const STREAM_IDLE_TIMEOUT: Duration = Duration::from_secs(30);

/// A response whose body is read chunk by chunk ([`Net::open`]).
pub struct Streaming {
    pub status: u16,
    /// The final URL after redirects.
    pub url: String,
    /// Lower-cased names, as in [`Response::headers`].
    pub headers: Vec<(String, String)>,
    resp: reqwest::Response,
}

impl Streaming {
    pub fn header(&self, name: &str) -> Option<&str> {
        let name = name.to_ascii_lowercase();
        self.headers.iter().find(|(k, _)| *k == name).map(|(_, v)| v.as_str())
    }

    /// The next chunk, or `None` at the end.
    pub async fn chunk(&mut self) -> Result<Option<Bytes>, NetError> {
        tokio::time::timeout(STREAM_IDLE_TIMEOUT, self.resp.chunk())
            .await
            .map_err(|_| NetError::Timeout)?
            .map_err(map_reqwest)
    }
}

async fn read_capped(resp: &mut reqwest::Response) -> Result<Bytes, NetError> {
    if resp.content_length().is_some_and(|n| n as usize > MAX_BODY) {
        return Err(NetError::TooLarge);
    }
    let mut out = bytes::BytesMut::new();
    while let Some(chunk) = resp.chunk().await.map_err(map_reqwest)? {
        if out.len() + chunk.len() > MAX_BODY {
            return Err(NetError::TooLarge);
        }
        out.extend_from_slice(&chunk);
    }
    Ok(out.freeze())
}

fn map_reqwest(e: reqwest::Error) -> NetError {
    if e.is_timeout() {
        return NetError::Timeout;
    }
    // Surface the guard's refusal instead of a generic connect error.
    let mut source: Option<&dyn std::error::Error> = Some(&e);
    while let Some(s) = source {
        if let Some(n) = s.downcast_ref::<NetError>() {
            return n.clone();
        }
        source = s.source();
    }
    let mut msg = e.to_string();
    if let Some(s) = std::error::Error::source(&e) {
        msg = format!("{msg}: {s}");
    }
    NetError::Network(msg)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn challenge_detection() {
        let h = |k: &str, v: &str| vec![(k.to_string(), v.to_string())];
        assert!(is_challenge(403, &h("cf-mitigated", "challenge")));
        assert!(is_challenge(503, &h("Server", "cloudflare")));
        assert!(!is_challenge(200, &h("server", "cloudflare")));
        assert!(!is_challenge(403, &h("server", "nginx")));
    }

    #[test]
    fn decodes_declared_charset() {
        let latin = [0x63, 0x61, 0x66, 0xe9];
        assert_eq!(decode_text(&latin, Some("text/html; charset=ISO-8859-1")), "café");
        assert_eq!(decode_text("café".as_bytes(), Some("text/html")), "café");
        assert_eq!(decode_text(&latin, None), "café");
    }

    #[test]
    fn jar_overrides_and_import() {
        let jar = Jar::in_memory();
        let url = Url::parse("https://example.org/x").unwrap();
        jar.store_set_cookies(&url, &["a=1; Path=/".into(), "b=2; Path=/".into()]);
        assert_eq!(jar.header_for(&url, &[("b".into(), "3".into())]).unwrap(), "a=1; b=3");
        jar.import(
            &url,
            &[WebCookie {
                name: "cf_clearance".into(),
                value: "ok".into(),
                domain: Some(".example.org".into()),
                path: Some("/".into()),
                secure: true,
                http_only: true,
                expires: None,
            }],
        );
        let sub = Url::parse("https://www.example.org/").unwrap();
        assert!(jar.cookies_for(&sub).iter().any(|(n, _)| n == "cf_clearance"));
        jar.remove(&url, "cf_clearance");
        assert!(!jar.cookies_for(&url).iter().any(|(n, _)| n == "cf_clearance"));
    }

    #[tokio::test]
    async fn guard_refuses_loopback_before_connecting() {
        let net = Net::new(Arc::new(Jar::in_memory())).unwrap();
        let err = net.send(Request::get("http://127.0.0.1:9/")).await.unwrap_err();
        assert!(matches!(err, NetError::Blocked(_)), "{err:?}");
        let err = net.send(Request::get("http://localhost:9/")).await.unwrap_err();
        assert!(matches!(err, NetError::Blocked(_)), "{err:?}");
    }
}
