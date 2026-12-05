//! Aidoku sources (`yorin-aidoku`): Aidoku source lists are repos like Yorin's `index.json`, their `.aix` packages
//! install as extensions (`aidoku:<id>` in the extension table, files in `extensions/aidoku/<id>/`), and each
//! package's source is a manga source here like any other (Browse, search, filters, the library, library updates,
//! the reader and downloads), with its settings screen. This is the dispatch the manga commands call for Aidoku
//! source ids, as `suwayomi.rs` is for Suwayomi's.
//!
//! A manga's `url` is the source's manga key; a chapter's `url` is the manga key and chapter key joined by a tab
//! (as on iOS, so backups and sync match).

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, RwLock},
};

use serde::{Deserialize, Serialize};
use tauri::State;
use yorin_aidoku::{
    models::{Chapter, Manga},
    package::ListEntry,
    settings::Setting,
    source::app_id,
    AixError, AixSource, Package, SettingsStore, SourceEnv, SourceList,
};
use yorin_db::manga as db;
use yorin_js::models::{MangasPage, Page, SChapter, SManga};
use yorin_net::Request;

use super::{sha256_hex, Db, IndexEntry, IndexSource, MangaState};
use crate::commands::AppError;

/// The prefix of an Aidoku package in the extension table and lists.
pub const PKG_PREFIX: &str = "aidoku:";

impl From<AixError> for AppError {
    fn from(e: AixError) -> Self {
        match e {
            AixError::Net(n) => n.into(),
            other => AppError::Source(other.to_string()),
        }
    }
}

pub fn is_package(pkg: &str) -> bool {
    pkg.starts_with(PKG_PREFIX)
}

/// What an installed package remembers next to its `.aix`.
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Manifest {
    entry: Option<ListEntry>,
    list_url: String,
    #[serde(default)]
    dynamic_settings: Vec<Setting>,
}

/// Installed Aidoku sources by Yorin source id.
#[derive(Default)]
pub struct Sources {
    map: RwLock<HashMap<i64, Arc<AixSource>>>,
}

impl Sources {
    pub fn get(&self, id: i64) -> Option<Arc<AixSource>> {
        self.map.read().unwrap_or_else(|e| e.into_inner()).get(&id).cloned()
    }

    pub fn is_source(&self, id: i64) -> bool {
        self.map.read().unwrap_or_else(|e| e.into_inner()).contains_key(&id)
    }

    pub fn all(&self) -> Vec<Arc<AixSource>> {
        self.map
            .read()
            .unwrap_or_else(|e| e.into_inner())
            .values()
            .cloned()
            .collect()
    }

    fn insert(&self, s: Arc<AixSource>) {
        self.map.write().unwrap_or_else(|e| e.into_inner()).insert(s.id, s);
    }

    fn remove_package(&self, source_id: &str) {
        self.map
            .write()
            .unwrap_or_else(|e| e.into_inner())
            .retain(|_, s| s.info.id != source_id);
    }
}

/// A source's settings in the per-source preference table.
struct SourcePrefs {
    db: Db,
    source_id: i64,
}

impl SettingsStore for SourcePrefs {
    fn get(&self, key: &str) -> Option<String> {
        let conn = self.db.lock().ok()?;
        db::pref_get(&conn, self.source_id, key).ok().flatten()
    }

    fn set(&self, key: &str, json: Option<&str>) {
        if let Ok(conn) = self.db.lock() {
            let _ = db::pref_set(&conn, self.source_id, key, json);
        }
    }
}

fn folder(state: &MangaState, id: &str) -> PathBuf {
    state.data_dir.join("extensions").join("aidoku").join(id)
}

fn env(state: &MangaState, source_id: i64) -> SourceEnv {
    SourceEnv {
        net: Arc::new(state.net.clone()),
        runtime: tauri::async_runtime::handle().inner().clone(),
        store: Arc::new(SourcePrefs {
            db: state.db.clone(),
            source_id,
        }),
        log: Arc::new(|m: &str| eprintln!("aidoku {m}")),
        rate_limits_enabled: true,
    }
}

/// An Aidoku list's sources as extension index entries (`pkg` `aidoku:<id>`, absolute package and icon URLs).
pub fn index_entries(list: &SourceList, list_url: &str) -> Vec<IndexEntry> {
    list.sources
        .iter()
        .filter_map(|s| {
            Some(IndexEntry {
                name: s.name.clone(),
                pkg: format!("{PKG_PREFIX}{}", s.id),
                version_code: s.version,
                version_name: s.version.to_string(),
                lang: s.lang(),
                nsfw: serde_json::Value::Bool(s.is_nsfw()),
                api: None,
                file: s.package_url(list_url)?,
                sha256: String::new(),
                icon: s.icon_url(list_url),
                sources: vec![IndexSource {
                    name: s.name.clone(),
                    lang: s.lang(),
                    id: app_id(&s.id).to_string(),
                    base_url: s.base_url.clone().unwrap_or_default(),
                }],
            })
        })
        .collect()
}

/// Loads an installed package (re-hashing it first: a changed file lands in "broken").
fn load(state: &MangaState, info: &db::InstalledExtension) -> Result<Arc<AixSource>, String> {
    let id = info.pkg.trim_start_matches(PKG_PREFIX);
    let dir = folder(state, id);
    let data = std::fs::read(dir.join("source.aix")).map_err(|e| format!("package missing: {e}"))?;
    if sha256_hex(&data) != info.sha256 {
        return Err("The package changed on disk since it was installed".into());
    }
    let manifest: Option<Manifest> = std::fs::read(dir.join("manifest.json"))
        .ok()
        .and_then(|m| serde_json::from_slice(&m).ok());
    let package = Package::parse(&data).map_err(|e| e.to_string())?;
    let extra = manifest.map(|m| m.dynamic_settings).unwrap_or_default();
    let source = AixSource::new(&package, extra, env(state, app_id(&package.info.id))).map_err(|e| e.to_string())?;
    let _ = db::remember_source(&state.conn(), source.id, &source.name, &source.lang);
    state.aidoku.insert(source.clone());
    Ok(source)
}

/// Loads every installed package (at launch).
pub fn load_installed(state: &MangaState, installed: &[db::InstalledExtension]) {
    for info in installed.iter().filter(|i| is_package(&i.pkg)) {
        if let Err(e) = load(state, info) {
            eprintln!("aidoku package {} is broken: {e}", info.pkg);
            state
                .broken
                .write()
                .unwrap_or_else(|e| e.into_inner())
                .insert(info.pkg.clone(), e);
        }
    }
}

/// Downloads, checks and installs (or updates) a package from a list.
pub async fn install(state: &MangaState, entry: &IndexEntry, repo_url: &str) -> Result<(), AppError> {
    let id = entry.pkg.trim_start_matches(PKG_PREFIX).to_string();
    let resp = state
        .net
        .send(Request {
            ensure_success: true,
            ..Request::get(&entry.file)
        })
        .await?;
    let data = resp.body.to_vec();
    let package = Package::parse(&data)?;
    if package.info.id != id {
        return Err(AppError::Integrity(format!(
            "The package is {}, not {id} as the source list says",
            package.info.id
        )));
    }
    // Load the module once now (running its `start`), so a package this host can't run is refused instead of
    // installed, and read its dynamic settings.
    let source_id = app_id(&id);
    let probe = AixSource::new(&package, vec![], env(state, source_id))?;
    probe.run(|_| Ok(())).await?;
    let dynamic_settings = if probe.exports.contains("get_settings") {
        probe.run(|i| i.dynamic_settings()).await.unwrap_or_default()
    } else {
        vec![]
    };
    let list_entry = state
        .aidoku_lists
        .read()
        .unwrap_or_else(|e| e.into_inner())
        .get(repo_url)
        .and_then(|l| l.sources.iter().find(|s| s.id == id).cloned());
    let manifest = Manifest {
        entry: list_entry,
        list_url: repo_url.to_string(),
        dynamic_settings,
    };
    let dir = folder(state, &id);
    tokio::fs::create_dir_all(&dir).await?;
    tokio::fs::write(dir.join("source.aix"), &data).await?;
    tokio::fs::write(
        dir.join("manifest.json"),
        serde_json::to_vec(&manifest).map_err(|e| AppError::Io(e.to_string()))?,
    )
    .await?;
    let info = db::InstalledExtension {
        pkg: entry.pkg.clone(),
        name: package.info.name.clone(),
        lang: entry.lang.clone(),
        nsfw: package.info.content_rating.unwrap_or(0) >= 2,
        version_code: package.info.version,
        version_name: package.info.version.to_string(),
        api: 0,
        repo_url: repo_url.to_string(),
        sha256: sha256_hex(&data),
        icon_url: entry.icon.clone(),
        sources_json: serde_json::to_string(&entry.sources).unwrap_or_else(|_| "[]".into()),
    };
    state.aidoku.remove_package(&id);
    load(state, &info).map_err(AppError::Source)?;
    db::save_extension(&state.conn(), &info)?;
    state
        .broken
        .write()
        .unwrap_or_else(|e| e.into_inner())
        .remove(&info.pkg);
    Ok(())
}

pub fn uninstall(state: &MangaState, pkg: &str) {
    let id = pkg.trim_start_matches(PKG_PREFIX);
    state.aidoku.remove_package(id);
    let _ = std::fs::remove_dir_all(folder(state, id));
}

// MARK: the manga side's dispatch

fn source(state: &MangaState, id: i64) -> Result<Arc<AixSource>, AppError> {
    state
        .aidoku
        .get(id)
        .ok_or_else(|| AppError::NotFound(format!("Source {id} is not installed")))
}

fn join(list: &Option<Vec<String>>) -> Option<String> {
    list.as_ref().filter(|l| !l.is_empty()).map(|l| l.join(", "))
}

/// Aidoku's status (unknown, ongoing, completed, cancelled, hiatus) as the app's.
pub fn smanga(m: &Manga) -> SManga {
    SManga {
        url: m.key.clone(),
        title: m.title.clone(),
        artist: join(&m.artists),
        author: join(&m.authors),
        description: m.description.clone(),
        genre: join(&m.tags),
        status: match m.status {
            1 => 1,
            2 => 2,
            3 => 5,
            4 => 6,
            _ => 0,
        },
        thumbnail_url: m.cover.clone(),
        update_strategy: if m.update_strategy == 1 { 1 } else { 0 },
        initialized: false,
    }
}

/// The title as the source sees it, from what the app stored.
fn aidoku_manga(m: &SManga) -> Manga {
    let split = |s: &Option<String>| -> Option<Vec<String>> {
        s.as_ref().map(|v| {
            v.split(',')
                .map(|x| x.trim().to_string())
                .filter(|x| !x.is_empty())
                .collect()
        })
    };
    Manga {
        cover: m.thumbnail_url.clone(),
        artists: m.artist.clone().map(|a| vec![a]),
        authors: m.author.clone().map(|a| vec![a]),
        description: m.description.clone(),
        tags: split(&m.genre),
        status: match m.status {
            1 => 1,
            2 | 4 => 2,
            5 => 3,
            6 => 4,
            _ => 0,
        },
        update_strategy: if m.update_strategy == 1 { 1 } else { 0 },
        ..Manga::new(&m.url, &m.title)
    }
}

fn page_of(r: yorin_aidoku::models::MangaPage) -> MangasPage {
    MangasPage {
        mangas: r.entries.iter().map(smanga).collect(),
        has_next_page: r.has_next_page,
    }
}

/// Popular, latest or search results (`page` from 1). `filters` is the filter sheet's JSON with the user's states.
pub async fn browse(
    state: &MangaState,
    id: i64,
    kind: yorin_suwayomi::BrowseType,
    page: u32,
    query: &str,
    filters: &serde_json::Value,
) -> Result<MangasPage, AppError> {
    let s = source(state, id)?;
    let page = page.max(1) as i32;
    let result = match kind {
        yorin_suwayomi::BrowseType::Popular => s.popular(page).await?,
        yorin_suwayomi::BrowseType::Latest => s.latest(page).await?,
        yorin_suwayomi::BrowseType::Search => s.search(page, query, filters).await?,
    };
    Ok(page_of(result))
}

pub async fn filters(state: &MangaState, id: i64) -> Result<String, AppError> {
    Ok(source(state, id)?.filters_json().await.to_string())
}

/// A title's details (when asked for) and its chapters, newest first.
pub async fn manga_update(
    state: &MangaState,
    id: i64,
    manga: &SManga,
    details: bool,
) -> Result<(Option<SManga>, Vec<SChapter>), AppError> {
    let s = source(state, id)?;
    let out = s.manga_update(aidoku_manga(manga), details, true).await?;
    let chapters = out
        .chapters
        .clone()
        .unwrap_or_default()
        .iter()
        .map(|c: &Chapter| {
            let (url, name) = s.app_chapter(&out.key, c);
            SChapter {
                url,
                name,
                date_upload: c.date_uploaded.unwrap_or(0) as f64 * 1000.0,
                chapter_number: c.chapter_number.map(f64::from).unwrap_or(-1.0),
                scanlator: join(&c.scanlators),
            }
        })
        .collect();
    let details = details.then(|| {
        let mut m = manga.merging(&smanga(&out));
        m.initialized = true;
        m
    });
    Ok((details, chapters))
}

pub async fn pages(state: &MangaState, id: i64, chapter: &SChapter) -> Result<Vec<Page>, AppError> {
    let s = source(state, id)?;
    Ok(s.pages(&chapter.url, &chapter.name, chapter.chapter_number)
        .await?
        .into_iter()
        .enumerate()
        .map(|(i, p)| Page {
            index: i as i32,
            url: p.url,
            image_url: Some(p.image_url),
        })
        .collect())
}

/// A page's image through the source (its image request, chapter archive or image processing).
pub async fn page_image(state: &MangaState, id: i64, page: &Page) -> Result<Vec<u8>, AppError> {
    let s = source(state, id)?;
    let image_url = page.image_url.clone().unwrap_or_else(|| page.url.clone());
    Ok(s.fetch_image(&page.url, &image_url).await?)
}

// MARK: IPC

type St<'a> = State<'a, Arc<MangaState>>;

fn sid(s: &str) -> Result<i64, AppError> {
    s.parse()
        .map_err(|_| AppError::NotFound(format!("Invalid source id {s}")))
}

/// A source's settings screen as JSON: `[{key, title, kind, value, options?, subtitle?, …}]`.
#[tauri::command]
#[specta::specta]
pub async fn aidoku_settings(state: St<'_>, source_id: String) -> Result<String, AppError> {
    let s = source(&state, sid(&source_id)?)?;
    Ok(serde_json::Value::Array(s.settings_view()).to_string())
}

/// Stores one setting (`value_json` is the value as JSON; `null` goes back to the default).
#[tauri::command]
#[specta::specta]
pub async fn aidoku_setting_set(
    state: St<'_>,
    source_id: String,
    key: String,
    value_json: String,
) -> Result<(), AppError> {
    let s = source(&state, sid(&source_id)?)?;
    let value: serde_json::Value =
        serde_json::from_str(&value_json).map_err(|e| AppError::Source(format!("Not a value: {e}")))?;
    Ok(s.set_setting(&key, &value)?)
}
