//! The loopback header proxy (plan §2.4, the iOS `LoopbackProxy`): `127.0.0.1:<random port>` serving
//! `/s/<token>/<base64url(target URL)>[?as=<converter>]`.
//!
//! - Each playback session gets a **token** minted by the core ([`Proxy::register`]) holding that stream's headers
//!   (Referer, Origin, User-Agent, cookies…). Unknown or revoked tokens get 403, so nothing else on the machine can
//!   use the proxy; it binds to loopback only and the token is revoked when playback ends.
//! - Requests are forwarded with those headers (and the browser's `Range`), streamed back with CORS headers so the
//!   webview's hls.js can read them. Targets pass the source network guard (public addresses only).
//! - **Playlists** (`.m3u8` / `#EXTM3U`) are rewritten: every URI line and `URI="…"` attribute (variants, segments,
//!   keys, maps, renditions) becomes a proxy URL with the same token, resolved against the playlist's final URL.
//! - `?as=<name>` runs a registered converter on the whole body (the app registers `vtt`: SRT/ASS → WebVTT for
//!   hls.js, which reads WebVTT only).
//! - **Downloads** play from disk through `/f/<token>/<relative path>` ([`Proxy::register_dir`], the iOS proxy's
//!   `file:` serving): files under one folder only, with `Range`, so a downloaded HLS folder's relative playlist URIs
//!   just work for mpv and hls.js alike.
//! - **Streams from the core** (a torrent file) play through `/t/<token>/<name>` ([`Proxy::register_source`]): a
//!   [`RangeSource`] gives the length once it is known and a reader from any offset, so `Range` and seeking work.

use std::{
    collections::HashMap,
    net::SocketAddr,
    sync::{Arc, RwLock},
    time::Duration,
};

use base64::Engine as _;
use tokio::{
    io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt},
    net::{TcpListener, TcpStream},
};
use url::Url;

use crate::guard;

pub type Converter = Arc<dyn Fn(&[u8], &HashMap<String, String>) -> (Vec<u8>, String) + Send + Sync>;

/// A future a [`RangeSource`] returns.
pub type SourceFuture<T> = std::pin::Pin<Box<dyn std::future::Future<Output = std::io::Result<T>> + Send>>;

/// A body the core produces (a torrent file being downloaded), served with ranges at `/t/<token>/<name>`.
pub trait RangeSource: Send + Sync {
    /// Waits until the body's length and content type are known.
    fn head(&self) -> SourceFuture<(u64, String)>;
    /// A reader from byte `start` (it may wait for data as it goes).
    fn read_from(&self, start: u64) -> SourceFuture<Box<dyn tokio::io::AsyncRead + Send + Unpin>>;
}

/// How long a `/t/` request waits for its source to know its length.
const SOURCE_HEAD_TIMEOUT: Duration = Duration::from_secs(90);

#[derive(Clone, Default)]
struct Session {
    headers: Vec<(String, String)>,
    /// A download folder served by `/f/<token>/…` (never remote).
    root: Option<std::path::PathBuf>,
    /// A core stream served by `/t/<token>/…`.
    source: Option<Arc<dyn RangeSource>>,
    /// A server the user added (Jellyfin): targets on this origin skip the guard (it may be on the home network).
    trusted_origin: Option<String>,
}

struct Inner {
    sessions: RwLock<HashMap<String, Session>>,
    converters: RwLock<HashMap<String, Converter>>,
    http: reqwest::Client,
    /// For [`Proxy::register_trusted`] tokens: no guard, same-origin redirects only.
    user_http: reqwest::Client,
}

/// A running proxy. Cheap to clone.
#[derive(Clone)]
pub struct Proxy {
    addr: SocketAddr,
    inner: Arc<Inner>,
}

const MAX_HEAD: usize = 16 * 1024;
const MAX_REWRITE: usize = 8 * 1024 * 1024;

impl Proxy {
    /// Binds `127.0.0.1:0` and serves on the current tokio runtime.
    pub async fn start() -> std::io::Result<Proxy> {
        crate::install_crypto_provider();
        let listener = TcpListener::bind(("127.0.0.1", 0)).await?;
        let addr = listener.local_addr()?;
        let http = reqwest::Client::builder()
            .dns_resolver(Arc::new(guard::GuardedResolver))
            .no_proxy()
            .connect_timeout(Duration::from_secs(15))
            .redirect(reqwest::redirect::Policy::custom(|attempt| {
                if attempt.previous().len() > 10 || guard::check_url(attempt.url()).is_err() {
                    attempt.stop()
                } else {
                    attempt.follow()
                }
            }))
            .build()
            .map_err(std::io::Error::other)?;
        let user_http = reqwest::Client::builder()
            .no_proxy()
            .connect_timeout(Duration::from_secs(10))
            .redirect(crate::user::same_origin_redirects())
            .build()
            .map_err(std::io::Error::other)?;
        let inner = Arc::new(Inner {
            sessions: RwLock::new(HashMap::new()),
            converters: RwLock::new(HashMap::new()),
            http,
            user_http,
        });
        let serving = inner.clone();
        tokio::spawn(async move {
            loop {
                let Ok((socket, _)) = listener.accept().await else {
                    continue;
                };
                let inner = serving.clone();
                tokio::spawn(async move {
                    let _ = handle(socket, addr, inner).await;
                });
            }
        });
        Ok(Proxy { addr, inner })
    }

    pub fn port(&self) -> u16 {
        self.addr.port()
    }

    /// Adds a body converter for `?as=<name>`. It gets the body and the query and returns (body, content type).
    pub fn add_converter(&self, name: &str, converter: Converter) {
        if let Ok(mut c) = self.inner.converters.write() {
            c.insert(name.to_string(), converter);
        }
    }

    /// Mints a token for one stream's headers.
    pub fn register(&self, headers: Vec<(String, String)>) -> String {
        let token = new_token();
        if let Ok(mut s) = self.inner.sessions.write() {
            s.insert(
                token.clone(),
                Session {
                    headers,
                    ..Default::default()
                },
            );
        }
        token
    }

    /// Mints a token for a stream on a server the user added: URLs on `origin` (`scheme://host:port`) are fetched
    /// even on the home network; anything else still passes the guard.
    pub fn register_trusted(&self, headers: Vec<(String, String)>, origin: &str) -> String {
        let token = new_token();
        if let Ok(mut s) = self.inner.sessions.write() {
            s.insert(
                token.clone(),
                Session {
                    headers,
                    trusted_origin: Some(origin.trim_end_matches('/').to_string()),
                    ..Default::default()
                },
            );
        }
        token
    }

    /// Mints a token that serves the files under `root` (a finished download) at [`Proxy::file_url`].
    pub fn register_dir(&self, root: std::path::PathBuf) -> String {
        let token = new_token();
        if let Ok(mut s) = self.inner.sessions.write() {
            s.insert(
                token.clone(),
                Session {
                    root: Some(root),
                    ..Default::default()
                },
            );
        }
        token
    }

    /// Mints a token that serves `source` at [`Proxy::source_url`]. The token also proxies remote URLs (subtitles)
    /// like a [`Proxy::register`] token without headers.
    pub fn register_source(&self, source: Arc<dyn RangeSource>) -> String {
        let token = new_token();
        if let Ok(mut s) = self.inner.sessions.write() {
            s.insert(
                token.clone(),
                Session {
                    source: Some(source),
                    ..Default::default()
                },
            );
        }
        token
    }

    /// The URL of a [`Proxy::register_source`] token's body; `name` (a file name) only helps players guess the type.
    pub fn source_url(&self, token: &str, name: &str) -> String {
        let name: String = url::form_urlencoded::byte_serialize(name.as_bytes())
            .collect::<String>()
            .replace('+', "%20");
        let name = if name.is_empty() { "stream".to_string() } else { name };
        format!("http://127.0.0.1:{}/t/{token}/{name}", self.addr.port())
    }

    /// The proxy URL of `relative` (slash-separated) under a [`Proxy::register_dir`] token.
    pub fn file_url(&self, token: &str, relative: &str, convert: Option<&str>) -> String {
        let path: String = relative
            .split('/')
            .map(|p| {
                url::form_urlencoded::byte_serialize(p.as_bytes())
                    .collect::<String>()
                    .replace('+', "%20")
            })
            .collect::<Vec<_>>()
            .join("/");
        let mut url = format!("http://127.0.0.1:{}/f/{token}/{path}", self.addr.port());
        if let Some(c) = convert {
            url.push_str("?as=");
            url.push_str(c);
        }
        url
    }

    /// Ends a token: later requests with it get 403.
    pub fn revoke(&self, token: &str) {
        if let Ok(mut s) = self.inner.sessions.write() {
            s.remove(token);
        }
    }

    /// The proxy URL for `target` under `token`, optionally through a converter.
    pub fn url_for(&self, token: &str, target: &str, convert: Option<&str>) -> String {
        proxy_url(self.addr, token, target, convert)
    }
}

fn proxy_url(addr: SocketAddr, token: &str, target: &str, convert: Option<&str>) -> String {
    let encoded = base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(target.as_bytes());
    let mut url = format!("http://127.0.0.1:{}/s/{token}/{encoded}", addr.port());
    if let Some(c) = convert {
        url.push_str("?as=");
        url.push_str(c);
    }
    url
}

fn new_token() -> String {
    use std::hash::{BuildHasher, Hasher};
    let mut out = String::new();
    for _ in 0..2 {
        let mut h = std::collections::hash_map::RandomState::new().build_hasher();
        h.write_u128(
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_nanos())
                .unwrap_or(0),
        );
        out.push_str(&format!("{:016x}", h.finish()));
    }
    out
}

struct Head {
    method: String,
    path: String,
    headers: Vec<(String, String)>,
}

async fn read_head(socket: &mut TcpStream) -> std::io::Result<Option<Head>> {
    let mut buf = Vec::with_capacity(2048);
    let mut chunk = [0u8; 2048];
    loop {
        let n = socket.read(&mut chunk).await?;
        if n == 0 {
            return Ok(None);
        }
        buf.extend_from_slice(&chunk[..n]);
        if let Some(end) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            let text = String::from_utf8_lossy(&buf[..end]).into_owned();
            let mut lines = text.split("\r\n");
            let mut first = lines.next().unwrap_or_default().split(' ');
            let method = first.next().unwrap_or_default().to_string();
            let path = first.next().unwrap_or_default().to_string();
            let headers = lines
                .filter_map(|l| l.split_once(':'))
                .map(|(k, v)| (k.trim().to_ascii_lowercase(), v.trim().to_string()))
                .collect();
            return Ok(Some(Head { method, path, headers }));
        }
        if buf.len() > MAX_HEAD {
            return Ok(None);
        }
    }
}

const CORS: &str = "Access-Control-Allow-Origin: *\r\nAccess-Control-Allow-Headers: *\r\nAccess-Control-Expose-Headers: Content-Length, Content-Range\r\n";

async fn respond<W: AsyncWrite + Unpin>(
    socket: &mut W,
    status: u16,
    reason: &str,
    extra: &str,
    body: &[u8],
) -> std::io::Result<()> {
    let head = format!(
        "HTTP/1.1 {status} {reason}\r\n{CORS}{extra}Content-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    socket.write_all(head.as_bytes()).await?;
    socket.write_all(body).await?;
    socket.flush().await
}

async fn handle(mut socket: TcpStream, addr: SocketAddr, inner: Arc<Inner>) -> std::io::Result<()> {
    let Some(head) = read_head(&mut socket).await? else {
        return Ok(());
    };
    if head.method == "OPTIONS" {
        return respond(&mut socket, 204, "No Content", "", b"").await;
    }
    if head.method != "GET" && head.method != "HEAD" {
        return respond(&mut socket, 405, "Method Not Allowed", "", b"").await;
    }
    let (path, query) = head.path.split_once('?').unwrap_or((&head.path, ""));
    let query: HashMap<String, String> = url::form_urlencoded::parse(query.as_bytes()).into_owned().collect();
    let mut parts = path.trim_start_matches('/').splitn(3, '/');
    let (Some(route @ ("s" | "f" | "t")), Some(token), Some(encoded)) = (parts.next(), parts.next(), parts.next())
    else {
        return respond(&mut socket, 404, "Not Found", "", b"").await;
    };
    let session = inner.sessions.read().ok().and_then(|s| s.get(token).cloned());
    let Some(session) = session else {
        return respond(&mut socket, 403, "Forbidden", "", b"").await;
    };
    if route == "f" {
        let Some(root) = session.root else {
            return respond(&mut socket, 403, "Forbidden", "", b"").await;
        };
        return serve_file(&mut socket, &head, &root, encoded, &query, &inner).await;
    }
    if route == "t" {
        let Some(source) = session.source else {
            return respond(&mut socket, 403, "Forbidden", "", b"").await;
        };
        // A player that drops the connection (a seek, a reconnect, closing) ends the response at once, wherever it
        // is: waiting for the length, for a piece or for the player to read. Otherwise its reader lives on until the
        // piece it waits for arrives, holding one of the engine's reader slots meanwhile.
        let (mut rd, mut wr) = socket.split();
        return tokio::select! {
            served = serve_source(&mut wr, &head, source) => served,
            () = client_gone(&mut rd) => Ok(()),
        };
    }
    if session.root.is_some() {
        return respond(&mut socket, 403, "Forbidden", "", b"").await;
    }
    let Some(target) = base64::engine::general_purpose::URL_SAFE_NO_PAD
        .decode(encoded)
        .ok()
        .and_then(|b| String::from_utf8(b).ok())
        .and_then(|t| Url::parse(&t).ok())
    else {
        return respond(&mut socket, 400, "Bad Request", "", b"").await;
    };
    let trusted = session.trusted_origin.as_deref() == Some(crate::user::origin_of(&target).as_str());
    if !trusted && guard::check_url(&target).is_err() {
        return respond(&mut socket, 403, "Forbidden", "", b"").await;
    }
    let client = if trusted { &inner.user_http } else { &inner.http };
    let mut request = client.get(target.clone());
    let mut has_ua = false;
    for (k, v) in &session.headers {
        has_ua |= k.eq_ignore_ascii_case("user-agent");
        request = request.header(k.as_str(), v.as_str());
    }
    if !has_ua {
        request = request.header("User-Agent", crate::default_user_agent());
    }
    let convert = query.get("as").cloned();
    if convert.is_none() {
        if let Some((_, range)) = head.headers.iter().find(|(k, _)| k == "range") {
            request = request.header("Range", range.as_str());
        }
    }
    let mut upstream = match request.send().await {
        Ok(r) => r,
        Err(e) => return respond(&mut socket, 502, "Bad Gateway", "", e.to_string().as_bytes()).await,
    };
    let status = upstream.status().as_u16();
    let final_url = upstream.url().clone();
    let content_type = upstream
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_string();
    let looks_playlist = content_type.contains("mpegurl") || final_url.path().to_ascii_lowercase().ends_with(".m3u8");

    if let Some(name) = convert {
        let body = read_all(&mut upstream, MAX_REWRITE).await;
        let converter = inner.converters.read().ok().and_then(|c| c.get(&name).cloned());
        let (out, kind) = match converter {
            Some(c) if (200..300).contains(&status) => c(&body, &query),
            _ => (body, content_type.clone()),
        };
        let extra = format!("Content-Type: {kind}\r\n");
        return respond(&mut socket, status, "OK", &extra, &out).await;
    }
    if looks_playlist && (200..300).contains(&status) {
        let body = read_all(&mut upstream, MAX_REWRITE).await;
        if body.starts_with(b"#EXTM3U") || body.starts_with(b"\xEF\xBB\xBF#EXTM3U") {
            let text = String::from_utf8_lossy(&body);
            let rewritten = rewrite_playlist(&text, &final_url, |u| proxy_url(addr, token, u, None));
            let extra = "Content-Type: application/vnd.apple.mpegurl\r\nCache-Control: no-store\r\n";
            return respond(&mut socket, 200, "OK", extra, rewritten.as_bytes()).await;
        }
        let extra = format!("Content-Type: {content_type}\r\n");
        return respond(&mut socket, status, "OK", &extra, &body).await;
    }

    // Stream the body through.
    let mut extra = String::new();
    for name in ["content-type", "content-range", "accept-ranges", "content-length"] {
        if let Some(v) = upstream.headers().get(name).and_then(|v| v.to_str().ok()) {
            extra.push_str(&format!("{name}: {v}\r\n"));
        }
    }
    let reason = if status == 206 { "Partial Content" } else { "OK" };
    let head_text = format!("HTTP/1.1 {status} {reason}\r\n{CORS}{extra}Connection: close\r\n\r\n");
    socket.write_all(head_text.as_bytes()).await?;
    if head.method == "HEAD" {
        return socket.flush().await;
    }
    while let Ok(Some(chunk)) = upstream.chunk().await {
        if socket.write_all(&chunk).await.is_err() {
            break;
        }
    }
    socket.flush().await
}

/// The file under `root` at the percent-encoded `relative` path; `..`, absolute paths and links out of `root` are
/// refused. Honours a single `Range` (bytes=a-b, a-, -n).
async fn serve_file(
    socket: &mut TcpStream,
    head: &Head,
    root: &std::path::Path,
    relative: &str,
    query: &HashMap<String, String>,
    inner: &Inner,
) -> std::io::Result<()> {
    let decoded: Vec<String> = relative
        .split('/')
        .map(|p| {
            url::form_urlencoded::parse(format!("x={}", p.replace('+', "%2B")).as_bytes())
                .next()
                .map(|(_, v)| v.into_owned())
                .unwrap_or_default()
        })
        .collect();
    if decoded
        .iter()
        .any(|p| p.is_empty() || p == "." || p == ".." || p.contains('\\') || p.contains(':'))
    {
        return respond(socket, 400, "Bad Request", "", b"").await;
    }
    let path = decoded.iter().fold(root.to_path_buf(), |acc, p| acc.join(p));
    let (Ok(real), Ok(real_root)) = (std::fs::canonicalize(&path), std::fs::canonicalize(root)) else {
        return respond(socket, 404, "Not Found", "", b"").await;
    };
    if !real.starts_with(&real_root) || !real.is_file() {
        return respond(socket, 404, "Not Found", "", b"").await;
    }
    let kind = content_type_for(&real);
    if let Some(name) = query.get("as") {
        let body = tokio::fs::read(&real).await.unwrap_or_default();
        let converter = inner.converters.read().ok().and_then(|c| c.get(name).cloned());
        let (out, kind) = match converter {
            Some(c) => c(&body, query),
            None => (body, kind.to_string()),
        };
        return respond(socket, 200, "OK", &format!("Content-Type: {kind}\r\n"), &out).await;
    }
    let mut file = tokio::fs::File::open(&real).await?;
    let len = file.metadata().await?.len();
    let range = head
        .headers
        .iter()
        .find(|(k, _)| k == "range")
        .and_then(|(_, v)| parse_range(v, len));
    let (status, reason, start, end) = match range {
        Some((a, b)) => (206, "Partial Content", a, b),
        None if len == 0 => (200, "OK", 0, 0),
        None => (200, "OK", 0, len - 1),
    };
    let count = if len == 0 { 0 } else { end + 1 - start };
    let mut extra = format!("Content-Type: {kind}\r\nAccept-Ranges: bytes\r\nContent-Length: {count}\r\n");
    if status == 206 {
        extra.push_str(&format!("Content-Range: bytes {start}-{end}/{len}\r\n"));
    }
    let head_text = format!("HTTP/1.1 {status} {reason}\r\n{CORS}{extra}Connection: close\r\n\r\n");
    socket.write_all(head_text.as_bytes()).await?;
    if head.method == "HEAD" || count == 0 {
        return socket.flush().await;
    }
    use tokio::io::AsyncSeekExt;
    file.seek(std::io::SeekFrom::Start(start)).await?;
    let mut left = count;
    let mut buf = vec![0u8; 256 * 1024];
    while left > 0 {
        let want = (left as usize).min(buf.len());
        let n = file.read(&mut buf[..want]).await?;
        if n == 0 {
            break;
        }
        if socket.write_all(&buf[..n]).await.is_err() {
            break;
        }
        left -= n as u64;
    }
    socket.flush().await
}

/// Resolves when the client closed its side (or the connection failed). Requests are `Connection: close`, so nothing
/// else comes after the head; anything that does is ignored.
async fn client_gone<R: AsyncRead + Unpin>(rd: &mut R) {
    let mut buf = [0u8; 1024];
    while let Ok(n) = rd.read(&mut buf).await {
        if n == 0 {
            return;
        }
    }
}

/// A core stream with a single `Range`; waits (up to [`SOURCE_HEAD_TIMEOUT`]) until its length is known.
async fn serve_source<W: AsyncWrite + Unpin>(
    socket: &mut W,
    head: &Head,
    source: Arc<dyn RangeSource>,
) -> std::io::Result<()> {
    let (len, kind) = match tokio::time::timeout(SOURCE_HEAD_TIMEOUT, source.head()).await {
        Ok(Ok(x)) => x,
        Ok(Err(e)) => return respond(socket, 503, "Service Unavailable", "", e.to_string().as_bytes()).await,
        Err(_) => return respond(socket, 504, "Gateway Timeout", "", b"").await,
    };
    let requested = head.headers.iter().find(|(k, _)| k == "range").map(|(_, v)| v.as_str());
    let range = requested.and_then(|v| parse_range(v, len));
    if requested.is_some() && range.is_none() && len > 0 {
        let extra = format!("Content-Range: bytes */{len}\r\n");
        return respond(socket, 416, "Range Not Satisfiable", &extra, b"").await;
    }
    let (status, reason, start, end) = match range {
        Some((a, b)) => (206, "Partial Content", a, b),
        None if len == 0 => (200, "OK", 0, 0),
        None => (200, "OK", 0, len - 1),
    };
    let count = if len == 0 { 0 } else { end + 1 - start };
    let mut extra = format!("Content-Type: {kind}\r\nAccept-Ranges: bytes\r\nContent-Length: {count}\r\n");
    if status == 206 {
        extra.push_str(&format!("Content-Range: bytes {start}-{end}/{len}\r\n"));
    }
    let head_text = format!("HTTP/1.1 {status} {reason}\r\n{CORS}{extra}Connection: close\r\n\r\n");
    if head.method == "HEAD" || count == 0 {
        socket.write_all(head_text.as_bytes()).await?;
        return socket.flush().await;
    }
    let mut reader = match source.read_from(start).await {
        Ok(r) => r,
        Err(e) => return respond(socket, 503, "Service Unavailable", "", e.to_string().as_bytes()).await,
    };
    socket.write_all(head_text.as_bytes()).await?;
    let mut left = count;
    let mut buf = vec![0u8; 256 * 1024];
    while left > 0 {
        let want = (left as usize).min(buf.len());
        let n = reader.read(&mut buf[..want]).await?;
        if n == 0 {
            break;
        }
        if socket.write_all(&buf[..n]).await.is_err() {
            break;
        }
        left -= n as u64;
    }
    socket.flush().await
}

/// `bytes=a-b`, `bytes=a-` or `bytes=-n` against a file of `len` bytes → inclusive (start, end).
pub fn parse_range(value: &str, len: u64) -> Option<(u64, u64)> {
    let spec = value.trim().strip_prefix("bytes=")?.split(',').next()?.trim();
    let (a, b) = spec.split_once('-')?;
    if len == 0 {
        return None;
    }
    let (start, end) = if a.is_empty() {
        let n: u64 = b.parse().ok()?;
        (len.saturating_sub(n), len - 1)
    } else {
        let start: u64 = a.parse().ok()?;
        let end = if b.is_empty() {
            len - 1
        } else {
            b.parse::<u64>().ok()?.min(len - 1)
        };
        (start, end)
    };
    (start <= end && start < len).then_some((start, end))
}

fn content_type_for(path: &std::path::Path) -> &'static str {
    match path
        .extension()
        .and_then(|e| e.to_str())
        .map(|e| e.to_ascii_lowercase())
        .as_deref()
    {
        Some("m3u8") => "application/vnd.apple.mpegurl",
        Some("ts") => "video/mp2t",
        Some("mp4" | "m4s" | "m4v") => "video/mp4",
        Some("m4a") => "audio/mp4",
        Some("aac") => "audio/aac",
        Some("mkv") => "video/x-matroska",
        Some("webm") => "video/webm",
        Some("vtt") => "text/vtt",
        Some("srt") => "application/x-subrip",
        Some("ass" | "ssa") => "text/x-ssa",
        Some("json") => "application/json",
        _ => "application/octet-stream",
    }
}

async fn read_all(response: &mut reqwest::Response, cap: usize) -> Vec<u8> {
    let mut out = Vec::new();
    while let Ok(Some(chunk)) = response.chunk().await {
        out.extend_from_slice(&chunk);
        if out.len() > cap {
            break;
        }
    }
    out
}

/// Rewrites every URI in an HLS playlist with `map` (absolute URL → proxy URL).
pub fn rewrite_playlist(text: &str, base: &Url, map: impl Fn(&str) -> String) -> String {
    let resolve = |u: &str| base.join(u).map(|x| x.to_string()).unwrap_or_else(|_| u.to_string());
    let mut out = String::with_capacity(text.len() * 2);
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            out.push('\n');
            continue;
        }
        if trimmed.starts_with('#') {
            if let Some(start) = trimmed.find("URI=\"") {
                let rest = &trimmed[start + 5..];
                if let Some(end) = rest.find('"') {
                    let uri = &rest[..end];
                    out.push_str(&trimmed[..start + 5]);
                    out.push_str(&map(&resolve(uri)));
                    out.push_str(&rest[end..]);
                    out.push('\n');
                    continue;
                }
            }
            out.push_str(trimmed);
        } else {
            out.push_str(&map(&resolve(trimmed)));
        }
        out.push('\n');
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn playlists_are_rewritten() {
        let base = Url::parse("https://cdn.example/v/master.m3u8").unwrap();
        let text = "#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,URI=\"audio/en.m3u8\"\n#EXT-X-STREAM-INF:BANDWIDTH=1\n720/index.m3u8\n#EXT-X-KEY:METHOD=AES-128,URI=\"https://keys.example/k\"\nseg1.ts\n";
        let out = rewrite_playlist(text, &base, |u| format!("P[{u}]"));
        assert!(out.contains("URI=\"P[https://cdn.example/v/audio/en.m3u8]\""));
        assert!(out.contains("\nP[https://cdn.example/v/720/index.m3u8]\n"));
        assert!(out.contains("URI=\"P[https://keys.example/k]\""));
        assert!(out.contains("P[https://cdn.example/v/seg1.ts]"));
        assert!(out.starts_with("#EXTM3U\n"));
    }

    #[tokio::test]
    async fn unknown_tokens_and_private_targets_are_refused() {
        let proxy = Proxy::start().await.unwrap();
        let token = proxy.register(vec![("Referer".into(), "https://site.example/".into())]);
        let get = |url: String| async move {
            let mut s = TcpStream::connect(("127.0.0.1", Url::parse(&url).unwrap().port().unwrap()))
                .await
                .unwrap();
            let path = &url[url.find("/s/").unwrap()..];
            s.write_all(format!("GET {path} HTTP/1.1\r\nHost: x\r\n\r\n").as_bytes())
                .await
                .unwrap();
            let mut out = String::new();
            s.read_to_string(&mut out).await.unwrap();
            out
        };
        // A private target is refused even with a valid token.
        let private = get(proxy.url_for(&token, "http://192.168.1.2/x.m3u8", None)).await;
        assert!(private.starts_with("HTTP/1.1 403"), "{private}");
        // A revoked token is refused.
        let url = proxy.url_for(&token, "https://cdn.example/x.m3u8", None);
        proxy.revoke(&token);
        let revoked = get(url).await;
        assert!(revoked.starts_with("HTTP/1.1 403"), "{revoked}");
    }

    #[test]
    fn ranges() {
        assert_eq!(parse_range("bytes=0-0", 10), Some((0, 0)));
        assert_eq!(parse_range("bytes=4-", 10), Some((4, 9)));
        assert_eq!(parse_range("bytes=-3", 10), Some((7, 9)));
        assert_eq!(parse_range("bytes=2-100", 10), Some((2, 9)));
        assert_eq!(parse_range("bytes=10-", 10), None);
        assert_eq!(parse_range("items=1-2", 10), None);
    }

    struct Memory(Vec<u8>);

    impl RangeSource for Memory {
        fn head(&self) -> SourceFuture<(u64, String)> {
            let len = self.0.len() as u64;
            Box::pin(async move { Ok((len, "video/x-matroska".to_string())) })
        }
        fn read_from(&self, start: u64) -> SourceFuture<Box<dyn tokio::io::AsyncRead + Send + Unpin>> {
            let data = self.0[start as usize..].to_vec();
            Box::pin(
                async move { Ok(Box::new(std::io::Cursor::new(data)) as Box<dyn tokio::io::AsyncRead + Send + Unpin>) },
            )
        }
    }

    #[tokio::test]
    async fn trusted_tokens_reach_their_own_server_only() {
        // A stand-in for a Jellyfin server on the home network (loopback here).
        let server = TcpListener::bind(("127.0.0.1", 0)).await.unwrap();
        let origin = format!("http://127.0.0.1:{}", server.local_addr().unwrap().port());
        tokio::spawn(async move {
            while let Ok((mut s, _)) = server.accept().await {
                let mut buf = vec![0u8; 4096];
                let n = s.read(&mut buf).await.unwrap_or(0);
                let head = String::from_utf8_lossy(&buf[..n]).to_lowercase();
                let body = if head.contains("authorization: mediabrowser") {
                    "WEBVTT"
                } else {
                    "no auth"
                };
                let _ = s
                    .write_all(
                        format!(
                            "HTTP/1.1 200 OK\r\nContent-Type: text/vtt\r\nContent-Length: {}\r\n\r\n{body}",
                            body.len()
                        )
                        .as_bytes(),
                    )
                    .await;
            }
        });
        let proxy = Proxy::start().await.unwrap();
        let port = proxy.port();
        let get = |url: String| async move {
            let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            let path = &url[url.find("/s/").unwrap()..];
            s.write_all(format!("GET {path} HTTP/1.1\r\nHost: x\r\n\r\n").as_bytes())
                .await
                .unwrap();
            let mut out = String::new();
            s.read_to_string(&mut out).await.unwrap();
            out
        };
        let trusted = proxy.register_trusted(
            vec![("Authorization".into(), "MediaBrowser Token=\"t\"".into())],
            &origin,
        );
        let ok = get(proxy.url_for(&trusted, &format!("{origin}/Videos/1/Subtitles/2/Stream.vtt"), None)).await;
        assert!(ok.starts_with("HTTP/1.1 200") && ok.ends_with("WEBVTT"), "{ok}");
        // Another private host is still refused with the same token, and a plain token never reaches the server.
        let other = get(proxy.url_for(&trusted, "http://192.168.1.2/x.vtt", None)).await;
        assert!(other.starts_with("HTTP/1.1 403"), "{other}");
        let plain = proxy.register(vec![]);
        let refused = get(proxy.url_for(&plain, &format!("{origin}/x.vtt"), None)).await;
        assert!(refused.starts_with("HTTP/1.1 403"), "{refused}");
    }

    /// A body whose data never comes (a piece no peer sends); its readers say when they are dropped.
    struct Starved(Arc<std::sync::atomic::AtomicUsize>);

    struct StarvedReader(Arc<std::sync::atomic::AtomicUsize>);

    impl AsyncRead for StarvedReader {
        fn poll_read(
            self: std::pin::Pin<&mut Self>,
            _: &mut std::task::Context<'_>,
            _: &mut tokio::io::ReadBuf<'_>,
        ) -> std::task::Poll<std::io::Result<()>> {
            std::task::Poll::Pending
        }
    }

    impl Drop for StarvedReader {
        fn drop(&mut self) {
            self.0.fetch_sub(1, std::sync::atomic::Ordering::SeqCst);
        }
    }

    impl RangeSource for Starved {
        fn head(&self) -> SourceFuture<(u64, String)> {
            Box::pin(async { Ok((1_000_000, "video/mp4".to_string())) })
        }
        fn read_from(&self, _: u64) -> SourceFuture<Box<dyn tokio::io::AsyncRead + Send + Unpin>> {
            let live = self.0.clone();
            Box::pin(async move {
                live.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                Ok(Box::new(StarvedReader(live)) as Box<dyn tokio::io::AsyncRead + Send + Unpin>)
            })
        }
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn a_dropped_connection_drops_its_reader_at_once() {
        use std::sync::atomic::Ordering;
        let proxy = Proxy::start().await.unwrap();
        let live = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let token = proxy.register_source(Arc::new(Starved(live.clone())));
        let url = proxy.source_url(&token, "a.mp4");
        let path = url[url.find("/t/").unwrap()..].to_string();
        // Seeks the player gave up on, each waiting for a piece that never comes.
        for at in [0, 500_000, 900_000] {
            let mut s = TcpStream::connect(("127.0.0.1", proxy.port())).await.unwrap();
            let req = format!("GET {path} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes={at}-\r\n\r\n");
            s.write_all(req.as_bytes()).await.unwrap();
            let mut head = vec![0u8; 512];
            let n = s.read(&mut head).await.unwrap();
            assert!(String::from_utf8_lossy(&head[..n]).starts_with("HTTP/1.1 206"));
            assert!(live.load(Ordering::SeqCst) >= 1);
            drop(s);
        }
        for _ in 0..100 {
            if live.load(Ordering::SeqCst) == 0 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert_eq!(live.load(Ordering::SeqCst), 0, "no reader outlives its connection");
    }

    #[tokio::test]
    async fn serves_core_streams_with_ranges() {
        let proxy = Proxy::start().await.unwrap();
        let token = proxy.register_source(Arc::new(Memory(b"0123456789".to_vec())));
        let url = proxy.source_url(&token, "Sintel (2010).mkv");
        assert!(url.ends_with("/Sintel%20%282010%29.mkv"), "{url}");
        let port = proxy.port();
        let get = |path: String, extra: &'static str| async move {
            let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            s.write_all(format!("GET {path} HTTP/1.1\r\nHost: x\r\n{extra}\r\n").as_bytes())
                .await
                .unwrap();
            let mut out = Vec::new();
            s.read_to_end(&mut out).await.unwrap();
            String::from_utf8_lossy(&out).into_owned()
        };
        let path = url[url.find("/t/").unwrap()..].to_string();
        let whole = get(path.clone(), "").await;
        assert!(whole.starts_with("HTTP/1.1 200"), "{whole}");
        assert!(whole.contains("Content-Type: video/x-matroska"));
        assert!(whole.ends_with("0123456789"));
        let part = get(path.clone(), "Range: bytes=6-\r\n").await;
        assert!(part.starts_with("HTTP/1.1 206"), "{part}");
        assert!(part.contains("Content-Range: bytes 6-9/10"));
        assert!(part.ends_with("6789"));
        let bad = get(path.clone(), "Range: bytes=20-\r\n").await;
        assert!(bad.starts_with("HTTP/1.1 416"), "{bad}");
        // Other tokens can't read it, and a revoked one is refused.
        let plain = proxy.register(vec![]);
        assert!(get(format!("/t/{plain}/x.mkv"), "").await.starts_with("HTTP/1.1 403"));
        proxy.revoke(&token);
        assert!(get(path, "").await.starts_with("HTTP/1.1 403"));
    }

    #[tokio::test]
    async fn serves_download_folders_with_ranges_and_nothing_outside() {
        let base = std::env::temp_dir().join(format!("yorin-proxy-{}", new_token()));
        let dir = base.join("dl");
        std::fs::create_dir_all(dir.join("v")).unwrap();
        std::fs::write(dir.join("v/0.ts"), b"0123456789").unwrap();
        std::fs::write(dir.join("index.m3u8"), b"#EXTM3U\nv/0.ts\n").unwrap();
        std::fs::write(base.join("secret.txt"), b"no").unwrap();
        let proxy = Proxy::start().await.unwrap();
        let token = proxy.register_dir(dir.clone());
        let port = proxy.port();
        let get = |path: String, extra: &'static str| async move {
            let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            s.write_all(format!("GET {path} HTTP/1.1\r\nHost: x\r\n{extra}\r\n").as_bytes())
                .await
                .unwrap();
            let mut out = Vec::new();
            s.read_to_end(&mut out).await.unwrap();
            String::from_utf8_lossy(&out).into_owned()
        };
        let path = |u: String| u[u.find("/f/").unwrap()..].to_string();
        let whole = get(path(proxy.file_url(&token, "index.m3u8", None)), "").await;
        assert!(whole.starts_with("HTTP/1.1 200"), "{whole}");
        assert!(whole.contains("application/vnd.apple.mpegurl"));
        assert!(whole.ends_with("#EXTM3U\nv/0.ts\n"));
        let part = get(path(proxy.file_url(&token, "v/0.ts", None)), "Range: bytes=2-4\r\n").await;
        assert!(part.starts_with("HTTP/1.1 206"), "{part}");
        assert!(part.contains("Content-Range: bytes 2-4/10"));
        assert!(part.ends_with("234"));
        let escape = get(format!("/f/{token}/../secret.txt"), "").await;
        assert!(escape.starts_with("HTTP/1.1 400"), "{escape}");
        let encoded = get(format!("/f/{token}/%2E%2E/secret.txt"), "").await;
        assert!(encoded.starts_with("HTTP/1.1 400"), "{encoded}");
        // A folder token can't fetch remote URLs, and a stream token can't read files.
        let remote_url = proxy.url_for(&token, "https://cdn.example/x", None);
        let remote = get(remote_url[remote_url.find("/s/").unwrap()..].to_string(), "").await;
        assert!(remote.contains(" 403 "), "{remote}");
        let stream = proxy.register(vec![]);
        let files = get(format!("/f/{stream}/index.m3u8"), "").await;
        assert!(files.starts_with("HTTP/1.1 403"), "{files}");
        let _ = std::fs::remove_dir_all(&base);
    }
}
