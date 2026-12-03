//! The transport: a streamed GET with headers and an optional byte range.

use std::{
    future::Future,
    pin::Pin,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
};

use bytes::Bytes;

pub type BoxFuture<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;
/// An inclusive byte range: `(start, Some(end))` or `(start, None)` to the end.
pub type Range = Option<(u64, Option<u64>)>;

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum DlError {
    #[error("HTTP {0}")]
    Status(u16),
    #[error("{0}")]
    Network(String),
    #[error("{0}")]
    Io(String),
    /// A stream this engine can't save (DRM, live, a format with no engine). The message is shown as is.
    #[error("{0}")]
    Unsupported(String),
    #[error("{0}")]
    Invalid(String),
    #[error("Cancelled")]
    Cancelled,
}

impl DlError {
    /// Network errors, 5xx, 408 and 429 are retried (iOS retries a transient failure three times).
    pub fn is_transient(&self) -> bool {
        match self {
            DlError::Network(_) => true,
            DlError::Status(s) => *s >= 500 || *s == 408 || *s == 429,
            _ => false,
        }
    }

    /// The URL stopped working (expired token, gone): the app resolves the stream again.
    pub fn is_expired(&self) -> bool {
        matches!(self, DlError::Status(401 | 403 | 404 | 410))
    }
}

impl From<std::io::Error> for DlError {
    fn from(e: std::io::Error) -> Self {
        DlError::Io(e.to_string())
    }
}

/// A response body read chunk by chunk.
pub trait Body: Send {
    fn chunk(&mut self) -> BoxFuture<'_, Result<Option<Bytes>, DlError>>;
}

pub struct Fetched {
    pub status: u16,
    /// The final URL after redirects (relative playlist URIs resolve against it).
    pub url: String,
    pub content_length: Option<u64>,
    /// The `/total` of a `Content-Range`.
    pub total: Option<u64>,
    pub content_type: Option<String>,
    pub body: Box<dyn Body>,
}

impl Fetched {
    /// The whole body, refusing more than `cap` bytes.
    pub async fn bytes(mut self, cap: usize) -> Result<Vec<u8>, DlError> {
        let mut out = Vec::new();
        while let Some(chunk) = self.body.chunk().await? {
            if out.len() + chunk.len() > cap {
                return Err(DlError::Invalid("The response is too large".into()));
            }
            out.extend_from_slice(&chunk);
        }
        Ok(out)
    }
}

/// `range`: `Some((start, Some(end)))` asks `bytes=start-end` (inclusive), `Some((start, None))` `bytes=start-`.
pub trait Fetch: Send + Sync {
    fn open<'a>(
        &'a self,
        url: &'a str,
        headers: &'a [(String, String)],
        range: Option<(u64, Option<u64>)>,
    ) -> BoxFuture<'a, Result<Fetched, DlError>>;
}

/// GET → bytes, failing on a status outside 200–299.
pub async fn get(
    fetch: &dyn Fetch,
    url: &str,
    headers: &[(String, String)],
    cap: usize,
) -> Result<(String, Vec<u8>), DlError> {
    let r = fetch.open(url, headers, None).await?;
    if !(200..300).contains(&r.status) {
        return Err(DlError::Status(r.status));
    }
    let final_url = r.url.clone();
    Ok((final_url, r.bytes(cap).await?))
}

/// A cancel flag shared by an item's tasks (Pause, Cancel, quitting).
#[derive(Debug, Clone, Default)]
pub struct Cancel(Arc<AtomicBool>);

impl Cancel {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn cancel(&self) {
        self.0.store(true, Ordering::SeqCst);
    }
    pub fn is_cancelled(&self) -> bool {
        self.0.load(Ordering::SeqCst)
    }
    pub fn check(&self) -> Result<(), DlError> {
        if self.is_cancelled() {
            Err(DlError::Cancelled)
        } else {
            Ok(())
        }
    }
    /// Resolves once the flag is set, so a step that never checks it (a source call, a slow request) can be
    /// raced against it and an item always stops.
    pub async fn cancelled(&self) {
        while !self.is_cancelled() {
            tokio::time::sleep(std::time::Duration::from_millis(150)).await;
        }
    }
}

/// Progress of one item.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Progress {
    pub bytes: u64,
    /// Known total (single files) or an estimate (HLS: bytes per finished file × files).
    pub total: Option<u64>,
    pub files_done: u32,
    pub files_total: u32,
}

impl Progress {
    pub fn fraction(&self) -> f64 {
        if self.files_total > 0 {
            return (self.files_done as f64 / self.files_total as f64).clamp(0.0, 1.0);
        }
        match self.total {
            Some(t) if t > 0 => (self.bytes as f64 / t as f64).clamp(0.0, 1.0),
            _ => 0.0,
        }
    }
}

#[cfg(test)]
pub mod mock {
    //! An in-memory server: URL → body, with ranges, scripted failures and a request log.
    use std::{collections::HashMap, sync::Mutex};

    use super::*;

    struct OneShot(Option<Bytes>);

    impl Body for OneShot {
        fn chunk(&mut self) -> BoxFuture<'_, Result<Option<Bytes>, DlError>> {
            let next = self.0.take();
            Box::pin(async move { Ok(next) })
        }
    }

    #[derive(Default)]
    pub struct MockFetch {
        pub files: Mutex<HashMap<String, Vec<u8>>>,
        /// URL → statuses to answer before serving (consumed one per request).
        pub failures: Mutex<HashMap<String, Vec<u16>>>,
        pub log: Mutex<Vec<(String, Range)>>,
        pub headers_seen: Mutex<Vec<Vec<(String, String)>>>,
    }

    impl MockFetch {
        pub fn with(files: &[(&str, &[u8])]) -> Self {
            let m = Self::default();
            for (u, b) in files {
                m.files.lock().unwrap().insert(u.to_string(), b.to_vec());
            }
            m
        }
        pub fn fail(&self, url: &str, statuses: &[u16]) {
            self.failures.lock().unwrap().insert(url.into(), statuses.to_vec());
        }
        pub fn requests(&self, url: &str) -> usize {
            self.log.lock().unwrap().iter().filter(|(u, _)| u == url).count()
        }
    }

    impl Fetch for MockFetch {
        fn open<'a>(
            &'a self,
            url: &'a str,
            headers: &'a [(String, String)],
            range: Option<(u64, Option<u64>)>,
        ) -> BoxFuture<'a, Result<Fetched, DlError>> {
            Box::pin(async move {
                self.log.lock().unwrap().push((url.to_string(), range));
                self.headers_seen.lock().unwrap().push(headers.to_vec());
                if let Some(list) = self.failures.lock().unwrap().get_mut(url) {
                    if !list.is_empty() {
                        let status = list.remove(0);
                        if status == 0 {
                            return Err(DlError::Network("connection reset".into()));
                        }
                        return Ok(Fetched {
                            status,
                            url: url.into(),
                            content_length: Some(0),
                            total: None,
                            content_type: None,
                            body: Box::new(OneShot(None)),
                        });
                    }
                }
                let Some(body) = self.files.lock().unwrap().get(url).cloned() else {
                    return Ok(Fetched {
                        status: 404,
                        url: url.into(),
                        content_length: Some(0),
                        total: None,
                        content_type: None,
                        body: Box::new(OneShot(None)),
                    });
                };
                let len = body.len() as u64;
                let (status, slice, total) = match range {
                    Some((start, _)) if start >= len => (416, vec![], Some(len)),
                    Some((start, end)) => {
                        let end = end.unwrap_or(len - 1).min(len - 1);
                        (206, body[start as usize..=end as usize].to_vec(), Some(len))
                    }
                    None => (200, body, None),
                };
                Ok(Fetched {
                    status,
                    url: url.into(),
                    content_length: Some(slice.len() as u64),
                    total,
                    content_type: None,
                    body: Box::new(OneShot(Some(Bytes::from(slice)))),
                })
            })
        }
    }
}
