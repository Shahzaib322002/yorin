//! The async WebDAV client over an abstract [`Http`] (the app plugs in its user-server client; tests use stubs).

use std::{future::Future, pin::Pin, sync::Arc, time::Duration};

use crate::{listing::Entry, propfind, share};

pub type BoxFuture<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// One HTTP request: method, absolute URL, headers, an optional body. `Err` is a transport failure.
pub trait Http: Send + Sync {
    fn send(
        &self,
        method: &str,
        url: &str,
        headers: Vec<(String, String)>,
        body: Option<Vec<u8>>,
        timeout: Duration,
    ) -> BoxFuture<Result<(u16, Vec<u8>), String>>;
}

pub const TIMEOUT: Duration = Duration::from_secs(20);

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ShareError {
    /// 401/403: wrong username or password.
    Unauthorized,
    /// 404: the folder isn't there (any more).
    NotFound,
    /// The address answered, but not as a WebDAV server (no `multistatus`, or `PROPFIND` refused).
    NotWebDav,
    Http(u16),
    TimedOut,
    InvalidAddress,
    Network(String),
}

impl std::fmt::Display for ShareError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Unauthorized => f.write_str("Wrong username or password"),
            Self::NotFound => f.write_str("This folder isn't on the server any more"),
            Self::NotWebDav => f.write_str("No WebDAV share at this address"),
            Self::Http(s) => write!(f, "The server answered HTTP {s}"),
            Self::TimedOut => f.write_str("The server didn't answer in time"),
            Self::InvalidAddress => f.write_str("That doesn't look like a WebDAV address"),
            Self::Network(m) => write!(f, "Couldn't reach the server ({m})"),
        }
    }
}

impl std::error::Error for ShareError {}

/// A client for one share account.
#[derive(Clone)]
pub struct WebDavClient {
    http: Arc<dyn Http>,
    pub base: String,
    user: String,
    password: String,
}

impl std::fmt::Debug for WebDavClient {
    // Never prints the password.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("WebDavClient")
            .field("base", &self.base)
            .field("user", &self.user)
            .finish_non_exhaustive()
    }
}

impl WebDavClient {
    pub fn new(
        http: Arc<dyn Http>,
        base: impl Into<String>,
        user: impl Into<String>,
        password: impl Into<String>,
    ) -> Self {
        Self {
            http,
            base: base.into(),
            user: user.into(),
            password: password.into(),
        }
    }

    /// The auth header, for requests and for the player (empty for a share without an account).
    pub fn headers(&self) -> Vec<(String, String)> {
        share::basic_auth(&self.user, &self.password)
            .map(|v| vec![("Authorization".to_string(), v)])
            .unwrap_or_default()
    }

    /// The URL of a file (or, with `folder`, a folder) in the share.
    pub fn url(&self, path: &str, folder: bool) -> String {
        share::file_url(&self.base, path, folder)
    }

    /// A folder's folders and video files (`PROPFIND`, `Depth: 1`), with the shared rules applied.
    pub async fn list(&self, folder: &str) -> Result<Vec<Entry>, ShareError> {
        let mut headers = self.headers();
        headers.push(("Depth".into(), "1".into()));
        headers.push(("Content-Type".into(), propfind::CONTENT_TYPE.into()));
        let send = self.http.send(
            "PROPFIND",
            &self.url(folder, true),
            headers,
            Some(propfind::BODY.as_bytes().to_vec()),
            TIMEOUT,
        );
        let (status, bytes) = tokio::time::timeout(TIMEOUT, send)
            .await
            .map_err(|_| ShareError::TimedOut)?
            .map_err(ShareError::Network)?;
        match status {
            200..=299 => propfind::entries(&String::from_utf8_lossy(&bytes), &self.base, folder)
                .map_err(|_| ShareError::NotWebDav),
            401 | 403 => Err(ShareError::Unauthorized),
            404 => Err(ShareError::NotFound),
            405 | 501 => Err(ShareError::NotWebDav),
            s => Err(ShareError::Http(s)),
        }
    }
}
