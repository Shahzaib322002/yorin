//! The async client over an abstract [`Http`] (the app plugs in its network client; tests use stubs).

use std::{
    collections::{BTreeSet, HashMap},
    future::Future,
    pin::Pin,
    sync::{Arc, Mutex},
    time::Duration,
};

use crate::{
    api::{self, Account, TbTorrent, TorBoxError},
    pick::pick_file,
};

pub type BoxFuture<T> = Pin<Box<dyn Future<Output = T> + Send>>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Method {
    Get,
    Post,
}

/// One request: method, absolute URL, headers, an optional body.
#[derive(Clone)]
pub struct HttpRequest {
    pub method: Method,
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: Option<Vec<u8>>,
    pub timeout: Duration,
}

impl std::fmt::Debug for HttpRequest {
    // Never prints the URL (requestdl's carries the key) or the headers.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("HttpRequest")
            .field("method", &self.method)
            .finish_non_exhaustive()
    }
}

/// Sends a request. `Err` is a transport failure; its text is never shown (it may hold the URL).
pub trait Http: Send + Sync {
    fn send(&self, request: HttpRequest) -> BoxFuture<Result<(u16, Vec<u8>), String>>;
}

pub const TIMEOUT: Duration = Duration::from_secs(20);
/// The cache check runs while the stream list waits; a slow TorBox just means no TorBox streams this time.
pub const CHECK_TIMEOUT: Duration = Duration::from_secs(8);
/// A torrent just added may need a moment before TorBox lists its files.
const FILES_RETRIES: u32 = 3;
const FILES_WAIT: Duration = Duration::from_millis(1500);

/// A client for one API key, with the torrents it found or added this session (hash → torrent).
#[derive(Clone)]
pub struct TorBoxClient {
    http: Arc<dyn Http>,
    key: String,
    known: Arc<Mutex<HashMap<String, TbTorrent>>>,
}

impl std::fmt::Debug for TorBoxClient {
    // Never prints the key.
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("TorBoxClient").finish_non_exhaustive()
    }
}

impl TorBoxClient {
    pub fn new(http: Arc<dyn Http>, key: impl Into<String>) -> Self {
        Self {
            http,
            key: key.into().trim().to_string(),
            known: Arc::new(Mutex::new(HashMap::new())),
        }
    }

    fn auth(&self) -> Vec<(String, String)> {
        vec![
            ("Authorization".into(), format!("Bearer {}", self.key)),
            ("Accept".into(), "application/json".into()),
        ]
    }

    async fn send(&self, request: HttpRequest) -> Result<Vec<u8>, TorBoxError> {
        let timeout = request.timeout;
        let (status, body) = tokio::time::timeout(timeout, self.http.send(request))
            .await
            .map_err(|_| TorBoxError::TimedOut)?
            .map_err(|_| TorBoxError::Network)?;
        match api::error_of(status, &body) {
            Some(e) => Err(e),
            None => Ok(body),
        }
    }

    async fn get(&self, url: String) -> Result<Vec<u8>, TorBoxError> {
        self.send(HttpRequest {
            method: Method::Get,
            url,
            headers: self.auth(),
            body: None,
            timeout: TIMEOUT,
        })
        .await
    }

    /// `GET /user/me`: validates the key; the plan for Settings.
    pub async fn account(&self) -> Result<Account, TorBoxError> {
        api::account(&self.get(api::user_url()).await?)
    }

    /// The hashes among `hashes` that TorBox has cached (normalised), in one call. Nothing is asked when no hash is
    /// valid.
    pub async fn cached<'a>(&self, hashes: impl IntoIterator<Item = &'a str>) -> Result<BTreeSet<String>, TorBoxError> {
        let asked = api::check_cached_hashes(hashes);
        if asked.is_empty() {
            return Ok(BTreeSet::new());
        }
        let mut headers = self.auth();
        headers.push(("Content-Type".into(), "application/json".into()));
        let body = self
            .send(HttpRequest {
                method: Method::Post,
                url: api::check_cached_url(),
                headers,
                body: Some(api::check_cached_body(&asked)),
                timeout: CHECK_TIMEOUT,
            })
            .await?;
        api::cached_hashes(&body)
    }

    pub async fn my_list(&self) -> Result<Vec<TbTorrent>, TorBoxError> {
        api::torrents(&self.get(api::my_list_url()).await?)
    }

    pub async fn torrent(&self, id: u64) -> Result<Option<TbTorrent>, TorBoxError> {
        Ok(api::torrents(&self.get(api::torrent_url(id)).await?)?
            .into_iter()
            .next())
    }

    /// Adds a cached torrent to the account (`add_only_if_cached`); its id.
    pub async fn create(&self, hash: &str) -> Result<u64, TorBoxError> {
        let mut headers = self.auth();
        headers.push((
            "Content-Type".into(),
            format!("multipart/form-data; boundary={}", api::BOUNDARY),
        ));
        let body = self
            .send(HttpRequest {
                method: Method::Post,
                url: api::create_url(),
                headers,
                body: Some(api::multipart(&api::create_form(hash))),
                timeout: TIMEOUT,
            })
            .await?;
        api::created_id(&body)
    }

    /// The CDN link of one file (`requestdl`, the key in the query as TorBox requires).
    pub async fn request_dl(&self, torrent_id: u64, file_id: u64) -> Result<String, TorBoxError> {
        let body = self
            .send(HttpRequest {
                method: Method::Get,
                url: api::request_dl_url(&self.key, torrent_id, file_id),
                headers: vec![("Accept".into(), "application/json".into())],
                body: None,
                timeout: TIMEOUT,
            })
            .await?;
        api::download_url(&body)
    }

    /// The torrent with `hash` in the account: remembered, else found in `mylist`, else added (only when cached),
    /// with its files.
    pub async fn ensure(&self, hash: &str) -> Result<TbTorrent, TorBoxError> {
        let hash = api::normalize_hash(hash).ok_or(TorBoxError::InvalidHash)?;
        if let Some(t) = self.known.lock().unwrap_or_else(|e| e.into_inner()).get(&hash) {
            return Ok(t.clone());
        }
        let listed = self.my_list().await?;
        let found = api::find(&listed, &hash).cloned();
        let torrent = match found {
            Some(t) if !t.files.is_empty() => t,
            found => {
                let id = match found {
                    Some(t) => t.id,
                    None => self.create(&hash).await?,
                };
                let mut tries = 0;
                loop {
                    match self.torrent(id).await? {
                        Some(t) if !t.files.is_empty() => break t,
                        _ if tries + 1 >= FILES_RETRIES => return Err(TorBoxError::NoVideo),
                        _ => {
                            tries += 1;
                            tokio::time::sleep(FILES_WAIT).await;
                        }
                    }
                }
            }
        };
        self.known
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(hash, torrent.clone());
        Ok(torrent)
    }

    /// The HTTPS link to play for a cached torrent stream: the torrent in the account, the right file, its link.
    pub async fn link(
        &self,
        hash: &str,
        file_idx: Option<i64>,
        filename: Option<&str>,
        episode: Option<(u32, u32)>,
    ) -> Result<String, TorBoxError> {
        let torrent = self.ensure(hash).await?;
        let file = pick_file(&torrent.files, file_idx, filename, episode).ok_or(TorBoxError::NoVideo)?;
        match self.request_dl(torrent.id, file).await {
            // Removed from the account since: forget it and add it again once.
            Err(TorBoxError::Http(404)) => {
                self.known
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .remove(&torrent.hash);
                let torrent = self.ensure(hash).await?;
                let file = pick_file(&torrent.files, file_idx, filename, episode).ok_or(TorBoxError::NoVideo)?;
                self.request_dl(torrent.id, file).await
            }
            other => other,
        }
    }
}
