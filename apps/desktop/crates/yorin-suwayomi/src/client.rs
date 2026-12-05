//! The async GraphQL client over an abstract [`Http`] (the app plugs in its user-server client; tests use stubs).

use std::{sync::Arc, time::Duration};

use serde_json::{json, Value};
use yorin_shares::Http;

use crate::{
    models::{self, About, Chapter, Extension, Manga, MangasPage, Source},
    queries, server,
};

pub const TIMEOUT: Duration = Duration::from_secs(30);
/// Installing an extension downloads and converts its APK on the server.
pub const EXTENSION_TIMEOUT: Duration = Duration::from_secs(60);

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SuwayomiError {
    /// HTTP 401/403: wrong or missing Basic auth.
    Unauthorized,
    /// The address answered, but not with JSON from a GraphQL server.
    NotSuwayomi,
    /// The server's own message (the first of `errors`, when there is no data).
    Server(String),
    Http(u16),
    TimedOut,
    InvalidAddress,
    Network(String),
}

impl std::fmt::Display for SuwayomiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Unauthorized => f.write_str("Wrong username or password"),
            Self::NotSuwayomi => f.write_str("No Suwayomi server at this address"),
            Self::Server(m) => f.write_str(m),
            Self::Http(s) => write!(f, "The server answered HTTP {s}"),
            Self::TimedOut => f.write_str("The server didn't answer in time"),
            Self::InvalidAddress => f.write_str("That doesn't look like a server address"),
            Self::Network(m) => write!(f, "Couldn't reach the server ({m})"),
        }
    }
}

impl std::error::Error for SuwayomiError {}

/// An answer's `data`, or the error it stands for: 401/403 → [`SuwayomiError::Unauthorized`]; not JSON (or JSON
/// that isn't a GraphQL answer) → [`SuwayomiError::NotSuwayomi`]; `errors` with no non-null `data` → the first
/// error's message.
pub fn decode(status: u16, body: &[u8]) -> Result<Value, SuwayomiError> {
    if status == 401 || status == 403 {
        return Err(SuwayomiError::Unauthorized);
    }
    let Ok(v) = serde_json::from_slice::<Value>(body) else {
        return Err(SuwayomiError::NotSuwayomi);
    };
    let data = v.get("data").filter(|d| match d {
        Value::Object(o) => o.values().any(|x| !x.is_null()),
        _ => false,
    });
    if let Some(d) = data {
        return Ok(d.clone());
    }
    if let Some(first) = v.get("errors").and_then(Value::as_array).and_then(|e| e.first()) {
        let message = first["message"].as_str().unwrap_or("The server reported an error");
        return Err(SuwayomiError::Server(message.to_string()));
    }
    if !(200..300).contains(&status) {
        return Err(SuwayomiError::Http(status));
    }
    Err(SuwayomiError::NotSuwayomi)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BrowseType {
    Popular,
    Latest,
    Search,
}

impl BrowseType {
    fn name(self) -> &'static str {
        match self {
            Self::Popular => "POPULAR",
            Self::Latest => "LATEST",
            Self::Search => "SEARCH",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExtensionAction {
    Install,
    Update,
    Uninstall,
}

impl ExtensionAction {
    pub fn parse(s: &str) -> Option<Self> {
        match s {
            "install" => Some(Self::Install),
            "update" => Some(Self::Update),
            "uninstall" => Some(Self::Uninstall),
            _ => None,
        }
    }
}

/// A client for one server account.
#[derive(Clone)]
pub struct SuwayomiClient {
    http: Arc<dyn Http>,
    pub base: String,
    user: String,
    password: String,
}

impl std::fmt::Debug for SuwayomiClient {
    // Never prints the password.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SuwayomiClient")
            .field("base", &self.base)
            .field("user", &self.user)
            .finish_non_exhaustive()
    }
}

impl SuwayomiClient {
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

    /// The auth header for every request, images included (empty without a user name).
    pub fn headers(&self) -> Vec<(String, String)> {
        server::basic_auth(&self.user, &self.password)
            .map(|v| vec![("Authorization".to_string(), v)])
            .unwrap_or_default()
    }

    /// A server path made absolute on the base.
    pub fn url(&self, path: &str) -> Option<String> {
        server::absolute(&self.base, path)
    }

    async fn post(&self, query: &str, variables: Value, timeout: Duration) -> Result<Value, SuwayomiError> {
        let mut headers = self.headers();
        headers.push(("Content-Type".into(), "application/json".into()));
        headers.push(("Accept".into(), "application/json".into()));
        let body = json!({ "query": query, "variables": variables })
            .to_string()
            .into_bytes();
        let send = self
            .http
            .send("POST", &server::graphql_url(&self.base), headers, Some(body), timeout);
        let (status, bytes) = tokio::time::timeout(timeout, send)
            .await
            .map_err(|_| SuwayomiError::TimedOut)?
            .map_err(SuwayomiError::Network)?;
        decode(status, &bytes)
    }

    /// Test connection: the server's name and version.
    pub async fn about(&self) -> Result<About, SuwayomiError> {
        let data = self.post(queries::ABOUT, json!({}), TIMEOUT).await?;
        models::about(&data).ok_or(SuwayomiError::NotSuwayomi)
    }

    /// The sources installed on the server (Local dropped, sorted).
    pub async fn sources(&self) -> Result<Vec<Source>, SuwayomiError> {
        Ok(models::sources(&self.post(queries::SOURCES, json!({}), TIMEOUT).await?))
    }

    /// Popular, latest or search results of a source (`page` from 1).
    pub async fn browse(
        &self,
        source: &str,
        kind: BrowseType,
        page: u32,
        query: Option<&str>,
    ) -> Result<MangasPage, SuwayomiError> {
        let variables = json!({
            "source": source,
            "type": kind.name(),
            "page": page.max(1),
            "query": query.filter(|q| !q.is_empty()),
        });
        let data = self.post(&queries::fetch_source_manga(), variables, TIMEOUT).await?;
        Ok(models::browse(&data, &self.base))
    }

    /// One manga's details (`id` = the manga's `url`).
    pub async fn manga(&self, id: i64) -> Result<Manga, SuwayomiError> {
        let data = self.post(&queries::fetch_manga(), json!({ "id": id }), TIMEOUT).await?;
        models::manga_details(&data, &self.base).ok_or(SuwayomiError::NotSuwayomi)
    }

    /// A manga's chapters, newest first.
    pub async fn chapters(&self, manga_id: i64) -> Result<Vec<Chapter>, SuwayomiError> {
        let data = self
            .post(queries::FETCH_CHAPTERS, json!({ "mangaId": manga_id }), TIMEOUT)
            .await?;
        Ok(models::chapters(&data))
    }

    /// A chapter's page images, absolute.
    pub async fn pages(&self, chapter_id: i64) -> Result<Vec<String>, SuwayomiError> {
        let data = self
            .post(
                queries::FETCH_CHAPTER_PAGES,
                json!({ "chapterId": chapter_id }),
                TIMEOUT,
            )
            .await?;
        Ok(models::pages(&data, &self.base))
    }

    /// The server's extensions; `refresh` re-reads its repositories first.
    pub async fn extensions(&self, refresh: bool) -> Result<Vec<Extension>, SuwayomiError> {
        let data = if refresh {
            self.post(&queries::fetch_extensions(), json!({}), EXTENSION_TIMEOUT)
                .await?
        } else {
            self.post(&queries::extensions(), json!({}), TIMEOUT).await?
        };
        Ok(models::extensions(&data, &self.base))
    }

    /// Installs, updates or removes an extension on the server.
    pub async fn extension_action(&self, pkg_name: &str, action: ExtensionAction) -> Result<(), SuwayomiError> {
        let flag = |a: ExtensionAction| if action == a { Value::Bool(true) } else { Value::Null };
        let variables = json!({
            "id": pkg_name,
            "install": flag(ExtensionAction::Install),
            "update": flag(ExtensionAction::Update),
            "uninstall": flag(ExtensionAction::Uninstall),
        });
        self.post(queries::UPDATE_EXTENSION, variables, EXTENSION_TIMEOUT)
            .await?;
        Ok(())
    }
}
