//! Shared folders (WebDAV) as a video source (`docs/MEDIA_SERVERS.md`, Part 2): the share list (the database, no
//! secrets), passwords in the OS keychain, the IPC commands of Sources › Servers and the folder page, and the hooks
//! the shared media commands call for share files (show page refresh, streams).
//!
//! Each share account is one synthetic source (`share:<sourceId>` on the IPC side). A video file is a movie-like
//! title with one episode; its `url` is the file's path inside the share. Shares usually live on the home network, so
//! requests go through `yorin_net::user::UserNet`, and the stream proxy reaches that origin only.
//!
//! SMB shares are not built in on desktop: mount the share in the OS (Finder, Explorer, the file manager) instead.

use std::{sync::Arc, time::Duration};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::State;
use yorin_db::media::{self as db};
use yorin_media_core::{
    models::{StreamContainer, StreamKind, SubtitleRef},
    MediaStream,
};
use yorin_net::{user::UserNet, Request};
use yorin_shares::{self as sh, listing, ShareError, WebDavClient};

use super::{
    commands::{Fact, StoredMeta},
    MediaState,
};
use crate::commands::AppError;

type St<'a> = State<'a, Arc<MediaState>>;

const PROVIDER_PREFIX: &str = "share:";
const SHARES_KEY: &str = "shares";

impl From<ShareError> for AppError {
    fn from(e: ShareError) -> Self {
        match e {
            ShareError::TimedOut => AppError::Timeout(e.to_string()),
            ShareError::Network(_) => AppError::Network(e.to_string()),
            ShareError::NotFound => AppError::NotFound(e.to_string()),
            _ => AppError::Source(e.to_string()),
        }
    }
}

/// A share as stored (no secrets: the password is in the keychain).
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ShareRecord {
    pub source_id: i64,
    /// `webdav` (SMB shares exist on the phones only).
    pub kind: String,
    pub name: String,
    pub url: String,
    pub user_name: String,
    pub added_at: i64,
}

/// A share as Sources › Servers shows it.
#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaShare {
    pub source_id: String,
    pub provider: String,
    pub kind: String,
    pub kind_name: String,
    pub name: String,
    pub url: String,
    pub host: String,
    pub user_name: String,
    /// False when the keychain lost the password: add the share again.
    pub signed_in: bool,
}

/// A folder or video file in a share.
#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaShareEntry {
    pub name: String,
    pub path: String,
    pub folder: bool,
    pub size: Option<f64>,
    /// The title a video gets in the library (from its file name).
    pub title: String,
    pub subtitles: u32,
    /// The library title when this file was opened before.
    pub media_id: Option<u32>,
}

/// WebDAV over the user-server client.
struct UserHttp(Arc<UserNet>);

impl sh::Http for UserHttp {
    fn send(
        &self,
        method: &str,
        url: &str,
        headers: Vec<(String, String)>,
        body: Option<Vec<u8>>,
        timeout: Duration,
    ) -> sh::BoxFuture<Result<(u16, Vec<u8>), String>> {
        let net = self.0.clone();
        let request = Request {
            method: method.into(),
            headers,
            body,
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

pub(crate) fn http() -> Result<Arc<dyn sh::Http>, AppError> {
    let net = yorin_net::user::shared().ok_or_else(|| AppError::Network("The network client didn't start".into()))?;
    Ok(Arc::new(UserHttp(net)))
}

pub fn provider_of(source_id: i64) -> String {
    format!("{PROVIDER_PREFIX}{source_id}")
}

/// The source id in a `share:<id>` provider.
pub fn source_of_provider(provider: &str) -> Option<i64> {
    provider.strip_prefix(PROVIDER_PREFIX)?.parse().ok()
}

fn password_account(source_id: i64) -> String {
    format!("share/{source_id}")
}

fn origin(url: &str) -> Option<String> {
    url::Url::parse(url).ok().map(|u| yorin_net::user::origin_of(&u))
}

pub fn records(state: &MediaState) -> Vec<ShareRecord> {
    db::setting(&state.conn(), sh::share::registry_id(), SHARES_KEY)
        .ok()
        .flatten()
        .and_then(|j| serde_json::from_str(&j).ok())
        .unwrap_or_default()
}

fn save_records(state: &MediaState, list: &[ShareRecord]) -> Result<(), AppError> {
    let json = serde_json::to_string(list).map_err(|e| AppError::Db(e.to_string()))?;
    db::set_setting(&state.conn(), sh::share::registry_id(), SHARES_KEY, Some(&json))?;
    Ok(())
}

pub fn record(state: &MediaState, source_id: i64) -> Option<ShareRecord> {
    records(state).into_iter().find(|r| r.source_id == source_id)
}

pub fn is_share(state: &MediaState, source_id: i64) -> bool {
    record(state, source_id).is_some()
}

pub fn name_of(state: &MediaState, source_id: i64) -> Option<String> {
    record(state, source_id).map(|r| r.name)
}

/// The share's origin, when `source_id` is a share: its streams go through a trusted proxy token.
pub fn origin_of_source(state: &MediaState, source_id: i64) -> Option<String> {
    record(state, source_id).and_then(|r| origin(&r.url))
}

/// The client for a share. A share without an account has no password stored, and needs none.
fn client(state: &MediaState, r: &ShareRecord) -> Result<WebDavClient, AppError> {
    let password = state.secrets.get(&password_account(r.source_id));
    if password.is_none() && !r.user_name.is_empty() {
        return Err(AppError::Source(format!(
            "Add {} again in Sources › Servers: its password is gone",
            r.name
        )));
    }
    Ok(WebDavClient::new(
        http()?,
        r.url.clone(),
        r.user_name.clone(),
        password.unwrap_or_default(),
    ))
}

fn client_for(state: &MediaState, source_id: i64) -> Result<(ShareRecord, WebDavClient), AppError> {
    let r = record(state, source_id).ok_or_else(|| AppError::NotFound("This share was removed".into()))?;
    let c = client(state, &r)?;
    Ok((r, c))
}

/// Launch: streams and subtitles from every added share are allowed through the proxy.
pub fn start(state: &MediaState) {
    for r in records(state) {
        if let Some(o) = origin(&r.url) {
            yorin_net::user::trust_origin(&o);
        }
    }
}

fn view(state: &MediaState, r: &ShareRecord) -> MediaShare {
    MediaShare {
        source_id: r.source_id.to_string(),
        provider: provider_of(r.source_id),
        kind: r.kind.clone(),
        kind_name: "WebDAV".into(),
        name: r.name.clone(),
        url: r.url.clone(),
        host: url::Url::parse(&r.url)
            .ok()
            .map(|u| format!("{}{}", u.host_str().unwrap_or_default(), u.path().trim_end_matches('/')))
            .unwrap_or_default(),
        user_name: r.user_name.clone(),
        signed_in: r.user_name.is_empty() || state.secrets.get(&password_account(r.source_id)).is_some(),
    }
}

fn sid(source_id: &str) -> Result<i64, AppError> {
    source_id.parse().map_err(|_| AppError::NotFound(source_id.to_string()))
}

// MARK: commands

#[tauri::command]
#[specta::specta]
pub async fn media_shares(state: St<'_>) -> Result<Vec<MediaShare>, AppError> {
    Ok(records(&state).iter().map(|r| view(&state, r)).collect())
}

/// Checks the share (lists its root with these credentials) and adds it, or updates its password.
#[tauri::command]
#[specta::specta]
pub async fn media_share_add(
    state: St<'_>,
    address: String,
    username: String,
    password: String,
) -> Result<MediaShare, AppError> {
    let base =
        sh::normalize_share_url(&address).ok_or_else(|| AppError::Source(ShareError::InvalidAddress.to_string()))?;
    let user = username.trim().to_string();
    WebDavClient::new(http()?, base.clone(), user.clone(), password.clone())
        .list("/")
        .await?;
    let source_id = sh::source_id("webdav", &base, &user);
    state.secrets.set(
        &password_account(source_id),
        (!user.is_empty() || !password.is_empty()).then_some(password.as_str()),
    );
    let record = ShareRecord {
        source_id,
        kind: "webdav".into(),
        name: sh::share_name(&base),
        url: base.clone(),
        user_name: user,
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

/// Forgets a share and its password. Titles in the library stay.
#[tauri::command]
#[specta::specta]
pub async fn media_share_remove(state: St<'_>, source_id: String) -> Result<(), AppError> {
    let id = sid(&source_id)?;
    state.secrets.set(&password_account(id), None);
    let mut list = records(&state);
    let removed: Vec<ShareRecord> = list.iter().filter(|r| r.source_id == id).cloned().collect();
    list.retain(|r| r.source_id != id);
    save_records(&state, &list)?;
    let servers = super::jellyfin::records(&state);
    for r in removed {
        let still_used = |o: &String| {
            list.iter().any(|x| origin(&x.url).as_ref() == Some(o))
                || servers.iter().any(|x| origin(&x.url).as_ref() == Some(o))
        };
        if let Some(o) = origin(&r.url).filter(|o| !still_used(o)) {
            yorin_net::user::forget_origin(&o);
        }
    }
    Ok(())
}

/// A folder's folders and video files (`path` `/` is the share's root).
#[tauri::command]
#[specta::specta]
pub async fn media_share_folder(
    state: St<'_>,
    source_id: String,
    path: String,
) -> Result<Vec<MediaShareEntry>, AppError> {
    let id = sid(&source_id)?;
    let (_, c) = client_for(&state, id)?;
    let entries = c.list(&path).await?;
    let conn = state.conn();
    Ok(entries
        .into_iter()
        .map(|e| MediaShareEntry {
            title: if e.folder {
                e.name.clone()
            } else {
                sh::file_title(&e.name)
            },
            media_id: (!e.folder)
                .then(|| db::media_by_url(&conn, id, &e.path).ok().flatten().map(|m| m.id as u32))
                .flatten(),
            subtitles: e.subtitles.len() as u32,
            size: e.size.map(|s| s as f64),
            name: e.name,
            path: e.path,
            folder: e.folder,
        })
        .collect())
}

// MARK: hooks for the shared media commands

/// The show page's refresh for a share file: one episode, the file itself.
pub async fn refresh(state: &MediaState, m: &db::MediaRow) -> Result<usize, AppError> {
    let r = record(state, m.source_id).ok_or_else(|| AppError::NotFound("This share was removed".into()))?;
    let name = listing::last_segment(&m.url).to_string();
    let mut conn = state.conn();
    let folder = listing::parent_path(&m.url);
    let stored = StoredMeta {
        facts: vec![
            Fact {
                label: "Watching from".into(),
                value: format!("{} · WebDAV", r.name),
            },
            Fact {
                label: "Folder".into(),
                value: folder,
            },
            Fact {
                label: "File".into(),
                value: name.clone(),
            },
        ],
        ..Default::default()
    };
    db::set_meta_json(&conn, m.id, &serde_json::to_string(&stored).unwrap_or_default())?;
    let rows = vec![db::NetworkEpisode {
        url: m.url.clone(),
        name,
        number: 1.0,
        season: -1.0,
        date_upload: 0,
        filler: false,
        summary: None,
        preview_url: None,
    }];
    Ok(db::sync_episodes(&mut conn, m.id, &rows)?)
}

/// A file's stream: the file with the auth header, plus subtitles with its base name next to it (best effort: one
/// listing of its folder, which also gives the size).
pub async fn streams(state: &MediaState, source_id: i64, path: &str) -> Result<(String, Vec<MediaStream>), AppError> {
    let (r, c) = client_for(state, source_id)?;
    let name = listing::last_segment(path).to_string();
    let sibling = c
        .list(&listing::parent_path(path))
        .await
        .ok()
        .and_then(|list| list.into_iter().find(|e| !e.folder && e.path == path));
    let mut s = MediaStream::new(c.url(path, false));
    s.container = StreamContainer::sniff(&name);
    s.label = Some(name.clone());
    s.kind = StreamKind::Raw;
    s.headers = c.headers().into_iter().collect();
    if let Some(found) = sibling {
        s.subtitles = found
            .subtitles
            .iter()
            .map(|x| {
                let format = listing::extension(&x.name).map(|f| if f == "ssa" { "ass".to_string() } else { f });
                SubtitleRef {
                    url: c.url(&x.path, false),
                    label: x.lang.clone().unwrap_or_else(|| x.name.clone()),
                    lang: x.lang.clone(),
                    format,
                    is_default: None,
                }
            })
            .collect();
    }
    Ok((r.name, vec![s]))
}
