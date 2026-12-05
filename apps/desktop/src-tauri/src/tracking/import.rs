//! Settings › Tracking › "Import from trackers": reads the lists of every logged-in tracker (preview), then adds
//! what isn't in the library yet (manga from the first source with a good title match, anime by AniList id, movies
//! and shows by IMDb id) into the status it has there, with the progress marked, and links the trackers. Titles
//! already in the library are only linked. Nothing is removed or moved back. The rules are `yorin_track::import`.

use std::{
    collections::{hash_map::Entry, HashMap},
    sync::Arc,
};

use futures_util::{stream, StreamExt};
use serde::{Deserialize, Serialize};
use serde_json::json;
use specta::Type;
use tauri::{AppHandle, Emitter, Manager, Runtime, State};
use yorin_db::{
    media::{self as mdb, MediaKind},
    rusqlite::{params, Connection, OptionalExtension},
    track::{self as tdb, Owner},
};
use yorin_track::{
    import::{self as rules, ImportItem},
    model::{now_ms, Kind, TrackerId},
};

use super::{entry_to_row, TrackingState, EVENT_CHANGED};
use crate::{
    commands::AppError,
    manga::{commands as manga, protocol::img_url, MangaState},
    media::{anilist, commands as media, MediaState},
};

pub const EVENT_PROGRESS: &str = "tracker-import-progress";
/// Titles imported at once.
const PARALLEL: usize = 3;
/// Search results looked at per source.
const RESULTS_PER_SOURCE: usize = 12;

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ImportPreview {
    pub items: Vec<ImportItem>,
    /// Trackers whose list couldn't be read, with why.
    pub failed: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub enum ImportOutcome {
    Added,
    Linked,
    NotFound,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ImportResult {
    pub key: String,
    pub title: String,
    pub kind: Kind,
    pub outcome: ImportOutcome,
    /// `manga` or `media`, with the local id, for Added / Linked.
    pub owner: Option<String>,
    pub local_id: Option<u32>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ImportProgress {
    pub done: u32,
    pub total: u32,
    pub title: String,
}

/// Every logged-in tracker's lists, merged per title.
#[tauri::command]
#[specta::specta]
pub async fn tracker_import_preview(state: State<'_, Arc<TrackingState>>) -> Result<ImportPreview, AppError> {
    let mut items = vec![];
    let mut failed = vec![];
    for t in TrackerId::ALL.into_iter().filter(|t| state.logged_in(*t)) {
        for kind in t.kinds() {
            match state.list_all(t, kind).await {
                Ok(list) => items.extend(list.into_iter().map(|l| rules::from_list(t, l))),
                Err(e) => failed.push(format!("{}: {e}", t.name())),
            }
        }
    }
    let mut items = rules::dedupe(items);
    for i in &mut items {
        i.cover_url = img_url(i.cover_url.as_deref());
    }
    failed.dedup();
    Ok(ImportPreview { items, failed })
}

/// Imports `items` (the preview's, filtered by the user). `source_ids`: the manga sources to search, in order.
#[tauri::command]
#[specta::specta]
pub async fn tracker_import_run<R: Runtime>(
    app: AppHandle<R>,
    items: Vec<ImportItem>,
    source_ids: Vec<String>,
) -> Result<Vec<ImportResult>, AppError> {
    let ts = app.state::<Arc<TrackingState>>().inner().clone();
    let ms = app.state::<Arc<MangaState>>().inner().clone();
    let vs = app.state::<Arc<MediaState>>().inner().clone();
    let sources: Vec<i64> = source_ids
        .iter()
        .filter_map(|s| s.parse().ok())
        .filter(|s| *s != crate::manga::LOCAL_SOURCE_ID)
        .collect();
    let manga_cats = manga_categories(&ms, &items)?;
    let media_cats = media_categories(&vs, &items)?;
    let total = items.len() as u32;
    let mut done = 0;
    let mut results = vec![];
    let ctx = Arc::new(Ctx {
        ts,
        ms,
        vs,
        sources,
        manga_cats,
        media_cats,
    });
    let jobs: Vec<_> = items
        .iter()
        .cloned()
        .map(|i| {
            let ctx = ctx.clone();
            async move { ctx.import(&i).await }
        })
        .collect();
    let mut runs = stream::iter(jobs).buffer_unordered(PARALLEL);
    while let Some(r) = runs.next().await {
        done += 1;
        let _ = app.emit(
            EVENT_PROGRESS,
            ImportProgress {
                done,
                total,
                title: r.title.clone(),
            },
        );
        results.push(r);
    }
    drop(runs);
    let order: HashMap<&str, usize> = items.iter().enumerate().map(|(n, i)| (i.key.as_str(), n)).collect();
    results.sort_by_key(|r| order.get(r.key.as_str()).copied().unwrap_or(usize::MAX));
    let _ = app.emit(EVENT_CHANGED, ());
    let _ = app.emit(manga::EVENT_LIBRARY_CHANGED, ());
    let _ = app.emit(media::EVENT_MEDIA_CHANGED, ());
    crate::account::nudge(&app);
    Ok(results)
}

/// The manga status categories by name; the ones `items` land in are created when missing.
fn manga_categories(ms: &MangaState, items: &[ImportItem]) -> Result<HashMap<String, i64>, AppError> {
    let conn = ms.conn();
    let mut have: HashMap<String, i64> = yorin_db::manga::categories(&conn)?
        .into_iter()
        .map(|c| (c.name.to_lowercase(), c.id as i64))
        .collect();
    for name in rules::MANGA_BUCKETS {
        if !items.iter().any(|i| i.kind == Kind::Manga && i.bucket == name) {
            continue;
        }
        if let Entry::Vacant(e) = have.entry(name.to_lowercase()) {
            e.insert(yorin_db::manga::create_category(&conn, name)?.id as i64);
        }
    }
    Ok(have)
}

/// The five media statuses (shared by both libraries, as `src/lib/media/status.ts`): all created when one is
/// missing and anime, movies or shows are imported.
fn media_categories(vs: &MediaState, items: &[ImportItem]) -> Result<HashMap<String, i64>, AppError> {
    let conn = vs.conn();
    let mut have: HashMap<String, i64> = mdb::categories(&conn)?
        .into_iter()
        .map(|c| (c.name.to_lowercase(), c.id as i64))
        .collect();
    if items.iter().any(|i| i.kind != Kind::Manga) {
        for name in rules::WATCH_BUCKETS {
            if let Entry::Vacant(e) = have.entry(name.to_lowercase()) {
                e.insert(mdb::create_category_in(&conn, name, None)?.id as i64);
            }
        }
    }
    Ok(have)
}

struct Ctx {
    ts: Arc<TrackingState>,
    ms: Arc<MangaState>,
    vs: Arc<MediaState>,
    sources: Vec<i64>,
    manga_cats: HashMap<String, i64>,
    media_cats: HashMap<String, i64>,
}

impl Ctx {
    async fn import(&self, item: &ImportItem) -> ImportResult {
        let found = match item.kind {
            Kind::Manga => self.manga(item).await,
            Kind::Anime => self.anime(item).await,
            Kind::Tv | Kind::Movie => self.video(item).await,
        };
        let (outcome, owner, local_id) = match found {
            Ok(Some((outcome, owner, id))) => (outcome, Some(owner.as_str().to_string()), Some(id as u32)),
            _ => (ImportOutcome::NotFound, None, None),
        };
        ImportResult {
            key: item.key.clone(),
            title: item.title.clone(),
            kind: item.kind,
            outcome,
            owner,
            local_id,
        }
    }

    // MARK: manga

    async fn manga(&self, item: &ImportItem) -> Result<Option<(ImportOutcome, Owner, i64)>, AppError> {
        if let Some(id) = self.in_library(Owner::Manga, item)? {
            self.finish(Owner::Manga, id, item)?;
            return Ok(Some((ImportOutcome::Linked, Owner::Manga, id)));
        }
        let mut queries = vec![item.title.as_str()];
        queries.extend(item.names.iter().skip(1).take(1).map(String::as_str));
        for source in &self.sources {
            for q in &queries {
                let Ok(page) = manga::search_page(&self.ms, *source, 1, q, &serde_json::Value::Null).await else {
                    break;
                };
                let cards = &page.mangas[..page.mangas.len().min(RESULTS_PER_SOURCE)];
                let Some(i) = rules::best_match(cards.iter().map(|c| c.title.as_str()), &item.names) else {
                    continue;
                };
                let card = &cards[i];
                let id = card.id as i64;
                if card.in_library {
                    self.finish(Owner::Manga, id, item)?;
                    return Ok(Some((ImportOutcome::Linked, Owner::Manga, id)));
                }
                let cat = self.manga_cats.get(&item.bucket.to_lowercase()).copied();
                yorin_db::manga::set_favorite(&self.ms.conn(), id, true, &cat.into_iter().collect::<Vec<_>>())?;
                let _ = manga::refresh(&self.ms, card.id, true, false).await;
                self.finish(Owner::Manga, id, item)?;
                return Ok(Some((ImportOutcome::Added, Owner::Manga, id)));
            }
        }
        Ok(None)
    }

    // MARK: anime

    async fn anilist_id(&self, item: &ImportItem) -> Option<i64> {
        let id = |k: &str| {
            item.ids
                .iter()
                .find(|(p, _)| p == k)
                .and_then(|(_, v)| v.parse::<i64>().ok())
        };
        if let Some(a) = id("anilist") {
            return Some(a);
        }
        let ctx = self.ts.ctx();
        if let Some(mal) = id("mal") {
            let q = "query ($id: Int) { Media(idMal: $id, type: ANIME) { id } }";
            if let Ok(v) = yorin_track::anilist::run(&ctx, None, q, json!({ "id": mal })).await {
                if let Some(a) = v["Media"]["id"].as_i64() {
                    return Some(a);
                }
            }
        }
        let hits = yorin_track::anilist::search(&ctx, None, Kind::Anime, &item.title)
            .await
            .ok()?;
        let i = rules::best_match(hits.iter().map(|h| h.title.as_str()), &item.names).or_else(|| {
            rules::best_match(
                hits.iter().map(|h| h.english_title.as_deref().unwrap_or_default()),
                &item.names,
            )
        })?;
        Some(hits[i].remote_id)
    }

    async fn anime(&self, item: &ImportItem) -> Result<Option<(ImportOutcome, Owner, i64)>, AppError> {
        if let Some(id) = self.in_library(Owner::Media, item)? {
            self.finish(Owner::Media, id, item)?;
            return Ok(Some((ImportOutcome::Linked, Owner::Media, id)));
        }
        let Some(aid) = self.anilist_id(item).await else {
            return Ok(None);
        };
        let key = aid.to_string();
        if let Some(id) = by_external(&self.ts.conn(), "anilist", &key)? {
            self.finish(Owner::Media, id, item)?;
            return Ok(Some((ImportOutcome::Linked, Owner::Media, id)));
        }
        let cover = unwrap_img(item.cover_url.as_deref());
        let id = {
            let conn = self.vs.conn();
            let row = mdb::upsert(
                &conn,
                anilist::SOURCE_ID,
                &anilist::url(aid),
                MediaKind::Anime,
                &item.title,
                cover.as_deref(),
            )?;
            if row.favorite {
                drop(conn);
                self.finish(Owner::Media, row.id, item)?;
                return Ok(Some((ImportOutcome::Linked, Owner::Media, row.id)));
            }
            mdb::set_external_id(&conn, row.id, "anilist", &key)?;
            row.id
        };
        self.add_media(id, item).await?;
        Ok(Some((ImportOutcome::Added, Owner::Media, id)))
    }

    // MARK: movies and shows

    async fn video(&self, item: &ImportItem) -> Result<Option<(ImportOutcome, Owner, i64)>, AppError> {
        if let Some(id) = self.in_library(Owner::Media, item)? {
            self.finish(Owner::Media, id, item)?;
            return Ok(Some((ImportOutcome::Linked, Owner::Media, id)));
        }
        let Some(imdb) = item.ids.iter().find(|(k, _)| k == "imdb").map(|(_, v)| v.clone()) else {
            return Ok(None);
        };
        if let Some(id) = by_external(&self.ts.conn(), "imdb", &imdb)? {
            self.finish(Owner::Media, id, item)?;
            return Ok(Some((ImportOutcome::Linked, Owner::Media, id)));
        }
        let (skind, kind) = if item.kind == Kind::Movie {
            ("movie", MediaKind::Movie)
        } else {
            ("series", MediaKind::Tv)
        };
        let cover = unwrap_img(item.cover_url.as_deref());
        let id = {
            let conn = self.vs.conn();
            let row = mdb::upsert(
                &conn,
                yorin_stremio::library::SOURCE_ID,
                &yorin_stremio::library::entry_url(skind, &imdb),
                kind,
                &item.title,
                cover.as_deref(),
            )?;
            if row.favorite {
                drop(conn);
                self.finish(Owner::Media, row.id, item)?;
                return Ok(Some((ImportOutcome::Linked, Owner::Media, row.id)));
            }
            mdb::set_external_id(&conn, row.id, "imdb", &imdb)?;
            row.id
        };
        self.add_media(id, item).await?;
        Ok(Some((ImportOutcome::Added, Owner::Media, id)))
    }

    async fn add_media(&self, id: i64, item: &ImportItem) -> Result<(), AppError> {
        let cat = self.media_cats.get(&item.bucket.to_lowercase()).copied();
        mdb::set_favorite(&self.vs.conn(), id, true, &cat.into_iter().collect::<Vec<_>>())?;
        let _ = media::refresh_media(&self.vs, id).await;
        self.finish(Owner::Media, id, item)
    }

    // MARK: shared

    /// A library title that is this one: linked to one of its tracker entries, or with a matching name.
    fn in_library(&self, owner: Owner, item: &ImportItem) -> Result<Option<i64>, AppError> {
        let conn = self.ts.conn();
        for e in &item.links {
            let sql = match owner {
                Owner::Manga => {
                    "SELECT s.manga_id FROM manga_sync s JOIN mangas m ON m._id = s.manga_id \
                     WHERE s.sync_id = ?1 AND s.remote_id = ?2 AND m.favorite = 1"
                }
                Owner::Media => {
                    "SELECT t.media_id FROM media_track t JOIN media m ON m._id = t.media_id \
                     WHERE t.tracker_id = ?1 AND t.remote_id = ?2 AND m.favorite = 1"
                }
            };
            if let Some(id) = conn
                .query_row(sql, params![e.tracker_id, e.remote_id], |r| r.get::<_, i64>(0))
                .optional()?
            {
                return Ok(Some(id));
            }
        }
        let (sql, kinds): (&str, Vec<i64>) = match (owner, item.kind) {
            (Owner::Manga, _) => ("SELECT _id, title, 0 FROM mangas WHERE favorite = 1", vec![0]),
            (Owner::Media, Kind::Anime) => ("SELECT _id, title, kind FROM media WHERE favorite = 1", vec![0]),
            (Owner::Media, Kind::Movie) => ("SELECT _id, title, kind FROM media WHERE favorite = 1", vec![2]),
            (Owner::Media, _) => ("SELECT _id, title, kind FROM media WHERE favorite = 1", vec![1]),
        };
        let mut stmt = conn.prepare_cached(sql)?;
        let rows = stmt
            .query_map([], |r| {
                Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?, r.get::<_, i64>(2)?))
            })?
            .collect::<Result<Vec<_>, _>>()?;
        let rows: Vec<_> = rows.into_iter().filter(|(_, _, k)| kinds.contains(k)).collect();
        Ok(rules::best_match(rows.iter().map(|(_, t, _)| t.as_str()), &item.names).map(|i| rows[i].0))
    }

    /// Links every tracker the title isn't linked to yet and marks the progress (forward only).
    fn finish(&self, owner: Owner, id: i64, item: &ImportItem) -> Result<(), AppError> {
        let conn = self.ts.conn();
        for e in &item.links {
            if tdb::track(&conn, owner, id, e.tracker_id)?.is_some() {
                continue;
            }
            tdb::save_track(&conn, owner, id, &entry_to_row(e))?;
            tdb::put_state(
                &conn,
                &tdb::StateRow {
                    owner: owner.as_str().into(),
                    local_id: id,
                    tracker_id: e.tracker_id,
                    last_synced_at: now_ms(),
                    state: "synced".into(),
                    ..Default::default()
                },
            )?;
        }
        if item.progress > 0.0 {
            super::commands::mark_up_to(&conn, owner, id, item.progress)?;
        }
        Ok(())
    }
}

fn by_external(conn: &Connection, provider: &str, value: &str) -> Result<Option<i64>, AppError> {
    Ok(conn
        .query_row(
            "SELECT m._id FROM media m JOIN media_external_id e ON e.media_id = m._id \
             WHERE m.favorite = 1 AND e.provider = ?1 AND e.value = ?2 LIMIT 1",
            params![provider, value],
            |r| r.get(0),
        )
        .optional()?)
}

/// The remote URL behind a `yorin://img?u=` cover.
fn unwrap_img(u: Option<&str>) -> Option<String> {
    let u = u?;
    match u.find("img?u=") {
        Some(i) => url::form_urlencoded::parse(&u.as_bytes()[i + 4..])
            .find(|(k, _)| k == "u")
            .map(|(_, v)| v.into_owned()),
        None => Some(u.to_string()),
    }
}
