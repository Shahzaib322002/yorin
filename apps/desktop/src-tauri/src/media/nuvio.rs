//! Nuvio-format plugin repositories (Sources › Plugins, `docs/NUVIO_PLUGINS.md`) and their streams in "Where to
//! watch". A repository is a `manifest.json` listing JavaScript providers; their scripts are downloaded with it
//! (and on Update) and run by `yorin-nuvio` for movies and episodes that have a TMDB id. SkyStream repositories
//! (`docs/CLOUDSTREAM_SKYSTREAM.md`) are stored in their Yorin form, a Nuvio manifest whose providers are `.sky`
//! files, and run behind the SkyStream adapter with the title to search for. CloudStream repositories are refused.
//! Plugins are third-party code the user chose to install: they run sandboxed, with the guarded network client only.

use std::{collections::HashMap, sync::Arc, time::Duration};

use futures_util::StreamExt;
use serde::Serialize;
use specta::Type;
use tauri::State;
use yorin_db::{
    media::{self as mdb, MediaKind},
    nuvio as db,
};
use yorin_net::{Net, Request};
use yorin_nuvio::{
    manifest::{self, Manifest, ManifestError, ProviderEntry},
    skystream::{self, TitleHint},
    HostEnv, MediaType, PluginStream, Provider, RunGlobals, StreamRequest,
};

use super::MediaState;
use crate::commands::AppError;

type St<'a> = State<'a, Arc<MediaState>>;

/// What `supportedPlatforms` / `disabledPlatforms` call this app.
pub const PLATFORM: &str = "desktop";
const FETCH_TIMEOUT: Duration = Duration::from_secs(20);
/// Providers running at once (each on its own thread); the stream list remembers their answers.
const CONCURRENCY: usize = 8;

/// The plugin runtime.
pub struct Plugins {
    env: HostEnv,
    slots: tokio::sync::Semaphore,
}

impl Plugins {
    pub fn new(net: Arc<Net>, runtime: tokio::runtime::Handle) -> Self {
        let mut env = HostEnv::new(Arc::new(net), runtime);
        env.log = Arc::new(|id, level, message| {
            if cfg!(debug_assertions) || level == "error" {
                eprintln!("[plugin.{id}] {level}: {message}");
            }
        });
        Self {
            env,
            slots: tokio::sync::Semaphore::new(CONCURRENCY),
        }
    }

    /// The stream list's remembered answers are out of date (a repository or a switch changed).
    fn forget(&self) {
        super::commands::forget_answers();
    }
}

/// `plugin:<manifest URL>#<id>`: the stream list's provider id (remembered per title like add-ons).
pub fn provider_key(repo_url: &str, id: &str) -> String {
    format!("plugin:{repo_url}#{id}")
}

// MARK: IPC shapes

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct PluginProvider {
    pub repo_url: String,
    pub id: String,
    pub name: String,
    pub description: Option<String>,
    pub version: Option<String>,
    /// `movie`, `tv`.
    pub types: Vec<String>,
    pub languages: Vec<String>,
    pub logo: Option<String>,
    /// The user's switch (always off when `offByRepository` or `unsupported`).
    pub enabled: bool,
    /// The repository turned it off (`enabled: false`): it can't be turned on.
    pub off_by_repository: bool,
    /// The repository says it doesn't work on desktop.
    pub unsupported: bool,
    /// Its script is downloaded.
    pub ready: bool,
    /// Why its script could not be downloaded.
    pub error: Option<String>,
    /// It has settings Yorin can't show yet (it runs with its defaults).
    pub has_settings: bool,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct PluginRepo {
    pub url: String,
    pub host: String,
    /// `nuvio` or `skystream`.
    pub format: String,
    pub name: String,
    pub version: Option<String>,
    pub description: Option<String>,
    pub author: Option<String>,
    pub providers: Vec<PluginProvider>,
    pub updated_at: f64,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct PluginRepoPreview {
    pub url: String,
    pub host: String,
    /// `nuvio` or `skystream`.
    pub format: String,
    pub name: String,
    pub version: Option<String>,
    pub description: Option<String>,
    pub author: Option<String>,
    /// As they would be installed: on unless the repository turns them off or excludes desktop.
    pub providers: Vec<PluginProvider>,
    /// Already added: adding updates it.
    pub added: bool,
    /// A bundle of repositories (`{"repos": […]}`): the repository links it adds, each on its own. Empty for one
    /// repository.
    pub bundle: Vec<String>,
}

fn host(url: &str) -> String {
    yorin_stremio::addons::host(url)
}

fn format_of(m: &Manifest) -> String {
    m.format.clone().unwrap_or_else(|| "nuvio".into())
}

fn types_of(e: &ProviderEntry) -> Vec<String> {
    if e.supported_types.is_empty() {
        return vec!["movie".into(), "tv".into()];
    }
    e.supported_types.iter().map(|t| t.as_str().to_string()).collect()
}

/// A new provider's switch: what the repository says, never on where it can't run.
fn default_enabled(e: &ProviderEntry) -> bool {
    e.enabled && !e.disabled_on(PLATFORM)
}

fn provider_view(repo_url: &str, e: &ProviderEntry, row: Option<&db::ProviderRow>) -> PluginProvider {
    let usable = e.enabled && !e.disabled_on(PLATFORM);
    PluginProvider {
        repo_url: repo_url.to_string(),
        id: e.id.clone(),
        name: e.name.clone(),
        description: e.description.clone(),
        version: e.version.clone(),
        types: types_of(e),
        languages: e.content_language.clone(),
        logo: crate::manga::protocol::img_url(e.logo.as_deref()),
        enabled: usable && row.map(|r| r.enabled).unwrap_or_else(|| default_enabled(e)),
        off_by_repository: !e.enabled,
        unsupported: e.disabled_on(PLATFORM),
        ready: row.is_some_and(|r| r.code.is_some()),
        error: row.and_then(|r| r.error.clone()),
        has_settings: e.has_settings,
    }
}

fn repo_view(row: &db::RepoRow, m: &Manifest, providers: &[db::ProviderRow]) -> PluginRepo {
    PluginRepo {
        url: row.url.clone(),
        host: host(&row.url),
        format: format_of(m),
        name: m.name.clone(),
        version: m.version.clone(),
        description: m.description.clone(),
        author: m.author.clone(),
        providers: m
            .providers
            .iter()
            .map(|e| {
                let r = providers.iter().find(|p| p.repo_url == row.url && p.id == e.id);
                provider_view(&row.url, e, r)
            })
            .collect(),
        updated_at: row.updated_at as f64,
    }
}

// MARK: downloads

async fn fetch_text(state: &MediaState, url: &str, max: usize) -> Result<String, String> {
    let mut request = Request::get(url).header("Accept", "application/json, application/javascript, text/plain, */*");
    request.timeout = Some(FETCH_TIMEOUT);
    let response = state.net.send(request).await.map_err(|e| e.to_string())?;
    if !(200..300).contains(&response.status) {
        return Err(format!("HTTP {} from {}", response.status, host(url)));
    }
    if response.body.len() > max {
        return Err(format!("{} is larger than {} KB", host(url), max / 1024));
    }
    Ok(response.text())
}

async fn fetch_bytes(state: &MediaState, url: &str, max: usize) -> Result<Vec<u8>, String> {
    let mut request = Request::get(url).header("Accept", "application/zip, application/octet-stream, */*");
    request.timeout = Some(FETCH_TIMEOUT);
    let response = state.net.send(request).await.map_err(|e| e.to_string())?;
    if !(200..300).contains(&response.status) {
        return Err(format!("HTTP {} from {}", response.status, host(url)));
    }
    if response.body.len() > max {
        return Err(format!("{} is larger than {} KB", host(url), max / 1024));
    }
    Ok(response.body.to_vec())
}

fn manifest_error(e: ManifestError) -> AppError {
    match e {
        ManifestError::Fetch(why) => AppError::Network(why),
        other => AppError::Source(other.to_string()),
    }
}

/// The repository behind a link: a Nuvio manifest, or a SkyStream repository or plugin list in its Yorin form (a
/// CloudStream repository is refused). Returns its URL, the manifest and the text to store.
async fn fetch_manifest(state: &MediaState, link: &str) -> Result<(String, Manifest, String), AppError> {
    match fetch_target(state, link).await? {
        skystream::LinkTarget::Repository(r) => Ok((r.url, r.manifest, r.text)),
        skystream::LinkTarget::Bundle { .. } => Err(AppError::Source(
            "This link is a bundle of repositories, not one repository".into(),
        )),
    }
}

/// What a link leads to: one repository, or a bundle of them; a GitHub repository page leads to the repository file
/// at its top.
async fn fetch_target(state: &MediaState, link: &str) -> Result<skystream::LinkTarget, AppError> {
    let fetch = |url: String| async move { fetch_text(state, &url, manifest::MAX_MANIFEST_BYTES).await };
    skystream::resolve_link(link, fetch).await.map_err(manifest_error)
}

/// One provider's script, as the row to store: the new script, or the previous one with why the download failed.
async fn download_one(
    state: &MediaState,
    repo_url: String,
    e: ProviderEntry,
    previous: Option<db::ProviderRow>,
) -> db::ProviderRow {
    let fetched = match manifest::provider_url(&repo_url, &e.filename) {
        // A SkyStream plugin: its `.sky` file, and the `plugin.js` in it.
        Some(url) if e.skystream.is_some() => match fetch_bytes(state, &url, skystream::MAX_SKY_BYTES).await {
            Ok(sky) => skystream::plugin_js(&sky),
            Err(e) => Err(e),
        },
        Some(url) => fetch_text(state, &url, manifest::MAX_PROVIDER_BYTES).await,
        None => Err(format!("{} is not a usable file name", e.filename)),
    };
    let enabled = previous
        .as_ref()
        .map(|p| p.enabled)
        .unwrap_or_else(|| default_enabled(&e));
    match fetched {
        Ok(code) => db::ProviderRow {
            repo_url,
            id: e.id,
            enabled,
            sha256: Some(yorin_nuvio::sha256_hex(code.as_bytes())),
            code: Some(code),
            version: e.version,
            fetched_at: Some(yorin_db::manga::now_ms()),
            error: None,
        },
        Err(error) => {
            let base = previous.unwrap_or(db::ProviderRow {
                repo_url: repo_url.clone(),
                id: e.id.clone(),
                enabled,
                code: None,
                sha256: None,
                version: None,
                fetched_at: None,
                error: None,
            });
            db::ProviderRow {
                repo_url,
                id: e.id,
                enabled,
                error: Some(error),
                ..base
            }
        }
    }
}

/// Downloads every provider script of the repository (six at a time) and stores it with its hash. A provider that
/// fails keeps its previous script and records why. Switches the user set are kept.
async fn download_all(state: &MediaState, repo_url: &str, m: &Manifest) {
    let known: Vec<db::ProviderRow> = db::providers(&state.conn())
        .unwrap_or_default()
        .into_iter()
        .filter(|p| p.repo_url == repo_url)
        .collect();
    // Owned jobs collected first: the stream holds plain futures, not a closure over borrowed entries.
    let jobs: Vec<_> = m
        .providers
        .iter()
        .map(|e| {
            let previous = known.iter().find(|p| p.id == e.id).cloned();
            download_one(state, repo_url.to_string(), e.clone(), previous)
        })
        .collect();
    let rows: Vec<db::ProviderRow> = futures_util::stream::iter(jobs).buffer_unordered(6).collect().await;
    let conn = state.conn();
    for row in &rows {
        let _ = db::save_provider(&conn, row);
    }
    let ids: Vec<String> = m.providers.iter().map(|p| p.id.clone()).collect();
    let _ = db::retain_providers(&conn, repo_url, &ids);
}

fn repo_by_url(state: &MediaState, url: &str) -> Result<PluginRepo, AppError> {
    let conn = state.conn();
    let row = db::repos(&conn)?
        .into_iter()
        .find(|r| r.url == url)
        .ok_or_else(|| AppError::NotFound("plugin repository".into()))?;
    let m = Manifest::parse(&row.manifest_json).map_err(|e| AppError::Source(e.to_string()))?;
    Ok(repo_view(&row, &m, &db::providers(&conn)?))
}

// MARK: commands

#[tauri::command]
#[specta::specta]
pub async fn plugin_repos(state: St<'_>) -> Result<Vec<PluginRepo>, AppError> {
    let conn = state.conn();
    let providers = db::providers(&conn)?;
    Ok(db::repos(&conn)?
        .iter()
        .filter_map(|row| {
            let m = Manifest::parse(&row.manifest_json).ok()?;
            Some(repo_view(row, &m, &providers))
        })
        .collect())
}

/// The repository behind a link, before adding it.
#[tauri::command]
#[specta::specta]
pub async fn plugin_preview(state: St<'_>, link: String) -> Result<PluginRepoPreview, AppError> {
    let (url, m) = match fetch_target(&state, &link).await? {
        skystream::LinkTarget::Repository(r) => (r.url, r.manifest),
        skystream::LinkTarget::Bundle { url, name, repos } => {
            let added = db::repos(&state.conn())?;
            return Ok(PluginRepoPreview {
                host: host(&url),
                format: "bundle".into(),
                name: name.unwrap_or_else(|| "Repository bundle".into()),
                version: None,
                description: Some(format!("Adds {} repositories", repos.len())),
                author: None,
                providers: vec![],
                added: repos.iter().all(|r| added.iter().any(|a| a.url == *r)),
                url,
                bundle: repos,
            });
        }
    };
    let added = db::repos(&state.conn())?.iter().any(|r| r.url == url);
    Ok(PluginRepoPreview {
        host: host(&url),
        format: format_of(&m),
        name: m.name.clone(),
        version: m.version.clone(),
        description: m.description.clone(),
        author: m.author.clone(),
        providers: m.providers.iter().map(|e| provider_view(&url, e, None)).collect(),
        url,
        added,
        bundle: vec![],
    })
}

/// Adds (or updates) the repository and downloads its providers; a bundle adds every repository it lists (one that
/// fails is skipped; all failing is the first error).
#[tauri::command]
#[specta::specta]
pub async fn plugin_add(state: St<'_>, link: String) -> Result<Vec<PluginRepo>, AppError> {
    match fetch_target(&state, &link).await? {
        skystream::LinkTarget::Repository(r) => Ok(vec![save_and_download(&state, &r.url, &r.manifest, r.text).await?]),
        skystream::LinkTarget::Bundle { repos, .. } => {
            let mut added = vec![];
            let mut first_error = None;
            for link in repos {
                let result = match fetch_manifest(&state, &link).await {
                    Ok((url, m, text)) => save_and_download(&state, &url, &m, text).await,
                    Err(e) => Err(e),
                };
                match result {
                    Ok(repo) => added.push(repo),
                    Err(e) => {
                        first_error.get_or_insert(e);
                    }
                }
            }
            match (added.is_empty(), first_error) {
                (true, Some(e)) => Err(e),
                _ => Ok(added),
            }
        }
    }
}

async fn save_and_download(state: &MediaState, url: &str, m: &Manifest, text: String) -> Result<PluginRepo, AppError> {
    {
        let conn = state.conn();
        let repos = db::repos(&conn)?;
        let previous = repos.iter().find(|r| r.url == url);
        let now = yorin_db::manga::now_ms();
        db::save_repo(
            &conn,
            &db::RepoRow {
                url: url.to_string(),
                manifest_json: text,
                position: previous
                    .map(|p| p.position)
                    .unwrap_or_else(|| repos.iter().map(|r| r.position + 1).max().unwrap_or(0)),
                added_at: previous.map(|p| p.added_at).unwrap_or(now),
                updated_at: now,
            },
        )?;
    }
    download_all(state, url, m).await;
    state.plugins.forget();
    repo_by_url(state, url)
}

/// Fetches the manifest again and re-downloads every provider.
#[tauri::command]
#[specta::specta]
pub async fn plugin_update(state: St<'_>, url: String) -> Result<PluginRepo, AppError> {
    let text = fetch_text(&state, &url, manifest::MAX_MANIFEST_BYTES)
        .await
        .map_err(AppError::Network)?;
    let state_ref: &MediaState = &state;
    let fetch = |url: String| async move { fetch_text(state_ref, &url, manifest::MAX_MANIFEST_BYTES).await };
    let r = skystream::read_repository(url, text, fetch)
        .await
        .map_err(manifest_error)?;
    save_and_download(&state, &r.url, &r.manifest, r.text).await
}

#[tauri::command]
#[specta::specta]
pub async fn plugin_remove(state: St<'_>, url: String) -> Result<(), AppError> {
    db::remove_repo(&state.conn(), &url)?;
    state.plugins.forget();
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn plugin_set_enabled(state: St<'_>, repo_url: String, id: String, enabled: bool) -> Result<(), AppError> {
    db::set_provider_enabled(&state.conn(), &repo_url, &id, enabled)?;
    state.plugins.forget();
    Ok(())
}

// MARK: streams

/// One plugin to run for the stream list: its key, name and logo, and the provider with its globals (or why it can't
/// run).
pub struct PluginRun {
    pub key: String,
    pub name: String,
    pub logo: Option<String>,
    job: Result<(Provider, RunGlobals), String>,
}

/// The enabled, downloaded providers that take `kind`, with their manifest entries.
fn runnable(state: &MediaState, kind: MediaType) -> Vec<(String, ProviderEntry, db::ProviderRow)> {
    let conn = state.conn();
    let rows = db::providers(&conn).unwrap_or_default();
    let mut out = vec![];
    for repo in db::repos(&conn).unwrap_or_default() {
        let Ok(m) = Manifest::parse(&repo.manifest_json) else {
            continue;
        };
        for e in m.providers {
            let Some(row) = rows.iter().find(|r| r.repo_url == repo.url && r.id == e.id) else {
                continue;
            };
            if row.enabled && row.code.is_some() && e.enabled && !e.disabled_on(PLATFORM) && e.supports(kind) {
                out.push((repo.url.clone(), e, row.clone()));
            }
        }
    }
    out
}

/// Whether any plugin would run for `kind` (so the list can say why none did).
pub fn any_enabled(state: &MediaState, kind: MediaKind) -> bool {
    match media_type(kind) {
        Some(t) => !runnable(state, t).is_empty(),
        // Anime runs as a show or a movie, by the TMDB id ani.zip maps it to.
        None => !runnable(state, MediaType::Tv).is_empty() || !runnable(state, MediaType::Movie).is_empty(),
    }
}

pub fn media_type(kind: MediaKind) -> Option<MediaType> {
    match kind {
        MediaKind::Movie => Some(MediaType::Movie),
        MediaKind::Tv => Some(MediaType::Tv),
        // Anime is matched by AniList/MAL ids: see `anime_request`.
        MediaKind::Anime => None,
    }
}

/// What SkyStream plugins search for: the title's name and year, with its ids.
pub fn title_hint(
    title: &str,
    year: Option<i64>,
    external: &HashMap<String, String>,
    request: &StreamRequest,
) -> TitleHint {
    TitleHint {
        title: title.trim().to_string(),
        original_title: None,
        year: year.filter(|y| *y > 0).map(|y| y as i32),
        tmdb_id: Some(request.tmdb_id.clone()),
        imdb_id: external.get("imdb").filter(|i| i.starts_with("tt")).cloned(),
    }
}

/// Every enabled plugin that takes `request`, ready to run. SkyStream plugins search for `title`.
pub fn runs(state: &MediaState, request: &StreamRequest, title: &TitleHint) -> Vec<PluginRun> {
    let list = runnable(state, request.media_type);
    if list.is_empty() {
        return vec![];
    }
    let tmdb_key = state
        .secrets
        .get(crate::tracking::discover::TMDB_ACCOUNT)
        .filter(|k| !k.is_empty());
    let globals = RunGlobals {
        tmdb_api_key: tmdb_key,
        settings: Default::default(),
        title: None,
    };
    list.into_iter()
        .map(|(repo_url, e, row)| {
            let key = provider_key(&repo_url, &e.id);
            let code = row.code.clone().unwrap_or_default();
            // The stored script must still be the one that was downloaded.
            let job = if row.sha256.as_deref() != Some(yorin_nuvio::sha256_hex(code.as_bytes()).as_str()) {
                Err("The script changed since it was downloaded: update the repository".to_string())
            } else {
                let mut run_globals = globals.clone();
                if e.skystream.is_some() {
                    run_globals.title = Some(title.clone());
                }
                Ok((Provider::from_entry(key.clone(), &e, &code), run_globals))
            };
            PluginRun {
                key,
                name: e.name.clone(),
                logo: e.logo.clone(),
                job,
            }
        })
        .collect()
}

/// Runs one plugin (at most `CONCURRENCY` at once): its streams, or why there are none.
pub async fn run_one(
    state: &MediaState,
    run: &PluginRun,
    request: &StreamRequest,
) -> Result<Vec<PluginStream>, String> {
    let (provider, globals) = run.job.as_ref().map_err(Clone::clone)?;
    let _slot = state.plugins.slots.acquire().await.map_err(|e| e.to_string())?;
    yorin_nuvio::run(&state.plugins.env, provider, request, globals)
        .await
        .map_err(|e| e.to_string())
}

/// What to ask plugins for an anime episode: the TMDB id ani.zip maps the entry to (else the title's stored one, else
/// its IMDb id looked up), as a show with ani.zip's TVDB season and episode (TMDB numbers seasons the same way for
/// most shows), or as a movie.
pub async fn anime_request(
    state: &MediaState,
    media_id: i64,
    external: &HashMap<String, String>,
    ids: Option<&yorin_stremio::anime::AnimeIds>,
    number: f64,
) -> Result<StreamRequest, String> {
    let movie = ids.is_some_and(|i| i.movie);
    let media_type = if movie { MediaType::Movie } else { MediaType::Tv };
    let tmdb = match ids
        .and_then(|i| i.tmdb.clone())
        .or_else(|| external.get("tmdb").map(|t| t.trim().to_string()))
        .filter(|t| t.parse::<u64>().is_ok())
    {
        Some(id) => id,
        None => {
            let imdb = ids
                .and_then(|i| i.ids.imdb.clone())
                .or_else(|| external.get("imdb").cloned())
                .ok_or_else(|| {
                    "This anime has no TMDB id (ani.zip doesn't map it), so plugins can't look for it".to_string()
                })?;
            tmdb_from_imdb(state, &imdb, media_type).await?
        }
    };
    let _ = mdb::set_external_id(&state.conn(), media_id, "tmdb", &tmdb);
    if movie {
        return Ok(StreamRequest::movie(tmdb));
    }
    let n = number.max(1.0) as i64;
    let mapped = ids.and_then(|i| i.mapper.as_ref()).and_then(|m| m.for_entry(n));
    let season = mapped.and_then(|m| m.tvdb_season).filter(|s| *s > 0).unwrap_or(1);
    let episode = mapped.and_then(|m| m.tvdb_episode).filter(|e| *e > 0).unwrap_or(n);
    Ok(StreamRequest::episode(tmdb, season as u32, episode as u32))
}

/// The IMDb id TMDB has for a show or movie (its external ids, with the user's TMDB key); `None` without a key or an
/// answer.
pub async fn imdb_from_tmdb(state: &MediaState, tmdb: &str, movie: bool) -> Option<String> {
    let key = state
        .secrets
        .get(crate::tracking::discover::TMDB_ACCOUNT)
        .filter(|k| !k.is_empty())?;
    if tmdb.is_empty() || !tmdb.chars().all(|c| c.is_ascii_digit()) {
        return None;
    }
    let kind = if movie { "movie" } else { "tv" };
    let url = format!("https://api.themoviedb.org/3/{kind}/{tmdb}/external_ids?api_key={key}");
    let mut request = Request::get(url).header("Accept", "application/json");
    request.timeout = Some(Duration::from_secs(8));
    let response = state.net.send(request).await.ok()?;
    let v: serde_json::Value = serde_json::from_slice(&response.body).ok()?;
    v["imdb_id"]
        .as_str()
        .filter(|i| i.starts_with("tt"))
        .map(str::to_string)
}

/// What to ask plugins for an episode: its TMDB id (Cinemeta's, else looked up from the IMDb id with the user's
/// TMDB key and remembered), the type, and season/episode for TV. `Err` says why there is none.
pub async fn request_for(
    state: &MediaState,
    media_id: i64,
    kind: MediaKind,
    external: &HashMap<String, String>,
    stremio_video: Option<&(String, String)>,
    season: f64,
    number: f64,
) -> Result<StreamRequest, String> {
    let media_type = media_type(kind).ok_or_else(|| "Plugins take movies and TV shows".to_string())?;
    // Stremio video ids: `tt123` (movie) or `tt123:1:5` (episode).
    let parts: Vec<&str> = stremio_video.map(|(_, id)| id.split(':').collect()).unwrap_or_default();
    let imdb = external
        .get("imdb")
        .cloned()
        .or_else(|| parts.first().filter(|p| p.starts_with("tt")).map(|p| p.to_string()));
    let tmdb = match external
        .get("tmdb")
        .map(|t| t.trim().to_string())
        .filter(|t| t.parse::<u64>().is_ok())
    {
        Some(id) => id,
        None => {
            let imdb = imdb.ok_or_else(|| "This title has no TMDB or IMDb id".to_string())?;
            let id = tmdb_from_imdb(state, &imdb, media_type).await?;
            let _ = mdb::set_external_id(&state.conn(), media_id, "tmdb", &id);
            id
        }
    };
    Ok(match media_type {
        MediaType::Movie => StreamRequest::movie(tmdb),
        MediaType::Tv => {
            let from_ref = |i: usize| parts.get(i).and_then(|p| p.parse::<u32>().ok());
            let season = from_ref(1).unwrap_or(if season > 0.0 { season as u32 } else { 1 });
            let episode = from_ref(2).unwrap_or(number.max(1.0) as u32);
            StreamRequest::episode(tmdb, season, episode)
        }
    })
}

/// TMDB's `/find` with the user's own key.
async fn tmdb_from_imdb(state: &MediaState, imdb: &str, kind: MediaType) -> Result<String, String> {
    let key = state
        .secrets
        .get(crate::tracking::discover::TMDB_ACCOUNT)
        .filter(|k| !k.is_empty())
        .ok_or_else(|| {
            "This title has no TMDB id. Add your TMDB API key (Sources › Plugins) so Yorin can look it up".to_string()
        })?;
    if !imdb.starts_with("tt") || !imdb[2..].chars().all(|c| c.is_ascii_digit()) {
        return Err("This title has no TMDB id".into());
    }
    let url = format!("https://api.themoviedb.org/3/find/{imdb}?api_key={key}&external_source=imdb_id");
    let mut request = Request::get(url).header("Accept", "application/json");
    request.timeout = Some(Duration::from_secs(8));
    let response = state
        .net
        .send(request)
        .await
        .map_err(|_| "TMDB could not be reached to look up this title".to_string())?;
    if response.status == 401 {
        return Err("TMDB refused your API key".into());
    }
    let v: serde_json::Value =
        serde_json::from_slice(&response.body).map_err(|_| "TMDB sent an unexpected answer".to_string())?;
    let list = match kind {
        MediaType::Movie => "movie_results",
        MediaType::Tv => "tv_results",
    };
    v[list]
        .get(0)
        .and_then(|r| r["id"].as_u64())
        .map(|id| id.to_string())
        .ok_or_else(|| "TMDB doesn't know this title".to_string())
}

/// A plugin stream as a Stremio stream, so it gets the add-on treatment: chips from its text, request headers,
/// torrents kept apart (and gated) by `yorin_stremio::streams::map`.
pub fn to_stremio(s: &PluginStream) -> yorin_stremio::models::Stream {
    let quality = s.quality.as_deref().and_then(yorin_nuvio::streams::quality_label);
    let size = s.size.as_deref().and_then(yorin_nuvio::streams::size_bytes);
    let mut title = s.title.clone().filter(|t| Some(t) != s.name.as_ref());
    // The size as a line of its own when the text doesn't say it, so the chips show it.
    if let (Some(bytes), Some(text)) = (size, s.size.as_deref()) {
        let shown = [s.name.as_deref(), title.as_deref()]
            .into_iter()
            .flatten()
            .any(|t| yorin_stremio::streams::size_bytes(t).is_some());
        if !shown {
            let line = if text.trim().parse::<i64>().is_ok() {
                format!("{:.2} GB", bytes as f64 / 1024f64.powi(3))
            } else {
                text.trim().to_string()
            };
            title = Some(match title {
                Some(t) => format!("{t}\n{line}"),
                None => line,
            });
        }
    }
    let mut extra = vec![];
    if let Some(q) = &quality {
        extra.push(q.clone());
    }
    if let Some(seeders) = s.seeders {
        extra.push(format!("👤 {seeders}"));
    }
    yorin_stremio::models::Stream {
        url: Some(s.url.clone()),
        info_hash: s.info_hash.clone(),
        file_idx: s.file_idx,
        sources: s.sources.clone(),
        name: s.name.clone(),
        title,
        // Not shown (the title is); read for the quality and seeders.
        description: (!extra.is_empty()).then(|| extra.join(" ")),
        headers: s.headers.clone(),
        filename: s.filename.clone(),
        video_size: size,
        subtitles: s
            .subtitles
            .iter()
            .map(|t| yorin_stremio::models::Subtitle {
                id: None,
                url: t.url.clone(),
                lang: t.lang.clone(),
            })
            .collect(),
        ..Default::default()
    }
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;

    use super::*;

    fn plugin(url: &str) -> PluginStream {
        PluginStream {
            url: url.into(),
            name: Some("Provider A".into()),
            title: Some("Example Movie (2020)\nServer 1".into()),
            quality: Some("1080".into()),
            size: Some("1.4 GB".into()),
            headers: BTreeMap::from([("Referer".to_string(), "https://embed.example.test/".to_string())]),
            info_hash: None,
            file_idx: None,
            sources: vec![],
            filename: None,
            language: None,
            seeders: None,
            subtitles: vec![],
        }
    }

    #[test]
    fn plugin_streams_play_like_addon_streams() {
        let result = yorin_stremio::streams::map(&[to_stremio(&plugin("https://cdn.example.test/a.m3u8"))], "Plugin");
        let p = &result.playable[0];
        assert_eq!(p.stream.quality.as_deref(), Some("1080p"));
        assert_eq!(
            p.stream.headers.get("Referer").map(String::as_str),
            Some("https://embed.example.test/")
        );
        assert!(p.raw.as_deref().unwrap().contains("1.4 GB"));
        assert!(result.torrents.is_empty());
    }

    #[test]
    fn plugin_torrents_are_kept_apart() {
        let hash = "0123456789abcdef0123456789abcdef01234567";
        let mut s = plugin(&format!("magnet:?xt=urn:btih:{hash}"));
        s.info_hash = Some(hash.into());
        s.seeders = Some(42);
        let result = yorin_stremio::streams::map(&[to_stremio(&s)], "Plugin");
        assert!(result.playable.is_empty());
        assert_eq!(result.hidden_torrents, 1);
        let t = result.torrents[0].torrent.as_ref().unwrap();
        assert_eq!(t.info_hash, hash);
        assert_eq!(t.seeders, Some(42));
    }
}
