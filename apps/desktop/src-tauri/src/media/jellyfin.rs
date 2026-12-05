//! Personal media servers, Jellyfin and Emby (`docs/MEDIA_SERVERS.md`): the server list (the database, no secrets),
//! tokens in the OS keychain, the IPC commands of Sources › Servers and the server page, and the hooks the shared
//! media commands call for server titles (show page refresh, streams, playback reports, watched marks).
//!
//! Each signed-in server account is one synthetic source (`jellyfin:<sourceId>` on the IPC side). Servers usually
//! live on the home network, so requests go through `yorin_net::user::UserNet`, never the source guard's client, and
//! their artwork and subtitles are allowed through the image protocol and the proxy for that origin only.

use std::{sync::Arc, time::Duration};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::{AppHandle, Runtime, State};
use yorin_db::media::{self as db, MediaKind};
use yorin_jellyfin::{self as jf, models, ClientInfo, JellyfinClient, JellyfinError, ReportInput, ServerKind};
use yorin_media_core::MediaStream;
use yorin_net::{user::UserNet, Request};

use super::{
    commands::{img_of, mark_stored, CastMember, Fact, Link, MediaCard, MediaHomeRow, Rating, StoredMeta},
    MediaState,
};
use crate::commands::AppError;

type St<'a> = State<'a, Arc<MediaState>>;

const PROVIDER_PREFIX: &str = "jellyfin:";
const SERVERS_KEY: &str = "servers";
const DEVICE_KEY: &str = "deviceId";

impl From<JellyfinError> for AppError {
    fn from(e: JellyfinError) -> Self {
        match e {
            JellyfinError::TimedOut => AppError::Timeout(e.to_string()),
            JellyfinError::Network(_) => AppError::Network(e.to_string()),
            JellyfinError::Http(404) => AppError::NotFound(e.to_string()),
            _ => AppError::Source(e.to_string()),
        }
    }
}

/// A server account as stored (no secrets: the token is in the keychain).
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ServerRecord {
    pub source_id: i64,
    pub kind: ServerKind,
    pub server_id: String,
    pub name: String,
    pub url: String,
    pub user_id: String,
    pub user_name: String,
    pub added_at: i64,
}

/// A server as Sources › Servers shows it.
#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaServer {
    pub source_id: String,
    pub provider: String,
    pub kind: String,
    pub kind_name: String,
    pub name: String,
    pub url: String,
    pub host: String,
    pub user_name: String,
    /// False when the keychain has no token (signed out on this device): add the server again.
    pub signed_in: bool,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaServerLibrary {
    pub id: String,
    pub name: String,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaServerHome {
    pub libraries: Vec<MediaServerLibrary>,
    pub rows: Vec<MediaHomeRow>,
}

/// The Library's server card: can the server be reached, and how many movies and shows it holds (when it says).
#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaServerStatus {
    pub reachable: bool,
    pub movies: Option<u32>,
    pub shows: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaServerPage {
    pub items: Vec<MediaCard>,
    pub total: u32,
}

/// What a playback session needs to report to the server.
#[derive(Debug, Clone)]
pub struct JellyfinPlay {
    pub source_id: i64,
    pub report: ReportInput,
    pub started: bool,
    pub stopped: bool,
}

/// Jellyfin's HTTP over the user-server client.
struct UserHttp(Arc<UserNet>);

impl jf::Http for UserHttp {
    fn send(
        &self,
        method: jf::Method,
        url: &str,
        headers: Vec<(String, String)>,
        body: Option<Vec<u8>>,
        timeout: Duration,
    ) -> jf::BoxFuture<Result<(u16, Vec<u8>), String>> {
        let net = self.0.clone();
        let request = Request {
            method: match method {
                jf::Method::Get => "GET",
                jf::Method::Post => "POST",
                jf::Method::Delete => "DELETE",
            }
            .into(),
            headers,
            body: Some(body.unwrap_or_default()).filter(|b| !b.is_empty() || method == jf::Method::Post),
            timeout: Some(timeout),
            ..Request::get(url)
        };
        Box::pin(async move {
            net.send(request)
                .await
                .map(|r| (r.status, r.body.to_vec()))
                .map_err(|e| e.to_string())
        })
    }
}

fn http() -> Result<Arc<dyn jf::Http>, AppError> {
    let net = yorin_net::user::shared().ok_or_else(|| AppError::Network("The network client didn't start".into()))?;
    Ok(Arc::new(UserHttp(net)))
}

pub fn provider_of(source_id: i64) -> String {
    format!("{PROVIDER_PREFIX}{source_id}")
}

/// The source id in a `jellyfin:<id>` provider.
pub fn source_of_provider(provider: &str) -> Option<i64> {
    provider.strip_prefix(PROVIDER_PREFIX)?.parse().ok()
}

fn token_account(source_id: i64) -> String {
    format!("jellyfin/{source_id}")
}

fn origin(url: &str) -> Option<String> {
    url::Url::parse(url).ok().map(|u| yorin_net::user::origin_of(&u))
}

pub fn records(state: &MediaState) -> Vec<ServerRecord> {
    db::setting(&state.conn(), jf::server::registry_id(), SERVERS_KEY)
        .ok()
        .flatten()
        .and_then(|j| serde_json::from_str(&j).ok())
        .unwrap_or_default()
}

fn save_records(state: &MediaState, list: &[ServerRecord]) -> Result<(), AppError> {
    let json = serde_json::to_string(list).map_err(|e| AppError::Db(e.to_string()))?;
    db::set_setting(&state.conn(), jf::server::registry_id(), SERVERS_KEY, Some(&json))?;
    Ok(())
}

pub fn record(state: &MediaState, source_id: i64) -> Option<ServerRecord> {
    records(state).into_iter().find(|r| r.source_id == source_id)
}

pub fn is_server(state: &MediaState, source_id: i64) -> bool {
    record(state, source_id).is_some()
}

/// One random id per install (Jellyfin ties a token to it). Not a secret.
fn device_id(state: &MediaState) -> String {
    let conn = state.conn();
    let registry = jf::server::registry_id();
    if let Some(id) = db::setting(&conn, registry, DEVICE_KEY)
        .ok()
        .flatten()
        .and_then(|j| serde_json::from_str::<String>(&j).ok())
    {
        return id;
    }
    use std::hash::{BuildHasher, Hasher};
    let part = || {
        let mut h = std::collections::hash_map::RandomState::new().build_hasher();
        h.write_i64(yorin_db::manga::now_ms());
        h.finish()
    };
    let id = format!("{:016x}{:016x}", part(), part());
    let _ = db::set_setting(&conn, registry, DEVICE_KEY, Some(&format!("\"{id}\"")));
    id
}

fn client_info(state: &MediaState) -> ClientInfo {
    ClientInfo {
        client: "Yorin".into(),
        device: "Yorin Desktop".into(),
        device_id: device_id(state),
        version: env!("CARGO_PKG_VERSION").into(),
    }
}

/// The signed-in client for a server, or an error asking to sign in again.
pub fn client(state: &MediaState, r: &ServerRecord) -> Result<JellyfinClient, AppError> {
    let token = state
        .secrets
        .get(&token_account(r.source_id))
        .ok_or_else(|| AppError::Source(format!("Sign in to {} again in Sources › Servers", r.name)))?;
    Ok(JellyfinClient::new(http()?, r.url.clone(), r.kind, client_info(state)).signed_in(token, r.user_id.clone()))
}

fn client_for(state: &MediaState, source_id: i64) -> Result<(ServerRecord, JellyfinClient), AppError> {
    let r = record(state, source_id).ok_or_else(|| AppError::NotFound("This server was removed".into()))?;
    let c = client(state, &r)?;
    Ok((r, c))
}

/// Launch: artwork and subtitles from every added server are allowed through.
pub fn start(state: &MediaState) {
    for r in records(state) {
        if let Some(o) = origin(&r.url) {
            yorin_net::user::trust_origin(&o);
        }
    }
}

fn view(state: &MediaState, r: &ServerRecord) -> MediaServer {
    MediaServer {
        source_id: r.source_id.to_string(),
        provider: provider_of(r.source_id),
        kind: r.kind.as_str().into(),
        kind_name: r.kind.name().into(),
        name: r.name.clone(),
        url: r.url.clone(),
        host: url::Url::parse(&r.url)
            .ok()
            .and_then(|u| u.host_str().map(str::to_string))
            .unwrap_or_default(),
        user_name: r.user_name.clone(),
        signed_in: state.secrets.get(&token_account(r.source_id)).is_some(),
    }
}

fn card(state: &MediaState, source_id: i64, c: &jf::Card) -> MediaCard {
    mark_stored(
        state,
        MediaCard {
            provider: provider_of(source_id),
            url: c.url.clone(),
            title: c.title.clone(),
            kind: match c.kind {
                jf::Kind::Movie => MediaKind::Movie,
                jf::Kind::Tv => MediaKind::Tv,
            },
            thumbnail_url: img_of(c.poster_url.as_deref()),
            year: c.year.map(|y| y as f64),
            media_id: None,
            in_library: false,
            caption: c.caption.clone(),
        },
    )
}

// MARK: commands

#[tauri::command]
#[specta::specta]
pub async fn media_servers(state: St<'_>) -> Result<Vec<MediaServer>, AppError> {
    Ok(records(&state).iter().map(|r| view(&state, r)).collect())
}

/// Signs in to a server (the password is used for this request only) and adds it, or refreshes its token.
#[tauri::command]
#[specta::specta]
pub async fn media_server_add(
    state: St<'_>,
    address: String,
    username: String,
    password: String,
) -> Result<MediaServer, AppError> {
    let base = jf::normalize_server_url(&address)
        .ok_or_else(|| AppError::Source(JellyfinError::InvalidAddress.to_string()))?;
    let probe = JellyfinClient::new(http()?, base.clone(), ServerKind::Jellyfin, client_info(&state));
    let info = probe.system_info().await?;
    let probe = JellyfinClient::new(http()?, base.clone(), info.kind, client_info(&state));
    let auth = probe.authenticate(username.trim(), &password).await?;
    let server_id = auth.server_id.clone().unwrap_or(info.id.clone());
    let source_id = jf::source_id(&server_id, &auth.user_id);
    state.secrets.set(&token_account(source_id), Some(&auth.token));
    let record = ServerRecord {
        source_id,
        kind: info.kind,
        server_id,
        name: info.name,
        url: base.clone(),
        user_id: auth.user_id,
        user_name: auth.user_name,
        added_at: yorin_db::manga::now_ms(),
    };
    let mut list = records(&state);
    match list.iter_mut().find(|r| r.source_id == source_id) {
        Some(existing) => *existing = record.clone(),
        None => list.push(record.clone()),
    }
    save_records(&state, &list)?;
    if let Some(o) = origin(&base) {
        yorin_net::user::trust_origin(&o);
    }
    Ok(view(&state, &record))
}

/// Signs out (best effort) and forgets the server. Titles in the library stay.
#[tauri::command]
#[specta::specta]
pub async fn media_server_remove(state: St<'_>, source_id: String) -> Result<(), AppError> {
    let id: i64 = source_id.parse().map_err(|_| AppError::NotFound(source_id.clone()))?;
    if let Ok((_, c)) = client_for(&state, id) {
        c.logout().await;
    }
    state.secrets.set(&token_account(id), None);
    let mut list = records(&state);
    let removed: Vec<ServerRecord> = list.iter().filter(|r| r.source_id == id).cloned().collect();
    list.retain(|r| r.source_id != id);
    save_records(&state, &list)?;
    for r in removed {
        if let Some(o) = origin(&r.url).filter(|o| !list.iter().any(|x| origin(&x.url).as_ref() == Some(o))) {
            yorin_net::user::forget_origin(&o);
        }
    }
    Ok(())
}

/// The server page's Home: libraries, then Continue watching, Next up and Recently added per library.
#[tauri::command]
#[specta::specta]
pub async fn media_server_home(state: St<'_>, source_id: String) -> Result<MediaServerHome, AppError> {
    let id: i64 = source_id.parse().map_err(|_| AppError::NotFound(source_id.clone()))?;
    let (r, c) = client_for(&state, id)?;
    let libraries = c.libraries().await?;
    let (resume, next_up, latest) = futures_util::future::join3(
        c.resume(),
        c.next_up(),
        futures_util::future::join_all(libraries.iter().map(|l| c.latest(&l.id))),
    )
    .await;
    let mut rows = vec![];
    let mut push = |row_id: String, title: String, cards: Vec<jf::Card>| {
        if !cards.is_empty() {
            rows.push(MediaHomeRow {
                id: row_id,
                title,
                caption: Some(r.name.clone()),
                items: cards.iter().map(|x| card(&state, id, x)).collect(),
            });
        }
    };
    push("resume".into(), "Continue watching".into(), resume.unwrap_or_default());
    push("nextup".into(), "Next up".into(), next_up.unwrap_or_default());
    for (l, cards) in libraries.iter().zip(latest) {
        push(
            format!("latest:{}", l.id),
            format!("Recently added in {}", l.name),
            cards.unwrap_or_default(),
        );
    }
    Ok(MediaServerHome {
        libraries: libraries
            .into_iter()
            .map(|l| MediaServerLibrary { id: l.id, name: l.name })
            .collect(),
        rows,
    })
}

/// One cheap request (`/Items/Counts`) for the Library's server card. Only a network failure or a timeout means
/// "Can't reach"; any other answer came from the server. Signed out is an error, as for the server page.
#[tauri::command]
#[specta::specta]
pub async fn media_server_status(state: St<'_>, source_id: String) -> Result<MediaServerStatus, AppError> {
    let id: i64 = source_id.parse().map_err(|_| AppError::NotFound(source_id.clone()))?;
    let (_, c) = client_for(&state, id)?;
    Ok(match c.counts().await {
        Ok(n) => MediaServerStatus {
            reachable: true,
            movies: n.map(|n| n.movies),
            shows: n.map(|n| n.shows),
        },
        Err(JellyfinError::Network(_) | JellyfinError::TimedOut) => MediaServerStatus {
            reachable: false,
            movies: None,
            shows: None,
        },
        Err(_) => MediaServerStatus {
            reachable: true,
            movies: None,
            shows: None,
        },
    })
}

/// A page of a library, by name; `start` = how many are already shown.
#[tauri::command]
#[specta::specta]
pub async fn media_server_library(
    state: St<'_>,
    source_id: String,
    library_id: String,
    start: u32,
) -> Result<MediaServerPage, AppError> {
    let id: i64 = source_id.parse().map_err(|_| AppError::NotFound(source_id.clone()))?;
    let (_, c) = client_for(&state, id)?;
    let (cards, total) = c.library(&library_id, start).await?;
    Ok(MediaServerPage {
        items: cards.iter().map(|x| card(&state, id, x)).collect(),
        total,
    })
}

// MARK: hooks for the shared media commands

/// Search on one server (Search screen rows, the server page's search field).
pub async fn search(state: &MediaState, source_id: i64, query: &str) -> Result<Vec<MediaCard>, AppError> {
    let (_, c) = client_for(state, source_id)?;
    Ok(c.search(query)
        .await?
        .iter()
        .map(|x| card(state, source_id, x))
        .collect())
}

/// Every added server, as search providers (`jellyfin:<id>`, name).
pub fn search_providers(state: &MediaState) -> Vec<(String, String)> {
    records(state)
        .into_iter()
        .map(|r| (provider_of(r.source_id), r.name))
        .collect()
}

pub fn name_of(state: &MediaState, source_id: i64) -> Option<String> {
    record(state, source_id).map(|r| r.name)
}

/// The show page's refresh for a server title: details, episodes, and the server's watch state merged in.
pub async fn refresh(state: &MediaState, m: &db::MediaRow) -> Result<usize, AppError> {
    let (r, c) = client_for(state, m.source_id)?;
    let item = c.item(&m.url).await?;
    let d = models::details(&r.url, &item).ok_or_else(|| AppError::NotFound("The server doesn't have this".into()))?;
    let incoming: Vec<models::Episode> = match d.kind {
        jf::Kind::Tv => c.episodes(&m.url).await?,
        jf::Kind::Movie => models::movie_episode(&item).into_iter().collect(),
    };
    let mut conn = state.conn();
    db::update_details(
        &conn,
        m.id,
        &db::NetworkMedia {
            title: d.title.clone(),
            description: d.description.clone(),
            genre: (!d.genres.is_empty()).then(|| d.genres.join(", ")),
            status: match d.status.as_deref() {
                Some("Continuing") => 1,
                Some("Ended") => 2,
                _ => 0,
            },
            thumbnail_url: d.poster_url.clone(),
            background_url: d.backdrop_url.clone(),
            year: d.year,
        },
    )?;
    for (k, v) in &d.external_ids {
        db::set_external_id(&conn, m.id, k, v)?;
    }
    let facts = [
        ("Watching on", Some(format!("{} · {}", r.name, r.kind.name()))),
        ("Rated", d.certification.clone()),
        ("Studio", d.studio.clone()),
        ("Director", d.director.clone()),
    ]
    .into_iter()
    .filter_map(|(l, v)| v.map(|value| Fact { label: l.into(), value }))
    .collect();
    let stored = StoredMeta {
        studio: d.studio.clone(),
        director: d.director.clone(),
        runtime_minutes: d.runtime_minutes.map(|x| x as f64),
        rating: d.rating.map(|value| Rating {
            value,
            source: r.kind.name().into(),
        }),
        cast: d
            .cast
            .iter()
            .map(|p| CastMember {
                name: p.name.clone(),
                role: p.role.clone(),
                photo_url: None,
            })
            .collect(),
        facts,
        links: d
            .external_ids
            .get("imdb")
            .map(|i| Link {
                label: "IMDb".into(),
                url: format!("https://www.imdb.com/title/{i}/"),
            })
            .into_iter()
            .collect(),
        web_url: Some(format!("{}/web/#/details?id={}", r.url, m.url)),
        status: d.status.clone(),
        ..Default::default()
    };
    db::set_meta_json(&conn, m.id, &serde_json::to_string(&stored).unwrap_or_default())?;
    let rows: Vec<db::NetworkEpisode> = incoming
        .iter()
        .map(|e| db::NetworkEpisode {
            url: e.url.clone(),
            name: e.title.clone(),
            number: e.number,
            season: e.season.map(|s| s as f64).unwrap_or(-1.0),
            date_upload: e.air_date_ms.unwrap_or(0),
            filler: false,
            summary: e.summary.clone(),
            preview_url: e.still_url.clone(),
        })
        .collect();
    let added = db::sync_episodes(&mut conn, m.id, &rows)?;
    // The server keeps the watch state: merge it in (seen is never undone here).
    let stored_eps = db::episodes(&conn, m.id)?;
    for e in &incoming {
        let Some(local) = stored_eps.iter().find(|x| x.url == e.url) else {
            continue;
        };
        let (seen, position) = models::merge_watch_state(local.seen, local.position_ms as i64, e.played, e.position_ms);
        if seen != local.seen || position != local.position_ms as i64 {
            db::set_watch_state(&conn, local.id as i64, seen, position, e.duration_ms)?;
        }
    }
    Ok(added)
}

/// The streams of an episode (or movie): one per version of the file, with the auth header and the play session.
pub async fn streams(
    state: &MediaState,
    source_id: i64,
    item_id: &str,
) -> Result<(String, Vec<MediaStream>), AppError> {
    let (r, c) = client_for(state, source_id)?;
    let info = c.playback_info(item_id).await?;
    let headers = c.headers();
    if let Some(session) = &info.play_session_id {
        state
            .jellyfin_sessions
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(item_id.to_string(), session.clone());
    }
    Ok((
        r.name,
        info.streams.iter().map(|s| s.to_media_stream(&headers)).collect(),
    ))
}

/// The server's origin, when `source_id` is a server: its streams go through a trusted proxy token.
pub fn origin_of_source(state: &MediaState, source_id: i64) -> Option<String> {
    record(state, source_id).and_then(|r| origin(&r.url))
}

/// What a session on a server title reports, or `None` for other titles.
pub fn play_of(state: &MediaState, source_id: i64, item_id: &str, stream_url: &str) -> Option<JellyfinPlay> {
    record(state, source_id)?;
    let media_source_id = url::Url::parse(stream_url)
        .ok()
        .and_then(|u| {
            u.query_pairs()
                .find(|(k, _)| k == "mediaSourceId")
                .map(|(_, v)| v.into_owned())
        })
        .unwrap_or_else(|| item_id.to_string());
    let play_session_id = state
        .jellyfin_sessions
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(item_id)
        .cloned();
    Some(JellyfinPlay {
        source_id,
        report: ReportInput {
            item_id: item_id.to_string(),
            media_source_id,
            play_session_id,
            position_ms: 0,
        },
        started: false,
        stopped: false,
    })
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Report {
    Progress { paused: bool },
    Stopped,
    Played(bool),
}

/// Sends reports in the background (best effort: a failure never reaches the player). The first progress report
/// also starts the session on the server, so an incognito session (which writes nothing) reports nothing.
pub fn send(state: &Arc<MediaState>, play: &JellyfinPlay, position_ms: i64, reports: Vec<Report>) {
    let Some(r) = record(state, play.source_id) else {
        return;
    };
    let Ok(c) = client(state, &r) else {
        return;
    };
    let mut input = play.report.clone();
    input.position_ms = position_ms;
    let start = !play.started;
    tauri::async_runtime::spawn(async move {
        for report in reports {
            let _ = match report {
                Report::Progress { paused } => {
                    if start {
                        let _ = c.report_playing(&input).await;
                    }
                    c.report_progress(&input, paused).await
                }
                Report::Stopped => c.report_stopped(&input).await,
                Report::Played(on) => c.set_played(&input.item_id, on).await,
            };
        }
    });
}

/// Watched marks set by hand on server episodes go to the server too.
pub fn mark_played<R: Runtime>(_app: &AppHandle<R>, state: &Arc<MediaState>, episode_ids: &[i64], seen: bool) {
    let rows: Vec<(i64, String)> = {
        let conn = state.conn();
        episode_ids
            .iter()
            .filter_map(|id| {
                let e = db::episode(&conn, *id).ok()??;
                let m = db::media(&conn, e.media_id as i64).ok()??;
                Some((m.source_id, e.url))
            })
            .collect()
    };
    for (source_id, item) in rows {
        if let Some(play) = play_of(state, source_id, &item, "") {
            send(state, &play, 0, vec![Report::Played(seen)]);
        }
    }
}
