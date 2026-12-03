//! Live check against a legal torrent: Sintel (Blender Foundation, CC BY 3.0), the WebTorrent free-torrents set.
//!
//! `cargo test -p yorin-torrent --test live -- --ignored --nocapture`
//! (`YORIN_TORRENT_LIVE_HASH=<info hash>` tries another legal torrent; `YORIN_TORRENT_LIVE_SECS` the time limit.)

use std::time::{Duration, Instant};

use tokio::io::AsyncReadExt;
use yorin_torrent::{Engine, EngineConfig, TorrentSpec};

const SINTEL: &str = "08ada5a7a6183aae1e09d831df6748d566095a10";

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
#[ignore = "network: joins a public swarm"]
async fn streams_the_first_megabytes_and_a_seek() {
    let hash = std::env::var("YORIN_TORRENT_LIVE_HASH").unwrap_or_else(|_| SINTEL.into());
    let secs: u64 = std::env::var("YORIN_TORRENT_LIVE_SECS")
        .ok()
        .and_then(|s| s.parse().ok())
        .unwrap_or(150);
    let deadline = Duration::from_secs(secs);
    let dir = std::env::temp_dir().join(format!("yorin-torrent-live-{}", std::process::id()));
    let engine = Engine::start(EngineConfig::new(dir.clone())).await.expect("session");
    let mut spec = TorrentSpec::new(&hash, None, &[]).unwrap();
    spec.name = Some("Sintel".into());
    let started = Instant::now();
    let stream = engine.open(spec);

    let run = async {
        let ready = stream.ready(deadline).await?;
        println!(
            "resolved {} ({} bytes) after {:?}",
            ready.path,
            ready.len,
            started.elapsed()
        );
        assert!(yorin_torrent::select::is_video(&ready.path), "picked {}", ready.path);
        // The first 2 MB.
        let mut reader = stream.reader(0).await.map_err(|e| e.to_string())?;
        let mut head = vec![0u8; 2 * 1024 * 1024];
        reader.read_exact(&mut head).await.map_err(|e| e.to_string())?;
        println!("first 2 MB after {:?}: {:?}", started.elapsed(), stream.status());
        // A seek to the middle: 512 KB from there.
        let mid = ready.len / 2;
        let mut reader = stream.reader(mid).await.map_err(|e| e.to_string())?;
        let mut part = vec![0u8; 512 * 1024];
        reader.read_exact(&mut part).await.map_err(|e| e.to_string())?;
        println!("512 KB at {mid} after {:?}: {:?}", started.elapsed(), stream.status());
        assert!(part.iter().any(|b| *b != 0));
        Ok::<_, String>(())
    };
    let outcome = tokio::time::timeout(deadline, run).await;
    let status = stream.status();
    engine.close(stream.id, false).await;
    engine.shutdown().await;
    let left = yorin_torrent::cache::entries(&dir);
    let _ = std::fs::remove_dir_all(&dir);
    match outcome {
        Ok(Ok(())) => {
            assert!(left.is_empty(), "data left after close: {left:?}");
            assert_eq!(status.uploaded, 0, "nothing is uploaded with upload off");
        }
        Ok(Err(e)) => panic!("stream failed: {e} (status {status:?})"),
        Err(_) => panic!("timed out after {secs} s (status {status:?}); the swarm may be thin right now"),
    }
}
