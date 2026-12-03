//! Live downloads against public test streams (ignored by default; network):
//! `cargo test -p yorin-downloads --test live -- --ignored --nocapture`.
//! Set `YORIN_LIVE_OUT` to keep the result somewhere (otherwise a temp folder, removed afterwards).

use std::{sync::Arc, time::Duration};

use yorin_downloads::{files, hls, Body, BoxFuture, Cancel, DlError, Fetch, Fetched};
use yorin_net::{Jar, Net, Request};

struct NetFetch(Arc<Net>);
struct NetBody(yorin_net::Streaming);

impl Body for NetBody {
    fn chunk(&mut self) -> BoxFuture<'_, Result<Option<bytes::Bytes>, DlError>> {
        Box::pin(async move { self.0.chunk().await.map_err(|e| DlError::Network(e.to_string())) })
    }
}

impl Fetch for NetFetch {
    fn open<'a>(
        &'a self,
        url: &'a str,
        headers: &'a [(String, String)],
        range: Option<(u64, Option<u64>)>,
    ) -> BoxFuture<'a, Result<Fetched, DlError>> {
        Box::pin(async move {
            let mut req = Request::get(url);
            req.headers = headers.to_vec();
            req.timeout = Some(Duration::from_secs(20));
            if let Some((s, e)) = range {
                req.headers.push((
                    "Range".into(),
                    e.map(|e| format!("bytes={s}-{e}")).unwrap_or(format!("bytes={s}-")),
                ));
            }
            let r = self.0.open(req).await.map_err(|e| DlError::Network(e.to_string()))?;
            Ok(Fetched {
                status: r.status,
                url: r.url.clone(),
                content_length: r.header("content-length").and_then(|v| v.parse().ok()),
                total: r
                    .header("content-range")
                    .and_then(|v| v.rsplit('/').next())
                    .and_then(|t| t.parse().ok()),
                content_type: r.header("content-type").map(str::to_string),
                body: Box::new(NetBody(r)),
            })
        })
    }
}

fn out_dir(name: &str) -> (std::path::PathBuf, bool) {
    match std::env::var("YORIN_LIVE_OUT") {
        Ok(d) => (std::path::PathBuf::from(d).join(name), true),
        Err(_) => (std::env::temp_dir().join(format!("yorin-live-{name}")), false),
    }
}

#[tokio::test]
#[ignore]
async fn big_buck_bunny_hls_downloads_and_resumes() {
    let fetch = NetFetch(Arc::new(Net::new(Arc::new(Jar::in_memory())).unwrap()));
    let url = "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8";
    let plan = hls::plan(&fetch, url, &[], Some(360)).await.expect("plan");
    println!(
        "variant {:?}p, {} files, {:.0} s, skipped {:?}",
        plan.height,
        plan.files.len(),
        plan.duration_s,
        plan.skipped
    );
    let (dir, keep) = out_dir("bbb");
    let _ = std::fs::remove_dir_all(&dir);
    hls::write_playlists(&dir, &plan).await.unwrap();
    // First run: stop after a few files (the "kill"), then a second run resumes.
    let cancel = Cancel::new();
    let stopper = cancel.clone();
    let first = files::download_all(&fetch, &dir, &plan.files, &[], 4, &cancel, &move |p| {
        if p.files_done >= 10 {
            stopper.cancel();
        }
    })
    .await;
    assert_eq!(first.unwrap_err(), DlError::Cancelled);
    let saved = plan.files.iter().filter(|f| dir.join(&f.path).is_file()).count();
    println!("after the stop: {saved} files on disk");
    assert!(saved >= 10 && saved < plan.files.len());
    let started = std::time::Instant::now();
    let done = files::download_all(&fetch, &dir, &plan.files, &[], 4, &Cancel::new(), &|_| {})
        .await
        .expect("resume");
    println!(
        "resumed: {} files, {:.1} MB in {:.1} s",
        done.files_done,
        done.bytes as f64 / 1e6,
        started.elapsed().as_secs_f64()
    );
    assert!(plan.files.iter().all(|f| dir.join(&f.path).is_file()));
    // Every segment is MPEG-TS (sync byte 0x47 every 188 bytes).
    let first_seg = plan.files.iter().find(|f| f.path.ends_with(".ts")).unwrap();
    let bytes = std::fs::read(dir.join(&first_seg.path)).unwrap();
    assert_eq!(bytes[0], 0x47);
    assert_eq!(bytes[188], 0x47);
    if !keep {
        let _ = std::fs::remove_dir_all(&dir);
    } else {
        println!("kept in {}", dir.display());
    }
}

#[tokio::test]
#[ignore]
async fn cc_licensed_mp4_downloads_with_resume() {
    let fetch = NetFetch(Arc::new(Net::new(Arc::new(Jar::in_memory())).unwrap()));
    // MDN's CC0 sample video (about 1 MB).
    let url = "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4";
    let (dir, keep) = out_dir("mp4");
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    let dest = dir.join("video.mp4");
    let cancel = Cancel::new();
    let stopper = cancel.clone();
    let first = files::download_file(&fetch, url, &[], &dest, &cancel, &move |done, _| {
        if done > 200_000 {
            stopper.cancel();
        }
    })
    .await;
    assert_eq!(first.unwrap_err(), DlError::Cancelled);
    let size = files::download_file(&fetch, url, &[], &dest, &Cancel::new(), &|_, _| {})
        .await
        .expect("resume");
    let bytes = std::fs::read(&dest).unwrap();
    assert_eq!(bytes.len() as u64, size);
    assert_eq!(&bytes[4..8], b"ftyp");
    println!("mp4: {size} bytes");
    if !keep {
        let _ = std::fs::remove_dir_all(&dir);
    }
}
