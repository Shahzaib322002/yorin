//! Media IPC commands. `src/lib/media/types.ts` is the TypeScript side of every shape here; `src/lib/media/tauri.ts`
//! maps the `MediaApi` methods onto these commands.

use std::{collections::HashMap, sync::Arc};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use specta::Type;
use tauri::{AppHandle, Emitter, Runtime, State};
use yorin_db::media::{self as db, ContinueItem, EpisodeRow, MediaCategory, MediaKind, MediaLibraryEntry};
use yorin_media_core::{
    audio::{self, AudioPrefs},
    progress, ranker,
    release::{self, ReleaseInfo},
    MediaStream, StreamContainer, StreamKind,
};
use yorin_media_src::CallOptions;
use yorin_stremio::{addons, anime, library as slib, models::Ref, routes, AddonRef};

use super::quick::{QualityPref, ReleaseKey};
use super::{anilist, MediaState, Resolved, Session};
use crate::{
    commands::AppError,
    manga::protocol::img_url,
    torrent::{TorrentService, TorrentSource, TorrentStatus},
};
use yorin_stremio::streams::TorrentRef;

type St<'a> = State<'a, Arc<MediaState>>;

pub const EVENT_MEDIA_CHANGED: &str = "media-changed";

fn changed<R: Runtime>(app: &AppHandle<R>) {
    let _ = app.emit(EVENT_MEDIA_CHANGED, ());
    crate::account::nudge(app);
}

fn sid(s: &str) -> Result<i64, AppError> {
    s.parse()
        .map_err(|_| AppError::NotFound(format!("Invalid source id {s}")))
}

fn img(u: Option<&str>) -> Option<String> {
    img_url(u)
}

fn kinds(mode: &str) -> Vec<MediaKind> {
    if mode == "anime" {
        vec![MediaKind::Anime]
    } else {
        vec![MediaKind::Tv, MediaKind::Movie]
    }
}

fn provider_of(source_id: i64) -> String {
    if source_id == slib::SOURCE_ID {
        "stremio".into()
    } else if source_id == anilist::SOURCE_ID {
        anilist::PROVIDER.into()
    } else {
        format!("source:{source_id}")
    }
}

fn source_id_of(provider: &str) -> Result<i64, AppError> {
    if provider == "stremio" {
        return Ok(slib::SOURCE_ID);
    }
    if provider == anilist::PROVIDER {
        return Ok(anilist::SOURCE_ID);
    }
    sid(provider.strip_prefix("source:").unwrap_or(provider))
}

fn source_name(state: &MediaState, source_id: i64) -> String {
    if source_id == slib::SOURCE_ID {
        return "Cinemeta".into();
    }
    if source_id == anilist::SOURCE_ID {
        return anilist::NAME.into();
    }
    state
        .sources
        .get(source_id)
        .map(|i| i.entry.name.clone())
        .unwrap_or_else(|| "Missing source".into())
}

fn text(v: &Value, key: &str) -> Option<String> {
    match v.get(key)? {
        Value::String(s) if !s.trim().is_empty() => Some(s.trim().to_string()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

// MARK: repos and extensions

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaRepo {
    pub url: String,
    pub name: String,
    pub kind: String,
}

#[tauri::command]
#[specta::specta]
pub async fn media_repos(state: St<'_>) -> Result<Vec<MediaRepo>, AppError> {
    Ok(state
        .sources
        .repositories()
        .into_iter()
        .map(|r| MediaRepo {
            url: r.url,
            name: r.name,
            kind: r.kind,
        })
        .collect())
}

#[tauri::command]
#[specta::specta]
pub async fn media_repo_add(state: St<'_>, url: String) -> Result<MediaRepo, AppError> {
    let index = state.sources.add_repository(url.trim()).await?;
    Ok(MediaRepo {
        url: url.trim().to_string(),
        name: index.name,
        kind: index.format.as_str().into(),
    })
}

#[tauri::command]
#[specta::specta]
pub async fn media_repo_remove(state: St<'_>, url: String) -> Result<(), AppError> {
    state.sources.remove_repository(&url);
    Ok(())
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaExtension {
    pub id: String,
    pub source_id: String,
    pub repo_url: String,
    pub name: String,
    pub lang: String,
    pub types: Vec<String>,
    pub version_name: String,
    pub icon_url: Option<String>,
    pub nsfw: bool,
    pub verified: bool,
    pub supported: bool,
    pub installed: bool,
    pub has_update: bool,
    pub broken: Option<String>,
    pub has_settings: bool,
}

fn extension_of(e: &yorin_media_src::repo::RepoEntry, installed: bool, update: bool) -> MediaExtension {
    MediaExtension {
        id: e.script_id.clone(),
        source_id: e.id().to_string(),
        repo_url: e.repository.clone(),
        name: e.name.clone(),
        lang: e.lang.clone(),
        types: e.types.clone(),
        version_name: e.version.clone(),
        icon_url: img(e.icon_url.as_deref()),
        nsfw: e.nsfw,
        verified: e.is_verified(),
        supported: e.is_supported(),
        installed,
        has_update: update,
        broken: None,
        has_settings: e.has_settings,
    }
}

#[tauri::command]
#[specta::specta]
pub async fn media_extensions(state: St<'_>, refresh: bool) -> Result<Vec<MediaExtension>, AppError> {
    let catalog = state.sources.catalog(refresh).await;
    let mut out: Vec<MediaExtension> = catalog
        .available
        .iter()
        .map(|a| extension_of(&a.entry, a.installed.is_some(), a.has_update()))
        .collect();
    for i in state.sources.installed() {
        if !out.iter().any(|e| e.source_id == i.id().to_string()) {
            out.push(extension_of(&i.entry, true, false));
        }
    }
    for b in state.sources.broken() {
        match out.iter_mut().find(|e| e.source_id == b.id.to_string()) {
            Some(e) => e.broken = Some(b.reason.clone()),
            None => out.push(MediaExtension {
                id: b.id.to_string(),
                source_id: b.id.to_string(),
                repo_url: String::new(),
                name: b.name.clone(),
                lang: String::new(),
                types: vec![],
                version_name: String::new(),
                icon_url: None,
                nsfw: false,
                verified: false,
                supported: true,
                installed: true,
                has_update: false,
                broken: Some(b.reason.clone()),
                has_settings: false,
            }),
        }
    }
    out.sort_by_key(|e| e.name.to_lowercase());
    Ok(out)
}

#[tauri::command]
#[specta::specta]
pub async fn media_extension_install(state: St<'_>, repo_url: String, id: String) -> Result<MediaExtension, AppError> {
    let index = state.sources.fetch_index(&repo_url, false).await?;
    let entry = index
        .entries
        .into_iter()
        .find(|e| e.script_id == id)
        .ok_or_else(|| AppError::NotFound(format!("{id} is not in {repo_url}")))?;
    let installed = state.sources.install(&entry).await?;
    Ok(extension_of(&installed.entry, true, false))
}

#[tauri::command]
#[specta::specta]
pub async fn media_extension_uninstall(state: St<'_>, source_id: String) -> Result<(), AppError> {
    state.sources.uninstall(sid(&source_id)?)?;
    Ok(())
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SettingOption {
    pub value: String,
    pub label: String,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaSettingDef {
    pub key: String,
    pub label: String,
    #[serde(rename = "type")]
    pub kind: String,
    /// JSON text of the default.
    pub default_json: String,
    pub options: Vec<SettingOption>,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaSourceSettings {
    pub definitions: Vec<MediaSettingDef>,
    /// JSON text of the values object; secrets are `""` when set (never the value).
    pub values_json: String,
}

#[tauri::command]
#[specta::specta]
pub async fn media_source_settings(state: St<'_>, source_id: String) -> Result<MediaSourceSettings, AppError> {
    let id = sid(&source_id)?;
    let defs = state.sources.setting_definitions(id);
    let mut values = state.sources.setting_values(id);
    for d in defs.iter().filter(|d| d.is_secret()) {
        if values.contains_key(&d.key) {
            values.insert(d.key.clone(), json!(""));
        }
    }
    Ok(MediaSourceSettings {
        definitions: defs
            .into_iter()
            .map(|d| MediaSettingDef {
                key: d.key,
                label: d.label,
                kind: d.kind,
                default_json: d.default.to_string(),
                options: d
                    .options
                    .into_iter()
                    .map(|o| SettingOption {
                        value: o.value,
                        label: o.label,
                    })
                    .collect(),
            })
            .collect(),
        values_json: Value::Object(values).to_string(),
    })
}

/// `value_json` `null` clears the setting.
#[tauri::command]
#[specta::specta]
pub async fn media_source_set_setting(
    state: St<'_>,
    source_id: String,
    key: String,
    value_json: String,
) -> Result<(), AppError> {
    let value: Value = serde_json::from_str(&value_json).map_err(|e| AppError::Settings(e.to_string()))?;
    let value = (!value.is_null()).then_some(value);
    state.sources.set_setting(sid(&source_id)?, &key, value.as_ref())?;
    Ok(())
}

// MARK: browsing

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaCard {
    pub provider: String,
    pub url: String,
    pub title: String,
    pub kind: MediaKind,
    pub thumbnail_url: Option<String>,
    pub year: Option<f64>,
    pub media_id: Option<u32>,
    pub in_library: bool,
    pub caption: Option<String>,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaHomeRow {
    pub id: String,
    pub title: String,
    pub caption: Option<String>,
    pub items: Vec<MediaCard>,
}

fn source_kind(state: &MediaState, source_id: i64, item: &Value) -> MediaKind {
    let declared = text(item, "type").unwrap_or_default().to_lowercase();
    if declared == "movie" {
        return if state
            .sources
            .get(source_id)
            .is_some_and(|i| i.entry.types.iter().any(|t| t == "anime"))
        {
            MediaKind::Anime
        } else {
            MediaKind::Movie
        };
    }
    match state.sources.get(source_id) {
        Some(i) if i.entry.types.iter().any(|t| t == "anime") => MediaKind::Anime,
        Some(i) if i.entry.types.iter().any(|t| t == "movie") && !i.entry.types.iter().any(|t| t == "tv") => {
            MediaKind::Movie
        }
        _ => MediaKind::Tv,
    }
}

fn mark_stored(state: &MediaState, mut card: MediaCard) -> MediaCard {
    if let Ok(source) = source_id_of(&card.provider) {
        if let Ok(Some(row)) = db::media_by_url(&state.conn(), source, &card.url) {
            card.media_id = Some(row.id as u32);
            card.in_library = row.favorite;
        }
    }
    card
}

fn source_card(state: &MediaState, source_id: i64, item: &Value) -> Option<MediaCard> {
    let url = text(item, "url").or_else(|| text(item, "id"))?;
    let title = text(item, "title")?;
    let mut caption = vec![];
    if let Some(n) = item.get("subCount").and_then(Value::as_i64).filter(|n| *n > 0) {
        caption.push(format!("Sub {n}"));
    }
    if let Some(n) = item.get("dubCount").and_then(Value::as_i64).filter(|n| *n > 0) {
        caption.push(format!("Dub {n}"));
    }
    Some(mark_stored(
        state,
        MediaCard {
            provider: format!("source:{source_id}"),
            url,
            title,
            kind: source_kind(state, source_id, item),
            thumbnail_url: img(text(item, "cover").or_else(|| text(item, "thumbnail")).as_deref()),
            year: item.get("year").and_then(Value::as_f64),
            media_id: None,
            in_library: false,
            caption: (!caption.is_empty()).then(|| caption.join(" · ")),
        },
    ))
}

fn stremio_card(state: &MediaState, m: &yorin_stremio::models::MetaPreview) -> MediaCard {
    let mut caption = vec![];
    if let Some(y) = m.year() {
        caption.push(y.to_string());
    }
    if let Some(r) = m.imdb_rating {
        caption.push(format!("★ {r:.1}"));
    }
    mark_stored(
        state,
        MediaCard {
            provider: "stremio".into(),
            url: slib::entry_url(&m.kind, &m.id),
            title: m.name.clone(),
            kind: if m.kind == "movie" {
                MediaKind::Movie
            } else {
                MediaKind::Tv
            },
            thumbnail_url: img(m.poster.as_deref()),
            year: m.year().map(|y| y as f64),
            media_id: None,
            in_library: false,
            caption: (!caption.is_empty()).then(|| caption.join(" · ")),
        },
    )
}

#[tauri::command]
#[specta::specta]
pub async fn media_source_home(state: St<'_>, provider: String) -> Result<Vec<MediaHomeRow>, AppError> {
    if provider == "stremio" {
        let addons = state.addons();
        let mut rows = vec![];
        for addon in addons.iter().filter(|a| a.is_usable()) {
            for catalog in addons::discover_catalogs(addon).into_iter().take(6) {
                let Ok(metas) = state.stremio.catalog(&addon.manifest_url, catalog, &[]).await else {
                    continue;
                };
                if metas.is_empty() {
                    continue;
                }
                let kind = if catalog.kind == "movie" { "Movies" } else { "Shows" };
                rows.push(MediaHomeRow {
                    id: format!("catalog:{}/{}/{}", addon.manifest.id, catalog.kind, catalog.id),
                    title: if catalog.name.is_empty() {
                        catalog.id.clone()
                    } else {
                        catalog.name.clone()
                    },
                    caption: Some(format!("{kind} · {}", addon.name())),
                    items: metas.iter().take(20).map(|m| stremio_card(&state, m)).collect(),
                });
            }
        }
        return Ok(rows);
    }
    let source_id = source_id_of(&provider)?;
    let installed = state
        .sources
        .get(source_id)
        .ok_or(AppError::NotFound(provider.clone()))?;
    let home = installed.source.get_home(&CallOptions::default()).await?;
    Ok(home
        .as_array()
        .into_iter()
        .flatten()
        .enumerate()
        .map(|(i, row)| MediaHomeRow {
            id: text(row, "id").unwrap_or_else(|| format!("row{i}")),
            title: text(row, "title").unwrap_or_default(),
            caption: Some(installed.entry.name.clone()),
            items: row["items"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|it| source_card(&state, source_id, it))
                .collect(),
        })
        .filter(|r| !r.items.is_empty())
        .collect())
}

async fn search_provider(
    state: &MediaState,
    provider: &str,
    query: &str,
    page: u32,
) -> Result<Vec<MediaCard>, AppError> {
    if provider == "stremio" {
        let addons = state.addons();
        let mut out = vec![];
        for (addon, catalog) in addons::search_catalogs(&addons) {
            if let Ok(metas) = state
                .stremio
                .catalog(&addon.manifest_url, catalog, &[("search", query)])
                .await
            {
                for m in metas {
                    let card = stremio_card(state, &m);
                    if !out.iter().any(|c: &MediaCard| c.url == card.url) {
                        out.push(card);
                    }
                }
            }
        }
        return Ok(out);
    }
    if provider == anilist::PROVIDER {
        return Ok(anilist_cards(state, query, false).await);
    }
    let source_id = source_id_of(provider)?;
    let installed = state
        .sources
        .get(source_id)
        .ok_or(AppError::NotFound(provider.to_string()))?;
    let results = installed.source.search(query, page, &CallOptions::default()).await?;
    Ok(results
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|it| source_card(state, source_id, it))
        .collect())
}

#[tauri::command]
#[specta::specta]
pub async fn media_search(
    state: St<'_>,
    provider: String,
    query: String,
    page: u32,
) -> Result<Vec<MediaCard>, AppError> {
    search_provider(&state, &provider, &query, page.max(1)).await
}

/// AniList's anime for a search as cards that open AniList-backed titles.
async fn anilist_cards(state: &MediaState, query: &str, english: bool) -> Vec<MediaCard> {
    let found = anilist::search(state, query).await.unwrap_or_default();
    found
        .iter()
        .filter_map(|e| {
            let id = e["id"].as_i64()?;
            let card = MediaCard {
                provider: anilist::PROVIDER.into(),
                url: anilist::url(id),
                title: anilist::display_title(e, english),
                kind: MediaKind::Anime,
                thumbnail_url: img(e["coverImage"]["extraLarge"]
                    .as_str()
                    .or_else(|| e["coverImage"]["large"].as_str())),
                year: e["startDate"]["year"].as_i64().map(|y| y as f64),
                media_id: None,
                in_library: false,
                caption: Some(anilist::caption(e)).filter(|c| !c.is_empty()),
            };
            Some(mark_stored(state, card))
        })
        .collect()
}

#[tauri::command]
#[specta::specta]
pub async fn media_search_all<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    mode: String,
    query: String,
) -> Result<Vec<MediaHomeRow>, AppError> {
    // Anime: AniList's results first (the Catalog row), then each anime source.
    let catalog = async {
        if mode == "anime" {
            anilist_cards(&state, &query, crate::commands::english_titles_on(&app)).await
        } else {
            vec![]
        }
    };
    let mut providers: Vec<(String, String)> = vec![];
    if mode != "anime" {
        providers.push(("stremio".into(), "Stremio catalogs".into()));
    }
    for i in state.sources.installed() {
        let anime = i.entry.types.iter().any(|t| t == "anime");
        if (mode == "anime") == anime {
            providers.push((format!("source:{}", i.id()), i.entry.name.clone()));
        }
    }
    let state_ref: &MediaState = &state;
    let (catalog, results) = futures_util::future::join(
        catalog,
        futures_util::future::join_all(providers.iter().map(|(p, _)| search_provider(state_ref, p, &query, 1))),
    )
    .await;
    let catalog_row = (!catalog.is_empty()).then(|| MediaHomeRow {
        id: anilist::PROVIDER.into(),
        title: "Catalog".into(),
        caption: Some("AniList".into()),
        items: catalog,
    });
    Ok(catalog_row
        .into_iter()
        .chain(providers.into_iter().zip(results).filter_map(|((id, name), r)| {
            let items = r.ok()?;
            (!items.is_empty()).then_some(MediaHomeRow {
                id,
                title: name,
                caption: None,
                items,
            })
        }))
        .collect())
}

// MARK: Stremio add-ons

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct StremioAddon {
    pub key: String,
    pub manifest_id: String,
    pub name: String,
    pub version: String,
    pub description: Option<String>,
    pub logo: Option<String>,
    pub host: String,
    pub types: Vec<String>,
    pub resources: Vec<String>,
    pub enabled: bool,
    pub built_in: bool,
    pub configurable: bool,
    pub needs_setup: bool,
    pub position: f64,
    /// The add-on returns torrent streams (seen in its answers, or its manifest says "torrent").
    pub returns_torrents: bool,
    /// How it takes anime ids: `kitsu`, `imdb` (IMDb only) or `none` (`docs/stremio-anime.md`).
    pub anime: String,
    /// Asked for anime episodes (Anime › Sources › Add-ons): the user's switch, else on for `kitsu`.
    pub use_for_anime: bool,
}

/// The database flags behind "Use for anime", per manifest id (they survive a reconfigured URL).
fn anime_flag(manifest_id: &str, on: bool) -> String {
    format!("stremio.anime.{}:{manifest_id}", if on { "on" } else { "off" })
}

/// The user's "Use for anime" choice; `None` when they never touched it.
fn anime_choice(conn: &yorin_db::rusqlite::Connection, manifest_id: &str) -> Option<bool> {
    if db::flag(conn, &anime_flag(manifest_id, false)).unwrap_or(false) {
        Some(false)
    } else if db::flag(conn, &anime_flag(manifest_id, true)).unwrap_or(false) {
        Some(true)
    } else {
        None
    }
}

fn use_for_anime(conn: &yorin_db::rusqlite::Connection, manifest: &yorin_stremio::Manifest) -> bool {
    anime::use_for_anime(manifest, anime_choice(conn, &manifest.id))
}

/// The database flag set when an add-on answered with torrent streams.
fn torrents_flag(key: &str) -> String {
    format!("stremio.returnsTorrents:{key}")
}

#[tauri::command]
#[specta::specta]
pub async fn stremio_addons(state: St<'_>) -> Result<Vec<StremioAddon>, AppError> {
    let rows = db::addons(&state.conn())?;
    let resolved = state.addons();
    Ok(rows
        .into_iter()
        .filter_map(|row| {
            let a = resolved
                .iter()
                .find(|a| a.manifest.raw == row.manifest_json || a.position == row.position)?;
            let manifest = yorin_stremio::Manifest::parse_str(&row.manifest_json)?;
            Some(StremioAddon {
                host: addons::host(if addons::is_placeholder(&row.transport_url) {
                    row.transport_url.trim_start_matches(addons::SECRET_SCHEME)
                } else {
                    &row.transport_url
                }),
                key: row.transport_url.clone(),
                manifest_id: manifest.id.clone(),
                name: manifest.name.clone(),
                version: manifest.version.clone(),
                description: manifest.description.clone(),
                logo: img(manifest.logo.as_deref()),
                types: manifest.types.clone(),
                resources: manifest.resource_names(),
                enabled: row.enabled,
                built_in: yorin_stremio::defaults::is_default(&row.transport_url),
                configurable: manifest.configurable,
                needs_setup: a.needs_setup && addons::is_placeholder(&row.transport_url),
                position: row.position as f64,
                returns_torrents: db::flag(&state.conn(), &torrents_flag(&addon_key(&a.manifest_url))).unwrap_or(false)
                    || [Some(&manifest.name), manifest.description.as_ref()]
                        .into_iter()
                        .flatten()
                        .any(|t| t.to_lowercase().contains("torrent")),
                anime: match anime::support(&manifest) {
                    anime::Support::Kitsu => "kitsu",
                    anime::Support::ImdbOnly => "imdb",
                    anime::Support::None => "none",
                }
                .into(),
                use_for_anime: use_for_anime(&state.conn(), &manifest),
            })
        })
        .collect())
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct StremioPreview {
    pub manifest_id: String,
    pub name: String,
    pub version: String,
    pub host: String,
    pub description: Option<String>,
    pub logo: Option<String>,
    pub types: Vec<String>,
    pub resources: Vec<String>,
    pub configuration_required: bool,
    pub replaces: Option<String>,
}

async fn fetch_manifest(state: &MediaState, link: &str) -> Result<(String, yorin_stremio::Manifest), AppError> {
    let url = routes::normalize_install_link(link)
        .ok_or_else(|| AppError::NotFound("That doesn't look like a Stremio add-on link".into()))?;
    let manifest = state
        .stremio
        .manifest(&url)
        .await
        .map_err(|e| AppError::Network(e.to_string()))?;
    Ok((url, manifest))
}

#[tauri::command]
#[specta::specta]
pub async fn stremio_preview(state: St<'_>, link: String) -> Result<StremioPreview, AppError> {
    let (url, m) = fetch_manifest(&state, &link).await?;
    let replaces = state
        .addons()
        .into_iter()
        .find(|a| a.manifest.id == m.id)
        .map(|a| a.manifest.name);
    Ok(StremioPreview {
        manifest_id: m.id.clone(),
        name: m.name.clone(),
        version: m.version.clone(),
        host: addons::host(&url),
        description: m.description.clone(),
        logo: img(m.logo.as_deref()),
        types: m.types.clone(),
        resources: m.resource_names(),
        configuration_required: m.configuration_required,
        replaces,
    })
}

#[tauri::command]
#[specta::specta]
pub async fn stremio_install(state: St<'_>, link: String) -> Result<StremioAddon, AppError> {
    let (url, m) = fetch_manifest(&state, &link).await?;
    let secret = addons::is_secret(&url, m.configurable);
    let key = if secret {
        let key = addons::placeholder_key(&url);
        state.secrets.set(&format!("stremio/{key}"), Some(&url));
        key
    } else {
        url.clone()
    };
    {
        let conn = state.conn();
        let rows = db::addons(&conn)?;
        // Same manifest id: replace it in place, keeping position and switch (a reconfigured URL).
        let previous = rows
            .iter()
            .find(|r| yorin_stremio::Manifest::parse_str(&r.manifest_json).is_some_and(|x| x.id == m.id));
        let (position, enabled) = previous
            .map(|p| (p.position, p.enabled))
            .unwrap_or((rows.iter().map(|r| r.position + 1).max().unwrap_or(0), true));
        if let Some(p) = previous {
            if p.transport_url != key {
                db::remove_addon(&conn, &p.transport_url)?;
            }
        }
        db::save_addon(
            &conn,
            &db::AddonRow {
                transport_url: key.clone(),
                manifest_json: m.raw.clone(),
                position,
                enabled,
                added_at: yorin_db::manga::now_ms(),
            },
        )?;
    }
    stremio_addons(state)
        .await?
        .into_iter()
        .find(|a| a.key == key)
        .ok_or_else(|| AppError::NotFound("add-on".into()))
}

#[tauri::command]
#[specta::specta]
pub async fn stremio_remove(state: St<'_>, key: String) -> Result<(), AppError> {
    if addons::is_placeholder(&key) {
        state.secrets.set(&format!("stremio/{key}"), None);
    }
    db::remove_addon(&state.conn(), &key)?;
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn stremio_set_enabled(state: St<'_>, key: String, enabled: bool) -> Result<(), AppError> {
    let conn = state.conn();
    if let Some(mut row) = db::addons(&conn)?.into_iter().find(|r| r.transport_url == key) {
        row.enabled = enabled;
        db::save_addon(&conn, &row)?;
    }
    Ok(())
}

/// "Use for anime" for an add-on (Anime › Sources).
#[tauri::command]
#[specta::specta]
pub async fn stremio_set_anime(state: St<'_>, key: String, on: bool) -> Result<(), AppError> {
    let conn = state.conn();
    if let Some(row) = db::addons(&conn)?.into_iter().find(|r| r.transport_url == key) {
        if let Some(m) = yorin_stremio::Manifest::parse_str(&row.manifest_json) {
            db::clear_flag(&conn, &anime_flag(&m.id, !on))?;
            db::set_flag(&conn, &anime_flag(&m.id, on))?;
        }
    }
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn stremio_reorder(state: St<'_>, keys: Vec<String>) -> Result<(), AppError> {
    let conn = state.conn();
    for mut row in db::addons(&conn)? {
        if let Some(i) = keys.iter().position(|k| *k == row.transport_url) {
            row.position = i as i64;
            db::save_addon(&conn, &row)?;
        }
    }
    Ok(())
}

// MARK: titles

#[derive(Debug, Clone, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct OpenCard {
    pub provider: String,
    pub url: String,
    pub title: String,
    pub kind: MediaKind,
    pub thumbnail_url: Option<String>,
}

/// Remote URL behind a `yorin://img?u=` URL (cards hand back what they were given).
fn unwrap_img(u: Option<&str>) -> Option<String> {
    let u = u?;
    match u.find("img?u=") {
        Some(i) => url::form_urlencoded::parse(&u.as_bytes()[i + 4..])
            .find(|(k, _)| k == "u")
            .map(|(_, v)| v.into_owned()),
        None => Some(u.to_string()),
    }
}

#[tauri::command]
#[specta::specta]
pub async fn media_open(state: St<'_>, card: OpenCard) -> Result<u32, AppError> {
    let source = source_id_of(&card.provider)?;
    let thumb = unwrap_img(card.thumbnail_url.as_deref());
    let row = db::upsert(
        &state.conn(),
        source,
        &card.url,
        card.kind,
        &card.title,
        thumb.as_deref(),
    )?;
    Ok(row.id as u32)
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct CastMember {
    pub name: String,
    pub role: Option<String>,
    pub photo_url: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
pub struct Fact {
    pub label: String,
    pub value: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
pub struct Link {
    pub label: String,
    pub url: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
pub struct Rating {
    pub value: f64,
    pub source: String,
}

/// What `desktop_media_meta` keeps for the page beyond the `media` columns.
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct StoredMeta {
    #[serde(default)]
    year_range: Option<String>,
    #[serde(default)]
    studio: Option<String>,
    #[serde(default)]
    director: Option<String>,
    #[serde(default)]
    runtime_minutes: Option<f64>,
    #[serde(default)]
    rating: Option<Rating>,
    #[serde(default)]
    cast: Vec<CastMember>,
    #[serde(default)]
    facts: Vec<Fact>,
    #[serde(default)]
    links: Vec<Link>,
    #[serde(default)]
    trailer_url: Option<String>,
    #[serde(default)]
    web_url: Option<String>,
    #[serde(default)]
    has_dub: bool,
    #[serde(default)]
    status: Option<String>,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MediaDetails {
    pub id: u32,
    pub kind: MediaKind,
    pub provider: String,
    pub source_name: String,
    pub url: String,
    pub web_url: Option<String>,
    pub title: String,
    pub description: Option<String>,
    pub genres: Vec<String>,
    pub status: Option<String>,
    pub year: Option<f64>,
    pub year_range: Option<String>,
    pub thumbnail_url: Option<String>,
    pub background_url: Option<String>,
    pub studio: Option<String>,
    pub director: Option<String>,
    pub runtime_minutes: Option<f64>,
    pub certification: Option<String>,
    pub rating: Option<Rating>,
    pub cast: Vec<CastMember>,
    pub facts: Vec<Fact>,
    pub links: Vec<Link>,
    pub trailer_url: Option<String>,
    pub external_ids: HashMap<String, String>,
    pub favorite: bool,
    pub category_ids: Vec<u32>,
    pub has_dub: bool,
    pub initialized: bool,
}

fn status_text(status: i64) -> Option<String> {
    match status {
        1 => Some("Airing".into()),
        2 | 4 => Some("Finished".into()),
        5 => Some("Cancelled".into()),
        6 => Some("On hiatus".into()),
        _ => None,
    }
}

fn status_number(raw: Option<&str>) -> i64 {
    let t = raw.unwrap_or("").to_lowercase();
    if t.contains("airing") || t.contains("ongoing") || t.contains("releasing") || t.contains("continuing") {
        1
    } else if t.contains("finish") || t.contains("complete") || t.contains("ended") {
        2
    } else if t.contains("cancel") {
        5
    } else if t.contains("hiatus") {
        6
    } else {
        0
    }
}

#[tauri::command]
#[specta::specta]
pub async fn media_details(state: St<'_>, id: u32) -> Result<MediaDetails, AppError> {
    let conn = state.conn();
    let m = db::media(&conn, id as i64)?.ok_or_else(|| AppError::NotFound(format!("media {id}")))?;
    let meta: StoredMeta = db::meta_json(&conn, m.id)?
        .and_then(|j| serde_json::from_str(&j).ok())
        .unwrap_or_default();
    let external_ids: HashMap<String, String> = db::external_ids(&conn, m.id)?.into_iter().collect();
    let category_ids = db::category_ids(&conn, m.id)?;
    drop(conn);
    Ok(MediaDetails {
        id,
        kind: m.kind,
        provider: provider_of(m.source_id),
        source_name: source_name(&state, m.source_id),
        url: m.url.clone(),
        web_url: meta.web_url.clone(),
        title: m.title,
        description: m.description,
        genres: m
            .genre
            .map(|g| {
                g.split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect()
            })
            .unwrap_or_default(),
        status: meta.status.clone().or_else(|| status_text(m.status)),
        year: m.year.map(|y| y as f64),
        year_range: meta.year_range,
        thumbnail_url: img(m.thumbnail_url.as_deref()),
        background_url: img(m.background_url.as_deref()),
        studio: meta.studio,
        director: meta.director,
        runtime_minutes: meta.runtime_minutes,
        certification: None,
        rating: meta.rating,
        cast: meta.cast,
        facts: meta.facts,
        links: meta.links,
        trailer_url: meta.trailer_url,
        external_ids,
        favorite: m.favorite,
        category_ids,
        has_dub: meta.has_dub,
        initialized: m.initialized,
    })
}

fn runtime_minutes(raw: Option<&str>) -> Option<f64> {
    let t = raw?.to_lowercase();
    let mut minutes = 0.0;
    let mut number = String::new();
    for c in t.chars() {
        if c.is_ascii_digit() {
            number.push(c);
        } else if c == 'h' && !number.is_empty() {
            minutes += number.parse::<f64>().ok()? * 60.0;
            number.clear();
        } else if !number.is_empty() && (c == 'm' || c == ' ') {
            minutes += number.parse::<f64>().ok()?;
            number.clear();
        }
    }
    if !number.is_empty() {
        minutes += number.parse::<f64>().ok()?;
    }
    (minutes > 0.0).then_some(minutes)
}

#[tauri::command]
#[specta::specta]
pub async fn media_refresh<R: Runtime>(app: AppHandle<R>, state: St<'_>, id: u32) -> Result<u32, AppError> {
    let added = refresh_media(&state, id as i64).await?;
    changed(&app);
    Ok(added as u32)
}

/// A title's detail and episode list as its media source answers them (an AniList-backed title: AniList's entry in
/// the same shape), with the source's name and site.
async fn fetch_detail(
    state: &MediaState,
    source_id: i64,
    url: &str,
) -> Result<(Value, Vec<Value>, String, Option<String>), AppError> {
    if source_id == anilist::SOURCE_ID {
        let id = anilist::id_of(url).ok_or_else(|| AppError::NotFound(url.to_string()))?;
        let entry = anilist::entry(state, id)
            .await
            .map_err(AppError::Source)?
            .ok_or_else(|| AppError::NotFound("AniList doesn't have this title".into()))?;
        let zip = anilist::anizip(state, id).await;
        let detail = anilist::detail(&entry, zip.as_deref(), false);
        let list = detail["episodes"].as_array().cloned().unwrap_or_default();
        return Ok((detail, list, anilist::NAME.into(), Some("https://anilist.co".into())));
    }
    let installed = state
        .sources
        .get(source_id)
        .ok_or_else(|| AppError::NotFound("This title's source is not installed".into()))?;
    let options = CallOptions::default();
    let detail = installed.source.get_detail(url, &options).await?;
    let mut list = detail["episodes"].as_array().cloned().unwrap_or_default();
    if list.is_empty() {
        list = installed
            .source
            .get_episodes(url, &options)
            .await?
            .as_array()
            .cloned()
            .unwrap_or_default();
    }
    Ok((
        detail,
        list,
        installed.entry.name.clone(),
        installed.entry.base_url.clone(),
    ))
}

/// The episodes of a fetched list as rows to store.
fn network_episodes(list: &[Value]) -> Vec<db::NetworkEpisode> {
    list.iter()
        .enumerate()
        .filter_map(|(i, e)| {
            let url = text(e, "url")?;
            let number = e.get("number").and_then(Value::as_f64).unwrap_or((i + 1) as f64);
            Some(db::NetworkEpisode {
                name: text(e, "title").unwrap_or_else(|| format!("Episode {number}")),
                url,
                number,
                season: -1.0,
                date_upload: 0,
                filler: e.get("filler").and_then(Value::as_bool).unwrap_or(false),
                summary: text(e, "description"),
                preview_url: text(e, "thumbnail"),
            })
        })
        .collect()
}

pub async fn refresh_media(state: &MediaState, id: i64) -> Result<usize, AppError> {
    let m = db::media(&state.conn(), id)?.ok_or_else(|| AppError::NotFound(format!("media {id}")))?;
    if m.source_id == slib::SOURCE_ID {
        let reference = yorin_stremio::models::Ref::parse(&m.url).ok_or_else(|| AppError::NotFound(m.url.clone()))?;
        let addons = state.addons();
        let mut meta = None;
        for addon in addons::answering(&addons, "meta", &reference.kind, Some(&reference.id)) {
            if let Ok(Some(found)) = state
                .stremio
                .meta(&addon.manifest_url, &reference.kind, &reference.id)
                .await
            {
                meta = Some(found);
                break;
            }
        }
        let meta = meta.ok_or_else(|| AppError::NotFound("No add-on has information for this title".into()))?;
        let mut conn = state.conn();
        db::update_details(
            &conn,
            id,
            &db::NetworkMedia {
                title: meta.name.clone(),
                description: meta.description.clone(),
                genre: (!meta.genres.is_empty()).then(|| meta.genres.join(", ")),
                status: status_number(meta.status.as_deref()),
                thumbnail_url: meta.poster.clone(),
                background_url: meta.background.clone(),
                year: meta.year(),
            },
        )?;
        for (k, v) in slib::external_ids(&meta) {
            db::set_external_id(&conn, id, &k, &v)?;
        }
        let mut facts = vec![];
        let mut push = |label: &str, value: Option<String>| {
            if let Some(v) = value.filter(|v| !v.is_empty()) {
                facts.push(Fact {
                    label: label.into(),
                    value: v,
                });
            }
        };
        push("Released", meta.released.as_ref().map(|r| r.chars().take(10).collect()));
        push("Runtime", meta.runtime.clone());
        push(
            "Director",
            (!meta.directors.is_empty()).then(|| meta.directors.join(", ")),
        );
        push("Writers", (!meta.writers.is_empty()).then(|| meta.writers.join(", ")));
        push("Country", meta.country.clone());
        push("IMDb rating", meta.imdb_rating.map(|r| format!("{r:.1}")));
        push("Awards", meta.awards.clone());
        let imdb = meta.imdb_id.clone().or_else(|| slib::imdb_id_from_url(&m.url));
        let stored = StoredMeta {
            year_range: meta.release_info.clone(),
            studio: None,
            director: meta.directors.first().cloned(),
            runtime_minutes: runtime_minutes(meta.runtime.as_deref()),
            rating: meta.imdb_rating.map(|v| Rating {
                value: v,
                source: "IMDb".into(),
            }),
            cast: meta
                .cast
                .iter()
                .map(|n| CastMember {
                    name: n.clone(),
                    ..Default::default()
                })
                .collect(),
            facts,
            links: imdb
                .iter()
                .map(|i| Link {
                    label: "IMDb".into(),
                    url: format!("https://www.imdb.com/title/{i}/"),
                })
                .collect(),
            trailer_url: meta.trailer_urls().into_iter().next(),
            web_url: Some(slib::web_url(&m.url, imdb.as_deref())),
            has_dub: false,
            status: meta.status.clone(),
        };
        db::set_meta_json(&conn, id, &serde_json::to_string(&stored).unwrap_or_default())?;
        let episodes: Vec<db::NetworkEpisode> = slib::episodes(&meta)
            .into_iter()
            .map(|e| db::NetworkEpisode {
                name: e.title.clone().unwrap_or_default(),
                url: e.url,
                number: e.number,
                season: e.season.map(|s| s as f64).unwrap_or(-1.0),
                date_upload: e.released_ms.unwrap_or(0),
                filler: false,
                summary: e.overview,
                preview_url: e.thumbnail,
            })
            .collect();
        return Ok(db::sync_episodes(&mut conn, id, &episodes)?);
    }

    let (detail, list, source_name, base_url) = fetch_detail(state, m.source_id, &m.url).await?;
    let genres: Vec<String> = detail["genres"]
        .as_array()
        .map(|g| g.iter().filter_map(|x| x.as_str().map(str::to_string)).collect())
        .unwrap_or_default();
    let studios: Vec<String> = detail["studios"]
        .as_array()
        .map(|g| g.iter().filter_map(|x| x.as_str().map(str::to_string)).collect())
        .unwrap_or_default();
    let mut conn = state.conn();
    db::update_details(
        &conn,
        id,
        &db::NetworkMedia {
            title: text(&detail, "title").unwrap_or(m.title.clone()),
            description: text(&detail, "description"),
            genre: (!genres.is_empty()).then(|| genres.join(", ")),
            status: status_number(text(&detail, "status").as_deref()),
            thumbnail_url: text(&detail, "cover"),
            background_url: text(&detail, "banner").or_else(|| text(&detail, "background")),
            year: detail.get("year").and_then(Value::as_i64),
        },
    )?;
    for key in ["malId", "anilistId", "tmdbId", "kitsuId"] {
        if let Some(v) = text(&detail, key) {
            let provider = match key {
                "malId" => "mal",
                "anilistId" => "anilist",
                "tmdbId" => "tmdb",
                _ => "kitsu",
            };
            db::set_external_id(&conn, id, provider, &v)?;
        }
    }
    let has_dub = detail.get("dubCount").and_then(Value::as_i64).unwrap_or(0) > 0
        || list
            .iter()
            .any(|e| e.get("hasDub").and_then(Value::as_bool) == Some(true));
    let stored = StoredMeta {
        studio: studios.first().cloned(),
        facts: [
            ("Watching on", Some(source_name)),
            ("Status", text(&detail, "status")),
            ("Studios", (!studios.is_empty()).then(|| studios.join(", "))),
            ("Episodes", Some(list.len().to_string())),
        ]
        .into_iter()
        .filter_map(|(l, v)| v.map(|value| Fact { label: l.into(), value }))
        .collect(),
        links: text(&detail, "malId")
            .map(|i| Link {
                label: "MyAnimeList".into(),
                url: format!("https://myanimelist.net/anime/{i}"),
            })
            .into_iter()
            .collect(),
        web_url: base_url
            .as_ref()
            .map(|b| format!("{}/{}", b.trim_end_matches('/'), m.url.trim_start_matches('/'))),
        has_dub,
        status: text(&detail, "status"),
        ..Default::default()
    };
    db::set_meta_json(&conn, id, &serde_json::to_string(&stored).unwrap_or_default())?;
    Ok(db::sync_episodes(&mut conn, id, &network_episodes(&list))?)
}

#[tauri::command]
#[specta::specta]
pub async fn media_episodes(state: St<'_>, id: u32) -> Result<Vec<EpisodeRow>, AppError> {
    let mut rows = db::episodes(&state.conn(), id as i64)?;
    for r in &mut rows {
        r.preview_url = img(r.preview_url.as_deref());
    }
    Ok(rows)
}

#[tauri::command]
#[specta::specta]
pub async fn media_similar(state: St<'_>, id: u32) -> Result<Vec<MediaCard>, AppError> {
    let m = db::media(&state.conn(), id as i64)?.ok_or_else(|| AppError::NotFound(format!("media {id}")))?;
    if m.source_id != slib::SOURCE_ID {
        return Ok(vec![]);
    }
    let kind = if m.kind == MediaKind::Movie { "movie" } else { "series" };
    let genre = m
        .genre
        .as_deref()
        .and_then(|g| g.split(',').next())
        .map(str::trim)
        .unwrap_or("");
    let addons = state.addons();
    for addon in addons.iter().filter(|a| a.is_usable()) {
        for catalog in addon.manifest.catalogs.iter().filter(|c| c.kind == kind) {
            if genre.is_empty() || !catalog.genre_options().iter().any(|g| g == genre) {
                continue;
            }
            if let Ok(metas) = state
                .stremio
                .catalog(&addon.manifest_url, catalog, &[("genre", genre)])
                .await
            {
                let cards: Vec<MediaCard> = metas
                    .iter()
                    .filter(|x| slib::entry_url(&x.kind, &x.id) != m.url)
                    .take(18)
                    .map(|x| stremio_card(&state, x))
                    .collect();
                if !cards.is_empty() {
                    return Ok(cards);
                }
            }
        }
    }
    Ok(vec![])
}

#[tauri::command]
#[specta::specta]
pub async fn media_set_favorite<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    id: u32,
    favorite: bool,
    category_ids: Vec<u32>,
) -> Result<(), AppError> {
    let cats: Vec<i64> = category_ids.into_iter().map(i64::from).collect();
    db::set_favorite(&state.conn(), id as i64, favorite, &cats)?;
    changed(&app);
    if favorite {
        crate::account::activity(&app, "added", yorin_account::keys::Owner::Media, id as i64);
    }
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn media_set_seen<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    episode_ids: Vec<u32>,
    seen: bool,
) -> Result<(), AppError> {
    let ids: Vec<i64> = episode_ids.into_iter().map(i64::from).collect();
    db::set_seen(&state.conn(), &ids, seen)?;
    changed(&app);
    if let (true, Some(first)) = (seen, ids.first()) {
        crate::account::unit_finished(&app, yorin_account::keys::Owner::Media, *first);
    }
    crate::downloads::auto::nudge(&app);
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn media_mark_previous_seen<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    episode_id: u32,
) -> Result<(), AppError> {
    db::mark_previous_seen(&state.conn(), episode_id as i64)?;
    changed(&app);
    crate::downloads::auto::nudge(&app);
    Ok(())
}

// MARK: library

#[tauri::command]
#[specta::specta]
pub async fn media_library(state: St<'_>, mode: String) -> Result<Vec<MediaLibraryEntry>, AppError> {
    let names = |sid: i64| source_name(&state, sid);
    let mut rows = db::library(&state.conn(), &kinds(&mode), &names)?;
    for r in &mut rows {
        r.thumbnail_url = img(r.thumbnail_url.as_deref());
    }
    Ok(rows)
}

#[tauri::command]
#[specta::specta]
pub async fn media_continue(state: St<'_>, mode: String, limit: u32) -> Result<Vec<ContinueItem>, AppError> {
    let mut rows = db::continue_watching(&state.conn(), &kinds(&mode), limit as i64)?;
    for r in &mut rows {
        r.still_url = img(r.still_url.as_deref());
        r.thumbnail_url = img(r.thumbnail_url.as_deref());
    }
    Ok(rows)
}

#[tauri::command]
#[specta::specta]
pub async fn media_categories(state: St<'_>) -> Result<Vec<MediaCategory>, AppError> {
    Ok(db::categories(&state.conn())?)
}

#[tauri::command]
#[specta::specta]
pub async fn media_category_create(state: St<'_>, name: String) -> Result<MediaCategory, AppError> {
    let conn = state.conn();
    if db::categories(&conn)?
        .iter()
        .any(|c| c.name.eq_ignore_ascii_case(name.trim()))
    {
        return Err(AppError::Settings(format!(
            "A category named {} already exists",
            name.trim()
        )));
    }
    Ok(db::create_category(&conn, name.trim())?)
}

#[tauri::command]
#[specta::specta]
pub async fn media_category_rename(state: St<'_>, id: u32, name: String) -> Result<(), AppError> {
    Ok(db::rename_category(&state.conn(), id as i64, name.trim())?)
}

#[tauri::command]
#[specta::specta]
pub async fn media_category_delete(state: St<'_>, id: u32) -> Result<(), AppError> {
    Ok(db::delete_category(&state.conn(), id as i64)?)
}

#[tauri::command]
#[specta::specta]
pub async fn media_categories_reorder(state: St<'_>, ids: Vec<u32>) -> Result<(), AppError> {
    let ids: Vec<i64> = ids.into_iter().map(i64::from).collect();
    Ok(db::reorder_categories(&state.conn(), &ids)?)
}

#[tauri::command]
#[specta::specta]
pub async fn media_set_categories<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    media_ids: Vec<u32>,
    category_ids: Vec<u32>,
) -> Result<(), AppError> {
    let m: Vec<i64> = media_ids.into_iter().map(i64::from).collect();
    let c: Vec<i64> = category_ids.into_iter().map(i64::from).collect();
    db::set_categories(&state.conn(), &m, &c)?;
    changed(&app);
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn media_library_remove<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    media_ids: Vec<u32>,
) -> Result<(), AppError> {
    let m: Vec<i64> = media_ids.into_iter().map(i64::from).collect();
    db::remove_from_library(&state.conn(), &m)?;
    changed(&app);
    Ok(())
}

// MARK: streams and playback

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct StreamProvider {
    pub id: String,
    pub name: String,
    pub icon_url: Option<String>,
    pub qualities: Vec<String>,
    pub matched_title: Option<String>,
    pub count: u32,
    pub error: Option<String>,
    pub remembered: bool,
    /// Every stream of this provider is a torrent (listed after the others).
    pub p2p: bool,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct StreamOption {
    pub id: String,
    pub provider_id: String,
    pub provider_name: String,
    pub quality: String,
    pub container: String,
    pub kind: String,
    pub audio_lang: Option<String>,
    pub label: Option<String>,
    pub subtitles: u32,
    pub binge_group: Option<String>,
    /// A torrent stream (`tags.source` is then `p2p`); ranked after HTTP/debrid streams of the same language fit.
    pub p2p: bool,
    /// Why it can't start now ("Needs a VPN"); `None` when it can.
    pub blocked: Option<String>,
    /// The provider's own text (Stremio: `name`, then `title`), line breaks kept.
    pub raw: Option<String>,
    /// What that text says, for the chips.
    pub tags: StreamTags,
    /// How its audio fits the language preference: `preferred`, `ok`, `multi`, `unknown`, `other`.
    pub audio_match: String,
    /// Its place in the order Play tries streams (0 is what Play picks).
    pub rank: u32,
}

/// The parsed release text ([`ReleaseInfo`]) as the stream list shows it.
#[derive(Debug, Clone, Default, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct StreamTags {
    pub resolution: Option<String>,
    pub hdr: Vec<String>,
    pub size_bytes: Option<f64>,
    /// `debrid`, `http`, `p2p`.
    pub source: Option<String>,
    pub debrid: Option<String>,
    pub cached: Option<bool>,
    pub codec: Option<String>,
    pub audio_format: Option<String>,
    pub release: Option<String>,
    pub audio_langs: Vec<String>,
    pub multi_audio: bool,
    pub dual_audio: bool,
    pub sub_langs: Vec<String>,
    pub seeders: Option<u32>,
}

impl From<&ReleaseInfo> for StreamTags {
    fn from(r: &ReleaseInfo) -> Self {
        Self {
            resolution: r.resolution.clone(),
            hdr: r.hdr.clone(),
            size_bytes: r.size_bytes.map(|b| b as f64),
            source: r.source.clone(),
            debrid: r.debrid.clone(),
            cached: r.cached,
            codec: r.codec.clone(),
            audio_format: r.audio_format.clone(),
            release: r.release.clone(),
            audio_langs: r.audio_langs.clone(),
            multi_audio: r.multi_audio,
            dual_audio: r.dual_audio,
            sub_langs: r.sub_langs.clone(),
            seeders: r.seeders,
        }
    }
}

/// The audio language preference the webview sends with stream lists and Play, with the preferred quality.
#[derive(Debug, Clone, Default, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct AudioPreference {
    /// A language code ("en"); null turns the preference off.
    pub preferred: Option<String>,
    #[serde(default)]
    pub also_ok: Vec<String>,
    /// Settings › Preferred quality: a height (2160, 1080, 720, 480); null = best available.
    #[serde(default)]
    pub quality: Option<u32>,
    /// Smaller files first among streams of the same quality.
    #[serde(default)]
    pub prefer_smaller: bool,
}

/// The preference for a title: remembered for downloads, and off for anime (Sub/Dub decides there).
fn audio_prefs(state: &MediaState, kind: MediaKind, sent: Option<AudioPreference>) -> AudioPrefs {
    let prefs = match sent {
        Some(p) => {
            *state.quality.lock().unwrap_or_else(|e| e.into_inner()) = QualityPref {
                height: p.quality.map(|q| q.min(4320) as i32),
                smaller: p.prefer_smaller,
            };
            let prefs = AudioPrefs {
                preferred: p.preferred.filter(|l| !l.trim().is_empty()),
                also_ok: p.also_ok,
            };
            *state.audio.lock().unwrap_or_else(|e| e.into_inner()) = prefs.clone();
            prefs
        }
        None => state.audio.lock().unwrap_or_else(|e| e.into_inner()).clone(),
    };
    if kind == MediaKind::Anime {
        AudioPrefs::default()
    } else {
        prefs
    }
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct StreamList {
    pub providers: Vec<StreamProvider>,
    pub streams: Vec<StreamOption>,
    pub hidden_torrents: u32,
    pub links: Vec<Link>,
}

fn option_of(id: &str, r: &Resolved, prefs: &AudioPrefs, rank: usize, blocked: Option<&str>) -> StreamOption {
    StreamOption {
        id: id.to_string(),
        provider_id: r.provider_id.clone(),
        provider_name: r.provider_name.clone(),
        quality: r.stream.quality.clone().unwrap_or_else(|| "auto".into()),
        container: match r.stream.container {
            StreamContainer::Unknown if r.is_p2p() => "file".into(),
            StreamContainer::Unknown => "hls".into(),
            c => c.as_str().into(),
        },
        kind: match r.stream.kind {
            StreamKind::Unknown => "sub".into(),
            k => k.as_str().into(),
        },
        audio_lang: r.stream.audio_lang.clone(),
        label: r.stream.label.clone(),
        subtitles: r.stream.subtitles.len() as u32,
        binge_group: r.binge_group.clone(),
        raw: r.raw.clone(),
        tags: StreamTags::from(&r.info),
        audio_match: audio::audio_match(&r.info, prefs).as_str().into(),
        rank: rank as u32,
        p2p: r.is_p2p(),
        blocked: blocked.filter(|_| r.is_p2p()).map(str::to_string),
    }
}

/// What a stream's text says; the title and episode name are words that never count as languages.
fn release_info(raw: Option<&str>, filename: Option<&str>, audio_lang: Option<&str>, hint: &str) -> ReleaseInfo {
    let text = [raw, filename].into_iter().flatten().collect::<Vec<_>>().join("\n");
    let mut info = release::parse(&text, Some(hint));
    if let Some(lang) = audio_lang.filter(|l| !l.trim().is_empty()) {
        let code = yorin_media_core::language::canonical(lang);
        if !info.audio_langs.contains(&code) {
            info.audio_langs.insert(0, code);
        }
    }
    info
}

/// Every provider's streams for an episode: the title's own source (or the Stremio add-ons for Stremio titles),
/// plus Stremio add-ons through the anime bridge when the title has a MAL id. All asked in parallel.
///
/// Torrent streams are listed only with `torrents` (playback, never downloads) and torrent streaming on; otherwise
/// they are counted in `hidden_torrents`. They always come after HTTP/debrid streams.
async fn collect_streams(
    state: &MediaState,
    episode_id: i64,
    category: Option<String>,
    audio: Option<AudioPreference>,
    torrents: Option<&TorrentService>,
) -> Result<(Vec<(String, Resolved)>, StreamList, AudioPrefs), AppError> {
    let torrents_on = torrents.is_some_and(|t| t.prefs().enabled);
    let blocked = torrents.and_then(|t| if torrents_on { t.blocked() } else { None });
    let (m, e, external, pref) = {
        let conn = state.conn();
        let e = db::episode(&conn, episode_id)?.ok_or_else(|| AppError::NotFound(format!("episode {episode_id}")))?;
        let m = db::media(&conn, e.media_id as i64)?.ok_or_else(|| AppError::NotFound("media".into()))?;
        let external: HashMap<String, String> = db::external_ids(&conn, m.id)?.into_iter().collect();
        let pref = db::stream_pref(&conn, m.id)?;
        (m, e, external, pref)
    };
    let prefs = audio_prefs(state, m.kind, audio);
    let hint = format!("{} {}", m.title, e.name);
    let mut providers = vec![];
    let mut resolved: Vec<(String, Resolved)> = vec![];
    let mut hidden = 0usize;
    let mut links = vec![];
    let mut next = 0usize;
    let mut add = |provider_id: &str, provider_name: &str, list: Vec<Found>| {
        for (stream, binge, hints, raw, torrent) in list {
            next += 1;
            let id = format!("{episode_id}-{next}-{}", yorin_db::manga::now_ms() % 100_000);
            let mut info = release_info(
                raw.as_deref(),
                hints.as_ref().and_then(|h| h.filename.as_deref()),
                stream.audio_lang.as_deref(),
                &hint,
            );
            // How it plays decides the source: a torrent is P2P whatever its text says, a URL never is.
            match &torrent {
                Some(t) => {
                    info.source = Some("p2p".into());
                    info.seeders = info.seeders.or(t.seeders);
                    info.size_bytes = info.size_bytes.or_else(|| {
                        hints
                            .as_ref()
                            .and_then(|h| h.video_size)
                            .and_then(|b| u64::try_from(b).ok())
                    });
                }
                None if info.source.is_none() || info.source.as_deref() == Some("p2p") => {
                    info.source = Some("http".into());
                }
                None => {}
            }
            resolved.push((
                id,
                Resolved {
                    episode_id,
                    provider_id: provider_id.into(),
                    provider_name: provider_name.into(),
                    stream,
                    binge_group: binge,
                    hints,
                    raw,
                    info,
                    torrent,
                },
            ));
        }
    };
    let stremio_video: Option<(String, String)> = if m.source_id == slib::SOURCE_ID {
        yorin_stremio::models::Ref::parse(&e.url).map(|r| (r.kind, r.id))
    } else {
        None
    };
    let addons = state.addons();
    let is_anime = stremio_video.is_none() && m.kind == MediaKind::Anime;
    // Stremio titles: every add-on that answers the video. Anime: the add-ons on for anime, each with its own id
    // (`docs/stremio-anime.md`). Asked while the title's own source answers.
    let addon_outcomes = async {
        let targets: Vec<(AddonRef, Ref)> = match &stremio_video {
            Some((kind, id)) => addons::answering(&addons, "stream", kind, Some(id))
                .into_iter()
                .map(|a| (a.clone(), Ref::new(kind, id)))
                .collect(),
            None if is_anime => anime_targets(state, &addons, &external, e.number).await,
            None => vec![],
        };
        state.stremio.streams_for(targets).await
    };
    let installed =
        (m.source_id != slib::SOURCE_ID && m.source_id != anilist::SOURCE_ID).then(|| state.sources.get(m.source_id));
    // An AniList-backed title: every anime source that strictly matches it, its episode with the same number
    // (none with "Watching from: Stremio add-ons").
    let matched_answers = async {
        if m.source_id != anilist::SOURCE_ID {
            return vec![];
        }
        let addons_only = db::flag(&state.conn(), &anilist::addons_only_flag(m.id)).unwrap_or(false);
        let Some(aid) = anilist::id_of(&m.url).filter(|_| !addons_only) else {
            return vec![];
        };
        let number = e.number.max(1.0) as i64;
        let found = anilist::matches(state, aid).await;
        futures_util::future::join_all(found.into_iter().map(|found| {
            let category = category.clone();
            async move {
                let answer = async {
                    let installed = state.sources.get(found.source_id).ok_or("Not installed".to_string())?;
                    let (_, list, _, _) = fetch_detail(state, found.source_id, &found.url)
                        .await
                        .map_err(|e| e.to_string())?;
                    let episode = anilist::source_episode(&list, number)
                        .and_then(|ep| text(&ep, "url"))
                        .ok_or_else(|| format!("{} has no episode {number}", found.title))?;
                    installed
                        .source
                        .get_video_sources(&episode, &CallOptions { category })
                        .await
                        .map_err(|e| e.to_string())
                }
                .await;
                (found, answer)
            }
        }))
        .await
    };
    let source_answer = async {
        match &installed {
            Some(Some(installed)) => {
                let options = CallOptions {
                    category: category.clone(),
                };
                Some(installed.source.get_video_sources(&e.url, &options).await)
            }
            _ => None,
        }
    };
    let (source_answer, addon_outcomes, matched_answers) =
        futures_util::future::join3(source_answer, addon_outcomes, matched_answers).await;

    for (found, answer) in matched_answers {
        let pid = format!("source:{}", found.source_id);
        let icon_url = state
            .sources
            .get(found.source_id)
            .and_then(|i| img(i.entry.icon_url.as_deref()));
        match answer {
            Ok(value) => {
                let list: Vec<Found> = value
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|s| serde_json::from_value::<SourceStream>(s.clone()).ok())
                    .map(|s| {
                        let stream = s.into_stream();
                        let raw = stream.label.clone();
                        (stream, None, None, raw, None)
                    })
                    .collect();
                providers.push(StreamProvider {
                    id: pid.clone(),
                    name: found.name.clone(),
                    icon_url,
                    qualities: qualities(list.iter().map(|(s, _, _, _, _)| s)),
                    matched_title: Some(found.title.clone()),
                    count: list.len() as u32,
                    error: None,
                    remembered: pref.provider.as_deref() == Some(pid.as_str()),
                    p2p: false,
                });
                add(&pid, &found.name, list);
            }
            Err(error) => providers.push(StreamProvider {
                id: pid,
                name: found.name.clone(),
                icon_url,
                qualities: vec![],
                matched_title: Some(found.title.clone()),
                count: 0,
                error: Some(error),
                remembered: false,
                p2p: false,
            }),
        }
    }

    // The title's own media source.
    if let Some(installed) = installed {
        let pid = format!("source:{}", m.source_id);
        match installed {
            Some(installed) => match source_answer.expect("asked when installed") {
                Ok(value) => {
                    let list: Vec<Found> = value
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter_map(|s| serde_json::from_value::<SourceStream>(s.clone()).ok())
                        .map(|s| {
                            let stream = s.into_stream();
                            let raw = stream.label.clone();
                            (stream, None, None, raw, None)
                        })
                        .collect();
                    let qualities = qualities(list.iter().map(|(s, _, _, _, _)| s));
                    providers.push(StreamProvider {
                        id: pid.clone(),
                        name: installed.entry.name.clone(),
                        icon_url: img(installed.entry.icon_url.as_deref()),
                        qualities,
                        matched_title: None,
                        count: list.len() as u32,
                        error: None,
                        remembered: pref.provider.as_deref() == Some(pid.as_str()),
                        p2p: false,
                    });
                    add(&pid, &installed.entry.name, list);
                }
                Err(err) => {
                    if let yorin_media_src::MediaError::Challenge { .. } = err {
                        return Err(err.into());
                    }
                    providers.push(StreamProvider {
                        id: pid.clone(),
                        name: installed.entry.name.clone(),
                        icon_url: img(installed.entry.icon_url.as_deref()),
                        qualities: vec![],
                        matched_title: None,
                        count: 0,
                        error: Some(err.to_string()),
                        remembered: false,
                        p2p: false,
                    });
                }
            },
            None => providers.push(StreamProvider {
                id: pid,
                name: "Missing source".into(),
                icon_url: None,
                qualities: vec![],
                matched_title: None,
                count: 0,
                error: Some("This title's source is not installed".into()),
                remembered: false,
                p2p: false,
            }),
        }
    }

    // Stremio add-ons. Anime streams get Sub/Dub from their text; "both" counts as the kind asked for.
    let asked = category
        .as_deref()
        .map(|c| StreamKind::parse(Some(c)))
        .filter(|k| matches!(k, StreamKind::Sub | StreamKind::Dub));
    {
        for o in addon_outcomes {
            let pid = format!("addon:{}", addon_key(&o.addon.manifest_url));
            if providers.iter().any(|p| p.id == pid) {
                continue;
            }
            let name = o.addon.name().to_string();
            match &o.value {
                Some(result) => {
                    if result.hidden_torrents > 0 {
                        let _ = db::set_flag(&state.conn(), &torrents_flag(&addon_key(&o.addon.manifest_url)));
                    }
                    let shown = if torrents_on { result.torrents.len() } else { 0 };
                    hidden += result.hidden_torrents - shown;
                    for l in result.trailers.iter().chain(&result.external_links) {
                        links.push(Link {
                            label: format!("{} · {}", l.title, l.addon_name),
                            url: l.url.clone(),
                        });
                    }
                    let list: Vec<Found> = result
                        .playable
                        .iter()
                        .chain(result.torrents.iter().take(shown))
                        .map(|p| {
                            let mut stream = p.stream.clone();
                            let hints = p.file_hints();
                            if is_anime {
                                let text = [p.raw.as_deref(), hints.as_ref().and_then(|h| h.filename.as_deref())]
                                    .into_iter()
                                    .flatten()
                                    .collect::<Vec<_>>()
                                    .join("\n");
                                stream.kind = release::anime_audio(&text, Some(&m.title)).kind(asked);
                            }
                            (stream, p.binge_group.clone(), hints, p.raw.clone(), p.torrent.clone())
                        })
                        .collect();
                    if list.is_empty() {
                        continue;
                    }
                    let p2p = list.iter().all(|(_, _, _, _, t)| t.is_some());
                    providers.push(StreamProvider {
                        id: pid.clone(),
                        name: name.clone(),
                        icon_url: img(o.addon.manifest.logo.as_deref()),
                        qualities: qualities(list.iter().map(|(s, _, _, _, _)| s)),
                        matched_title: None,
                        count: list.len() as u32,
                        error: None,
                        remembered: pref.provider.as_deref() == Some(pid.as_str()),
                        p2p,
                    });
                    add(&pid, &name, list);
                }
                None => providers.push(StreamProvider {
                    id: pid,
                    name,
                    icon_url: img(o.addon.manifest.logo.as_deref()),
                    qualities: vec![],
                    matched_title: None,
                    count: 0,
                    error: o.error_text.clone(),
                    remembered: false,
                    p2p: false,
                }),
            }
        }
    }

    // HTTP/debrid before torrents; then providers in the order asked (remembered first), best quality first.
    providers.sort_by_key(|p| (p.p2p, !p.remembered));
    let order: Vec<String> = providers.iter().map(|p| p.id.clone()).collect();
    resolved.sort_by(|(_, a), (_, b)| {
        let pa = order.iter().position(|p| *p == a.provider_id).unwrap_or(usize::MAX);
        let pb = order.iter().position(|p| *p == b.provider_id).unwrap_or(usize::MAX);
        a.is_p2p().cmp(&b.is_p2p()).then(pa.cmp(&pb)).then_with(|| {
            let h = |r: &Resolved| ranker::quality_height(r.stream.quality.as_deref()).unwrap_or(0);
            h(b).cmp(&h(a))
        })
    });
    let quality = pref.quality.as_deref().and_then(|q| ranker::quality_height(Some(q)));
    let q = *state.quality.lock().unwrap_or_else(|e| e.into_inner());
    let order: Vec<String> = play_order(resolved.clone(), &pref, category.as_deref(), quality, &prefs, &q)
        .into_iter()
        .map(|(id, _)| id)
        .collect();
    let rank_of = |id: &str| order.iter().position(|x| x == id).unwrap_or(usize::MAX);
    let list = StreamList {
        streams: resolved
            .iter()
            .map(|(id, r)| option_of(id, r, &prefs, rank_of(id), blocked))
            .collect(),
        providers,
        hidden_torrents: hidden as u32,
        links,
    };
    Ok((resolved, list, prefs))
}

/// A provider's stream: the stream, its binge group, the file hints for subtitle add-ons, the provider's own text,
/// and the torrent when it is one.
type Found = (
    MediaStream,
    Option<String>,
    Option<yorin_stremio::routes::FileHints>,
    Option<String>,
    Option<TorrentRef>,
);

/// The add-ons to ask for an anime episode and the id each takes: those on for anime, after mapping the entry's
/// AniList/MAL ids to Kitsu and IMDb (`docs/stremio-anime.md`). Nothing is looked up when no add-on is on.
async fn anime_targets(
    state: &MediaState,
    addons_: &[AddonRef],
    external: &HashMap<String, String>,
    number: f64,
) -> Vec<(AddonRef, Ref)> {
    let on: Vec<String> = {
        let conn = state.conn();
        addons_
            .iter()
            .filter(|a| a.is_usable() && use_for_anime(&conn, &a.manifest))
            .map(|a| a.manifest_url.clone())
            .collect()
    };
    if on.is_empty() {
        return vec![];
    }
    let id = |k: &str| external.get(k).and_then(|v| v.trim().parse::<i64>().ok());
    let known = anime::Known {
        anilist: id("anilist"),
        mal: id("mal"),
        kitsu: id("kitsu"),
        movie: false,
    };
    if known.anilist.is_none() && known.mal.is_none() && known.kitsu.is_none() {
        return vec![];
    }
    let ids = state.stremio.anime_ids(&known).await;
    // Sources that number episodes absolutely get the entry's own number from ani.zip.
    let n = number.max(1.0) as i64;
    let entry = ids
        .mapper
        .as_ref()
        .and_then(|m| m.resolve_source_number(n))
        .unwrap_or(n);
    let refs = ids.refs(entry);
    anime::requests(addons_, &refs, |a| on.contains(&a.manifest_url))
        .into_iter()
        .map(|(a, r)| (a.clone(), r.clone()))
        .collect()
}

fn addon_key(manifest_url: &str) -> String {
    if addons::is_secret(manifest_url, false) {
        addons::placeholder_key(manifest_url)
    } else {
        manifest_url.to_string()
    }
}

fn qualities<'a>(streams: impl Iterator<Item = &'a MediaStream>) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    for s in streams {
        let q = s.quality.clone().unwrap_or_else(|| "auto".into());
        if !out.contains(&q) {
            out.push(q);
        }
    }
    out.sort_by_key(|q| std::cmp::Reverse(ranker::quality_height(Some(q)).unwrap_or(0)));
    out
}

/// A media source's normalised video source (the prelude's shape).
#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
struct SourceStream {
    url: String,
    #[serde(default)]
    quality: Option<String>,
    #[serde(default)]
    container: Option<String>,
    #[serde(default)]
    headers: std::collections::BTreeMap<String, String>,
    #[serde(default)]
    kind: Option<String>,
    #[serde(default)]
    audio_lang: Option<String>,
    #[serde(default)]
    label: Option<String>,
    #[serde(default)]
    subtitles: Vec<Value>,
    #[serde(default)]
    skips: Vec<Value>,
}

impl SourceStream {
    fn into_stream(self) -> MediaStream {
        let mut s = MediaStream::new(self.url);
        if let Some(c) = self.container.as_deref() {
            let parsed = StreamContainer::parse(c);
            if parsed != StreamContainer::Unknown {
                s.container = parsed;
            }
        }
        s.quality = self.quality;
        s.headers = self.headers;
        s.kind = StreamKind::parse(self.kind.as_deref());
        s.audio_lang = self.audio_lang;
        s.label = self.label;
        s.subtitles = self
            .subtitles
            .iter()
            .filter_map(|t| {
                let url = text(t, "url")?;
                let mut r = yorin_media_core::SubtitleRef::new(
                    url,
                    text(t, "label")
                        .or_else(|| text(t, "lang"))
                        .unwrap_or_else(|| "Subtitles".into()),
                    text(t, "lang"),
                );
                r.format = text(t, "format");
                r.is_default = t.get("default").and_then(Value::as_bool);
                Some(r)
            })
            .collect();
        s.skips = self
            .skips
            .iter()
            .filter_map(|k| {
                let kind = yorin_media_core::skip::classify(&text(k, "type")?)?;
                let start = k.get("start").and_then(Value::as_f64)?;
                let end = k.get("end").and_then(Value::as_f64)?;
                Some(yorin_media_core::SkipSegment::new(
                    kind,
                    (start * 1000.0) as i64,
                    (end * 1000.0) as i64,
                ))
            })
            .collect();
        s
    }
}

#[tauri::command]
#[specta::specta]
pub async fn media_streams(
    state: St<'_>,
    torrents: State<'_, Arc<TorrentService>>,
    episode_id: u32,
    category: Option<String>,
    audio: Option<AudioPreference>,
) -> Result<StreamList, AppError> {
    let (resolved, list, _) = collect_streams(&state, episode_id as i64, category, audio, Some(&torrents)).await?;
    let mut map = state.resolved.lock().unwrap_or_else(|e| e.into_inner());
    map.retain(|_, r| r.episode_id != episode_id as i64);
    map.extend(resolved);
    Ok(list)
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct MpvTarget {
    pub url: String,
    pub headers: HashMap<String, String>,
    pub user_agent: Option<String>,
    pub referrer: Option<String>,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SkipSegmentOut {
    pub kind: String,
    pub start_ms: f64,
    pub end_ms: f64,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SubtitleOption {
    pub id: String,
    pub label: String,
    pub lang: Option<String>,
    pub url: String,
    pub format: String,
    pub is_default: bool,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct NextEpisode {
    pub episode_id: u32,
    pub label: String,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct PlaybackSession {
    pub session_id: String,
    pub media_id: u32,
    pub episode_id: u32,
    pub kind: MediaKind,
    pub title: String,
    pub episode_label: Option<String>,
    pub stream: StreamOption,
    pub mpv: MpvTarget,
    pub proxy_url: String,
    pub subtitles: Vec<SubtitleOption>,
    pub skips: Vec<SkipSegmentOut>,
    pub resume_ms: Option<f64>,
    pub next: Option<NextEpisode>,
    pub alternatives: Vec<StreamOption>,
    pub thumbnail_url: Option<String>,
    /// Playing the downloaded copy: if it fails, the player asks again with `online` (iOS: the source once).
    pub offline: bool,
    /// "Playing in Spanish — no English stream found": Play had to pick another language.
    pub language_notice: Option<String>,
}

fn header_value(headers: &std::collections::BTreeMap<String, String>, name: &str) -> Option<String> {
    headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case(name))
        .map(|(_, v)| v.clone())
}

fn subtitle_options(
    proxy: &yorin_net::proxy::Proxy,
    token: &str,
    refs: &[yorin_media_core::SubtitleRef],
    prefix: &str,
) -> Vec<SubtitleOption> {
    refs.iter()
        .enumerate()
        .map(|(i, s)| SubtitleOption {
            id: format!("{prefix}{i}"),
            label: s.label.clone(),
            lang: s.lang.clone(),
            url: proxy.url_for(token, &s.url, Some("vtt")),
            format: "vtt".into(),
            is_default: s.is_default.unwrap_or(false),
        })
        .collect()
}

async fn aniskip(state: &MediaState, mal: &str, episode: f64) -> Vec<yorin_media_core::SkipSegment> {
    let Ok(mal) = mal.parse::<i64>() else { return vec![] };
    let url = yorin_media_core::aniskip::url(mal, episode.max(1.0) as i64, 0);
    let mut request = yorin_net::Request::get(url);
    request.timeout = Some(std::time::Duration::from_secs(8));
    match state.net.send(request).await {
        Ok(r) if yorin_media_core::aniskip::is_answer(r.status) => yorin_media_core::aniskip::parse(&r.body, 0),
        _ => vec![],
    }
}

/// What the player shows while it finds and opens a stream: the title's logo over its backdrop, as Stremio does.
#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct PlayIntro {
    pub title: String,
    /// The title's logo art: the meta add-on's (Cinemeta), else metahub's for its IMDb id, through `yorin://img`. It
    /// may still not exist (404), so the page falls back to the title.
    pub logo_url: Option<String>,
    pub backdrop_url: Option<String>,
}

/// The logo screen for an episode, asked for alongside `media_play` so it never holds playback up. The meta comes
/// from the add-ons' cache when the title page was opened before.
#[tauri::command]
#[specta::specta]
pub async fn media_play_intro(state: St<'_>, episode_id: u32) -> Result<PlayIntro, AppError> {
    let (m, imdb) = {
        let conn = state.conn();
        let e = db::episode(&conn, episode_id as i64)?
            .ok_or_else(|| AppError::NotFound(format!("episode {episode_id}")))?;
        let m =
            db::media(&conn, e.media_id as i64)?.ok_or_else(|| AppError::NotFound(format!("media {}", e.media_id)))?;
        let imdb = db::external_ids(&conn, m.id)?
            .into_iter()
            .find(|(k, v)| k == "imdb" && v.starts_with("tt"))
            .map(|(_, v)| v);
        (m, imdb)
    };
    let mut logo = None;
    if let Some(reference) = (m.source_id == slib::SOURCE_ID).then(|| Ref::parse(&m.url)).flatten() {
        let addons = state.addons();
        for addon in addons::answering(&addons, "meta", &reference.kind, Some(&reference.id)) {
            if let Ok(Some(meta)) = state
                .stremio
                .meta(&addon.manifest_url, &reference.kind, &reference.id)
                .await
            {
                logo = meta.logo.filter(|l| !l.is_empty());
                break;
            }
        }
    }
    let logo = logo.or_else(|| imdb.map(|id| format!("https://images.metahub.space/logo/medium/{id}/img")));
    Ok(PlayIntro {
        title: m.title,
        logo_url: img(logo.as_deref()),
        backdrop_url: img(m.background_url.as_deref().or(m.thumbnail_url.as_deref())),
    })
}

#[tauri::command]
#[specta::specta]
pub async fn media_play(
    state: St<'_>,
    torrents: State<'_, Arc<TorrentService>>,
    episode_id: u32,
    stream_id: Option<String>,
    category: Option<String>,
    online: Option<bool>,
    audio: Option<AudioPreference>,
) -> Result<PlaybackSession, AppError> {
    let episode_id = episode_id as i64;
    let mut prefs: Option<AudioPrefs> = None;
    // Offline first: a downloaded copy plays without asking the source (iOS batch 5).
    let local = if online.unwrap_or(false) || stream_id.is_some() {
        None
    } else {
        crate::downloads::shared().and_then(|d| d.local_episode(episode_id))
    };
    let mut known: Vec<(String, Resolved)> = state
        .resolved
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .iter()
        .filter(|(_, r)| r.episode_id == episode_id)
        .map(|(k, v)| (k.clone(), v.clone()))
        .collect();
    if let Some((_, side)) = &local {
        let mut stream = MediaStream::new(side.entry.clone());
        stream.container = if side.entry.ends_with(".m3u8") {
            StreamContainer::Hls
        } else if side.entry.ends_with(".mkv") {
            StreamContainer::Mkv
        } else {
            StreamContainer::Mp4
        };
        stream.quality = side.height.map(|h| format!("{h}p"));
        stream.label = Some("Downloaded".into());
        let info = ReleaseInfo {
            resolution: stream.quality.clone(),
            ..Default::default()
        };
        known = vec![(
            "downloaded".into(),
            Resolved {
                episode_id,
                provider_id: "downloaded".into(),
                provider_name: "Downloaded".into(),
                stream,
                binge_group: None,
                hints: None,
                raw: None,
                info,
                torrent: None,
            },
        )];
    } else if known.is_empty() || stream_id.is_none() {
        let (resolved, _, p) =
            collect_streams(&state, episode_id, category.clone(), audio.clone(), Some(&torrents)).await?;
        prefs = Some(p);
        state
            .resolved
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .extend(resolved.clone());
        known = resolved;
    }
    let (m, e, episodes, external, pref) = {
        let conn = state.conn();
        let e = db::episode(&conn, episode_id)?.ok_or_else(|| AppError::NotFound("episode".into()))?;
        let m = db::media(&conn, e.media_id as i64)?.ok_or_else(|| AppError::NotFound("media".into()))?;
        let episodes = db::episodes(&conn, m.id)?;
        let external: HashMap<String, String> = db::external_ids(&conn, m.id)?.into_iter().collect();
        let pref = db::stream_pref(&conn, m.id)?;
        (m, e, episodes, external, pref)
    };
    let prefs = prefs.unwrap_or_else(|| audio_prefs(&state, m.kind, audio));
    // Torrents only with torrent streaming on (and a VPN when required); Play skips the ones that can't start.
    let blocked = if torrents.prefs().enabled {
        torrents.blocked()
    } else {
        Some(crate::torrent::TURNED_OFF)
    };
    let quality = pref.quality.as_deref().and_then(|q| ranker::quality_height(Some(q)));
    let q = *state.quality.lock().unwrap_or_else(|e| e.into_inner());
    let ordered = play_order(known.clone(), &pref, category.as_deref(), quality, &prefs, &q);
    let chosen = match &stream_id {
        Some(id) => ordered.iter().find(|(k, _)| k == id).cloned(),
        None => ordered.iter().find(|(_, r)| !r.is_p2p() || blocked.is_none()).cloned(),
    }
    .ok_or_else(|| match blocked {
        Some(why) if known.iter().any(|(_, r)| r.is_p2p()) => {
            AppError::Source(format!("{why}: only torrent streams were found for this episode"))
        }
        _ => AppError::NotFound("No playable stream was found for this episode".into()),
    })?;
    let (chosen_id, r) = chosen;
    if r.is_p2p() {
        if let Some(why) = blocked {
            return Err(AppError::Source(match why {
                crate::torrent::NEEDS_VPN => {
                    "Needs a VPN: connect your VPN, or allow torrents without one in Settings › Anime, Movies & TV"
                        .to_string()
                }
                other => other.to_string(),
            }));
        }
    }
    let language_notice = audio::language_notice(
        &r.info,
        stream_id.is_some(),
        &ordered
            .iter()
            .filter(|(k, _)| *k != chosen_id)
            .map(|(_, x)| audio::audio_match(&x.info, &prefs))
            .collect::<Vec<_>>(),
        &prefs,
    );

    let proxy = state.proxy().await?;
    let mut torrent_id = None;
    let (token, proxy_url, mut subtitles, mpv_url) = match &local {
        Some((dir, side)) => {
            let token = proxy.register_dir(dir.clone());
            let subs = side
                .subtitles
                .iter()
                .enumerate()
                .map(|(i, s)| SubtitleOption {
                    id: format!("d{i}"),
                    label: s.label.clone(),
                    lang: s.lang.clone(),
                    url: proxy.file_url(&token, &s.file, Some("vtt")),
                    format: "vtt".into(),
                    is_default: s.is_default,
                })
                .collect();
            let url = proxy.file_url(&token, &side.entry, None);
            (token, url, subs, dir.join(&side.entry).display().to_string())
        }
        None if r.torrent.is_some() => {
            let t = r.torrent.as_ref().expect("checked");
            let mut spec = yorin_torrent::TorrentSpec::new(&t.info_hash, t.file_idx, &t.sources)
                .ok_or_else(|| AppError::Source("This torrent stream has no valid info hash".into()))?;
            spec.filename = r.hints.as_ref().and_then(|h| h.filename.clone());
            spec.episode = (m.kind != MediaKind::Movie && e.season >= 0.0 && e.number >= 0.0)
                .then_some((e.season.max(1.0) as u32, e.number as u32));
            spec.name = Some(m.title.clone());
            let stream = torrents.open(spec).await?;
            torrent_id = Some(stream.id);
            let token = proxy.register_source(Arc::new(TorrentSource(stream)));
            let name = r
                .hints
                .as_ref()
                .and_then(|h| h.filename.clone())
                .unwrap_or_else(|| "video.mkv".into());
            let url = proxy.source_url(&token, &name);
            let subs = subtitle_options(proxy, &token, &r.stream.subtitles, "s");
            (token, url.clone(), subs, url)
        }
        None => {
            let headers: Vec<(String, String)> = r.stream.headers.iter().map(|(k, v)| (k.clone(), v.clone())).collect();
            let token = proxy.register(headers);
            let url = proxy.url_for(&token, &r.stream.url, None);
            let subs = subtitle_options(proxy, &token, &r.stream.subtitles, "s");
            (token, url, subs, r.stream.url.clone())
        }
    };
    let mut skips = r.stream.skips.clone();
    if m.kind == MediaKind::Anime && skips.is_empty() {
        if let Some(mal) = external.get("mal") {
            skips = aniskip(&state, mal, e.number).await;
        }
    }
    let ending_start = skips
        .iter()
        .filter(|s| yorin_media_core::skip::is_ending(s.kind))
        .map(|s| s.start_ms)
        .min();
    let video = yorin_stremio::models::Ref::parse(&e.url).map(|x| (x.kind, x.id));
    // Stremio titles: subtitle add-ons are asked up front (OpenSubtitles v3 by default).
    if m.source_id == slib::SOURCE_ID && local.is_none() {
        if let Some((kind, id)) = &video {
            let (refs, _) = state
                .stremio
                .subtitles_from(&state.addons(), kind, id, r.hints.as_ref())
                .await;
            subtitles.extend(subtitle_options(proxy, &token, &refs, "o"));
        }
    }
    let resume = progress::resume_position(
        e.position_ms as i64,
        e.duration_ms as i64,
        ending_start,
        progress::DEFAULT_WATCHED_THRESHOLD,
    );
    let next = if m.kind == MediaKind::Movie {
        None
    } else {
        let candidates: Vec<progress::EpisodeCandidate> = episodes
            .iter()
            .map(|x| progress::EpisodeCandidate {
                id: x.id.to_string(),
                number: x.season.max(0.0) * 10_000.0 + x.number,
                playable: true,
                filler: x.filler,
            })
            .collect();
        progress::next_episode(&e.id.to_string(), &candidates, false).and_then(|c| {
            let x = episodes.iter().find(|x| x.id.to_string() == c.id)?;
            Some(NextEpisode {
                episode_id: x.id,
                label: db::episode_label(x.season, x.number, &x.name),
            })
        })
    };
    let session_id = format!("{token}-{episode_id}");
    state.sessions.lock().unwrap_or_else(|e| e.into_inner()).insert(
        session_id.clone(),
        Session {
            media_id: m.id,
            episode_id,
            token: token.clone(),
            ending_start_ms: ending_start,
            video,
            hints: r.hints.clone(),
            last_written_ms: e.position_ms as i64,
            seen: e.seen,
            torrent: torrent_id,
        },
    );
    // Playing a downloaded copy never overwrites the title's remembered stream.
    if local.is_none() {
        let conn = state.conn();
        let mut p = db::stream_pref(&conn, m.id)?;
        p.binge_group = r.binge_group.clone();
        p.release = Some(ReleaseKey::of(&r).to_json());
        p.category = category.clone().or(p.category);
        db::set_stream_pref(&conn, m.id, &p)?;
    }
    let rank_of = |id: &str| ordered.iter().position(|(k, _)| k == id).unwrap_or(usize::MAX);
    let alternatives = ordered
        .iter()
        .filter(|(k, _)| *k != chosen_id)
        .map(|(k, x)| option_of(k, x, &prefs, rank_of(k), blocked))
        .collect();
    Ok(PlaybackSession {
        session_id,
        media_id: m.id as u32,
        episode_id: episode_id as u32,
        kind: m.kind,
        title: m.title.clone(),
        episode_label: (m.kind != MediaKind::Movie).then(|| db::episode_label(e.season, e.number, &e.name)),
        stream: option_of(&chosen_id, &r, &prefs, rank_of(&chosen_id), None),
        mpv: MpvTarget {
            url: mpv_url,
            user_agent: header_value(&r.stream.headers, "user-agent"),
            referrer: header_value(&r.stream.headers, "referer"),
            headers: r
                .stream
                .headers
                .iter()
                .filter(|(k, _)| !k.eq_ignore_ascii_case("user-agent") && !k.eq_ignore_ascii_case("referer"))
                .map(|(k, v)| (k.clone(), v.clone()))
                .collect(),
        },
        proxy_url,
        subtitles,
        skips: skips
            .iter()
            .map(|s| SkipSegmentOut {
                kind: s.kind.as_str().into(),
                start_ms: s.start_ms as f64,
                end_ms: s.end_ms as f64,
            })
            .collect(),
        resume_ms: (resume > 0).then_some(resume as f64),
        next,
        alternatives,
        thumbnail_url: img(m.background_url.as_deref().or(m.thumbnail_url.as_deref())),
        offline: local.is_some(),
        language_notice,
    })
}

/// The order Play tries streams in: never a stream clearly in another language while another is left, then the
/// release the title played last (quick play: the next episode from the same release, a torrent too), HTTP/debrid
/// before torrents, the binge group of the last stream, the remembered provider, the audio language bucket
/// (preferred, also OK, multi, unknown), cached debrid before uncached, no camera copies, the preferred quality
/// (Settings) and file size, then the ranker's order (category, quality, container).
fn play_order(
    known: Vec<(String, Resolved)>,
    pref: &db::StreamPref,
    category: Option<&str>,
    quality: Option<i32>,
    audio: &AudioPrefs,
    q: &QualityPref,
) -> Vec<(String, Resolved)> {
    let last = ReleaseKey::parse(pref.release.as_deref());
    // The title's own remembered quality (picked from the list) wins over the setting.
    let q = QualityPref {
        height: quality.or(q.height),
        ..*q
    };
    let streams: Vec<MediaStream> = known.iter().map(|(_, r)| r.stream.clone()).collect();
    let prefs = ranker::StreamPreferences {
        kind: category.map(|c| StreamKind::parse(Some(c))),
        quality,
        supports_mkv: true,
        ..Default::default()
    };
    let ranked = ranker::rank(&streams, &prefs);
    let by_rank = |r: &Resolved| ranked.iter().position(|x| x.stream == r.stream).unwrap_or(usize::MAX);
    // Sub/Dub as asked (anime) goes before the quality, as in the ranker; the last release only counts in that kind.
    let other_kind = |r: &Resolved| prefs.kind.is_some_and(|k| r.stream.kind != k);
    let mut sorted = known;
    sorted.sort_by_key(|(_, r)| {
        (
            audio::is_other_language(&r.info, audio),
            !(last.as_ref().is_some_and(|k| k.matches(r)) && !other_kind(r)),
            r.is_p2p(),
            pref.binge_group.is_none() || r.binge_group != pref.binge_group,
            pref.provider.is_some() && pref.provider.as_deref() != Some(r.provider_id.as_str()),
            audio::choice_key(&r.info, audio),
            other_kind(r),
            q.key(r),
            by_rank(r),
        )
    });
    sorted
}

/// Streams for a download in the order Play would pick them, with the Download quality (`None`: best available)
/// in place of the remembered quality (iOS `DownloadStreamChoice`).
pub async fn download_streams(
    state: &MediaState,
    episode_id: i64,
    quality: Option<i32>,
) -> Result<Vec<Resolved>, AppError> {
    let pref = {
        let conn = state.conn();
        let e = db::episode(&conn, episode_id)?.ok_or_else(|| AppError::NotFound("episode".into()))?;
        db::stream_pref(&conn, e.media_id as i64)?
    };
    // Downloads never use torrents (no automatic downloads via torrents).
    let (known, _, prefs) = collect_streams(state, episode_id, pref.category.clone(), None, None).await?;
    let quality = quality.or(Some(4320));
    Ok(play_order(
        known,
        &pref,
        pref.category.as_deref(),
        quality,
        &prefs,
        &QualityPref::default(),
    )
    .into_iter()
    .map(|(_, r)| r)
    .collect())
}

/// Extra subtitles for a downloaded Stremio title (OpenSubtitles v3 and other subtitle add-ons).
pub async fn download_subtitles(
    state: &MediaState,
    episode_id: i64,
    r: &Resolved,
) -> Vec<yorin_media_core::SubtitleRef> {
    let (source_id, url) = {
        let conn = state.conn();
        let Ok(Some(e)) = db::episode(&conn, episode_id) else {
            return vec![];
        };
        let Ok(Some(m)) = db::media(&conn, e.media_id as i64) else {
            return vec![];
        };
        (m.source_id, e.url)
    };
    if source_id != slib::SOURCE_ID {
        return vec![];
    }
    let Some(video) = yorin_stremio::models::Ref::parse(&url) else {
        return vec![];
    };
    state
        .stremio
        .subtitles_from(&state.addons(), &video.kind, &video.id, r.hints.as_ref())
        .await
        .0
}

#[derive(Debug, Clone, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ProgressReport {
    pub session_id: String,
    pub position_ms: f64,
    pub duration_ms: f64,
    pub reason: String,
    /// The player crossed the watched line on a real engine position (iOS `markSeen`). Without it no write marks
    /// the episode seen, whatever position it carries.
    #[serde(default)]
    pub watched: bool,
}

/// A progress write (the player throttles ticks to 10 s): `seen` needs the player's own watched mark and the
/// watched rule with a known runtime (`progress::accept_progress`); a seen episode stays seen (a later rewind
/// doesn't unwatch it).
#[tauri::command]
#[specta::specta]
pub async fn media_report_progress<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    report: ProgressReport,
) -> Result<(), AppError> {
    let session = state
        .sessions
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&report.session_id)
        .cloned()
        .ok_or_else(|| AppError::NotFound("This playback session ended".into()))?;
    let Some(accepted) = progress::accept_progress(
        report.position_ms,
        report.duration_ms,
        session.ending_start_ms,
        progress::DEFAULT_WATCHED_THRESHOLD,
        session.seen,
        report.watched,
    ) else {
        return Ok(());
    };
    let (position, duration, watched) = (accepted.position_ms, accepted.duration_ms, accepted.seen);
    db::record_progress(&state.conn(), session.episode_id, position, duration, watched)?;
    if let Some(s) = state
        .sessions
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get_mut(&report.session_id)
    {
        s.last_written_ms = position;
        s.seen = watched;
    }
    if watched != session.seen || report.reason == "close" || report.reason == "episode" {
        changed(&app);
    }
    if watched && !session.seen {
        // Forward-only tracker updates (and a toast with Undo).
        crate::tracking::episode_watched(&app, session.episode_id);
        crate::account::unit_finished(&app, yorin_account::keys::Owner::Media, session.episode_id);
    }
    if report.reason == "close" || report.reason == "episode" {
        if watched {
            crate::downloads::episode_finished(&app, session.episode_id);
        }
        // Folder sync is nudged when the player closes (iOS).
        crate::sync::nudge(&app);
    }
    Ok(())
}

#[tauri::command]
#[specta::specta]
pub async fn media_more_subtitles(state: St<'_>, session_id: String) -> Result<Vec<SubtitleOption>, AppError> {
    let session = state
        .sessions
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&session_id)
        .cloned()
        .ok_or_else(|| AppError::NotFound("This playback session ended".into()))?;
    let (kind, id) = match session.video.clone() {
        Some(v) if yorin_stremio::models::is_imdb_id(v.1.split(':').next().unwrap_or("")) => v,
        _ => {
            let imdb = db::external_ids(&state.conn(), session.media_id)?
                .into_iter()
                .find(|(k, _)| k == "imdb")
                .map(|(_, v)| v);
            match imdb {
                Some(i) => ("movie".to_string(), i),
                None => return Ok(vec![]),
            }
        }
    };
    let (refs, _) = state
        .stremio
        .subtitles_from(&state.addons(), &kind, &id, session.hints.as_ref())
        .await;
    let proxy = state.proxy().await?;
    Ok(subtitle_options(proxy, &session.token, &refs, "o"))
}

#[tauri::command]
#[specta::specta]
pub async fn media_end_session(
    state: St<'_>,
    torrents: State<'_, Arc<TorrentService>>,
    session_id: String,
) -> Result<(), AppError> {
    let session = state
        .sessions
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .remove(&session_id);
    if let Some(s) = session {
        if let Ok(proxy) = state.proxy().await {
            proxy.revoke(&s.token);
        }
        // The player closed: the torrent stops now (removed, or paused with "keep until quit"). Never seeds.
        if let Some(id) = s.torrent {
            torrents.close(id).await;
        }
    }
    Ok(())
}

/// The P2P chip: peers, speed, buffered. `None` when the session plays no torrent.
#[tauri::command]
#[specta::specta]
pub fn media_torrent_status(
    state: St<'_>,
    torrents: State<'_, Arc<TorrentService>>,
    session_id: String,
) -> Option<TorrentStatus> {
    let id = state
        .sessions
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .get(&session_id)
        .and_then(|s| s.torrent)?;
    torrents.status(id)
}

#[tauri::command]
#[specta::specta]
pub async fn media_remember_stream(
    state: St<'_>,
    media_id: u32,
    provider_id: String,
    quality: Option<String>,
) -> Result<(), AppError> {
    let conn = state.conn();
    let mut p = db::stream_pref(&conn, media_id as i64)?;
    p.provider = Some(provider_id);
    p.quality = quality;
    db::set_stream_pref(&conn, media_id as i64, &p)?;
    Ok(())
}

// MARK: matching

#[tauri::command]
#[specta::specta]
pub async fn media_match_candidates(
    state: St<'_>,
    media_id: u32,
    provider_id: String,
) -> Result<Vec<MediaCard>, AppError> {
    let m = db::media(&state.conn(), media_id as i64)?.ok_or_else(|| AppError::NotFound("media".into()))?;
    let query = yorin_media_core::titles::searchable_main_title(&m.title);
    let mut cards = search_provider(&state, &provider_id, &query, 1).await?;
    let catalog = yorin_media_core::titles::CatalogTitle {
        titles: vec![m.title.clone()],
        start_year: m.year,
        format: None,
    };
    cards.sort_by_key(|c| {
        std::cmp::Reverse(yorin_media_core::titles::match_score(
            &catalog,
            &yorin_media_core::titles::CandidateTitle {
                title: c.title.clone(),
                english_title: None,
                year: c.year.map(|y| (y as i64).to_string()),
                kind: None,
            },
        ))
    });
    Ok(cards)
}

#[tauri::command]
#[specta::specta]
pub async fn media_set_match(state: St<'_>, media_id: u32, provider_id: String, url: String) -> Result<(), AppError> {
    let source = source_id_of(&provider_id)?;
    db::set_mapping(&state.conn(), "yorin-media", &media_id.to_string(), source, &url, true)?;
    Ok(())
}

// MARK: AniList-backed titles: Match with AniList and Watching from (`docs/anilist-search.md`)

/// "Match with AniList": AniList's results for the title (or `query`), the confident match first; its caption starts
/// with "Best match" when the score is strong.
#[tauri::command]
#[specta::specta]
pub async fn media_anilist_candidates(
    state: St<'_>,
    media_id: u32,
    query: Option<String>,
) -> Result<Vec<AniListCandidate>, AppError> {
    let m = db::media(&state.conn(), media_id as i64)?.ok_or_else(|| AppError::NotFound("media".into()))?;
    let q = query
        .filter(|q| !q.trim().is_empty())
        .unwrap_or_else(|| yorin_media_core::titles::searchable_main_title(&m.title));
    let found = anilist::search(&state, &q).await.map_err(AppError::Source)?;
    let mut scored: Vec<(i32, AniListCandidate)> = found
        .iter()
        .filter_map(|e| {
            let score = yorin_media_core::titles::match_score(
                &yorin_media_core::titles::CatalogTitle {
                    titles: anilist::titles(e),
                    start_year: e["startDate"]["year"].as_i64(),
                    format: None,
                },
                &yorin_media_core::titles::CandidateTitle {
                    title: m.title.clone(),
                    english_title: None,
                    year: m.year.map(|y| y.to_string()),
                    kind: None,
                },
            );
            Some((
                score,
                AniListCandidate {
                    anilist_id: e["id"].as_i64()? as f64,
                    mal_id: e["idMal"].as_i64().map(|v| v as f64),
                    title: anilist::display_title(e, false),
                    caption: anilist::caption(e),
                    cover_url: img(e["coverImage"]["large"].as_str()),
                    best: false,
                },
            ))
        })
        .collect();
    scored.sort_by_key(|(score, _)| std::cmp::Reverse(*score));
    if let Some((score, first)) = scored.first_mut() {
        first.best = *score >= yorin_media_core::titles::MATCH_ACCEPT;
    }
    Ok(scored.into_iter().map(|(_, c)| c).collect())
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct AniListCandidate {
    pub anilist_id: f64,
    pub mal_id: Option<f64>,
    pub title: String,
    pub caption: String,
    pub cover_url: Option<String>,
    /// The confident match, listed first.
    pub best: bool,
}

/// Links the entry to an AniList title (and its MAL id): tracking, seasons and the add-ons on for anime use it.
#[tauri::command]
#[specta::specta]
pub async fn media_link_anilist<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    media_id: u32,
    anilist_id: f64,
    mal_id: Option<f64>,
) -> Result<(), AppError> {
    {
        let conn = state.conn();
        db::set_external_id(&conn, media_id as i64, "anilist", &(anilist_id as i64).to_string())?;
        if let Some(mal) = mal_id {
            db::set_external_id(&conn, media_id as i64, "mal", &(mal as i64).to_string())?;
        }
    }
    changed(&app);
    Ok(())
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct WatchChoice {
    /// `addons` or `source:<id>`.
    pub key: String,
    pub name: String,
}

#[derive(Debug, Clone, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct WatchChoices {
    /// The current choice; `None` for an AniList title that lists every source and add-on ("All sources").
    pub current: Option<String>,
    pub choices: Vec<WatchChoice>,
    /// The entry has an AniList id (else the page offers Match with AniList).
    pub anilist_linked: bool,
}

/// "Watching from": the Stremio add-ons (when one is on for anime) and the installed anime sources.
#[tauri::command]
#[specta::specta]
pub async fn media_watch_choices(state: St<'_>, media_id: u32) -> Result<WatchChoices, AppError> {
    // Before the lock: `addons()` takes it too, and std's Mutex isn't reentrant (holding it here froze the app).
    let addons = state.addons();
    let conn = state.conn();
    let m = db::media(&conn, media_id as i64)?.ok_or_else(|| AppError::NotFound("media".into()))?;
    let linked = db::external_ids(&conn, m.id)?.iter().any(|(k, _)| k == "anilist");
    if m.kind != MediaKind::Anime || m.source_id == slib::SOURCE_ID {
        return Ok(WatchChoices {
            current: None,
            choices: vec![],
            anilist_linked: linked,
        });
    }
    let addons_on = addons
        .iter()
        .any(|a| a.is_usable() && use_for_anime(&conn, &a.manifest));
    let mut choices: Vec<WatchChoice> = vec![];
    if addons_on {
        choices.push(WatchChoice {
            key: "addons".into(),
            name: "Stremio add-ons".into(),
        });
    }
    let mut sources: Vec<_> = state
        .sources
        .installed()
        .into_iter()
        .filter(|i| i.entry.types.iter().any(|t| t == "anime"))
        .collect();
    sources.sort_by_key(|i| i.entry.name.to_lowercase());
    choices.extend(sources.into_iter().map(|i| WatchChoice {
        key: format!("source:{}", i.id()),
        name: i.entry.name.clone(),
    }));
    let current = if m.source_id == anilist::SOURCE_ID {
        db::flag(&conn, &anilist::addons_only_flag(m.id))?.then(|| "addons".to_string())
    } else {
        Some(format!("source:{}", m.source_id))
    };
    Ok(WatchChoices {
        current,
        choices,
        anilist_linked: linked,
    })
}

/// Moves the title to `key`'s source (the strict match over AniList's titles; the add-ons through the Kitsu id),
/// keeping progress per episode number. Fails with "<source> doesn't have this title" and leaves it where it was.
#[tauri::command]
#[specta::specta]
pub async fn media_switch_source<R: Runtime>(
    app: AppHandle<R>,
    state: St<'_>,
    media_id: u32,
    key: String,
) -> Result<(), AppError> {
    let (m, external) = {
        let conn = state.conn();
        let m = db::media(&conn, media_id as i64)?.ok_or_else(|| AppError::NotFound("media".into()))?;
        let external: HashMap<String, String> = db::external_ids(&conn, m.id)?.into_iter().collect();
        (m, external)
    };
    let id = |k: &str| external.get(k).and_then(|v| v.trim().parse::<i64>().ok());
    let (anilist_id, mal) = (id("anilist"), id("mal"));
    let tried = if key == "addons" {
        "The Stremio add-ons".to_string()
    } else {
        source_name(&state, source_id_of(&key)?)
    };
    let not_found = || AppError::NotFound(format!("{tried} doesn't have this title"));
    let (source_id, url) = if key == "addons" {
        let aid = anilist_id.ok_or_else(not_found)?;
        let ids = state
            .stremio
            .anime_ids(&anime::Known {
                anilist: Some(aid),
                mal,
                kitsu: id("kitsu"),
                movie: false,
            })
            .await;
        ids.ids.kitsu.ok_or_else(not_found)?;
        (anilist::SOURCE_ID, anilist::url(aid))
    } else {
        let target = source_id_of(&key)?;
        let entry = match anilist_id {
            Some(aid) => anilist::entry(&state, aid).await.ok().flatten(),
            None => None,
        }
        .unwrap_or_else(|| json!({ "title": { "romaji": m.title }, "startDate": { "year": m.year } }));
        let found = anilist::match_on(&state, &entry, target).await.ok_or_else(not_found)?;
        (target, found.url)
    };
    {
        let conn = state.conn();
        let flag = anilist::addons_only_flag(m.id);
        if key == "addons" {
            db::set_flag(&conn, &flag)?;
        } else {
            db::clear_flag(&conn, &flag)?;
        }
    }
    if source_id == m.source_id && url == m.url {
        changed(&app);
        return Ok(());
    }
    let (detail, list, _, _) = fetch_detail(&state, source_id, &url).await?;
    let episodes = network_episodes(&list);
    if episodes.is_empty() {
        return Err(not_found());
    }
    {
        let mut conn = state.conn();
        db::move_media(&mut conn, m.id, source_id, &url, &episodes)?;
        for (k, provider) in [("anilistId", "anilist"), ("malId", "mal")] {
            if let Some(v) = text(&detail, k) {
                db::set_external_id(&conn, m.id, provider, &v)?;
            }
        }
    }
    changed(&app);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn resolved(id: &str, provider: &str, raw: &str, binge: Option<&str>) -> (String, Resolved) {
        let mut stream = MediaStream::new(format!("https://debrid.example/{id}.mkv"));
        stream.quality = release::resolution(raw).map(str::to_string);
        stream.label = Some(provider.into());
        (
            id.into(),
            Resolved {
                episode_id: 1,
                provider_id: format!("addon:{provider}"),
                provider_name: provider.into(),
                stream,
                binge_group: binge.map(str::to_string),
                hints: None,
                raw: Some(raw.into()),
                info: release_info(Some(raw), None, None, "Example Show Go West, Italian Man"),
                torrent: None,
            },
        )
    }

    fn torrent(id: &str, raw: &str, binge: Option<&str>) -> (String, Resolved) {
        let (id, mut r) = resolved(id, "ExampleStreams", raw, binge);
        r.stream = MediaStream::new("magnet:?xt=urn:btih:08ada5a7a6183aae1e09d831df6748d566095a10".to_string());
        r.info.source = Some("p2p".into());
        r.torrent = Some(TorrentRef {
            info_hash: "08ada5a7a6183aae1e09d831df6748d566095a10".into(),
            file_idx: None,
            sources: vec![],
            seeders: Some(40),
        });
        (id, r)
    }

    /// Torrents come after every HTTP/debrid stream, even in the preferred language or through the remembered
    /// add-on and its binge group; only a stream clearly in another language ranks below them.
    #[test]
    fn play_order_puts_debrid_and_web_streams_before_torrents() {
        let known = vec![
            torrent("t-en-4k", "ExampleStreams\n4k\nExample Show S01E01 2160p\n🇬🇧", Some("grp")),
            resolved(
                "unknown",
                "MediaFusion",
                "MediaFusion | RD ⚡\n720p\nExample.Show.S01E01.720p",
                None,
            ),
            resolved("spanish", "Comet", "[RD⚡] Comet 1080p\nExample Show S01E01\n🇪🇸", None),
            resolved("en", "Comet", "[RD⚡] Comet 480p\nExample.Show.S01E01.480p\n🌎 en", None),
        ];
        let pref = db::StreamPref {
            provider: Some("addon:ExampleStreams".into()),
            binge_group: Some("grp".into()),
            ..Default::default()
        };
        let en = AudioPrefs::new("en", &[]);
        let order = ids(play_order(
            known.clone(),
            &pref,
            None,
            None,
            &en,
            &QualityPref::default(),
        ));
        assert_eq!(order, ["en", "unknown", "t-en-4k", "spanish"]);
        let order = ids(play_order(
            known.clone(),
            &pref,
            None,
            None,
            &AudioPrefs::default(),
            &QualityPref::default(),
        ));
        assert_eq!(order[3], "t-en-4k");

        let (id, r) = &known[0];
        let o = option_of(id, r, &en, 2, Some("Needs a VPN"));
        assert!(o.p2p);
        assert_eq!(o.tags.source.as_deref(), Some("p2p"));
        assert_eq!(o.blocked.as_deref(), Some("Needs a VPN"));
        let (id, r) = &known[1];
        let web = option_of(id, r, &en, 0, Some("Needs a VPN"));
        assert!(!web.p2p && web.blocked.is_none(), "the gate only blocks torrents");
    }

    fn ids(order: Vec<(String, Resolved)>) -> Vec<String> {
        order.into_iter().map(|(id, _)| id).collect()
    }

    /// The Example Show report: a Spanish 4K release came first and played. With English preferred it never wins
    /// while anything else is there, not even through the remembered add-on or last episode's binge group.
    #[test]
    fn play_order_never_picks_another_language_first() {
        let known = vec![
            resolved(
                "spanish",
                "ExampleStreams",
                "[RD+] ExampleStreams\n4k\nExample Show S01E01 2160p Castellano\n🇪🇸",
                Some("es-group"),
            ),
            resolved(
                "unknown",
                "MediaFusion",
                "MediaFusion | RD ⚡\n1080p\nExample.Show.S01E01.1080p.WEB",
                None,
            ),
            resolved(
                "english",
                "Comet",
                "[RD⚡] Comet 720p\nExample.Show.S01E01.720p\n🌎 en",
                None,
            ),
            resolved(
                "uncached",
                "ExampleStreams",
                "[RD download] ExampleStreams\n1080p\nExample Show S01E01\n🇬🇧",
                None,
            ),
        ];
        let en = AudioPrefs::new("en", &[]);
        let pref = db::StreamPref {
            provider: Some("addon:ExampleStreams".into()),
            binge_group: Some("es-group".into()),
            ..Default::default()
        };
        let order = ids(play_order(
            known.clone(),
            &pref,
            None,
            None,
            &en,
            &QualityPref::default(),
        ));
        assert_eq!(order, ["uncached", "english", "unknown", "spanish"]);

        // Without a remembered add-on: the preferred language first, cached before uncached.
        let order = ids(play_order(
            known.clone(),
            &db::StreamPref::default(),
            None,
            None,
            &en,
            &QualityPref::default(),
        ));
        assert_eq!(order, ["english", "uncached", "unknown", "spanish"]);

        // No preference: the old order (binge group, remembered add-on, quality).
        let order = ids(play_order(
            known,
            &pref,
            None,
            None,
            &AudioPrefs::default(),
            &QualityPref::default(),
        ));
        assert_eq!(order[0], "spanish");
    }

    /// Quick play: the next episode comes from the release the last one played, a torrent too (a torrent that can't
    /// start is skipped by Play itself).
    #[test]
    fn play_order_keeps_the_last_release() {
        let mut ep5 = torrent("pack", "ExampleStreams\n1080p\nShow S01 1080p", None);
        ep5.1.hints = Some(routes::FileHints {
            filename: Some("[GroupA] Show - 05 (1080p) [A1B2C3D4].mkv".into()),
            ..Default::default()
        });
        let pref = db::StreamPref {
            release: Some(ReleaseKey::of(&ep5.1).to_json()),
            ..Default::default()
        };
        let mut ep6 = torrent("pack6", "ExampleStreams\n1080p\nShow S01 1080p", None);
        ep6.1.hints = Some(routes::FileHints {
            filename: Some("[GroupA] Show - 06 (1080p) [FFEE0011].mkv".into()),
            ..Default::default()
        });
        ep6.1.torrent.as_mut().unwrap().info_hash = "1111111111111111111111111111111111111111".into();
        let known = vec![
            resolved("web", "Comet", "[RD⚡] Comet 2160p\nShow.S01E06.2160p.WEB-DL-Grp", None),
            ep6,
        ];
        let en = AudioPrefs::default();
        let order = ids(play_order(
            known.clone(),
            &pref,
            None,
            None,
            &en,
            &QualityPref::default(),
        ));
        assert_eq!(order, ["pack6", "web"], "same group and file pattern");
        // Nothing remembered: HTTP before torrents as before.
        let order = ids(play_order(
            known,
            &db::StreamPref::default(),
            None,
            None,
            &en,
            &QualityPref::default(),
        ));
        assert_eq!(order, ["web", "pack6"]);
    }

    /// Settings › Preferred quality decides after the language rule; "Prefer smaller files" breaks ties by size.
    #[test]
    fn play_order_follows_the_preferred_quality() {
        let known = vec![
            resolved(
                "4k",
                "Comet",
                "[RD⚡] Comet 2160p\nExample.Show.S01E01.2160p\n💾 20 GB",
                None,
            ),
            resolved(
                "1080-big",
                "Comet",
                "[RD⚡] Comet 1080p\nExample.Show.S01E01.1080p\n💾 6 GB",
                None,
            ),
            resolved(
                "1080-small",
                "Comet",
                "[RD⚡] Comet 1080p\nExample.Show.S01E01.1080p\n💾 2 GB",
                None,
            ),
            resolved(
                "720",
                "Comet",
                "[RD⚡] Comet 720p\nExample.Show.S01E01.720p\n💾 1 GB",
                None,
            ),
            resolved("es", "Comet", "[RD⚡] Comet 1080p\nExample Show S01E01 1080p\n🇪🇸", None),
        ];
        let en = AudioPrefs::new("en", &[]);
        let none = db::StreamPref::default();
        let best = ids(play_order(
            known.clone(),
            &none,
            None,
            None,
            &en,
            &QualityPref::default(),
        ));
        assert_eq!(best[0], "4k");
        assert_eq!(best[4], "es", "the language rule first");
        let p1080 = QualityPref {
            height: Some(1080),
            smaller: true,
        };
        let order = ids(play_order(known.clone(), &none, None, None, &en, &p1080));
        assert_eq!(order[..2], ["1080-small", "1080-big"]);
        let p720 = QualityPref {
            height: Some(720),
            smaller: false,
        };
        assert_eq!(ids(play_order(known, &none, None, None, &en, &p720))[0], "720");
    }

    #[test]
    fn options_carry_tags_and_the_audio_match() {
        let (id, r) = resolved(
            "x",
            "ExampleStreams",
            "[RD+] ExampleStreams\n1080p\nExample Show S01E01\n👤 12 💾 2 GB\n🇪🇸",
            None,
        );
        let o = option_of(&id, &r, &AudioPrefs::new("en", &[]), 3, None);
        assert_eq!(o.audio_match, "other");
        assert_eq!(o.rank, 3);
        assert_eq!(o.tags.audio_langs, ["es"]);
        assert_eq!(o.tags.debrid.as_deref(), Some("RD"));
        assert_eq!(o.tags.seeders, Some(12));
        assert!(o.raw.as_deref().is_some_and(|t| t.starts_with("[RD+] ExampleStreams")));
    }
}
