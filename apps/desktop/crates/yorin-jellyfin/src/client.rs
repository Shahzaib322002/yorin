//! The async client over an abstract [`Http`] (the app plugs in its guarded client; tests use stubs).

use std::{future::Future, pin::Pin, sync::Arc, time::Duration};

use serde_json::{json, Value};

use crate::{
    auth::{self, ClientInfo, ServerKind},
    models::{self, AuthResult, Card, Library, PlaybackInfo, ReportInput},
    paths,
    server::ServerInfo,
};

pub type BoxFuture<T> = Pin<Box<dyn Future<Output = T> + Send>>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Method {
    Get,
    Post,
    Delete,
}

/// One HTTP request: method, absolute URL, headers, an optional JSON body. `Err` is a transport failure.
pub trait Http: Send + Sync {
    fn send(
        &self,
        method: Method,
        url: &str,
        headers: Vec<(String, String)>,
        body: Option<Vec<u8>>,
        timeout: Duration,
    ) -> BoxFuture<Result<(u16, Vec<u8>), String>>;
}

pub const TIMEOUT: Duration = Duration::from_secs(20);
/// Playback reports are small and best effort.
pub const REPORT_TIMEOUT: Duration = Duration::from_secs(8);

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum JellyfinError {
    /// 401/403: wrong username or password, or the token was revoked.
    Unauthorized,
    Http(u16),
    TimedOut,
    /// The address answered, but not as a Jellyfin or Emby server.
    NotAServer,
    InvalidAddress,
    Network(String),
}

impl std::fmt::Display for JellyfinError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Unauthorized => f.write_str("Wrong username or password, or you were signed out on the server"),
            Self::Http(404) => f.write_str("The server doesn't have this"),
            Self::Http(s) => write!(f, "The server answered HTTP {s}"),
            Self::TimedOut => f.write_str("The server didn't answer in time"),
            Self::NotAServer => f.write_str("No Jellyfin or Emby server at this address"),
            Self::InvalidAddress => f.write_str("That doesn't look like a server address"),
            Self::Network(m) => write!(f, "Couldn't reach the server ({m})"),
        }
    }
}

impl std::error::Error for JellyfinError {}

/// A client for one server account. `token` and `user_id` are `None` before sign-in.
#[derive(Clone)]
pub struct JellyfinClient {
    http: Arc<dyn Http>,
    pub base: String,
    pub kind: ServerKind,
    client: ClientInfo,
    token: Option<String>,
    pub user_id: String,
}

impl std::fmt::Debug for JellyfinClient {
    // Never prints the token.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("JellyfinClient")
            .field("base", &self.base)
            .field("kind", &self.kind)
            .field("user_id", &self.user_id)
            .finish_non_exhaustive()
    }
}

impl JellyfinClient {
    pub fn new(http: Arc<dyn Http>, base: impl Into<String>, kind: ServerKind, client: ClientInfo) -> Self {
        Self {
            http,
            base: base.into(),
            kind,
            client,
            token: None,
            user_id: String::new(),
        }
    }

    /// The client for a signed-in account.
    pub fn signed_in(mut self, token: impl Into<String>, user_id: impl Into<String>) -> Self {
        self.token = Some(token.into());
        self.user_id = user_id.into();
        self
    }

    /// The auth headers, for requests and for the player.
    pub fn headers(&self) -> Vec<(String, String)> {
        auth::headers(self.kind, &self.client, self.token.as_deref())
    }

    async fn call(
        &self,
        method: Method,
        path: &str,
        body: Option<Value>,
        timeout: Duration,
    ) -> Result<Vec<u8>, JellyfinError> {
        let mut headers = self.headers();
        headers.push(("Accept".into(), "application/json".into()));
        if body.is_some() {
            headers.push(("Content-Type".into(), "application/json".into()));
        }
        let url = format!("{}{path}", self.base);
        let send = self.http.send(
            method,
            &url,
            headers,
            body.map(|b| serde_json::to_vec(&b).unwrap_or_default()),
            timeout,
        );
        let (status, bytes) = tokio::time::timeout(timeout, send)
            .await
            .map_err(|_| JellyfinError::TimedOut)?
            .map_err(JellyfinError::Network)?;
        match status {
            200..=299 => Ok(bytes),
            401 | 403 => Err(JellyfinError::Unauthorized),
            s => Err(JellyfinError::Http(s)),
        }
    }

    async fn get(&self, path: &str) -> Result<Value, JellyfinError> {
        let bytes = self.call(Method::Get, path, None, TIMEOUT).await?;
        serde_json::from_slice(&bytes).map_err(|_| JellyfinError::NotAServer)
    }

    /// `GET /System/Info/Public`: is it a server, which kind, its name and id.
    pub async fn system_info(&self) -> Result<ServerInfo, JellyfinError> {
        let v = self.get(paths::SYSTEM_INFO).await.map_err(|e| match e {
            JellyfinError::Http(404) => JellyfinError::NotAServer,
            e => e,
        })?;
        ServerInfo::parse(&v).ok_or(JellyfinError::NotAServer)
    }

    /// Signs in with a username and password (used once, never stored).
    pub async fn authenticate(&self, username: &str, password: &str) -> Result<AuthResult, JellyfinError> {
        let body = json!({ "Username": username, "Pw": password });
        let bytes = self
            .call(Method::Post, paths::AUTHENTICATE, Some(body), TIMEOUT)
            .await?;
        let v: Value = serde_json::from_slice(&bytes).map_err(|_| JellyfinError::NotAServer)?;
        models::auth_result(&v).ok_or(JellyfinError::NotAServer)
    }

    /// Ends this device's session on the server (best effort).
    pub async fn logout(&self) {
        let _ = self.call(Method::Post, paths::LOGOUT, None, REPORT_TIMEOUT).await;
    }

    pub async fn libraries(&self) -> Result<Vec<Library>, JellyfinError> {
        Ok(models::libraries(&self.get(&paths::views(&self.user_id)).await?))
    }

    /// A page of a library (`start` = how many were loaded) and the library's total count.
    pub async fn library(&self, parent: &str, start: u32) -> Result<(Vec<Card>, u32), JellyfinError> {
        let v = self.get(&paths::library(&self.user_id, parent, start)).await?;
        let total = v.get("TotalRecordCount").and_then(Value::as_u64).unwrap_or(0) as u32;
        Ok((models::cards(&self.base, &v), total))
    }

    pub async fn latest(&self, parent: &str) -> Result<Vec<Card>, JellyfinError> {
        Ok(models::cards(
            &self.base,
            &self.get(&paths::latest(&self.user_id, parent)).await?,
        ))
    }

    pub async fn resume(&self) -> Result<Vec<Card>, JellyfinError> {
        Ok(models::cards(
            &self.base,
            &self.get(&paths::resume(&self.user_id)).await?,
        ))
    }

    /// The movies and shows this user can see; `None` when the server doesn't say.
    pub async fn counts(&self) -> Result<Option<models::ItemCounts>, JellyfinError> {
        Ok(models::item_counts(&self.get(&paths::counts(&self.user_id)).await?))
    }

    pub async fn next_up(&self) -> Result<Vec<Card>, JellyfinError> {
        Ok(models::cards(
            &self.base,
            &self.get(&paths::next_up(&self.user_id)).await?,
        ))
    }

    pub async fn search(&self, query: &str) -> Result<Vec<Card>, JellyfinError> {
        if query.trim().is_empty() {
            return Ok(vec![]);
        }
        Ok(models::cards(
            &self.base,
            &self.get(&paths::search(&self.user_id, query)).await?,
        ))
    }

    /// A title as the server describes it (details, movies' media sources and watch state).
    pub async fn item(&self, id: &str) -> Result<Value, JellyfinError> {
        self.get(&paths::item(&self.user_id, id)).await
    }

    pub async fn episodes(&self, series: &str) -> Result<Vec<models::Episode>, JellyfinError> {
        Ok(models::episodes(
            &self.base,
            &self.get(&paths::episodes(&self.user_id, series)).await?,
        ))
    }

    pub async fn playback_info(&self, item: &str) -> Result<PlaybackInfo, JellyfinError> {
        let v = self.get(&paths::playback_info(&self.user_id, item)).await?;
        Ok(models::playback_info(&self.base, item, &v))
    }

    pub async fn report_playing(&self, r: &ReportInput) -> Result<(), JellyfinError> {
        self.call(Method::Post, paths::PLAYING, Some(r.playing()), REPORT_TIMEOUT)
            .await
            .map(|_| ())
    }

    pub async fn report_progress(&self, r: &ReportInput, paused: bool) -> Result<(), JellyfinError> {
        self.call(Method::Post, paths::PROGRESS, Some(r.progress(paused)), REPORT_TIMEOUT)
            .await
            .map(|_| ())
    }

    pub async fn report_stopped(&self, r: &ReportInput) -> Result<(), JellyfinError> {
        self.call(Method::Post, paths::STOPPED, Some(r.stopped()), REPORT_TIMEOUT)
            .await
            .map(|_| ())
    }

    /// Marks an item watched (or not) on the server.
    pub async fn set_played(&self, item: &str, played: bool) -> Result<(), JellyfinError> {
        let method = if played { Method::Post } else { Method::Delete };
        self.call(method, &paths::played(&self.user_id, item), None, REPORT_TIMEOUT)
            .await
            .map(|_| ())
    }
}
