//! The loopback HTTP server the players read a torrent file from: `http://127.0.0.1:<port>/t/<token>/<name>`.
//!
//! GET and HEAD with one `Range` (`bytes=a-b`, `a-`, `-n`), `Connection: close` per request (a seek is a new
//! request, and dropping the old reader moves the torrent's piece priority). A request waits until the torrent knows
//! the file's length (resolving the magnet, up to [`HEAD_TIMEOUT`]). Unknown tokens get 403. Only 127.0.0.1 is bound.
//!
//! The same rules as the desktop proxy's `/t/` route (apps/desktop/crates/yorin-net/src/proxy.rs).

use std::{
    collections::HashMap,
    future::Future,
    pin::Pin,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, RwLock,
    },
    time::Duration,
};

use tokio::{
    io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    sync::watch,
};

pub type SourceFuture<T> = Pin<Box<dyn Future<Output = std::io::Result<T>> + Send>>;

/// A body served with ranges: a torrent file being downloaded (or, in tests, bytes in memory).
pub trait Source: Send + Sync {
    /// Waits until the body's length and content type are known.
    fn head(&self) -> SourceFuture<(u64, String)>;
    /// A reader from byte `start` (it may wait for data as it goes).
    fn read_from(&self, start: u64) -> SourceFuture<Box<dyn AsyncRead + Send + Unpin>>;
}

/// How long a request waits for its source to know its length.
pub const HEAD_TIMEOUT: Duration = Duration::from_secs(90);
const MAX_HEAD: usize = 16 * 1024;

type Routes = Arc<RwLock<HashMap<String, Arc<dyn Source>>>>;

/// Response bodies being served now (each holds a source reader).
static READERS: AtomicUsize = AtomicUsize::new(0);

/// Readers held by responses in flight, across every server.
pub fn readers() -> usize {
    READERS.load(Ordering::SeqCst)
}

struct Counted;

impl Counted {
    fn new() -> Self {
        READERS.fetch_add(1, Ordering::SeqCst);
        Counted
    }
}

impl Drop for Counted {
    fn drop(&mut self) {
        READERS.fetch_sub(1, Ordering::SeqCst);
    }
}

/// A running server. Dropping it doesn't stop it; [`Server::stop`] does.
pub struct Server {
    port: u16,
    routes: Routes,
    stop: watch::Sender<bool>,
}

impl Server {
    /// Binds `127.0.0.1:0` and serves on the current tokio runtime.
    pub async fn start() -> std::io::Result<Server> {
        let listener = TcpListener::bind(("127.0.0.1", 0)).await?;
        let port = listener.local_addr()?.port();
        let routes: Routes = Arc::new(RwLock::new(HashMap::new()));
        let (stop, stopped) = watch::channel(false);
        tokio::spawn(accept_loop(listener, port, routes.clone(), stopped));
        Ok(Server { port, routes, stop })
    }

    pub fn port(&self) -> u16 {
        self.port
    }

    /// Serves `source` under a new random token; returns the token.
    pub fn register(&self, source: Arc<dyn Source>) -> String {
        let token = new_token();
        if let Ok(mut r) = self.routes.write() {
            r.insert(token.clone(), source);
        }
        token
    }

    pub fn unregister(&self, token: &str) {
        if let Ok(mut r) = self.routes.write() {
            r.remove(token);
        }
    }

    /// The URL of a token's body; `name` (a file name) only helps players guess the type.
    pub fn url(&self, token: &str, name: &str) -> String {
        let name = encode_path(name);
        let name = if name.is_empty() { "stream".to_string() } else { name };
        format!("http://127.0.0.1:{}/t/{token}/{name}", self.port)
    }

    /// Whether a connection to the port gets through now. iOS can take the listening socket away while the app is
    /// suspended without the accept loop ever seeing an error; every request is then refused.
    pub fn reachable(&self) -> bool {
        let addr = std::net::SocketAddr::from(([127, 0, 0, 1], self.port));
        std::net::TcpStream::connect_timeout(&addr, Duration::from_millis(500)).is_ok()
    }

    pub fn stop(&self) {
        let _ = self.stop.send(true);
        if let Ok(mut r) = self.routes.write() {
            r.clear();
        }
    }
}

/// Accepts until stopped. iOS may take the listening socket away while the app is suspended: the loop binds the same
/// port again so URLs already handed to the player keep working.
async fn accept_loop(listener: TcpListener, port: u16, routes: Routes, mut stopped: watch::Receiver<bool>) {
    let mut next = Some(listener);
    loop {
        let listener = match next.take() {
            Some(listener) => listener,
            None => {
                tokio::time::sleep(Duration::from_millis(250)).await;
                if *stopped.borrow() {
                    return;
                }
                match TcpListener::bind(("127.0.0.1", port)).await {
                    Ok(again) => again,
                    Err(_) => continue,
                }
            }
        };
        loop {
            tokio::select! {
                _ = stopped.changed() => return,
                accepted = listener.accept() => match accepted {
                    Ok((socket, _)) => {
                        let routes = routes.clone();
                        tokio::spawn(async move {
                            let _ = handle(socket, routes).await;
                        });
                    }
                    // Rebind below, after this listener is dropped: while it is open it holds the port.
                    Err(_) => break,
                },
            }
        }
    }
}

fn new_token() -> String {
    let mut bytes = [0u8; 16];
    let filled = std::fs::File::open("/dev/urandom")
        .and_then(|mut f| std::io::Read::read_exact(&mut f, &mut bytes))
        .is_ok();
    if !filled {
        use std::hash::{BuildHasher, Hasher};
        for chunk in bytes.chunks_mut(8) {
            let mut h = std::collections::hash_map::RandomState::new().build_hasher();
            h.write_u128(
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map(|d| d.as_nanos())
                    .unwrap_or(0),
            );
            chunk.copy_from_slice(&h.finish().to_le_bytes()[..chunk.len()]);
        }
    }
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn encode_path(s: &str) -> String {
    let mut out = String::with_capacity(s.len() * 3);
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => out.push(b as char),
            _ => out.push_str(&format!("%{b:02X}")),
        }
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

async fn respond<W: AsyncWrite + Unpin>(
    socket: &mut W,
    status: u16,
    reason: &str,
    extra: &str,
    body: &[u8],
) -> std::io::Result<()> {
    let head = format!(
        "HTTP/1.1 {status} {reason}\r\n{extra}Content-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    socket.write_all(head.as_bytes()).await?;
    socket.write_all(body).await?;
    socket.flush().await
}

async fn handle(mut socket: TcpStream, routes: Routes) -> std::io::Result<()> {
    let Some(head) = read_head(&mut socket).await? else {
        return Ok(());
    };
    if head.method != "GET" && head.method != "HEAD" {
        return respond(&mut socket, 405, "Method Not Allowed", "", b"").await;
    }
    let path = head.path.split('?').next().unwrap_or_default();
    let mut parts = path.trim_start_matches('/').splitn(3, '/');
    let (Some("t"), Some(token)) = (parts.next(), parts.next()) else {
        return respond(&mut socket, 404, "Not Found", "", b"").await;
    };
    let source = routes.read().ok().and_then(|r| r.get(token).cloned());
    let Some(source) = source else {
        return respond(&mut socket, 403, "Forbidden", "", b"").await;
    };
    // A player that drops the connection (a seek, a reconnect, closing) ends the response at once, wherever it is:
    // waiting for the file, for a piece or for the player to read. Otherwise its reader lives on until the piece it
    // waits for arrives, holding one of the engine's reader slots (and rqbit's blocking permits) meanwhile.
    let (mut rd, mut wr) = socket.split();
    tokio::select! {
        served = serve(&mut wr, &head, source) => served,
        () = client_gone(&mut rd) => Ok(()),
    }
}

/// Resolves when the client closed its side (or the connection failed). Requests are `Connection: close`, so
/// nothing else comes after the head; anything that does is ignored.
async fn client_gone<R: AsyncRead + Unpin>(rd: &mut R) {
    let mut buf = [0u8; 1024];
    while let Ok(n) = rd.read(&mut buf).await {
        if n == 0 {
            return;
        }
    }
}

async fn serve<W: AsyncWrite + Unpin>(socket: &mut W, head: &Head, source: Arc<dyn Source>) -> std::io::Result<()> {
    let (len, kind) = match tokio::time::timeout(HEAD_TIMEOUT, source.head()).await {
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
    let head_text = format!("HTTP/1.1 {status} {reason}\r\n{extra}Connection: close\r\n\r\n");
    if head.method == "HEAD" || count == 0 {
        socket.write_all(head_text.as_bytes()).await?;
        return socket.flush().await;
    }
    let _counted = Counted::new();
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
        // The player closed the connection (a seek): dropping the reader moves the torrent's priority.
        if socket.write_all(&buf[..n]).await.is_err() {
            break;
        }
        left -= n as u64;
    }
    socket.flush().await
}

/// `bytes=a-b`, `bytes=a-` or `bytes=-n` against a body of `len` bytes → inclusive (start, end).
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

/// The content type players get for a torrent file, by its extension.
pub fn content_type(name: &str) -> &'static str {
    match name.rsplit('.').next().map(|e| e.to_ascii_lowercase()).as_deref() {
        Some("mp4" | "m4v") => "video/mp4",
        Some("webm") => "video/webm",
        Some("avi") => "video/x-msvideo",
        Some("mov") => "video/quicktime",
        Some("ts" | "m2ts") => "video/mp2t",
        _ => "video/x-matroska",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Memory(Vec<u8>);

    impl Source for Memory {
        fn head(&self) -> SourceFuture<(u64, String)> {
            let len = self.0.len() as u64;
            Box::pin(async move { Ok((len, "video/mp4".to_string())) })
        }

        fn read_from(&self, start: u64) -> SourceFuture<Box<dyn AsyncRead + Send + Unpin>> {
            let rest = self.0[start as usize..].to_vec();
            Box::pin(async move { Ok(Box::new(std::io::Cursor::new(rest)) as Box<dyn AsyncRead + Send + Unpin>) })
        }
    }

    async fn get(port: u16, path: &str, extra: &str, method: &str) -> (String, Vec<u8>) {
        let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        let req = format!("{method} {path} HTTP/1.1\r\nHost: 127.0.0.1\r\n{extra}\r\n");
        s.write_all(req.as_bytes()).await.unwrap();
        let mut all = vec![];
        s.read_to_end(&mut all).await.unwrap();
        let split = all.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
        (
            String::from_utf8_lossy(&all[..split]).into_owned(),
            all[split + 4..].to_vec(),
        )
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn reachable_until_stopped() {
        let server = Arc::new(Server::start().await.unwrap());
        let s = server.clone();
        assert!(tokio::task::spawn_blocking(move || s.reachable()).await.unwrap());
        server.stop();
        tokio::time::sleep(Duration::from_millis(100)).await;
        let s = server.clone();
        assert!(!tokio::task::spawn_blocking(move || s.reachable()).await.unwrap());
    }

    #[test]
    fn ranges() {
        assert_eq!(parse_range("bytes=0-1", 10), Some((0, 1)));
        assert_eq!(parse_range("bytes=4-", 10), Some((4, 9)));
        assert_eq!(parse_range("bytes=-3", 10), Some((7, 9)));
        assert_eq!(parse_range("bytes=5-100", 10), Some((5, 9)));
        assert_eq!(parse_range("bytes=10-", 10), None);
        assert_eq!(parse_range("bytes=3-2", 10), None);
        assert_eq!(parse_range("items=0-1", 10), None);
        assert_eq!(content_type("Show/S01E01.MP4"), "video/mp4");
        assert_eq!(content_type("x"), "video/x-matroska");
        assert_eq!(encode_path("Big Buck (2008).mkv"), "Big%20Buck%20%282008%29.mkv");
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn serves_ranges_only_to_known_tokens_on_loopback() {
        let server = Server::start().await.unwrap();
        let body: Vec<u8> = (0..1000u32).map(|i| (i % 251) as u8).collect();
        let token = server.register(Arc::new(Memory(body.clone())));
        let url = server.url(&token, "a b.mp4");
        assert!(url.starts_with(&format!("http://127.0.0.1:{}/t/{token}/a%20b.mp4", server.port())));
        let path = format!("/t/{token}/a%20b.mp4");

        let (head, got) = get(server.port(), &path, "Range: bytes=0-1\r\n", "GET").await;
        assert!(head.starts_with("HTTP/1.1 206"), "{head}");
        assert!(head.contains("Content-Range: bytes 0-1/1000"));
        assert!(head.contains("Accept-Ranges: bytes"));
        assert_eq!(got, body[..2]);

        let (head, got) = get(server.port(), &path, "Range: bytes=990-\r\n", "GET").await;
        assert!(head.contains("Content-Length: 10"), "{head}");
        assert_eq!(got, body[990..]);

        let (head, got) = get(server.port(), &path, "", "GET").await;
        assert!(head.starts_with("HTTP/1.1 200"));
        assert_eq!(got, body);

        let (head, got) = get(server.port(), &path, "", "HEAD").await;
        assert!(head.contains("Content-Length: 1000") && head.contains("Content-Type: video/mp4"));
        assert!(got.is_empty());

        let (head, _) = get(server.port(), &path, "Range: bytes=2000-\r\n", "GET").await;
        assert!(head.starts_with("HTTP/1.1 416"), "{head}");

        let (head, _) = get(server.port(), "/t/nope/a.mp4", "", "GET").await;
        assert!(head.starts_with("HTTP/1.1 403"));
        let (head, _) = get(server.port(), "/x", "", "GET").await;
        assert!(head.starts_with("HTTP/1.1 404"));

        server.unregister(&token);
        let (head, _) = get(server.port(), &path, "", "GET").await;
        assert!(head.starts_with("HTTP/1.1 403"), "closed streams are gone");
        server.stop();
    }

    /// A body whose data never comes (a piece no peer sends); its readers say when they are dropped.
    struct Starved(Arc<std::sync::atomic::AtomicUsize>);

    struct StarvedReader(Arc<std::sync::atomic::AtomicUsize>);

    impl AsyncRead for StarvedReader {
        fn poll_read(
            self: Pin<&mut Self>,
            _: &mut std::task::Context<'_>,
            _: &mut tokio::io::ReadBuf<'_>,
        ) -> std::task::Poll<std::io::Result<()>> {
            std::task::Poll::Pending
        }
    }

    impl Drop for StarvedReader {
        fn drop(&mut self) {
            self.0.fetch_sub(1, Ordering::SeqCst);
        }
    }

    impl Source for Starved {
        fn head(&self) -> SourceFuture<(u64, String)> {
            Box::pin(async { Ok((1_000_000, "video/mp4".to_string())) })
        }

        fn read_from(&self, _: u64) -> SourceFuture<Box<dyn AsyncRead + Send + Unpin>> {
            let live = self.0.clone();
            Box::pin(async move {
                live.fetch_add(1, Ordering::SeqCst);
                Ok(Box::new(StarvedReader(live)) as Box<dyn AsyncRead + Send + Unpin>)
            })
        }
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn a_dropped_connection_drops_its_reader_at_once() {
        let server = Server::start().await.unwrap();
        let live = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let token = server.register(Arc::new(Starved(live.clone())));
        let path = format!("/t/{token}/a.mp4");
        // Seeks the player gave up on, each waiting for a piece that never comes.
        for at in [0, 500_000, 900_000] {
            let mut s = TcpStream::connect(("127.0.0.1", server.port())).await.unwrap();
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
        server.stop();
    }

    #[test]
    fn tokens_are_random_hex() {
        let a = new_token();
        assert_eq!(a.len(), 32);
        assert!(a.chars().all(|c| c.is_ascii_hexdigit()));
        assert_ne!(a, new_token());
    }
}
