//! Manga IPC commands (`src/lib/api/types.ts` is the TypeScript side of every shape here).

use std::{collections::HashSet, sync::Arc};

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::{AppHandle, Emitter, Manager, Runtime, State};
use yorin_core::library_update::{self as lu, Zone};
use yorin_db::manga::{self as db, ChapterRow, LibraryEntry, NetworkChapter, NetworkManga};
use yorin_js::models::{MangasPage, Page, SChapter, SManga};

use super::{
    aidoku, local::LocalImportResult, protocol::icon_url, repo_base, suwayomi, IndexSource, LibraryUpdateError,
    LibraryUpdateProgress, MangaState, LOCAL_SOURCE_ID,
};
use crate::commands::AppError;
use yorin_suwayomi::BrowseType;

type St<'a> = State<'a, Arc<MangaState>>;

pub const EVENT_LIBRARY_UPDATE: &str = "library-update";
pub const EVENT_LIBRARY_CHANGED: &str = "library-changed";

fn changed<R: Runtime>(app: &AppHandle<R>) {
    let _ = app.emit(EVENT_LIBRARY_CHANGED, ());
    crate::account::nudge(app);
}

fn sid(s: &str) -> Result<i64, AppError> {
    s.parse()
        .map_err(|_| AppError::NotFound(format!("Invalid source id {s}")))
}

// MARK: repos and extensions

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct Repo {
    pub url: String,
    pub name: String,
    pub extension_count: u32,
    pub added_at: f64,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ExtensionInfo {
    pub pkg: String,
    pub name: String,
    pub lang: String,
    pub nsfw: bool,
    pub version_code: f64,
    pub version_name: String,
    pub icon_url: Option<String>,
    pub repo_url: String,
    pub installed: bool,
    pub installed_version: Option<f64>,
    pub has_update: bool,
    pub broken: Option<String>,
    pub sources: Vec<IndexSource>,
}

fn repo_name(url: &str) -> String {
    // "https://raw.githubusercontent.com/<owner>/<repo>/…" → "<owner>/<repo>"; else the host.
    let u = url::Url::parse(url).ok();
    let segs: Vec<String> = u
        .as_ref()
        .and_then(|u| u.path_segments().map(|s| s.map(String::from).collect()))
        .unwrap_or_default();
    match u.as_ref().and_then(|u| u.host_str()) {
        Some("raw.githubusercontent.com") if segs.len() >= 2 => format!("{}/{}", segs[0], segs[1]),
        Some(h) => h.to_string(),
        None => url.to_string(),
    }
}

#[tauri::command]
#[specta::specta]
pub async fn repos_list(state: St<'_>) -> Result<Vec<Repo>, AppError> {
    let rows = db::repos(&state.conn())?;
    let indexes = state.indexes.read().unwrap_or_else(|e| e.into_inner()).clone();
    Ok(rows
        .into_iter()
        .map(|r| Repo {
            extension_count: indexes.get(&r.url).map(|i| i.len() as u32).unwrap_or(0),
            url: r.url,
            name: r.name,
            added_at: r.added_at,
        })
        .collect())
}

#[tauri::command]
#[specta::specta]
pub async fn repo_add(state: St<'_>, url: String) -> Result<Repo, AppError> {
    let url = url.trim().to_string();
    let url = if url.ends_with(".json") {
        url
    } else {
        format!("{}/index.json", url.trim_end_matches('/'))
    };
    let entries = state.fetch_index(&url).await?;
    let row = db::add_repo(&state.conn(), &url, &repo_name(&url))?;
    Ok(Repo {
        url: row.url,
        name: row.name,
        extension_count: entries.len() as u32,
        added_at: row.added_at,
    })
}

#[tauri::command]
#[specta::specta]
pub async fn repo_remove(state: St<'_>, url: String) -> Result<(), AppError> {
    db::remove_repo(&state.conn(), &url)?;
    state.indexes.write().unwrap_or_else(|e| e.into_inner()).remove(&url);
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn extensions_list(state: St<'_>, refresh: bool) -> Result<Vec<ExtensionInfo>, AppError> {
    let repos = db::repos(&state.conn())?;
    for r in &repos {
        let missing = !state
            .indexes
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .contains_key(&r.url);
        if refresh || missing {
            // A repo that can't be reached keeps its last index (or none); installed extensions still list.
            let _ = state.fetch_index(&r.url).await;
        }
    }
    let installed = db::installed_extensions(&state.conn())?;
    let broken = state.broken.read().unwrap_or_else(|e| e.into_inner()).clone();
    let indexes = state.indexes.read().unwrap_or_else(|e| e.into_inner()).clone();
    let mut out: Vec<ExtensionInfo> = vec![];
    let mut seen = HashSet::new();
    for r in &repos {
        for e in indexes.get(&r.url).into_iter().flatten() {
            if !seen.insert(e.pkg.clone()) {
                continue;
            }
            let inst = installed.iter().find(|i| i.pkg == e.pkg);
            out.push(ExtensionInfo {
                pkg: e.pkg.clone(),
                name: e.name.clone(),
                lang: e.lang.clone(),
                nsfw: e.nsfw(),
                version_code: e.version_code as f64,
                version_name: e.version_name.clone(),
                icon_url: icon_url(
                    e.icon
                        .as_ref()
                        .map(|i| match i.starts_with("http") {
                            true => i.clone(),
                            false => format!("{}{i}", repo_base(&r.url)),
                        })
                        .as_deref(),
                ),
                repo_url: r.url.clone(),
                installed: inst.is_some(),
                installed_version: inst.map(|i| i.version_code as f64),
                has_update: inst.is_some_and(|i| i.version_code < e.version_code),
                broken: broken.get(&e.pkg).cloned(),
                sources: e.sources.clone(),
            });
        }
    }
    for i in installed.iter().filter(|i| !seen.contains(&i.pkg)) {
        out.push(ExtensionInfo {
            pkg: i.pkg.clone(),
            name: i.name.clone(),
            lang: i.lang.clone(),
            nsfw: i.nsfw,
            version_code: i.version_code as f64,
            version_name: i.version_name.clone(),
            icon_url: icon_url(i.icon_url.as_deref()),
            repo_url: i.repo_url.clone(),
            installed: true,
            installed_version: Some(i.version_code as f64),
            has_update: false,
            broken: broken.get(&i.pkg).cloned(),
            sources: serde_json::from_str(&i.sources_json).unwrap_or_default(),
        });
    }
    out.sort_by(|a, b| {
        b.installed
            .cmp(&a.installed)
            .then(a.name.to_lowercase().cmp(&b.name.to_lowercase()))
    });
    Ok(out)
}

#[tauri::command]
#[specta::specta]
pub async fn extension_install(state: St<'_>, pkg: String, repo_url: String) -> Result<ExtensionInfo, AppError> {
    state.install(&pkg, &repo_url).await?;
    extensions_list(state, false)
        .await?
        .into_iter()
        .find(|e| e.pkg == pkg)
        .ok_or(AppError::NotFound(pkg))
}

#[tauri::command]
#[specta::specta]
pub async fn extension_uninstall(state: St<'_>, pkg: String) -> Result<(), AppError> {
    state.uninstall(&pkg)
}

// MARK: sources and browsing

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SourceInfo {
    pub id: String,
    pub name: String,
    pub lang: String,
    pub base_url: String,
    pub supports_latest: bool,
    pub pkg: String,
    pub icon_url: Option<String>,
    pub nsfw: bool,
    pub is_local: bool,
    /// A source on a Suwayomi server: the server's id and name ("Suwayomi · <name>").
    pub server_id: Option<String>,
    pub server_name: Option<String>,
    /// An Aidoku source with a settings screen (`aidoku_settings`).
    pub has_settings: bool,
}

#[tauri::command]
#[specta::specta]
pub async fn sources_list(state: St<'_>) -> Result<Vec<SourceInfo>, AppError> {
    let mut out: Vec<SourceInfo> = state
        .sources
        .read()
        .unwrap_or_else(|e| e.into_inner())
        .iter()
        .map(|(id, (ext, idx))| {
            let s = &ext.ext.sources[*idx].info;
            SourceInfo {
                id: id.to_string(),
                name: s.name.clone(),
                lang: s.lang.clone(),
                base_url: s.base_url.clone(),
                supports_latest: s.supports_latest,
                pkg: ext.info.pkg.clone(),
                icon_url: icon_url(ext.info.icon_url.as_deref()),
                nsfw: ext.info.nsfw,
                is_local: false,
                server_id: None,
                server_name: None,
                has_settings: false,
            }
        })
        .collect();
    let icons: std::collections::HashMap<String, Option<String>> = db::installed_extensions(&state.conn())?
        .into_iter()
        .map(|e| (e.pkg, e.icon_url))
        .collect();
    out.extend(state.aidoku.all().iter().map(|s| {
        let pkg = format!("{}{}", aidoku::PKG_PREFIX, s.info.id);
        SourceInfo {
            id: s.id.to_string(),
            name: s.name.clone(),
            lang: s.lang.clone(),
            base_url: s.base_url.clone(),
            supports_latest: s.supports_latest,
            icon_url: icon_url(icons.get(&pkg).cloned().flatten().as_deref()),
            pkg,
            nsfw: s.nsfw,
            is_local: false,
            server_id: None,
            server_name: None,
            has_settings: !s.settings.is_empty(),
        }
    }));
    out.sort_by(|a, b| {
        a.lang
            .cmp(&b.lang)
            .then(a.name.to_lowercase().cmp(&b.name.to_lowercase()))
    });
    for r in state.suwayomi.records() {
        for s in &r.sources {
            out.push(SourceInfo {
                id: yorin_suwayomi::source_id(r.server_id, &s.id).to_string(),
                name: s.name.clone(),
                lang: s.lang.clone(),
                base_url: r.url.clone(),
                supports_latest: s.supports_latest,
                pkg: format!("suwayomi:{}", r.server_id),
                icon_url: super::suwayomi::icon_url(&r, s.icon_url.as_deref()),
                nsfw: s.is_nsfw,
                is_local: false,
                server_id: Some(r.server_id.to_string()),
                server_name: Some(r.name.clone()),
                has_settings: false,
            });
        }
    }
    out.insert(
        0,
        SourceInfo {
            id: LOCAL_SOURCE_ID.to_string(),
            name: "Local".into(),
            lang: String::new(),
            base_url: String::new(),
            supports_latest: false,
            pkg: "local".into(),
            icon_url: None,
            nsfw: false,
            is_local: true,
            server_id: None,
            server_name: None,
            has_settings: false,
        },
    );
    Ok(out)
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MangaCard {
    pub id: u32,
    pub source_id: String,
    pub url: String,
    pub title: String,
    pub thumbnail_url: Option<String>,
    pub in_library: bool,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct BrowsePage {
    pub mangas: Vec<MangaCard>,
    pub has_next_page: bool,
}

fn network(m: &SManga) -> NetworkManga {
    NetworkManga {
        url: m.url.clone(),
        title: m.title.clone(),
        artist: m.artist.clone(),
        author: m.author.clone(),
        description: m.description.clone(),
        genre: m.genre.clone(),
        status: m.status,
        thumbnail_url: m.thumbnail_url.clone(),
        update_strategy: m.update_strategy,
    }
}

fn to_page(state: &MangaState, source: i64, page: MangasPage) -> Result<BrowsePage, AppError> {
    let conn = state.conn();
    let mangas = page
        .mangas
        .iter()
        .map(|m| {
            let row = db::network_to_local(&conn, source, &network(m))?;
            Ok(MangaCard {
                thumbnail_url: MangaState::cover_url(row.id, row.thumbnail_url.as_deref()),
                id: row.id,
                source_id: row.source_id,
                url: row.url,
                title: row.title,
                in_library: row.favorite,
            })
        })
        .collect::<Result<Vec<_>, AppError>>()?;
    Ok(BrowsePage {
        mangas,
        has_next_page: page.has_next_page,
    })
}

fn local_page(state: &MangaState, query: &str) -> Result<BrowsePage, AppError> {
    let lib = db::library(&state.conn())?;
    let q = query.to_lowercase();
    let mangas = lib
        .into_iter()
        .filter(|e| e.source_id == "0" && (q.is_empty() || e.title.to_lowercase().contains(&q)))
        .map(|e| MangaCard {
            thumbnail_url: MangaState::cover_url(e.id, e.thumbnail_url.as_deref()),
            id: e.id,
            source_id: e.source_id,
            url: String::new(),
            title: e.title,
            in_library: true,
        })
        .collect();
    Ok(BrowsePage {
        mangas,
        has_next_page: false,
    })
}

#[tauri::command]
#[specta::specta]
pub async fn source_popular(state: St<'_>, source_id: String, page: u32) -> Result<BrowsePage, AppError> {
    let id = sid(&source_id)?;
    if id == LOCAL_SOURCE_ID {
        return local_page(&state, "");
    }
    if state.suwayomi.is_source(id) {
        let result = suwayomi::browse(&state, id, BrowseType::Popular, page, None).await?;
        return to_page(&state, id, result);
    }
    if state.aidoku.is_source(id) {
        let result = aidoku::browse(&state, id, BrowseType::Popular, page, "", &serde_json::Value::Null).await?;
        return to_page(&state, id, result);
    }
    let (ext, idx) = state.source(id)?;
    let result = ext.ext.popular(idx, page).await?;
    to_page(&state, id, result)
}

#[tauri::command]
#[specta::specta]
pub async fn source_latest(state: St<'_>, source_id: String, page: u32) -> Result<BrowsePage, AppError> {
    let id = sid(&source_id)?;
    if id == LOCAL_SOURCE_ID {
        return local_page(&state, "");
    }
    if state.suwayomi.is_source(id) {
        let result = suwayomi::browse(&state, id, BrowseType::Latest, page, None).await?;
        return to_page(&state, id, result);
    }
    if state.aidoku.is_source(id) {
        let result = aidoku::browse(&state, id, BrowseType::Latest, page, "", &serde_json::Value::Null).await?;
        return to_page(&state, id, result);
    }
    let (ext, idx) = state.source(id)?;
    let result = ext.ext.latest(idx, page).await?;
    to_page(&state, id, result)
}

#[tauri::command]
#[specta::specta]
pub async fn source_search(
    state: St<'_>,
    source_id: String,
    page: u32,
    query: String,
    filters_json: Option<String>,
) -> Result<BrowsePage, AppError> {
    let filters: serde_json::Value = filters_json
        .and_then(|f| serde_json::from_str(&f).ok())
        .unwrap_or_default();
    search_page(&state, sid(&source_id)?, page, &query, &filters).await
}

/// One page of a source's search results (stored as browse rows, as `source_search`).
pub async fn search_page(
    state: &MangaState,
    id: i64,
    page: u32,
    query: &str,
    filters: &serde_json::Value,
) -> Result<BrowsePage, AppError> {
    if id == LOCAL_SOURCE_ID {
        return local_page(state, query);
    }
    if state.suwayomi.is_source(id) {
        // Suwayomi's search takes a query; a blank one lists popular titles.
        let (kind, q) = match query.trim() {
            "" => (BrowseType::Popular, None),
            q => (BrowseType::Search, Some(q)),
        };
        let result = suwayomi::browse(state, id, kind, page, q).await?;
        return to_page(state, id, result);
    }
    if state.aidoku.is_source(id) {
        let result = aidoku::browse(state, id, BrowseType::Search, page, query, filters).await?;
        return to_page(state, id, result);
    }
    let (ext, idx) = state.source(id)?;
    let result = ext.ext.search(idx, page, query, filters).await?;
    to_page(state, id, result)
}

#[tauri::command]
#[specta::specta]
/// The SDK's filter list as JSON text (passed back unchanged, with the user's state, to `source_search`).
pub async fn source_filters(state: St<'_>, source_id: String) -> Result<String, AppError> {
    let id = sid(&source_id)?;
    if id == LOCAL_SOURCE_ID || state.suwayomi.is_source(id) {
        return Ok("[]".into());
    }
    if state.aidoku.is_source(id) {
        return aidoku::filters(&state, id).await;
    }
    let (ext, idx) = state.source(id)?;
    Ok(ext.ext.filters(idx).await?.to_string())
}

// MARK: manga page

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MangaDetails {
    pub id: u32,
    pub source_id: String,
    pub source_name: String,
    pub url: String,
    pub web_url: Option<String>,
    pub title: String,
    pub author: Option<String>,
    pub artist: Option<String>,
    pub description: Option<String>,
    pub genres: Vec<String>,
    pub status: i32,
    pub thumbnail_url: Option<String>,
    pub in_library: bool,
    pub category_ids: Vec<u32>,
    pub initialized: bool,
    pub last_update: Option<f64>,
    pub date_added: Option<f64>,
}

#[tauri::command]
#[specta::specta]
pub async fn manga_get(state: St<'_>, id: u32) -> Result<MangaDetails, AppError> {
    let conn = state.conn();
    let m = db::manga(&conn, id as i64)?.ok_or_else(|| AppError::NotFound(format!("manga {id}")))?;
    let source: i64 = m.source_id.parse().unwrap_or(-1);
    let base = if source == LOCAL_SOURCE_ID {
        None
    } else {
        state
            .source(source)
            .ok()
            .map(|(e, i)| e.ext.sources[i].info.base_url.clone())
            .or_else(|| state.aidoku.get(source).map(|s| s.base_url.clone()))
    };
    let web_url = base
        .as_ref()
        .map(|b| {
            if m.url.starts_with("http") {
                m.url.clone()
            } else if state.aidoku.is_source(source) && !m.url.starts_with('/') {
                // An Aidoku key that isn't a path: the site itself.
                b.clone()
            } else {
                format!("{}{}", b.trim_end_matches('/'), m.url)
            }
        })
        .or_else(|| suwayomi::web_url(&state, source, &m.url));
    let source_name = match suwayomi::source_label(&state, source) {
        Some(label) => label,
        None => db::source_name(&conn, source)?.unwrap_or_else(|| m.source_id.clone()),
    };
    Ok(MangaDetails {
        id: m.id,
        source_name,
        source_id: m.source_id.clone(),
        web_url,
        genres: m
            .genre
            .as_deref()
            .unwrap_or_default()
            .split(',')
            .map(|g| g.trim().to_string())
            .filter(|g| !g.is_empty())
            .collect(),
        thumbnail_url: MangaState::cover_url(m.id, m.thumbnail_url.as_deref()),
        in_library: m.favorite,
        category_ids: db::category_ids(&conn, id as i64)?,
        url: m.url,
        title: m.title,
        author: m.author,
        artist: m.artist,
        description: m.description,
        status: m.status,
        initialized: m.initialized,
        last_update: m.last_update,
        date_added: m.date_added,
    })
}

fn chapter_net(c: &yorin_js::models::SChapter) -> NetworkChapter {
    NetworkChapter {
        url: c.url.clone(),
        name: c.name.clone(),
        date_upload: c.date_upload as i64,
        chapter_number: c.chapter_number as f32,
        scanlator: c.scanlator.clone(),
    }
}

/// Details and chapters from the source, merged into the database. Returns the count of new chapters. `manual` is a
/// refresh the user asked for on the title (the phone's `manualFetch`): it works out the next expected release again
/// even when nothing changed.
pub async fn refresh(state: &MangaState, id: u32, details: bool, manual: bool) -> Result<u32, AppError> {
    let m = db::manga(&state.conn(), id as i64)?.ok_or_else(|| AppError::NotFound(format!("manga {id}")))?;
    let source: i64 = m.source_id.parse().unwrap_or(-1);
    if source == LOCAL_SOURCE_ID {
        return Ok(state.register_local_title(&m.url)? as u32);
    }
    let fetch_details = details || !m.initialized;
    let (details, found) = if state.suwayomi.is_source(source) {
        suwayomi::manga_update(state, source, &m.url, fetch_details).await?
    } else if state.aidoku.is_source(source) {
        aidoku::manga_update(state, source, &smanga_of(&m), fetch_details).await?
    } else {
        let update = source_update(state, source, &m, fetch_details).await?;
        (fetch_details.then_some(update.manga), update.chapters)
    };
    if let Some(manga) = &details {
        db::update_details(&state.conn(), id as i64, &network(manga))?;
    }
    if found.is_empty() {
        return Ok(0);
    }
    let chapters: Vec<NetworkChapter> = found.iter().map(chapter_net).collect();
    let row = db::manga(&state.conn(), id as i64)?.expect("manga");
    let mut conn = state.conn();
    let before = db::chapter_count(&conn, id as i64)?;
    let added = db::sync_chapters(&mut conn, &row, &chapters, db::now_ms())?;
    let changed = added > 0 || db::chapter_count(&conn, id as i64)? != before;
    reschedule(&conn, id as i64, before > 0 && added > 0, changed, manual, db::now_ms())?;
    Ok(added as u32)
}

/// Details (when asked for) and chapters through an installed extension.
async fn source_update(
    state: &MangaState,
    source: i64,
    m: &db::MangaRow,
    details: bool,
) -> Result<yorin_js::models::MangaUpdate, AppError> {
    let (ext, idx) = state.source(source)?;
    Ok(ext.ext.manga_update(idx, &smanga_of(m), &[], details, true).await?)
}

/// A stored title as the sources see it.
fn smanga_of(m: &db::MangaRow) -> SManga {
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

/// After a check, when the title is next expected to release (the phone's `SyncChaptersWithSource` →
/// `FetchInterval.withFetchInterval`): worked out again when its chapters changed, when the user refreshed it, or
/// when it was never worked out or its expected day passed; otherwise kept.
fn reschedule(
    conn: &yorin_db::rusqlite::Connection,
    id: i64,
    found_release: bool,
    changed: bool,
    manual: bool,
    now: i64,
) -> Result<(), AppError> {
    let zone = chrono::Local;
    let (current, last_changed) = db::update_schedule(conn, id)?;
    let (window_start, _) = lu::window(zone.date_of(now), &zone);
    let stale = current.fetch_interval == 0 || current.next_update.is_none_or(|n| n < window_start);
    if !(changed || manual || stale) {
        return Ok(());
    }
    let last = if changed { Some(now) } else { last_changed };
    let next = lu::with_fetch_interval(current, &db::release_times(conn, id)?, last, now, &zone, found_release);
    db::set_update_schedule(conn, id, next, changed.then_some(now))?;
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn manga_refresh<R: Runtime>(app: AppHandle<R>, state: St<'_>, id: u32) -> Result<u32, AppError> {
    let n = refresh(&state, id, true, true).await?;
    changed(&app);
    Ok(n)
}

/// A title's update schedule (the phone's "Next update" / fetch interval): `fetch_interval` days between checks
/// (negative = set by the user, 0 = not worked out yet) and when its next release is expected.
#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct UpdateScheduleInfo {
    pub fetch_interval: i32,
    pub next_update: Option<f64>,
}

fn schedule_info(s: db::Schedule) -> UpdateScheduleInfo {
    UpdateScheduleInfo {
        fetch_interval: s.fetch_interval,
        next_update: s.next_update.map(|n| n as f64),
    }
}

#[tauri::command]
#[specta::specta]
pub async fn manga_update_schedule(state: St<'_>, manga_id: u32) -> Result<UpdateScheduleInfo, AppError> {
    Ok(schedule_info(db::update_schedule(&state.conn(), manga_id as i64)?.0))
}

/// "Custom update frequency": check this title every `days` days (1–28), or 0 to go back to the estimate.
#[tauri::command]
#[specta::specta]
pub async fn manga_set_fetch_interval(state: St<'_>, manga_id: u32, days: u32) -> Result<UpdateScheduleInfo, AppError> {
    let id = manga_id as i64;
    let conn = state.conn();
    let days = days.min(lu::MAX_INTERVAL as u32) as i32;
    let s = db::Schedule {
        fetch_interval: -days,
        next_update: None,
    };
    db::set_update_schedule(&conn, id, s, None)?;
    reschedule(&conn, id, false, false, true, db::now_ms())?;
    Ok(schedule_info(db::update_schedule(&conn, id)?.0))
}

#[tauri::command]
#[specta::specta]
pub async fn manga_chapters(state: St<'_>, manga_id: u32) -> Result<Vec<ChapterRow>, AppError> {
    Ok(db::chapters(&state.conn(), manga_id as i64)?)
}

fn ids(v: &[u32]) -> Vec<i64> {
    v.iter().map(|i| *i as i64).collect()
}

#[tauri::command]
#[specta::specta]
pub async fn manga_set_favorite<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    manga_id: u32,
    favorite: bool,
    category_ids: Vec<u32>,
) -> Result<(), AppError> {
    db::set_favorite(&state.conn(), manga_id as i64, favorite, &ids(&category_ids))?;
    changed(&app);
    if favorite {
        crate::account::activity(&app, "added", yorin_account::keys::Owner::Manga, manga_id as i64);
    }
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn chapters_set_read<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    chapter_ids: Vec<u32>,
    read: bool,
) -> Result<(), AppError> {
    db::set_read(&state.conn(), &ids(&chapter_ids), read)?;
    changed(&app);
    if let (true, Some(first)) = (read, chapter_ids.first()) {
        crate::account::unit_finished(&app, yorin_account::keys::Owner::Manga, *first as i64);
    }
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn chapters_set_bookmark<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    chapter_ids: Vec<u32>,
    bookmark: bool,
) -> Result<(), AppError> {
    db::set_bookmark(&state.conn(), &ids(&chapter_ids), bookmark)?;
    changed(&app);
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn chapters_mark_previous_read<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    chapter_id: u32,
) -> Result<(), AppError> {
    db::mark_previous_read(&state.conn(), chapter_id as i64)?;
    changed(&app);
    Ok(())
}

// MARK: library and categories

#[tauri::command]
#[specta::specta]
pub async fn library_list(state: St<'_>) -> Result<Vec<LibraryEntry>, AppError> {
    let mut lib = db::library(&state.conn())?;
    for e in &mut lib {
        e.thumbnail_url = MangaState::cover_url(e.id, e.thumbnail_url.as_deref());
    }
    Ok(lib)
}

#[tauri::command]
#[specta::specta]
pub async fn library_search(state: St<'_>, query: String) -> Result<Vec<u32>, AppError> {
    Ok(db::search_library(&state.conn(), &query)?)
}

#[tauri::command]
#[specta::specta]
pub async fn categories_list(state: St<'_>) -> Result<Vec<db::Category>, AppError> {
    Ok(db::categories(&state.conn())?)
}

#[tauri::command]
#[specta::specta]
pub async fn category_create(state: St<'_>, name: String) -> Result<db::Category, AppError> {
    Ok(db::create_category(&state.conn(), name.trim())?)
}

#[tauri::command]
#[specta::specta]
pub async fn category_rename(state: St<'_>, id: u32, name: String) -> Result<(), AppError> {
    Ok(db::rename_category(&state.conn(), id as i64, name.trim())?)
}

#[tauri::command]
#[specta::specta]
pub async fn category_delete(state: St<'_>, id: u32) -> Result<(), AppError> {
    Ok(db::delete_category(&state.conn(), id as i64)?)
}

#[tauri::command]
#[specta::specta]
pub async fn categories_reorder(state: St<'_>, ids: Vec<u32>) -> Result<(), AppError> {
    Ok(db::reorder_categories(&state.conn(), &self::ids(&ids))?)
}

#[tauri::command]
#[specta::specta]
pub async fn manga_set_categories<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    manga_ids: Vec<u32>,
    category_ids: Vec<u32>,
) -> Result<(), AppError> {
    db::set_categories(&state.conn(), &ids(&manga_ids), &ids(&category_ids))?;
    changed(&app);
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn library_remove<R: Runtime>(app: AppHandle<R>, state: St<'_>, manga_ids: Vec<u32>) -> Result<(), AppError> {
    db::remove_from_library(&state.conn(), &ids(&manga_ids))?;
    changed(&app);
    Ok(())
}

// MARK: reader

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ReaderPage {
    pub index: u32,
    pub src: String,
    pub width: Option<u32>,
    pub height: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ReaderChapterInfo {
    pub id: String,
    pub manga_id: String,
    pub manga_title: String,
    pub name: String,
    pub number: Option<f64>,
    pub scanlator: Option<String>,
    pub last_page_read: i32,
    pub read: bool,
    pub bookmarks: Vec<i32>,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ReaderOpenResult {
    pub chapter: ReaderChapterInfo,
    pub pages: Vec<ReaderPage>,
    pub prev: Option<ReaderChapterInfo>,
    pub next: Option<ReaderChapterInfo>,
}

fn chapter_info(conn: &yorin_db::rusqlite::Connection, c: &ChapterRow, title: &str) -> ReaderChapterInfo {
    ReaderChapterInfo {
        id: c.id.to_string(),
        manga_id: c.manga_id.to_string(),
        manga_title: title.to_string(),
        name: c.name.clone(),
        number: (c.chapter_number >= 0.0).then_some(c.chapter_number),
        scanlator: c.scanlator.clone(),
        last_page_read: c.last_page_read,
        read: c.read,
        bookmarks: db::page_bookmarks(conn, c.id as i64).unwrap_or_default(),
    }
}

#[tauri::command]
#[specta::specta]
pub async fn reader_open(state: St<'_>, manga_id: u32, chapter_id: u32) -> Result<ReaderOpenResult, AppError> {
    let (manga, chapters) = {
        let conn = state.conn();
        let m = db::manga(&conn, manga_id as i64)?.ok_or_else(|| AppError::NotFound("manga".into()))?;
        (m, db::chapters(&conn, manga_id as i64)?)
    };
    let pos = chapters
        .iter()
        .position(|c| c.id == chapter_id)
        .ok_or_else(|| AppError::NotFound("chapter".into()))?;
    let chapter = chapters[pos].clone();
    let source: i64 = manga.source_id.parse().unwrap_or(-1);
    // Offline first: a downloaded chapter reads from its CBZ without asking the source.
    let downloaded = crate::downloads::shared().and_then(|d| d.local_chapter(chapter_id as i64));
    let pages: Vec<Page> = if let Some(cbz) = downloaded {
        super::local::archive_pages(&cbz)?
            .into_iter()
            .enumerate()
            .map(|(i, n)| Page {
                index: i as i32,
                url: format!("local:{}#{n}", cbz.display()),
                image_url: None,
            })
            .collect()
    } else if source == LOCAL_SOURCE_ID {
        state
            .local_pages(&manga.url, &chapter.url)?
            .into_iter()
            .enumerate()
            .map(|(i, r)| Page {
                index: i as i32,
                url: format!("local:{r}"),
                image_url: None,
            })
            .collect()
    } else if state.suwayomi.is_source(source) {
        suwayomi::pages(&state, source, &chapter.url).await?
    } else {
        let sc = SChapter {
            url: chapter.url.clone(),
            name: chapter.name.clone(),
            date_upload: chapter.date_upload,
            chapter_number: chapter.chapter_number,
            scanlator: chapter.scanlator.clone(),
        };
        if state.aidoku.is_source(source) {
            aidoku::pages(&state, source, &sc).await?
        } else {
            let (ext, idx) = state.source(source)?;
            ext.ext.page_list(idx, &sc).await?
        }
    };
    let base = MangaState::asset_base();
    let reader_pages = (0..pages.len())
        .map(|i| ReaderPage {
            index: i as u32,
            src: format!("{base}page/{chapter_id}/{i}"),
            width: None,
            height: None,
        })
        .collect();
    state
        .pages
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(chapter_id as i64, pages);
    let conn = state.conn();
    db::record_read(&conn, chapter_id as i64, db::now_ms(), 0)?;
    // Source order: 0 is the newest, so "next" is the chapter before this one in the list.
    Ok(ReaderOpenResult {
        chapter: chapter_info(&conn, &chapter, &manga.title),
        pages: reader_pages,
        prev: chapters.get(pos + 1).map(|c| chapter_info(&conn, c, &manga.title)),
        next: pos
            .checked_sub(1)
            .and_then(|p| chapters.get(p))
            .map(|c| chapter_info(&conn, c, &manga.title)),
    })
}

#[tauri::command]
#[specta::specta]
pub async fn reader_save_progress<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    chapter_id: u32,
    page: i32,
    total: i32,
    read: bool,
) -> Result<(), AppError> {
    {
        let conn = state.conn();
        db::set_progress(&conn, chapter_id as i64, page, (total - 1 - page).max(0), read)?;
        db::record_read(&conn, chapter_id as i64, db::now_ms(), 0)?;
    }
    if read {
        changed(&app);
        crate::tracking::chapter_read(&app, chapter_id as i64);
        crate::downloads::chapter_finished(&app, chapter_id as i64);
        crate::account::unit_finished(&app, yorin_account::keys::Owner::Manga, chapter_id as i64);
    }
    crate::sync::nudge(&app);
    crate::account::nudge(&app);
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn reader_set_bookmarks(state: St<'_>, chapter_id: u32, pages: Vec<i32>) -> Result<(), AppError> {
    Ok(db::set_page_bookmarks(&state.conn(), chapter_id as i64, &pages)?)
}

// MARK: history and updates

#[tauri::command]
#[specta::specta]
pub async fn history_list(
    state: St<'_>,
    limit: u32,
    offset: u32,
    query: String,
) -> Result<Vec<db::HistoryEntry>, AppError> {
    let mut rows = db::history(&state.conn(), limit as i64, offset as i64, query.trim())?;
    for r in &mut rows {
        r.thumbnail_url = MangaState::cover_url(r.manga_id, r.thumbnail_url.as_deref());
    }
    Ok(rows)
}

#[tauri::command]
#[specta::specta]
pub async fn history_remove(state: St<'_>, chapter_id: u32) -> Result<(), AppError> {
    Ok(db::delete_history(&state.conn(), chapter_id as i64)?)
}

#[tauri::command]
#[specta::specta]
pub async fn history_clear(state: St<'_>) -> Result<(), AppError> {
    Ok(db::clear_history(&state.conn())?)
}

#[tauri::command]
#[specta::specta]
pub async fn updates_list(state: St<'_>, limit: u32, offset: u32) -> Result<Vec<db::UpdateEntry>, AppError> {
    let mut rows = db::updates(&state.conn(), limit as i64, offset as i64)?;
    for r in &mut rows {
        r.thumbnail_url = MangaState::cover_url(r.manga_id, r.thumbnail_url.as_deref());
    }
    Ok(rows)
}

#[tauri::command]
#[specta::specta]
pub async fn library_update_status(state: St<'_>) -> Result<LibraryUpdateProgress, AppError> {
    Ok(state.update.lock().unwrap_or_else(|e| e.into_inner()).clone())
}

/// Checks the library (or one category) for new chapters, one title at a time; progress goes out as `library-update`
/// events. Like the phone, only titles that are due are checked: Settings › Library › Global update decides
/// (`yorin_core::library_update`), for this, the background check and a category alike. `everything` checks every
/// title regardless ("Update everything").
#[tauri::command]
#[specta::specta]
pub async fn library_update_start<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    category_id: Option<u32>,
    everything: Option<bool>,
) -> Result<(), AppError> {
    {
        let mut p = state.update.lock().unwrap_or_else(|e| e.into_inner());
        if p.running {
            return Ok(());
        }
        *p = LibraryUpdateProgress {
            running: true,
            ..Default::default()
        };
    }
    let prefs = app
        .try_state::<Arc<crate::prefs::Prefs>>()
        .map(|p| p.get().library_update)
        .unwrap_or_default();
    let queue = {
        let rules = if everything.unwrap_or(false) {
            lu::UpdateRules::everything()
        } else {
            let ids = |v: &[String]| v.iter().filter_map(|c| c.parse().ok()).collect();
            let zone = chrono::Local;
            lu::UpdateRules {
                included: ids(&prefs.categories),
                excluded: ids(&prefs.excluded),
                restrictions: prefs.restrictions(),
                window_end: lu::window(zone.date_of(db::now_ms()), &zone).1,
            }
        };
        db::update_queue(&state.conn(), category_id, &rules)
    };
    let queue = match queue {
        Ok(q) => q,
        Err(e) => {
            state.update.lock().unwrap_or_else(|e| e.into_inner()).running = false;
            return Err(e.into());
        }
    };
    let entries: Vec<LibraryEntry> = queue.check;
    let skipped = queue.skipped.len() as u32;
    let details = prefs.refresh_metadata;
    let state = state.inner().clone();
    tauri::async_runtime::spawn(async move {
        let total = entries.len() as u32;
        let emit = |p: &LibraryUpdateProgress| {
            let _ = app.emit(EVENT_LIBRARY_UPDATE, p.clone());
        };
        let mut series_with_new = 0usize;
        let mut last_with_new: Option<u32> = None;
        for (i, e) in entries.iter().enumerate() {
            let snapshot = {
                let mut p = state.update.lock().unwrap_or_else(|e| e.into_inner());
                p.total = total;
                p.skipped = skipped;
                p.current = Some(e.title.clone());
                p.clone()
            };
            emit(&snapshot);
            let started = db::now_ms();
            let result = refresh(&state, e.id, details, false).await;
            if let Ok(n) = &result {
                if *n > 0 {
                    last_with_new = Some(e.id);
                    crate::downloads::auto::new_chapters(&app, e.id, &e.category_ids, started, e.total > 0);
                }
            }
            let snapshot = {
                let mut p = state.update.lock().unwrap_or_else(|e| e.into_inner());
                p.done = i as u32 + 1;
                match result {
                    Ok(n) => {
                        p.new_chapters += n;
                        series_with_new += usize::from(n > 0);
                    }
                    Err(err) => p.errors.push(LibraryUpdateError {
                        manga_id: e.id,
                        title: e.title.clone(),
                        message: err.to_string(),
                    }),
                }
                p.clone()
            };
            emit(&snapshot);
        }
        let snapshot = {
            let mut p = state.update.lock().unwrap_or_else(|e| e.into_inner());
            p.running = false;
            p.skipped = skipped;
            p.current = None;
            p.finished_at = Some(db::now_ms() as f64);
            p.clone()
        };
        emit(&snapshot);
        changed(&app);
        let _ = state.net.jar.save();
        // "3 new chapters in 2 series" (plan §1.7), when the setting is on.
        let wanted = app
            .try_state::<std::sync::Arc<crate::prefs::Prefs>>()
            .is_some_and(|p| p.get().notifications.new_chapters);
        if wanted && snapshot.new_chapters > 0 {
            // One series opens its page, several open Updates.
            let route = match (series_with_new, last_with_new) {
                (1, Some(id)) => crate::notify::Route::in_mode(format!("/manga/{id}"), "manga"),
                _ => crate::notify::Route::in_mode("/updates", "manga"),
            };
            crate::notify::show_to(
                &app,
                "Library updated",
                &crate::notify::grouped(snapshot.new_chapters as usize, series_with_new, "new chapter"),
                Some(route),
            );
        }
    });
    Ok(())
}

// MARK: backups

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct BackupPreview {
    pub mangas: u32,
    pub library_mangas: u32,
    pub chapters: u32,
    pub categories: u32,
    pub history: u32,
    pub tracks: u32,
    pub sources: u32,
    pub anime: u32,
    pub episodes: u32,
    pub app_id: Option<String>,
}

#[derive(Debug, Clone, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct RestoreOptions {
    pub manga: bool,
    pub media: bool,
    pub settings: bool,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct RestoreSummary {
    pub mangas: u32,
    pub chapters: u32,
    pub categories: u32,
    pub history: u32,
    pub tracks: u32,
    pub anime: u32,
    pub episodes: u32,
    pub errors: Vec<String>,
}

#[derive(Debug, Clone, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ExportOptions {
    pub categories: bool,
    pub chapters: bool,
    pub history: bool,
    pub tracking: bool,
    pub media: bool,
    pub full_episode_lists: bool,
}

#[tauri::command]
#[specta::specta]
pub async fn backup_preview(path: String) -> Result<BackupPreview, AppError> {
    let bytes = tokio::fs::read(&path).await?;
    let p = tauri::async_runtime::spawn_blocking(move || yorin_backup::preview(&bytes))
        .await
        .map_err(|e| AppError::Backup(e.to_string()))??;
    Ok(BackupPreview {
        mangas: p.mangas,
        library_mangas: p.library_mangas,
        chapters: p.chapters,
        categories: p.categories,
        history: p.history,
        tracks: p.tracks,
        sources: p.sources,
        anime: p.anime,
        episodes: p.episodes,
        app_id: p.app_id,
    })
}

#[tauri::command]
#[specta::specta]
pub async fn backup_restore<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    path: String,
    options: RestoreOptions,
) -> Result<RestoreSummary, AppError> {
    let bytes = tokio::fs::read(&path).await?;
    let db = state.db.clone();
    let summary = tauri::async_runtime::spawn_blocking(move || -> Result<yorin_backup::RestoreSummary, AppError> {
        let backup = yorin_backup::decode(&bytes)?;
        let mut conn = db.lock().unwrap_or_else(|e| e.into_inner());
        let opts = yorin_backup::RestoreOptions {
            manga: options.manga,
            media: options.media,
            settings: options.settings,
        };
        Ok(yorin_backup::restore(&mut conn, &backup, &opts)?)
    })
    .await
    .map_err(|e| AppError::Backup(e.to_string()))??;
    changed(&app);
    Ok(RestoreSummary {
        mangas: summary.mangas,
        chapters: summary.chapters_added,
        categories: summary.categories_created,
        history: summary.history,
        tracks: summary.tracks,
        anime: summary.media,
        episodes: summary.episodes_added,
        errors: summary.errors,
    })
}

#[tauri::command]
#[specta::specta]
pub async fn backup_export(state: St<'_>, path: String, options: ExportOptions) -> Result<(), AppError> {
    let db = state.db.clone();
    let names: Vec<(i64, String)> = state.source_names();
    let bytes = tauri::async_runtime::spawn_blocking(move || -> Result<Vec<u8>, AppError> {
        let conn = db.lock().unwrap_or_else(|e| e.into_inner());
        let opts = yorin_backup::ExportOptions {
            categories: options.categories,
            chapters: options.chapters,
            history: options.history,
            tracking: options.tracking,
            media: options.media,
            full_episode_lists: options.full_episode_lists,
        };
        let ctx = yorin_backup::ExportContext {
            source_names: names,
            ..Default::default()
        };
        Ok(yorin_backup::export_with(&conn, &opts, &ctx)?)
    })
    .await
    .map_err(|e| AppError::Backup(e.to_string()))??;
    let tmp = format!("{path}.tmp");
    tokio::fs::write(&tmp, bytes).await?;
    tokio::fs::rename(tmp, path).await?;
    Ok(())
}

// MARK: local, dialogs, challenge

#[tauri::command]
#[specta::specta]
pub async fn local_import<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    paths: Vec<String>,
) -> Result<LocalImportResult, AppError> {
    let s = state.inner().clone();
    let result = tauri::async_runtime::spawn_blocking(move || s.import_local(&paths))
        .await
        .map_err(|e| AppError::Io(e.to_string()))??;
    changed(&app);
    Ok(result)
}

// File dialogs through rfd (native panels on every OS; the async API hops to the main thread where needed).
fn path_of(handle: Option<rfd::FileHandle>) -> Option<String> {
    handle.map(|h| h.path().display().to_string())
}

#[tauri::command]
#[specta::specta]
pub async fn dialog_pick_file(title: String, extensions: Vec<String>) -> Result<Option<String>, AppError> {
    let mut dialog = rfd::AsyncFileDialog::new().set_title(&title);
    if !extensions.is_empty() {
        dialog = dialog.add_filter("Supported files", &extensions);
    }
    Ok(path_of(dialog.pick_file().await))
}

#[tauri::command]
#[specta::specta]
pub async fn dialog_pick_folder(title: String) -> Result<Option<String>, AppError> {
    Ok(path_of(
        rfd::AsyncFileDialog::new().set_title(&title).pick_folder().await,
    ))
}

#[tauri::command]
#[specta::specta]
pub async fn dialog_save_file(title: String, default_name: String) -> Result<Option<String>, AppError> {
    Ok(path_of(
        rfd::AsyncFileDialog::new()
            .set_title(&title)
            .set_file_name(&default_name)
            .save_file()
            .await,
    ))
}

#[tauri::command]
#[specta::specta]
pub async fn open_external<R: Runtime>(app: AppHandle<R>, url: String) -> Result<(), AppError> {
    use tauri_plugin_opener::OpenerExt;
    if !(url.starts_with("https://") || url.starts_with("http://")) {
        return Err(AppError::NotFound("only web links open externally".into()));
    }
    app.opener()
        .open_url(url, None::<&str>)
        .map_err(|e| AppError::Io(e.to_string()))
}

/// The visible challenge window (plan §2.4): the user completes the site's check themselves; when they close
/// the window, its cookies for the site and its User-Agent go into the shared jar. Nothing is automated.
#[tauri::command]
#[specta::specta]
pub async fn challenge_open<R: Runtime>(app: AppHandle<R>, state: St<'_>, url: String) -> Result<bool, AppError> {
    let parsed = url::Url::parse(&url).map_err(|_| AppError::NotFound(url.clone()))?;
    let host = parsed.host_str().unwrap_or_default().to_string();
    let site =
        url::Url::parse(&format!("{}://{}/", parsed.scheme(), host)).map_err(|_| AppError::NotFound(url.clone()))?;
    let ua = state.net.user_agent_for(&host);
    let label = format!("challenge-{}", db::now_ms());
    let window = tauri::WebviewWindowBuilder::new(&app, &label, tauri::WebviewUrl::External(site.clone()))
        .title(format!("{host} · close this window when the page has loaded"))
        .inner_size(980.0, 760.0)
        .user_agent(&ua)
        .build()
        .map_err(|e| AppError::Io(e.to_string()))?;
    let (tx, rx) = tokio::sync::oneshot::channel::<bool>();
    let tx = std::sync::Mutex::new(Some(tx));
    let state_c = state.inner().clone();
    let w = window.clone();
    window.on_window_event(move |event| {
        if let tauri::WindowEvent::CloseRequested { api, .. } = event {
            api.prevent_close();
            let w = w.clone();
            let site = site.clone();
            let state = state_c.clone();
            let ua = ua.clone();
            let tx = tx.lock().ok().and_then(|mut t| t.take());
            tauri::async_runtime::spawn(async move {
                let cookies = w.cookies_for_url(site.clone()).unwrap_or_default();
                let web: Vec<yorin_net::WebCookie> = cookies
                    .iter()
                    .map(|c| yorin_net::WebCookie {
                        name: c.name().to_string(),
                        value: c.value().to_string(),
                        domain: c.domain().map(String::from),
                        path: c.path().map(String::from),
                        secure: c.secure().unwrap_or(false),
                        http_only: c.http_only().unwrap_or(false),
                        expires: c.expires_datetime().map(|d| d.unix_timestamp()),
                    })
                    .collect();
                let got = !web.is_empty();
                state.net.import_cookies(&site, &web, Some(&ua));
                let _ = state.net.jar.save();
                let _ = w.destroy();
                if let Some(tx) = tx {
                    let _ = tx.send(got);
                }
            });
        }
    });
    let _ = app.get_webview_window(&label);
    Ok(rx.await.unwrap_or(false))
}
