//! Resumable single files and the parallel runner for a list of files (HLS segments, keys, subtitles).
//!
//! Every file is written to `<name>.part` and renamed when complete, so after a kill the finished files are kept
//! and a single big file continues from the `.part` length with `Range: bytes=<len>-`.

use std::{
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU32, AtomicU64, Ordering},
        Mutex,
    },
    time::Duration,
};

use futures_util::{stream, StreamExt};
use serde::{Deserialize, Serialize};
use tokio::io::AsyncWriteExt;

use crate::{Cancel, DlError, Fetch, Progress};

/// Attempts per file before the item fails (iOS: three retries of a transient failure).
pub const ATTEMPTS: u32 = 4;

fn part_path(dest: &Path) -> PathBuf {
    let mut name = dest.file_name().map(|n| n.to_os_string()).unwrap_or_default();
    name.push(".part");
    dest.with_file_name(name)
}

async fn backoff(attempt: u32, cancel: &Cancel) -> Result<(), DlError> {
    let wait = Duration::from_millis(500 * (1 << attempt.min(4)));
    let mut left = wait;
    while !left.is_zero() {
        cancel.check()?;
        let step = left.min(Duration::from_millis(100));
        tokio::time::sleep(step).await;
        left -= step;
    }
    cancel.check()
}

/// Downloads `url` to `dest`, continuing a `.part` file from an earlier run. Returns the file's size.
/// `on_bytes(done, total)` is called as data arrives.
pub async fn download_file(
    fetch: &dyn Fetch,
    url: &str,
    headers: &[(String, String)],
    dest: &Path,
    cancel: &Cancel,
    on_bytes: &(dyn Fn(u64, Option<u64>) + Send + Sync),
) -> Result<u64, DlError> {
    if let Ok(meta) = tokio::fs::metadata(dest).await {
        return Ok(meta.len());
    }
    if let Some(dir) = dest.parent() {
        tokio::fs::create_dir_all(dir).await?;
    }
    let part = part_path(dest);
    let mut attempt = 0;
    loop {
        cancel.check()?;
        match download_once(fetch, url, headers, &part, cancel, on_bytes).await {
            Ok(()) => break,
            Err(e) if e.is_transient() && attempt + 1 < ATTEMPTS => {
                attempt += 1;
                backoff(attempt, cancel).await?;
            }
            Err(e) => return Err(e),
        }
    }
    tokio::fs::rename(&part, dest).await?;
    Ok(tokio::fs::metadata(dest).await?.len())
}

async fn download_once(
    fetch: &dyn Fetch,
    url: &str,
    headers: &[(String, String)],
    part: &Path,
    cancel: &Cancel,
    on_bytes: &(dyn Fn(u64, Option<u64>) + Send + Sync),
) -> Result<(), DlError> {
    let have = tokio::fs::metadata(part).await.map(|m| m.len()).unwrap_or(0);
    let mut r = fetch.open(url, headers, (have > 0).then_some((have, None))).await?;
    let (mut file, mut done, total) = match r.status {
        206 => {
            let file = tokio::fs::OpenOptions::new().append(true).open(part).await?;
            let total = r.total.or(r.content_length.map(|l| l + have));
            (file, have, total)
        }
        200..=299 => (tokio::fs::File::create(part).await?, 0, r.content_length),
        // Asked past the end: the part file already holds everything.
        416 if have > 0 => return Ok(()),
        s => return Err(DlError::Status(s)),
    };
    on_bytes(done, total);
    while let Some(chunk) = r.body.chunk().await? {
        cancel.check()?;
        file.write_all(&chunk).await?;
        done += chunk.len() as u64;
        on_bytes(done, total);
    }
    file.flush().await?;
    if let Some(t) = total {
        if done < t {
            return Err(DlError::Network(format!(
                "The connection closed after {done} of {t} bytes"
            )));
        }
    }
    Ok(())
}

/// One file of a plan: `path` is relative to the item folder, `range` an inclusive byte range of the URL.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PlanFile {
    pub url: String,
    pub path: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub range: Option<(u64, u64)>,
    /// Optional files (a subtitle, a rendition) never fail the item.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub optional: bool,
}

/// Downloads every file of `files` into `dir` (skipping the ones already there), `parallel` at a time, retrying
/// transient failures. Progress counts files; the byte total is an estimate from the finished files.
pub async fn download_all(
    fetch: &dyn Fetch,
    dir: &Path,
    files: &[PlanFile],
    headers: &[(String, String)],
    parallel: usize,
    cancel: &Cancel,
    on_progress: &(dyn Fn(Progress) + Send + Sync),
) -> Result<Progress, DlError> {
    let total = files.len() as u32;
    let done = AtomicU32::new(0);
    let bytes = AtomicU64::new(0);
    let skipped: Mutex<Vec<String>> = Mutex::new(vec![]);
    let report = |done: u32, bytes: u64| {
        let estimate = (done > 0).then(|| bytes / done as u64 * total as u64);
        on_progress(Progress {
            bytes,
            total: estimate,
            files_done: done,
            files_total: total,
        });
    };
    // Indices, not references: a closure over `&PlanFile` makes the future not `Send` for every lifetime.
    let results: Vec<Result<(), DlError>> = stream::iter(0..files.len())
        .map(|i| {
            let f = &files[i];
            let (done, bytes, skipped) = (&done, &bytes, &skipped);
            async move {
                cancel.check()?;
                let dest = dir.join(&f.path);
                let size = match tokio::fs::metadata(&dest).await {
                    Ok(m) => m.len(),
                    Err(_) => match fetch_one(fetch, f, headers, &dest, cancel).await {
                        Ok(n) => n,
                        Err(e) if f.optional && e != DlError::Cancelled => {
                            skipped.lock().unwrap_or_else(|p| p.into_inner()).push(f.path.clone());
                            0
                        }
                        Err(e) => return Err(e),
                    },
                };
                let b = bytes.fetch_add(size, Ordering::SeqCst) + size;
                let d = done.fetch_add(1, Ordering::SeqCst) + 1;
                report(d, b);
                Ok(())
            }
        })
        .buffer_unordered(parallel.max(1))
        .collect()
        .await;
    // The first real error wins over the cancellations it caused.
    if let Some(e) = results
        .iter()
        .filter_map(|r| r.as_ref().err())
        .find(|e| **e != DlError::Cancelled)
        .or_else(|| results.iter().filter_map(|r| r.as_ref().err()).next())
    {
        return Err(e.clone());
    }
    let b = bytes.load(Ordering::SeqCst);
    Ok(Progress {
        bytes: b,
        total: Some(b),
        files_done: total,
        files_total: total,
    })
}

async fn fetch_one(
    fetch: &dyn Fetch,
    f: &PlanFile,
    headers: &[(String, String)],
    dest: &Path,
    cancel: &Cancel,
) -> Result<u64, DlError> {
    match f.range {
        None => download_file(fetch, &f.url, headers, dest, cancel, &|_, _| {}).await,
        Some((start, end)) => {
            let mut attempt = 0;
            loop {
                cancel.check()?;
                match fetch_range(fetch, &f.url, headers, start, end, dest).await {
                    Ok(n) => return Ok(n),
                    Err(e) if e.is_transient() && attempt + 1 < ATTEMPTS => {
                        attempt += 1;
                        backoff(attempt, cancel).await?;
                    }
                    Err(e) => return Err(e),
                }
            }
        }
    }
}

/// A byte range of a file saved as its own file (byte-range HLS segments become ordinary segments).
async fn fetch_range(
    fetch: &dyn Fetch,
    url: &str,
    headers: &[(String, String)],
    start: u64,
    end: u64,
    dest: &Path,
) -> Result<u64, DlError> {
    let r = fetch.open(url, headers, Some((start, Some(end)))).await?;
    let status = r.status;
    let body = r.bytes(512 * 1024 * 1024).await?;
    let want = (end - start + 1) as usize;
    let slice = match status {
        206 => body,
        // A server that ignores Range sends the whole file.
        200 if body.len() > end as usize => body[start as usize..=end as usize].to_vec(),
        s => return Err(DlError::Status(s)),
    };
    if slice.len() != want {
        return Err(DlError::Network(format!("Expected {want} bytes, got {}", slice.len())));
    }
    if let Some(dir) = dest.parent() {
        tokio::fs::create_dir_all(dir).await?;
    }
    let part = part_path(dest);
    tokio::fs::write(&part, &slice).await?;
    tokio::fs::rename(&part, dest).await?;
    Ok(slice.len() as u64)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fetch::mock::MockFetch;

    fn temp(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "yorin-dl-{name}-{}",
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[tokio::test]
    async fn single_file_resumes_from_part() {
        let body: Vec<u8> = (0..=255u8).cycle().take(10_000).collect();
        let fetch = MockFetch::with(&[("https://cdn.example/movie.mp4", &body)]);
        let dir = temp("resume");
        let dest = dir.join("video.mp4");
        // A previous run stopped after 4000 bytes.
        std::fs::write(part_path(&dest), &body[..4000]).unwrap();
        let n = download_file(
            &fetch,
            "https://cdn.example/movie.mp4",
            &[],
            &dest,
            &Cancel::new(),
            &|_, _| {},
        )
        .await
        .unwrap();
        assert_eq!(n, 10_000);
        assert_eq!(std::fs::read(&dest).unwrap(), body);
        assert_eq!(fetch.log.lock().unwrap()[0].1, Some((4000, None)));
        assert!(!part_path(&dest).exists());
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn transient_failures_are_retried_and_others_fail() {
        let fetch = MockFetch::with(&[("https://cdn.example/a", b"abc"), ("https://cdn.example/b", b"x")]);
        fetch.fail("https://cdn.example/a", &[503, 0]);
        fetch.fail("https://cdn.example/b", &[403]);
        let dir = temp("retry");
        let ok = download_file(
            &fetch,
            "https://cdn.example/a",
            &[],
            &dir.join("a"),
            &Cancel::new(),
            &|_, _| {},
        )
        .await;
        assert_eq!(ok.unwrap(), 3);
        assert_eq!(fetch.requests("https://cdn.example/a"), 3);
        let err = download_file(
            &fetch,
            "https://cdn.example/b",
            &[],
            &dir.join("b"),
            &Cancel::new(),
            &|_, _| {},
        )
        .await;
        assert_eq!(err.unwrap_err(), DlError::Status(403));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn file_lists_skip_finished_files_and_optional_failures() {
        let fetch = MockFetch::with(&[
            ("https://cdn.example/0.ts", b"zero"),
            ("https://cdn.example/1.ts", b"one"),
            ("https://cdn.example/all.bin", b"0123456789"),
        ]);
        let dir = temp("list");
        std::fs::create_dir_all(dir.join("v")).unwrap();
        std::fs::write(dir.join("v/0.ts"), b"zero").unwrap();
        let files = vec![
            PlanFile {
                url: "https://cdn.example/0.ts".into(),
                path: "v/0.ts".into(),
                range: None,
                optional: false,
            },
            PlanFile {
                url: "https://cdn.example/1.ts".into(),
                path: "v/1.ts".into(),
                range: None,
                optional: false,
            },
            PlanFile {
                url: "https://cdn.example/all.bin".into(),
                path: "v/2.ts".into(),
                range: Some((2, 5)),
                optional: false,
            },
            PlanFile {
                url: "https://cdn.example/missing.vtt".into(),
                path: "subs/0.vtt".into(),
                range: None,
                optional: true,
            },
        ];
        let seen = Mutex::new(vec![]);
        let p = download_all(
            &fetch,
            &dir,
            &files,
            &[("Referer".into(), "https://site.example/".into())],
            2,
            &Cancel::new(),
            &|p| seen.lock().unwrap().push(p.files_done),
        )
        .await
        .unwrap();
        assert_eq!(p.files_done, 4);
        assert_eq!(fetch.requests("https://cdn.example/0.ts"), 0);
        assert_eq!(std::fs::read(dir.join("v/2.ts")).unwrap(), b"2345");
        assert!(!dir.join("subs/0.vtt").exists());
        assert!(fetch.headers_seen.lock().unwrap().iter().all(|h| h[0].0 == "Referer"));
        assert_eq!(seen.lock().unwrap().len(), 4);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[tokio::test]
    async fn cancelling_stops_the_list() {
        let fetch = MockFetch::with(&[("https://cdn.example/0.ts", b"zero")]);
        let dir = temp("cancel");
        let cancel = Cancel::new();
        cancel.cancel();
        let files = vec![PlanFile {
            url: "https://cdn.example/0.ts".into(),
            path: "0.ts".into(),
            range: None,
            optional: false,
        }];
        let err = download_all(&fetch, &dir, &files, &[], 2, &cancel, &|_| {})
            .await
            .unwrap_err();
        assert_eq!(err, DlError::Cancelled);
        let _ = std::fs::remove_dir_all(dir);
    }
}
