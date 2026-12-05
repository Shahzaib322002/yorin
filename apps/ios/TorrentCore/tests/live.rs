//! Live check of the whole path the iOS players use: a legal torrent (Sintel, Blender Foundation, CC BY 3.0) opened
//! through the service, read over the loopback HTTP server with ranges (the start, then a seek), closed, and the cache
//! left empty.
//!
//! `cargo test --test live -- --ignored --nocapture` (`YORIN_TORRENT_LIVE_HASH=<info hash>` tries another legal
//! torrent).

use std::time::{Duration, Instant};

use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::TcpStream,
};
use yorin_torrent_core::service::service;

const SINTEL: &str = "08ada5a7a6183aae1e09d831df6748d566095a10";

/// GET `url` with `Range: bytes=<range>`; the response head and up to `max` body bytes.
fn get(url: &str, range: &str, max: usize) -> (String, Vec<u8>) {
    let rest = url.strip_prefix("http://127.0.0.1:").unwrap();
    let (port, path) = rest.split_once('/').unwrap();
    let port: u16 = port.parse().unwrap();
    let path = format!("/{path}");
    let range = range.to_string();
    tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap()
        .block_on(async move {
            let mut s = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
            let req = format!("GET {path} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes={range}\r\n\r\n");
            s.write_all(req.as_bytes()).await.unwrap();
            let mut all = vec![];
            let mut buf = vec![0u8; 64 * 1024];
            loop {
                let n = s.read(&mut buf).await.unwrap();
                if n == 0 {
                    break;
                }
                all.extend_from_slice(&buf[..n]);
                if let Some(split) = all.windows(4).position(|w| w == b"\r\n\r\n") {
                    if all.len() - split - 4 >= max {
                        break;
                    }
                }
            }
            let split = all.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
            let body = all[split + 4..].iter().take(max).copied().collect();
            (String::from_utf8_lossy(&all[..split]).into_owned(), body)
        })
}

#[test]
#[ignore = "network: joins a public swarm"]
fn streams_over_loopback_with_ranges_and_cleans_up() {
    let hash = std::env::var("YORIN_TORRENT_LIVE_HASH").unwrap_or_else(|_| SINTEL.into());
    let dir = std::env::temp_dir().join(format!("yorin-ios-torrent-live-{}", std::process::id()));
    std::fs::create_dir_all(dir.join("leftover")).unwrap();
    std::fs::write(dir.join("leftover/x.mkv"), b"old").unwrap();
    service().init(dir.clone());
    assert!(!dir.join("leftover").exists(), "launch empties the cache");

    let spec = yorin_torrent_core::spec(&hash, -1, "", None, 0, 0, Some("Sintel".into())).unwrap();
    let started = Instant::now();
    let (id, url) = service().open(spec, "stream").expect("open");
    println!("url {url}");

    let (head, body) = get(&url, "0-1048575", 1024 * 1024);
    println!("first MB after {:?}: {head}", started.elapsed());
    assert!(head.starts_with("HTTP/1.1 206"), "{head}");
    assert_eq!(body.len(), 1024 * 1024);
    let len: u64 = head
        .lines()
        .find_map(|l| l.strip_prefix("Content-Range: bytes 0-1048575/"))
        .and_then(|v| v.trim().parse().ok())
        .expect("length");
    let mid = len / 2;
    let (head, body) = get(&url, &format!("{mid}-"), 256 * 1024);
    println!("256 KB at {mid} after {:?}: {head}", started.elapsed());
    assert!(head.starts_with("HTTP/1.1 206"));
    assert!(body.iter().any(|b| *b != 0));

    let status = service().status(id).expect("status");
    println!("status {status:?}");
    assert_eq!(status.uploaded, 0, "upload is off by default");

    service().close(id);
    assert!(service().status(id).is_none());
    let (head, _) = get(&url, "0-1", 2);
    assert!(head.starts_with("HTTP/1.1 403"), "a closed stream is gone: {head}");
    std::thread::sleep(Duration::from_millis(500));
    assert_eq!(service().cache_bytes(), 0, "data deleted on close");
    service().stop();
    let _ = std::fs::remove_dir_all(&dir);
}

/// A GET with a range on a fresh connection: the response head, and the connection to read the body from.
async fn request(url: &str, range: &str) -> std::io::Result<(String, TcpStream, Vec<u8>)> {
    let rest = url.strip_prefix("http://127.0.0.1:").unwrap();
    let (port, path) = rest.split_once('/').unwrap();
    let mut s = TcpStream::connect(("127.0.0.1", port.parse::<u16>().unwrap())).await?;
    let req = format!("GET /{path} HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes={range}\r\nConnection: close\r\n\r\n");
    s.write_all(req.as_bytes()).await?;
    let mut all = vec![];
    let mut buf = vec![0u8; 16 * 1024];
    loop {
        let n = s.read(&mut buf).await?;
        if n == 0 {
            return Err(std::io::Error::other("closed before the head"));
        }
        all.extend_from_slice(&buf[..n]);
        if let Some(split) = all.windows(4).position(|w| w == b"\r\n\r\n") {
            let head = String::from_utf8_lossy(&all[..split]).into_owned();
            return Ok((head, s, all[split + 4..].to_vec()));
        }
    }
}

/// `want` body bytes from `range`, or an error (timeout, short body).
async fn fetch(url: &str, range: &str, want: usize, limit: Duration) -> Result<Vec<u8>, String> {
    let run = async {
        let (head, mut s, mut body) = request(url, range).await.map_err(|e| e.to_string())?;
        if !head.starts_with("HTTP/1.1 206") {
            return Err(head);
        }
        let mut buf = vec![0u8; 64 * 1024];
        while body.len() < want {
            let n = s.read(&mut buf).await.map_err(|e| e.to_string())?;
            if n == 0 {
                return Err(format!("the body ended after {} bytes", body.len()));
            }
            body.extend_from_slice(&buf[..n]);
        }
        body.truncate(want);
        Ok(body)
    };
    tokio::time::timeout(limit, run)
        .await
        .unwrap_or_else(|_| Err(format!("no {want} bytes at {range} in {limit:?}")))
}

fn length_of(head: &str) -> u64 {
    head.lines()
        .find_map(|l| l.strip_prefix("Content-Range: bytes "))
        .and_then(|v| v.rsplit('/').next())
        .and_then(|v| v.trim().parse().ok())
        .expect("length")
}

/// Seeks the player gave up on (mpv opens a new connection per seek and drops the old one) must not hold the engine:
/// rqbit's file readers each hold one of the session's blocking permits, which piece writes need too. Eight
/// abandoned readers waiting for pieces stopped every download for good (the stream ended, and nothing played again
/// until the app restarted).
#[test]
#[ignore = "network: joins a public swarm"]
fn abandoned_seeks_dont_stall_the_engine() {
    let dir = std::env::temp_dir().join(format!("yorin-ios-torrent-seeks-{}", std::process::id()));
    service().init(dir.clone());
    let spec = yorin_torrent_core::spec(SINTEL, -1, "", None, 0, 0, Some("Sintel".into())).unwrap();
    let (id, url) = service().open(spec, "stream").expect("open");
    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .unwrap();
    let outcome = rt.block_on(async {
        let started = Instant::now();
        let (head, _, _) = request(&url, "0-0").await.map_err(|e| e.to_string())?;
        let len = length_of(&head);
        println!("resolved, {len} bytes, after {:?}", started.elapsed());
        // Twelve seeks in a row, each dropped a moment later, all far from anything downloaded yet.
        for k in 0..12u64 {
            let at = len / 16 * (k + 3);
            if let Ok((_, s, _)) = request(&url, &format!("{at}-")).await {
                tokio::time::sleep(Duration::from_millis(150)).await;
                drop(s);
            }
        }
        tokio::time::sleep(Duration::from_secs(2)).await;
        println!(
            "after the seeks: {} readers held",
            yorin_torrent_core::server::readers()
        );
        // The player's last seek, and playback from the start: both have to get data.
        let tail = fetch(
            &url,
            &format!("{}-", len / 16 * 14),
            2 * 1024 * 1024,
            Duration::from_secs(90),
        )
        .await?;
        println!("2 MB at the last seek after {:?}", started.elapsed());
        let start = fetch(&url, "0-", 4 * 1024 * 1024, Duration::from_secs(90)).await?;
        println!("4 MB from the start after {:?}", started.elapsed());
        assert!(tail.iter().any(|b| *b != 0) && start.iter().any(|b| *b != 0));
        Ok::<_, String>(())
    });
    let status = service().status(id);
    service().stop();
    let _ = std::fs::remove_dir_all(&dir);
    if let Err(e) = outcome {
        panic!("{e} (status {status:?})");
    }
}

/// Players that hold a connection open without reading (mpv with a full cache, a paused AVPlayer) each keep a reader.
/// rqbit gives every file reader one of the session's eight blocking permits, which piece writes need too: eight such
/// connections stopped every download (and every new stream) until the app restarted.
#[test]
#[ignore = "network: joins a public swarm"]
fn idle_connections_dont_starve_the_engine() {
    let dir = std::env::temp_dir().join(format!("yorin-ios-torrent-idle-{}", std::process::id()));
    service().init(dir.clone());
    let spec = yorin_torrent_core::spec(SINTEL, -1, "", None, 0, 0, Some("Sintel".into())).unwrap();
    let (id, url) = service().open(spec, "stream").expect("open");
    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .unwrap();
    let outcome = rt.block_on(async {
        let started = Instant::now();
        let (head, _, _) = request(&url, "0-0").await.map_err(|e| e.to_string())?;
        let len = length_of(&head);
        let mut held = vec![];
        for k in 0..10u64 {
            let at = len / 16 * (k + 1);
            let opened = tokio::time::timeout(Duration::from_secs(30), request(&url, &format!("{at}-"))).await;
            match opened {
                Ok(Ok(held_open)) => held.push(held_open),
                Ok(Err(e)) => return Err(e.to_string()),
                Err(_) => return Err(format!("connection {k} got no response in 30 s ({} open)", held.len())),
            }
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
        println!(
            "{} readers held after {:?}",
            yorin_torrent_core::server::readers(),
            started.elapsed()
        );
        let tail = fetch(
            &url,
            &format!("{}-", len / 16 * 15),
            2 * 1024 * 1024,
            Duration::from_secs(60),
        )
        .await;
        println!(
            "2 MB near the end: {:?} after {:?}",
            tail.as_ref().map(|b| b.len()),
            started.elapsed()
        );
        drop(held);
        tail.map(|_| ())
    });
    let status = service().status(id);
    service().stop();
    let _ = std::fs::remove_dir_all(&dir);
    if let Err(e) = outcome {
        panic!("{e} (status {status:?})");
    }
}

const BIG_BUCK_BUNNY: &str = "dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c";

/// Three minutes of playback the way the app does it: a player reading at a steady pace over one connection (holding
/// it without reading in between, like mpv with a full cache), seeks that drop the connection, a second torrent
/// opened and closed meanwhile (a source switch: the server's reachability check and an engine close), and closes of
/// ids that aren't open. The stream never ends early, and after it is closed the same torrent plays again.
#[test]
#[ignore = "network: joins a public swarm"]
fn plays_for_minutes_alongside_what_the_app_does() {
    let secs: u64 = std::env::var("YORIN_TORRENT_LIVE_SECS")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(190);
    let dir = std::env::temp_dir().join(format!("yorin-ios-torrent-minutes-{}", std::process::id()));
    service().init(dir.clone());
    let spec = || yorin_torrent_core::spec(SINTEL, -1, "", None, 0, 0, Some("Sintel".into())).unwrap();
    let (id, url) = service().open(spec(), "Sintel.mp4").expect("open");
    let rt = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .unwrap();
    let outcome = rt.block_on(async {
        let started = Instant::now();
        let (head, _, _) = request(&url, "0-0").await.map_err(|e| e.to_string())?;
        let len = length_of(&head);
        // 256 KB every half second (4 Mbit/s), from `pos`, on one connection until the next seek.
        let mut pos = 0u64;
        let mut seeks = [len / 3, len / 10, len * 2 / 3].into_iter();
        let mut next_seek = Duration::from_secs(40);
        let mut other: Option<(u64, Instant)> = None;
        let mut read_total = 0u64;
        while started.elapsed() < Duration::from_secs(secs) && pos < len {
            let (head, mut s, mut pending) =
                tokio::time::timeout(Duration::from_secs(60), request(&url, &format!("{pos}-")))
                    .await
                    .map_err(|_| format!("no response at {pos}"))?
                    .map_err(|e| e.to_string())?;
            if !head.starts_with("HTTP/1.1 206") {
                return Err(format!("at {pos} after {:?}: {head}", started.elapsed()));
            }
            let mut buf = vec![0u8; 256 * 1024];
            loop {
                let mut chunk = std::mem::take(&mut pending);
                while chunk.len() < 256 * 1024 && pos + (chunk.len() as u64) < len {
                    let n = tokio::time::timeout(Duration::from_secs(60), s.read(&mut buf))
                        .await
                        .map_err(|_| format!("stalled at {pos} after {:?}", started.elapsed()))?
                        .map_err(|e| e.to_string())?;
                    if n == 0 {
                        return Err(format!(
                            "the body ended early at {} of {len} after {:?}",
                            pos + chunk.len() as u64,
                            started.elapsed()
                        ));
                    }
                    chunk.extend_from_slice(&buf[..n]);
                }
                pos += chunk.len() as u64;
                read_total += chunk.len() as u64;
                if pos >= len || started.elapsed() >= Duration::from_secs(secs) {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(500)).await;
                // What the app does around a playing stream.
                let t = started.elapsed();
                service().close(9_999_999);
                if other.is_none() && t > Duration::from_secs(20) && t < Duration::from_secs(30) {
                    let bbb = yorin_torrent_core::spec(BIG_BUCK_BUNNY, -1, "", None, 0, 0, None).unwrap();
                    let opened = tokio::task::spawn_blocking(move || service().open(bbb, "bbb.mp4"))
                        .await
                        .unwrap()?;
                    println!(
                        "second torrent opened after {t:?} (same server: {})",
                        opened.1.split("/t/").next() == url.split("/t/").next()
                    );
                    other = Some((opened.0, Instant::now()));
                }
                if let Some((other_id, at)) = other.filter(|(_, at)| at.elapsed() > Duration::from_secs(15)) {
                    tokio::task::spawn_blocking(move || service().close(other_id))
                        .await
                        .unwrap();
                    println!(
                        "second torrent closed after {:?} (opened {:?} before)",
                        started.elapsed(),
                        at.elapsed()
                    );
                    other = Some((u64::MAX, Instant::now() + Duration::from_secs(10_000)));
                }
                if t >= next_seek {
                    if let Some(to) = seeks.next() {
                        println!(
                            "seek {pos} → {to} after {t:?}; {} readers",
                            yorin_torrent_core::server::readers()
                        );
                        pos = to;
                        next_seek = t + Duration::from_secs(40);
                        break;
                    }
                }
            }
        }
        println!(
            "read {} MB over {:?}; {} readers; status {:?}",
            read_total / 1_000_000,
            started.elapsed(),
            yorin_torrent_core::server::readers(),
            service().status(id)
        );
        // Closed, then played again (the player's Try again): the same torrent opens and plays.
        tokio::task::spawn_blocking(move || service().close(id)).await.unwrap();
        let (again, url) = tokio::task::spawn_blocking(move || service().open(spec(), "Sintel.mp4"))
            .await
            .unwrap()?;
        let body = fetch(&url, "0-", 2 * 1024 * 1024, Duration::from_secs(90)).await?;
        println!(
            "played again after a close ({} bytes) after {:?}",
            body.len(),
            started.elapsed()
        );
        tokio::task::spawn_blocking(move || service().close(again))
            .await
            .unwrap();
        Ok::<_, String>(())
    });
    service().stop();
    let _ = std::fs::remove_dir_all(&dir);
    if let Err(e) = outcome {
        panic!("{e}");
    }
}
