//! The loopback HTTP server ExoPlayer reads torrent files from: `GET`/`HEAD /t/<token>/<name>` with byte ranges.
//!
//! Bound to 127.0.0.1 on a free port, so only apps on this device can reach it; the random per-stream token keeps
//! them from guessing a path. One request per connection (`Connection: close`): a seek is a new request whose reader
//! starts at the new offset, and rqbit fetches the pieces there first.

use std::{collections::HashMap, future::Future, pin::Pin, sync::Arc};

use tokio::{
    io::{AsyncBufReadExt, AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, BufReader},
    net::{TcpListener, TcpStream},
    sync::Mutex,
};
use yorin_torrent::{engine::RESOLVE_TIMEOUT, TorrentStream};

/// Streams by token.
pub type Routes = Arc<Mutex<HashMap<String, Arc<dyn Source>>>>;

pub type SourceFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

/// What a route serves: a torrent stream (a stand-in in tests).
pub trait Source: Send + Sync {
    /// The file's length and name, once the torrent is resolved.
    fn ready(&self) -> SourceFuture<'_, Result<(u64, String), String>>;
    /// A reader from `start`; reading waits for the pieces there.
    fn reader(
        &self,
        start: u64,
    ) -> SourceFuture<'_, std::io::Result<Box<dyn AsyncRead + Send + Unpin>>>;
}

impl Source for TorrentStream {
    fn ready(&self) -> SourceFuture<'_, Result<(u64, String), String>> {
        Box::pin(async move {
            let ready = TorrentStream::ready(self, RESOLVE_TIMEOUT).await?;
            Ok((ready.len, ready.name().to_string()))
        })
    }

    fn reader(
        &self,
        start: u64,
    ) -> SourceFuture<'_, std::io::Result<Box<dyn AsyncRead + Send + Unpin>>> {
        Box::pin(TorrentStream::reader(self, start))
    }
}

/// A `Range: bytes=…` header against a file of `len` bytes → the inclusive `(start, end)`; `None` for no or an
/// unusable header (the whole file is sent), `Some(Err)` when it can't be satisfied.
pub fn parse_range(header: Option<&str>, len: u64) -> Option<Result<(u64, u64), ()>> {
    let spec = header?.trim().strip_prefix("bytes=")?;
    // Several ranges: only the first is served, as a single-part answer.
    let first = spec.split(',').next()?.trim();
    let (a, b) = first.split_once('-')?;
    let (a, b) = (a.trim(), b.trim());
    if len == 0 {
        return Some(Err(()));
    }
    let range = if a.is_empty() {
        let suffix: u64 = b.parse().ok()?;
        if suffix == 0 {
            return Some(Err(()));
        }
        (len.saturating_sub(suffix), len - 1)
    } else {
        let start: u64 = a.parse().ok()?;
        let end = if b.is_empty() {
            len - 1
        } else {
            b.parse::<u64>().ok()?.min(len - 1)
        };
        if start >= len || end < start {
            return Some(Err(()));
        }
        (start, end)
    };
    Some(Ok(range))
}

pub fn content_type(name: &str) -> &'static str {
    match name
        .rsplit('.')
        .next()
        .map(|e| e.to_ascii_lowercase())
        .as_deref()
    {
        Some("mp4" | "m4v") => "video/mp4",
        Some("webm") => "video/webm",
        Some("avi") => "video/x-msvideo",
        Some("mov") => "video/quicktime",
        Some("ts" | "m2ts") => "video/mp2t",
        _ => "video/x-matroska",
    }
}

/// Binds 127.0.0.1:0 and serves `routes` until the runtime ends. Returns the port.
pub async fn serve(routes: Routes) -> std::io::Result<u16> {
    let listener = TcpListener::bind(("127.0.0.1", 0)).await?;
    let port = listener.local_addr()?.port();
    tokio::spawn(async move {
        while let Ok((socket, _)) = listener.accept().await {
            let routes = routes.clone();
            tokio::spawn(async move {
                let _ = handle(socket, routes).await;
            });
        }
    });
    Ok(port)
}

async fn handle(socket: TcpStream, routes: Routes) -> std::io::Result<()> {
    let mut reader = BufReader::new(socket);
    let mut line = String::new();
    reader.read_line(&mut line).await?;
    let mut parts = line.split_whitespace();
    let method = parts.next().unwrap_or_default().to_string();
    let path = parts.next().unwrap_or_default().to_string();
    let mut range = None;
    loop {
        let mut header = String::new();
        if reader.read_line(&mut header).await? == 0 || header.trim().is_empty() {
            break;
        }
        if let Some((k, v)) = header.split_once(':') {
            if k.trim().eq_ignore_ascii_case("range") {
                range = Some(v.trim().to_string());
            }
        }
    }
    let mut socket = reader.into_inner();
    // A player that drops the connection (a seek, a reconnect, closing) ends the response at once, wherever it is:
    // waiting for the file, for a piece or for the player to read. Otherwise its reader lives on until the piece it
    // waits for arrives, holding one of the engine's reader slots meanwhile (as iOS `TorrentCore/src/server.rs`).
    let (mut rd, mut wr) = socket.split();
    tokio::select! {
        served = respond(&mut wr, &method, &path, range.as_deref(), &routes) => served,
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

async fn respond<W: AsyncWrite + Unpin>(
    socket: &mut W,
    method: &str,
    path: &str,
    range: Option<&str>,
    routes: &Routes,
) -> std::io::Result<()> {
    if method != "GET" && method != "HEAD" {
        return reply(socket, "405 Method Not Allowed", &[]).await;
    }
    let token = path
        .strip_prefix("/t/")
        .and_then(|rest| rest.split('/').next())
        .unwrap_or_default();
    let Some(stream) = routes.lock().await.get(token).cloned() else {
        return reply(socket, "404 Not Found", &[]).await;
    };
    let (len, name) = match stream.ready().await {
        Ok(r) => r,
        Err(_) => return reply(socket, "503 Service Unavailable", &[]).await,
    };
    let kind = content_type(&name);
    let (status, start, end) = match parse_range(range, len) {
        None => ("200 OK", 0, len.saturating_sub(1)),
        Some(Ok((s, e))) => ("206 Partial Content", s, e),
        Some(Err(())) => {
            let total = format!("bytes */{len}");
            return reply(
                socket,
                "416 Range Not Satisfiable",
                &[("Content-Range", &total)],
            )
            .await;
        }
    };
    let count = if len == 0 { 0 } else { end - start + 1 };
    let mut head = format!(
        "HTTP/1.1 {status}\r\nContent-Type: {kind}\r\nContent-Length: {count}\r\nAccept-Ranges: bytes\r\n\
         Connection: close\r\n"
    );
    if status.starts_with("206") {
        head.push_str(&format!("Content-Range: bytes {start}-{end}/{len}\r\n"));
    }
    head.push_str("\r\n");
    socket.write_all(head.as_bytes()).await?;
    if method == "HEAD" || count == 0 {
        return socket.flush().await;
    }
    let body = stream.reader(start).await?;
    tokio::io::copy(&mut body.take(count), socket).await?;
    socket.flush().await
}

async fn reply<W: AsyncWrite + Unpin>(
    socket: &mut W,
    status: &str,
    headers: &[(&str, &str)],
) -> std::io::Result<()> {
    let mut out = format!("HTTP/1.1 {status}\r\nContent-Length: 0\r\nConnection: close\r\n");
    for (k, v) in headers {
        out.push_str(&format!("{k}: {v}\r\n"));
    }
    out.push_str("\r\n");
    socket.write_all(out.as_bytes()).await?;
    socket.flush().await
}

#[cfg(test)]
mod tests {
    use std::{
        sync::atomic::{AtomicUsize, Ordering},
        task::{Context, Poll},
        time::Duration,
    };

    use tokio::io::ReadBuf;

    use super::*;

    #[test]
    fn ranges() {
        assert_eq!(parse_range(None, 100), None);
        assert_eq!(parse_range(Some("bytes=0-"), 100), Some(Ok((0, 99))));
        assert_eq!(parse_range(Some("bytes=10-19"), 100), Some(Ok((10, 19))));
        assert_eq!(parse_range(Some("bytes=90-500"), 100), Some(Ok((90, 99))));
        assert_eq!(parse_range(Some("bytes=-10"), 100), Some(Ok((90, 99))));
        assert_eq!(parse_range(Some("bytes=-500"), 100), Some(Ok((0, 99))));
        assert_eq!(parse_range(Some("bytes=0-1, 5-9"), 100), Some(Ok((0, 1))));
        assert_eq!(parse_range(Some("bytes=100-"), 100), Some(Err(())));
        assert_eq!(parse_range(Some("bytes=20-10"), 100), Some(Err(())));
        assert_eq!(parse_range(Some("bytes=-0"), 100), Some(Err(())));
        assert_eq!(parse_range(Some("items=0-1"), 100), None);
        assert_eq!(parse_range(Some("bytes=x-"), 100), None);
    }

    #[test]
    fn content_types() {
        assert_eq!(content_type("Sintel.MP4"), "video/mp4");
        assert_eq!(content_type("a.webm"), "video/webm");
        assert_eq!(content_type("noext"), "video/x-matroska");
    }

    /// A file whose data never comes (a piece no peer sends); its readers say when they are dropped.
    struct Starved(Arc<AtomicUsize>);

    struct StarvedReader(Arc<AtomicUsize>);

    impl AsyncRead for StarvedReader {
        fn poll_read(
            self: Pin<&mut Self>,
            _: &mut Context<'_>,
            _: &mut ReadBuf<'_>,
        ) -> Poll<std::io::Result<()>> {
            Poll::Pending
        }
    }

    impl Drop for StarvedReader {
        fn drop(&mut self) {
            self.0.fetch_sub(1, Ordering::SeqCst);
        }
    }

    impl Source for Starved {
        fn ready(&self) -> SourceFuture<'_, Result<(u64, String), String>> {
            Box::pin(async { Ok((1_000_000, "a.mp4".to_string())) })
        }

        fn reader(
            &self,
            _: u64,
        ) -> SourceFuture<'_, std::io::Result<Box<dyn AsyncRead + Send + Unpin>>> {
            let live = self.0.clone();
            Box::pin(async move {
                live.fetch_add(1, Ordering::SeqCst);
                Ok(Box::new(StarvedReader(live)) as Box<dyn AsyncRead + Send + Unpin>)
            })
        }
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn a_dropped_connection_drops_its_reader_at_once() {
        let routes: Routes = Arc::default();
        let live = Arc::new(AtomicUsize::new(0));
        routes
            .lock()
            .await
            .insert("tok".into(), Arc::new(Starved(live.clone())));
        let port = serve(routes).await.unwrap();
        // Seeks the player gave up on, each waiting for a piece that never comes.
        for at in [0, 500_000, 900_000] {
            let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            let req = format!(
                "GET /t/tok/a.mp4 HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes={at}-\r\n\r\n"
            );
            s.write_all(req.as_bytes()).await.unwrap();
            let mut head = vec![0u8; 512];
            let n = s.read(&mut head).await.unwrap();
            assert!(String::from_utf8_lossy(&head[..n]).starts_with("HTTP/1.1 206"));
            for _ in 0..100 {
                if live.load(Ordering::SeqCst) >= 1 {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
            assert!(live.load(Ordering::SeqCst) >= 1);
            drop(s);
        }
        for _ in 0..100 {
            if live.load(Ordering::SeqCst) == 0 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert_eq!(
            live.load(Ordering::SeqCst),
            0,
            "no reader outlives its connection"
        );
    }
}
