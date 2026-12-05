//! Suwayomi servers (`docs/SUWAYOMI.md`): Android extensions run on a server the user hosts, and each source
//! installed there is a manga source here like any other (Browse, search, the library, library updates, the reader
//! and downloads). `yorin-suwayomi` is the client; this is the server list (the database, no secrets), passwords in
//! the OS keychain (account `suwayomi/<serverId>`), the dispatch the manga commands call for Suwayomi source ids,
//! images with the auth header for the `yorin://` protocol, and the IPC commands of Sources › Servers.
//!
//! A manga's `url` is the server's manga id as text, a chapter's `url` the server's chapter id. The server's source
//! list is stored with its record, so library titles keep their source while the server is offline. Servers usually
//! live on the home network or a tailnet, so requests go through `yorin_net::user::UserNet` and reach that server only.

use std::{
    collections::HashMap,
    sync::{Arc, RwLock},
};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::{AppHandle, Emitter, Runtime, State};
use yorin_db::{manga as db, media as settings, rusqlite::Connection};
use yorin_js::models::{MangasPage, Page, SChapter, SManga};
use yorin_net::Request;
use yorin_suwayomi::{self as sw, BrowseType, ExtensionAction, SuwayomiClient, SuwayomiError};

use super::{commands::EVENT_LIBRARY_CHANGED, MangaState};
use crate::{
    commands::AppError,
    media::{Keychain, Secrets},
};

type St<'a> = State<'a, Arc<MangaState>>;

const SERVERS_KEY: &str = "suwayomi";

impl From<SuwayomiError> for AppError {
    fn from(e: SuwayomiError) -> Self {
        match e {
            SuwayomiError::TimedOut => AppError::Timeout(e.to_string()),
            SuwayomiError::Network(_) => AppError::Network(e.to_string()),
            _ => AppError::Source(e.to_string()),
        }
    }
}

/// A server as stored (no secrets: the password is in the keychain). The shape every platform keeps.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ServerRecord {
    pub server_id: i64,
    pub name: String,
    pub url: String,
    pub user_name: String,
    pub added_at: i64,
    #[serde(default)]
    pub sources: Vec<sw::Source>,
}

/// The server list, its source index and the passwords read so far (the keychain is slow, and covers ask often).
#[derive(Default)]
pub struct Servers {
    records: RwLock<Vec<ServerRecord>>,
    /// Yorin source id → (server id, the server's source id).
    index: RwLock<HashMap<i64, (i64, String)>>,
    passwords: RwLock<HashMap<i64, Option<String>>>,
}

/// The id the server list is kept under (`desktop_media_setting`).
fn registry_id() -> i64 {
    yorin_shares::source_id("suwayomi", "servers", "")
}

fn password_account(server_id: i64) -> String {
    format!("suwayomi/{server_id}")
}

impl Servers {
    pub fn load(conn: &Connection) -> Self {
        let list: Vec<ServerRecord> = settings::setting(conn, registry_id(), SERVERS_KEY)
            .ok()
            .flatten()
            .and_then(|j| serde_json::from_str(&j).ok())
            .unwrap_or_default();
        let s = Self::default();
        s.replace(list);
        s
    }

    fn replace(&self, list: Vec<ServerRecord>) {
        let mut index = HashMap::new();
        for r in &list {
            for src in &r.sources {
                index.insert(sw::source_id(r.server_id, &src.id), (r.server_id, src.id.clone()));
            }
        }
        *self.index.write().unwrap_or_else(|e| e.into_inner()) = index;
        *self.records.write().unwrap_or_else(|e| e.into_inner()) = list;
    }

    pub fn records(&self) -> Vec<ServerRecord> {
        self.records.read().unwrap_or_else(|e| e.into_inner()).clone()
    }

    pub fn server(&self, server_id: i64) -> Option<ServerRecord> {
        self.records
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .iter()
            .find(|r| r.server_id == server_id)
            .cloned()
    }

    /// The server and source behind a Yorin source id, when it is a Suwayomi source.
    pub fn lookup(&self, source_id: i64) -> Option<(ServerRecord, sw::Source)> {
        let (server_id, remote) = self
            .index
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .get(&source_id)
            .cloned()?;
        let server = self.server(server_id)?;
        let source = server.sources.iter().find(|s| s.id == remote)?.clone();
        Some((server, source))
    }

    pub fn is_source(&self, source_id: i64) -> bool {
        self.index
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .contains_key(&source_id)
    }

    fn password(&self, server_id: i64) -> Option<String> {
        if let Some(p) = self.passwords.read().unwrap_or_else(|e| e.into_inner()).get(&server_id) {
            return p.clone();
        }
        let p = Keychain.get(&password_account(server_id));
        self.passwords
            .write()
            .unwrap_or_else(|e| e.into_inner())
            .insert(server_id, p.clone());
        p
    }

    fn set_password(&self, server_id: i64, password: Option<&str>) {
        Keychain.set(&password_account(server_id), password);
        self.passwords
            .write()
            .unwrap_or_else(|e| e.into_inner())
            .insert(server_id, password.map(String::from));
    }

    /// The client for a server. A server without a user name has no password, and needs none.
    pub fn client(&self, r: &ServerRecord) -> Result<SuwayomiClient, AppError> {
        let password = if r.user_name.is_empty() {
            None
        } else {
            Some(self.password(r.server_id).ok_or_else(|| {
                AppError::Source(format!(
                    "Add {} again in Sources › Servers: its password is gone",
                    r.name
                ))
            })?)
        };
        Ok(SuwayomiClient::new(
            crate::media::shares::http()?,
            r.url.clone(),
            r.user_name.clone(),
            password.unwrap_or_default(),
        ))
    }
}

fn save(state: &MangaState, list: Vec<ServerRecord>) -> Result<(), AppError> {
    let json = serde_json::to_string(&list).map_err(|e| AppError::Db(e.to_string()))?;
    {
        let conn = state.conn();
        settings::set_setting(&conn, registry_id(), SERVERS_KEY, Some(&json))?;
        for r in &list {
            for s in &r.sources {
                let _ = db::remember_source(&conn, sw::source_id(r.server_id, &s.id), &s.name, &s.lang);
            }
        }
    }
    state.suwayomi.replace(list);
    Ok(())
}

fn lookup(state: &MangaState, source_id: i64) -> Result<(ServerRecord, sw::Source, SuwayomiClient), AppError> {
    let (server, source) = state
        .suwayomi
        .lookup(source_id)
        .ok_or_else(|| AppError::NotFound(format!("Source {source_id} is not installed")))?;
    let client = state.suwayomi.client(&server)?;
    Ok((server, source, client))
}

fn remote_id(url: &str) -> Result<i64, AppError> {
    url.trim()
        .parse()
        .map_err(|_| AppError::NotFound(format!("Not a Suwayomi id: {url}")))
}

// MARK: the manga side's dispatch

pub fn smanga(m: &sw::Manga) -> SManga {
    SManga {
        url: m.url.clone(),
        title: m.title.clone(),
        artist: m.artist.clone(),
        author: m.author.clone(),
        description: m.description.clone(),
        genre: m.genre.clone(),
        status: m.status,
        thumbnail_url: m.thumbnail_url.clone(),
        update_strategy: 0,
        initialized: m.initialized,
    }
}

/// Popular, latest or search results of a Suwayomi source (`page` from 1).
pub async fn browse(
    state: &MangaState,
    source_id: i64,
    kind: BrowseType,
    page: u32,
    query: Option<&str>,
) -> Result<MangasPage, AppError> {
    let (_, source, client) = lookup(state, source_id)?;
    let result = client.browse(&source.id, kind, page, query).await?;
    Ok(MangasPage {
        mangas: result.mangas.iter().map(smanga).collect(),
        has_next_page: result.has_next_page,
    })
}

/// A title's details (when asked for) and its chapters, newest first.
pub async fn manga_update(
    state: &MangaState,
    source_id: i64,
    manga_url: &str,
    details: bool,
) -> Result<(Option<SManga>, Vec<SChapter>), AppError> {
    let (_, _, client) = lookup(state, source_id)?;
    let id = remote_id(manga_url)?;
    let manga = if details {
        Some(smanga(&client.manga(id).await?))
    } else {
        None
    };
    let chapters = client
        .chapters(id)
        .await?
        .into_iter()
        .map(|c| SChapter {
            url: c.url,
            name: c.name,
            date_upload: c.date_upload as f64,
            chapter_number: c.chapter_number,
            scanlator: c.scanlator,
        })
        .collect();
    Ok((manga, chapters))
}

/// A chapter's pages: each image URL on the server (fetched with the auth header by [`image`]).
pub async fn pages(state: &MangaState, source_id: i64, chapter_url: &str) -> Result<Vec<Page>, AppError> {
    let (_, _, client) = lookup(state, source_id)?;
    Ok(client
        .pages(remote_id(chapter_url)?)
        .await?
        .into_iter()
        .enumerate()
        .map(|(i, url)| Page {
            index: i as i32,
            url: url.clone(),
            image_url: Some(url),
        })
        .collect())
}

/// The title's page in the server's web UI.
pub fn web_url(state: &MangaState, source_id: i64, manga_url: &str) -> Option<String> {
    let (server, _) = state.suwayomi.lookup(source_id)?;
    Some(format!("{}/manga/{}", server.url, manga_url))
}

/// "Sample Comics (Suwayomi · Home server)".
pub fn source_label(state: &MangaState, source_id: i64) -> Option<String> {
    let (server, source) = state.suwayomi.lookup(source_id)?;
    Some(format!("{} (Suwayomi · {})", source.display_name, server.name))
}

/// An image on a server (a cover, a page, an icon), with the auth header. The header only ever goes to the server
/// itself: a URL elsewhere is refused.
pub async fn fetch_image(state: &MangaState, server: &ServerRecord, url: &str) -> Result<Vec<u8>, AppError> {
    if !(url == server.url || url.starts_with(&format!("{}/", server.url))) {
        return Err(AppError::NotFound("not on the server".into()));
    }
    let client = state.suwayomi.client(server)?;
    let net = yorin_net::user::shared().ok_or_else(|| AppError::Network("The network client didn't start".into()))?;
    let resp = net
        .send(Request {
            headers: client.headers(),
            ..Request::get(url)
        })
        .await?;
    match resp.status {
        200..=299 => Ok(resp.body.to_vec()),
        401 | 403 => Err(AppError::Source(SuwayomiError::Unauthorized.to_string())),
        404 => Err(AppError::NotFound(url.to_string())),
        s => Err(AppError::Source(SuwayomiError::Http(s).to_string())),
    }
}

/// An image of a Suwayomi source's title or chapter.
pub async fn source_image(state: &MangaState, source_id: i64, url: &str) -> Result<Vec<u8>, AppError> {
    let (server, _) = state
        .suwayomi
        .lookup(source_id)
        .ok_or_else(|| AppError::NotFound(format!("Source {source_id} is not installed")))?;
    fetch_image(state, &server, url).await
}

/// `yorin://suwayomi/<serverId>?u=<url>`: an icon on the server, through the protocol (it needs the auth header).
pub fn icon_url(server: &ServerRecord, path: Option<&str>) -> Option<String> {
    let url = sw::absolute(&server.url, path?)?;
    Some(format!(
        "{}suwayomi/{}?u={}",
        MangaState::asset_base(),
        server.server_id,
        url::form_urlencoded::byte_serialize(url.as_bytes()).collect::<String>()
    ))
}

// MARK: IPC

/// A source on a server, as the server page lists it.
#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SuwayomiSource {
    /// The Yorin source id (the manga source page is `/sources/<id>`).
    pub id: String,
    pub remote_id: String,
    pub name: String,
    pub lang: String,
    pub display_name: String,
    pub icon_url: Option<String>,
    pub nsfw: bool,
    pub supports_latest: bool,
}

/// A server as Sources › Servers shows it.
#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SuwayomiServer {
    pub server_id: String,
    pub name: String,
    pub url: String,
    /// Host and path, for the quiet line under the name.
    pub host: String,
    pub user_name: String,
    /// False when the keychain lost the password: add the server again.
    pub signed_in: bool,
    pub sources: Vec<SuwayomiSource>,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SuwayomiAbout {
    pub name: String,
    pub version: String,
    pub build_type: String,
    /// The address as it will be stored.
    pub url: String,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SuwayomiExtension {
    pub pkg_name: String,
    pub name: String,
    pub lang: String,
    pub version_name: String,
    pub icon_url: Option<String>,
    pub installed: bool,
    pub has_update: bool,
    pub obsolete: bool,
    pub nsfw: bool,
}

fn view(state: &MangaState, r: &ServerRecord) -> SuwayomiServer {
    SuwayomiServer {
        server_id: r.server_id.to_string(),
        name: r.name.clone(),
        url: r.url.clone(),
        host: r.url.split_once("://").map(|(_, h)| h.to_string()).unwrap_or_default(),
        user_name: r.user_name.clone(),
        signed_in: r.user_name.is_empty() || state.suwayomi.password(r.server_id).is_some(),
        sources: r
            .sources
            .iter()
            .map(|s| SuwayomiSource {
                id: sw::source_id(r.server_id, &s.id).to_string(),
                remote_id: s.id.clone(),
                name: s.name.clone(),
                lang: s.lang.clone(),
                display_name: s.display_name.clone(),
                icon_url: icon_url(r, s.icon_url.as_deref()),
                nsfw: s.is_nsfw,
                supports_latest: s.supports_latest,
            })
            .collect(),
    }
}

fn server_of(state: &MangaState, server_id: &str) -> Result<ServerRecord, AppError> {
    server_id
        .parse()
        .ok()
        .and_then(|id| state.suwayomi.server(id))
        .ok_or_else(|| AppError::NotFound("This server was removed".into()))
}

fn base_of(address: &str) -> Result<String, AppError> {
    sw::normalize_url(address).ok_or_else(|| AppError::Source(SuwayomiError::InvalidAddress.to_string()))
}

fn changed<R: Runtime>(app: &AppHandle<R>) {
    let _ = app.emit(EVENT_LIBRARY_CHANGED, ());
}

#[tauri::command]
#[specta::specta]
pub async fn suwayomi_servers(state: St<'_>) -> Result<Vec<SuwayomiServer>, AppError> {
    Ok(state.suwayomi.records().iter().map(|r| view(&state, r)).collect())
}

/// "Test connection": the server's name and version with these credentials. Nothing is stored.
#[tauri::command]
#[specta::specta]
pub async fn suwayomi_test(address: String, username: String, password: String) -> Result<SuwayomiAbout, AppError> {
    let base = base_of(&address)?;
    let about = SuwayomiClient::new(crate::media::shares::http()?, base.clone(), username.trim(), password)
        .about()
        .await?;
    Ok(SuwayomiAbout {
        name: about.name,
        version: about.version,
        build_type: about.build_type,
        url: base,
    })
}

/// Checks the server (its name, then its sources) and adds it, or updates its name and password.
#[tauri::command]
#[specta::specta]
pub async fn suwayomi_add<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    name: String,
    address: String,
    username: String,
    password: String,
) -> Result<SuwayomiServer, AppError> {
    let base = base_of(&address)?;
    let user = username.trim().to_string();
    let client = SuwayomiClient::new(
        crate::media::shares::http()?,
        base.clone(),
        user.clone(),
        password.clone(),
    );
    client.about().await?;
    let sources = client.sources().await?;
    let server_id = sw::server_id(&base, &user);
    state
        .suwayomi
        .set_password(server_id, (!user.is_empty()).then_some(password.as_str()));
    let mut list = state.suwayomi.records();
    let name = match name.trim() {
        "" => yorin_shares::share_name(&base),
        n => n.to_string(),
    };
    let added_at = list
        .iter()
        .find(|r| r.server_id == server_id)
        .map(|r| r.added_at)
        .unwrap_or_else(db::now_ms);
    let record = ServerRecord {
        server_id,
        name,
        url: base,
        user_name: user,
        added_at,
        sources,
    };
    list.retain(|r| r.server_id != server_id);
    list.push(record.clone());
    save(&state, list)?;
    changed(&app);
    Ok(view(&state, &record))
}

/// Forgets a server and its password. Library titles stay (a missing source until it is added again).
#[tauri::command]
#[specta::specta]
pub async fn suwayomi_remove<R: Runtime>(app: AppHandle<R>, state: St<'_>, server_id: String) -> Result<(), AppError> {
    let r = server_of(&state, &server_id)?;
    state.suwayomi.set_password(r.server_id, None);
    let list = state
        .suwayomi
        .records()
        .into_iter()
        .filter(|x| x.server_id != r.server_id)
        .collect();
    save(&state, list)?;
    changed(&app);
    Ok(())
}

async fn reread_sources(state: &MangaState, r: ServerRecord) -> Result<ServerRecord, AppError> {
    let sources = state.suwayomi.client(&r)?.sources().await?;
    let mut list = state.suwayomi.records();
    let updated = ServerRecord { sources, ..r };
    if let Some(x) = list.iter_mut().find(|x| x.server_id == updated.server_id) {
        *x = updated.clone();
    }
    save(state, list)?;
    Ok(updated)
}

/// Re-reads the server's sources (the server page does this when it opens).
#[tauri::command]
#[specta::specta]
pub async fn suwayomi_refresh_sources<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    server_id: String,
) -> Result<SuwayomiServer, AppError> {
    let r = server_of(&state, &server_id)?;
    let r = reread_sources(&state, r).await?;
    changed(&app);
    Ok(view(&state, &r))
}

/// The server's extensions; `refresh` re-reads its extension repositories first.
#[tauri::command]
#[specta::specta]
pub async fn suwayomi_extensions(
    state: St<'_>,
    server_id: String,
    refresh: bool,
) -> Result<Vec<SuwayomiExtension>, AppError> {
    let r = server_of(&state, &server_id)?;
    let list = state.suwayomi.client(&r)?.extensions(refresh).await?;
    Ok(list
        .into_iter()
        .map(|e| SuwayomiExtension {
            icon_url: icon_url(&r, e.icon_url.as_deref()),
            pkg_name: e.pkg_name,
            name: e.name,
            lang: e.lang,
            version_name: e.version_name,
            installed: e.is_installed,
            has_update: e.has_update,
            obsolete: e.is_obsolete,
            nsfw: e.is_nsfw,
        })
        .collect())
}

/// Installs (`install`), updates (`update`) or removes (`uninstall`) an extension on the server, then re-reads its
/// sources.
#[tauri::command]
#[specta::specta]
pub async fn suwayomi_extension_action<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    server_id: String,
    pkg_name: String,
    action: String,
) -> Result<SuwayomiServer, AppError> {
    let action = ExtensionAction::parse(&action).ok_or_else(|| AppError::NotFound(action.clone()))?;
    let r = server_of(&state, &server_id)?;
    state.suwayomi.client(&r)?.extension_action(&pkg_name, action).await?;
    let r = reread_sources(&state, r).await?;
    changed(&app);
    Ok(view(&state, &r))
}
