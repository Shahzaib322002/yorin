//! The media repository (anime, movies & TV): queries over the iOS media tables (`media`, `media_episode`,
//! `media_history`, `media_category(ies)`, `media_external_id`, `media_mapping`, `stremio_addon`,
//! `media_source_repo`) plus the desktop extras of `v901-desktop-media`. Same tables and meaning as iOS
//! `AppDatabase+Media`, so a file moves between the apps.
//!
//! Types that cross IPC unchanged derive `specta::Type` and serialise camelCase (`src/lib/media/types.ts`).

use rusqlite::{params, Connection, OptionalExtension, Row};
use serde::{Deserialize, Serialize};
use specta::Type;

use crate::{manga::now_ms, Result};

/// `media.kind`: 0 anime, 1 tv, 2 movie (3 other is read as tv).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Type)]
#[serde(rename_all = "lowercase")]
pub enum MediaKind {
    Anime,
    Tv,
    Movie,
}

impl MediaKind {
    pub fn from_db(v: i64) -> Self {
        match v {
            0 => MediaKind::Anime,
            2 => MediaKind::Movie,
            _ => MediaKind::Tv,
        }
    }

    pub fn to_db(self) -> i64 {
        match self {
            MediaKind::Anime => 0,
            MediaKind::Tv => 1,
            MediaKind::Movie => 2,
        }
    }
}

/// A row of `media`.
#[derive(Debug, Clone, PartialEq)]
pub struct MediaRow {
    pub id: i64,
    pub kind: MediaKind,
    pub source_id: i64,
    pub url: String,
    pub title: String,
    pub description: Option<String>,
    pub genre: Option<String>,
    pub status: i64,
    pub thumbnail_url: Option<String>,
    pub background_url: Option<String>,
    pub year: Option<i64>,
    pub favorite: bool,
    pub date_added: i64,
    pub initialized: bool,
    pub last_update: i64,
}

const MEDIA_COLS: &str =
    "_id, kind, source_id, url, title, description, genre, status, thumbnail_url, background_url, \
     year, favorite, date_added, initialized, last_update";

fn media_row(r: &Row<'_>) -> rusqlite::Result<MediaRow> {
    Ok(MediaRow {
        id: r.get(0)?,
        kind: MediaKind::from_db(r.get(1)?),
        source_id: r.get(2)?,
        url: r.get(3)?,
        title: r.get(4)?,
        description: r.get(5)?,
        genre: r.get(6)?,
        status: r.get(7)?,
        thumbnail_url: r.get(8)?,
        background_url: r.get(9)?,
        year: r.get(10)?,
        favorite: r.get::<_, i64>(11)? != 0,
        date_added: r.get(12)?,
        initialized: r.get::<_, i64>(13)? != 0,
        last_update: r.get(14)?,
    })
}

/// What a provider says about a title.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct NetworkMedia {
    pub title: String,
    pub description: Option<String>,
    pub genre: Option<String>,
    /// Tachiyomi status numbers: 0 unknown, 1 ongoing, 2 completed, 4 publishing finished…
    pub status: i64,
    pub thumbnail_url: Option<String>,
    pub background_url: Option<String>,
    pub year: Option<i64>,
}

/// What a provider says about an episode.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct NetworkEpisode {
    pub url: String,
    pub name: String,
    pub number: f64,
    pub season: f64,
    pub date_upload: i64,
    pub filler: bool,
    pub summary: Option<String>,
    pub preview_url: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct EpisodeRow {
    pub id: u32,
    pub media_id: u32,
    pub url: String,
    pub name: String,
    pub number: f64,
    pub season: f64,
    pub seen: bool,
    pub bookmark: bool,
    pub filler: bool,
    pub position_ms: f64,
    pub duration_ms: f64,
    pub summary: Option<String>,
    pub preview_url: Option<String>,
    pub date_upload: f64,
    pub rating: Option<f64>,
}

const EPISODE_COLS: &str = "e._id, e.media_id, e.url, e.name, e.episode_number, e.season_number, e.seen, e.bookmark, \
     e.filler, e.position_ms, e.duration_ms, e.summary, e.preview_url, e.date_upload";

fn episode_row(r: &Row<'_>) -> rusqlite::Result<EpisodeRow> {
    Ok(EpisodeRow {
        id: r.get::<_, i64>(0)? as u32,
        media_id: r.get::<_, i64>(1)? as u32,
        url: r.get(2)?,
        name: r.get(3)?,
        number: r.get(4)?,
        season: r.get(5)?,
        seen: r.get::<_, i64>(6)? != 0,
        bookmark: r.get::<_, i64>(7)? != 0,
        filler: r.get::<_, i64>(8)? != 0,
        position_ms: r.get::<_, i64>(9)? as f64,
        duration_ms: r.get::<_, i64>(10)? as f64,
        summary: r.get(11)?,
        preview_url: r.get(12)?,
        date_upload: r.get::<_, i64>(13)? as f64,
        rating: None,
    })
}

pub fn media(conn: &Connection, id: i64) -> Result<Option<MediaRow>> {
    Ok(conn
        .query_row(
            &format!("SELECT {MEDIA_COLS} FROM media WHERE _id = ?"),
            [id],
            media_row,
        )
        .optional()?)
}

pub fn media_by_url(conn: &Connection, source_id: i64, url: &str) -> Result<Option<MediaRow>> {
    Ok(conn
        .query_row(
            &format!("SELECT {MEDIA_COLS} FROM media WHERE source_id = ? AND url = ?"),
            params![source_id, url],
            media_row,
        )
        .optional()?)
}

/// Stores a title opened from a search/browse result (not in the library) and returns its row.
pub fn upsert(
    conn: &Connection,
    source_id: i64,
    url: &str,
    kind: MediaKind,
    title: &str,
    thumbnail: Option<&str>,
) -> Result<MediaRow> {
    conn.execute(
        "INSERT INTO media(kind, source_id, url, title, thumbnail_url) VALUES (?, ?, ?, ?, ?) \
         ON CONFLICT(source_id, url) DO UPDATE SET thumbnail_url = COALESCE(media.thumbnail_url, excluded.thumbnail_url)",
        params![kind.to_db(), source_id, url, title, thumbnail],
    )?;
    Ok(media_by_url(conn, source_id, url)?.expect("row just inserted"))
}

pub fn update_details(conn: &Connection, id: i64, m: &NetworkMedia) -> Result<()> {
    conn.execute(
        "UPDATE media SET title = ?, description = COALESCE(?, description), genre = COALESCE(?, genre), \
         status = ?, thumbnail_url = COALESCE(?, thumbnail_url), background_url = COALESCE(?, background_url), \
         year = COALESCE(?, year), initialized = 1, last_update = ? WHERE _id = ?",
        params![
            m.title,
            m.description,
            m.genre,
            m.status,
            m.thumbnail_url,
            m.background_url,
            m.year,
            now_ms(),
            id
        ],
    )?;
    Ok(())
}

pub fn episodes(conn: &Connection, media_id: i64) -> Result<Vec<EpisodeRow>> {
    let mut stmt = conn.prepare(&format!(
        "SELECT {EPISODE_COLS} FROM media_episode e WHERE e.media_id = ? \
         ORDER BY e.season_number, e.episode_number, e.source_order"
    ))?;
    let rows = stmt
        .query_map([media_id], episode_row)?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn episode(conn: &Connection, id: i64) -> Result<Option<EpisodeRow>> {
    Ok(conn
        .query_row(
            &format!("SELECT {EPISODE_COLS} FROM media_episode e WHERE e._id = ?"),
            [id],
            episode_row,
        )
        .optional()?)
}

/// Merges a provider's episodes: new ones are added (with `date_fetch` = now), known ones get the provider's
/// name/number/summary/preview, progress is kept. Episodes the provider no longer lists stay (progress is history).
/// Returns how many were added.
pub fn sync_episodes(conn: &mut Connection, media_id: i64, incoming: &[NetworkEpisode]) -> Result<usize> {
    let tx = conn.transaction()?;
    let now = now_ms();
    let mut added = 0;
    for (order, e) in incoming.iter().enumerate() {
        let changed = tx.execute(
            "UPDATE media_episode SET name = ?, episode_number = ?, season_number = ?, source_order = ?, \
             date_upload = CASE WHEN ? > 0 THEN ? ELSE date_upload END, filler = ?, \
             summary = COALESCE(?, summary), preview_url = COALESCE(?, preview_url) WHERE media_id = ? AND url = ?",
            params![
                e.name,
                e.number,
                e.season,
                order as i64,
                e.date_upload,
                e.date_upload,
                e.filler as i64,
                e.summary,
                e.preview_url,
                media_id,
                e.url
            ],
        )?;
        if changed == 0 {
            tx.execute(
                "INSERT INTO media_episode(media_id, url, name, episode_number, season_number, source_order, \
                 date_upload, date_fetch, filler, summary, preview_url) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                params![
                    media_id,
                    e.url,
                    e.name,
                    e.number,
                    e.season,
                    order as i64,
                    e.date_upload,
                    now,
                    e.filler as i64,
                    e.summary,
                    e.preview_url
                ],
            )?;
            added += 1;
        }
    }
    tx.execute(
        "UPDATE media SET initialized = 1, last_update = ? WHERE _id = ?",
        params![now, media_id],
    )?;
    tx.commit()?;
    Ok(added)
}

/// "Watching from" (`docs/anilist-search.md`): what each new episode does with the stored rows. `pairs[i]` is the
/// stored row id the `i`th incoming episode takes over (its progress kept), or `None` for a new row; `deletes` are
/// the rows the new source doesn't have. Rows pair by episode number; when the numbers hardly overlap (a source that
/// counts on from the previous season), in watching order.
pub fn remap_episodes(stored: &[EpisodeRow], incoming: &[NetworkEpisode]) -> (Vec<Option<i64>>, Vec<i64>) {
    let numbers: Vec<f64> = stored.iter().map(|e| e.number).collect();
    let overlap = incoming.iter().filter(|e| numbers.contains(&e.number)).count();
    let by_order = overlap * 2 < stored.len().min(incoming.len());
    let mut used: Vec<i64> = vec![];
    let pairs: Vec<Option<i64>> = if by_order {
        let mut mine: Vec<&EpisodeRow> = stored.iter().collect();
        mine.sort_by(|a, b| {
            (a.season, a.number)
                .partial_cmp(&(b.season, b.number))
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        let mut order: Vec<usize> = (0..incoming.len()).collect();
        order.sort_by(|&a, &b| {
            (incoming[a].season, incoming[a].number)
                .partial_cmp(&(incoming[b].season, incoming[b].number))
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        let mut pairs = vec![None; incoming.len()];
        for (rank, index) in order.into_iter().enumerate() {
            if let Some(own) = mine.get(rank) {
                pairs[index] = Some(own.id as i64);
                used.push(own.id as i64);
            }
        }
        pairs
    } else {
        incoming
            .iter()
            .map(|e| {
                let best = stored
                    .iter()
                    .filter(|s| s.number == e.number && !used.contains(&(s.id as i64)))
                    .max_by(|a, b| (a.seen, a.position_ms as i64).cmp(&(b.seen, b.position_ms as i64)))?;
                used.push(best.id as i64);
                Some(best.id as i64)
            })
            .collect()
    };
    let deletes = stored
        .iter()
        .map(|e| e.id as i64)
        .filter(|id| !used.contains(id))
        .collect();
    (pairs, deletes)
}

/// Moves the entry to `url` on `source_id` with that source's episodes, keeping progress per episode number and the
/// entry's tracks, history, categories and library state ([`remap_episodes`]). A row already stored there (a browsed
/// one) gives its progress by number and makes way.
pub fn move_media(
    conn: &mut Connection,
    id: i64,
    source_id: i64,
    url: &str,
    incoming: &[NetworkEpisode],
) -> Result<()> {
    if let Some(other) = media_by_url(conn, source_id, url)?.filter(|o| o.id != id) {
        let theirs = episodes(conn, other.id)?;
        let mine = episodes(conn, id)?;
        for e in theirs.iter().filter(|e| e.seen || e.position_ms > 0.0) {
            if let Some(own) = mine.iter().find(|m| m.number == e.number && !m.seen) {
                if e.seen || e.position_ms > own.position_ms {
                    conn.execute(
                        "UPDATE media_episode SET seen = ?, position_ms = ?, duration_ms = ? WHERE _id = ?",
                        params![e.seen as i64, e.position_ms as i64, e.duration_ms as i64, own.id as i64],
                    )?;
                }
            }
        }
        conn.execute("DELETE FROM media WHERE _id = ?", params![other.id])?;
    }
    let stored = episodes(conn, id)?;
    let (pairs, deletes) = remap_episodes(&stored, incoming);
    let tx = conn.transaction()?;
    tx.execute(
        "UPDATE media SET source_id = ?, url = ? WHERE _id = ?",
        params![source_id, url, id],
    )?;
    for gone in deletes {
        tx.execute("DELETE FROM media_episode WHERE _id = ?", params![gone])?;
    }
    let now = now_ms();
    for (order, (e, own)) in incoming.iter().zip(pairs).enumerate() {
        match own {
            Some(row) => tx.execute(
                "UPDATE media_episode SET url = ?, name = ?, episode_number = ?, season_number = ?, source_order = ?, \
                 filler = ?, summary = COALESCE(?, summary), preview_url = COALESCE(?, preview_url) WHERE _id = ?",
                params![
                    e.url,
                    e.name,
                    e.number,
                    e.season,
                    order as i64,
                    e.filler as i64,
                    e.summary,
                    e.preview_url,
                    row
                ],
            )?,
            None => tx.execute(
                "INSERT INTO media_episode(media_id, url, name, episode_number, season_number, source_order, \
                 date_upload, date_fetch, filler, summary, preview_url) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                params![
                    id,
                    e.url,
                    e.name,
                    e.number,
                    e.season,
                    order as i64,
                    e.date_upload,
                    now,
                    e.filler as i64,
                    e.summary,
                    e.preview_url
                ],
            )?,
        };
    }
    tx.commit()?;
    Ok(())
}

/// Changes a title's kind (a Stremio title found to be anime, `docs/stremio-anime-detect.md`).
pub fn set_kind(conn: &Connection, id: i64, kind: MediaKind) -> Result<()> {
    conn.execute("UPDATE media SET kind = ? WHERE _id = ?", params![kind.to_db(), id])?;
    Ok(())
}

pub fn set_favorite(conn: &Connection, id: i64, favorite: bool, categories: &[i64]) -> Result<()> {
    conn.execute(
        "UPDATE media SET favorite = ?, date_added = CASE WHEN ? THEN ? ELSE date_added END WHERE _id = ?",
        params![favorite as i64, favorite, now_ms(), id],
    )?;
    conn.execute("DELETE FROM media_categories WHERE media_id = ?", [id])?;
    if favorite {
        for c in categories {
            conn.execute(
                "INSERT OR IGNORE INTO media_categories(media_id, category_id) VALUES (?, ?)",
                params![id, c],
            )?;
        }
    }
    Ok(())
}

pub fn category_ids(conn: &Connection, media_id: i64) -> Result<Vec<u32>> {
    let mut stmt = conn.prepare("SELECT category_id FROM media_categories WHERE media_id = ? ORDER BY category_id")?;
    let rows = stmt
        .query_map([media_id], |r| Ok(r.get::<_, i64>(0)? as u32))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn set_seen(conn: &Connection, ids: &[i64], seen: bool) -> Result<()> {
    for id in ids {
        conn.execute(
            "UPDATE media_episode SET seen = ?, position_ms = CASE WHEN ? THEN 0 ELSE position_ms END WHERE _id = ?",
            params![seen as i64, seen, id],
        )?;
    }
    Ok(())
}

/// Sets an episode's watch state as a media server reports it (no history entry: nothing was played here).
pub fn set_watch_state(
    conn: &Connection,
    id: i64,
    seen: bool,
    position_ms: i64,
    duration_ms: Option<i64>,
) -> Result<()> {
    conn.execute(
        "UPDATE media_episode SET seen = ?, position_ms = ?, duration_ms = COALESCE(?, duration_ms) WHERE _id = ?",
        params![seen as i64, if seen { 0 } else { position_ms }, duration_ms, id],
    )?;
    Ok(())
}

/// Marks every episode before this one (season, number) seen.
pub fn mark_previous_seen(conn: &Connection, episode_id: i64) -> Result<()> {
    let Some(e) = episode(conn, episode_id)? else {
        return Ok(());
    };
    conn.execute(
        "UPDATE media_episode SET seen = 1, position_ms = 0 WHERE media_id = ? AND \
         (season_number < ? OR (season_number = ? AND episode_number < ?))",
        params![e.media_id, e.season, e.season, e.number],
    )?;
    Ok(())
}

/// One playback progress write (the player's ProgressWriteThrottle decides when). `seen` comes from the watched
/// rule; a seen episode keeps no position. History records the moment and the watched time.
pub fn record_progress(
    conn: &Connection,
    episode_id: i64,
    position_ms: i64,
    duration_ms: i64,
    seen: bool,
) -> Result<()> {
    let now = now_ms();
    conn.execute(
        "UPDATE media_episode SET position_ms = ?, duration_ms = CASE WHEN ? > 0 THEN ? ELSE duration_ms END, \
         seen = CASE WHEN ? THEN 1 ELSE seen END WHERE _id = ?",
        params![
            if seen { 0 } else { position_ms },
            duration_ms,
            duration_ms,
            seen,
            episode_id
        ],
    )?;
    conn.execute(
        "INSERT INTO media_history(episode_id, last_seen, watch_duration_ms) VALUES (?, ?, ?) \
         ON CONFLICT(episode_id) DO UPDATE SET last_seen = excluded.last_seen, \
         watch_duration_ms = MAX(media_history.watch_duration_ms, excluded.watch_duration_ms)",
        params![episode_id, now, position_ms],
    )?;
    Ok(())
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MediaLibraryEntry {
    pub id: u32,
    pub kind: MediaKind,
    pub title: String,
    pub thumbnail_url: Option<String>,
    pub year: Option<f64>,
    pub source_name: String,
    /// The source's id as text (ids pass 2^53): the Library's source filter and server badges.
    pub source_id: String,
    pub category_ids: Vec<u32>,
    pub total_episodes: u32,
    pub seen_episodes: u32,
    pub new_episodes: u32,
    pub date_added: f64,
    pub last_seen_at: f64,
    /// The source's airing status (`media.status`: 1 airing, 2 ended, 4 finished; 0 unknown), for smart categories.
    pub status: u32,
    /// Each tracker entry's status (`media_track.status`, the same 1–6 for every tracker: 2 = completed).
    pub track_statuses: Vec<u32>,
    /// The audio picked for this title on this computer (`sub` or `dub`), for the library's language badge.
    pub language: Option<String>,
}

fn kinds_clause(kinds: &[MediaKind]) -> String {
    let list: Vec<String> = kinds.iter().map(|k| k.to_db().to_string()).collect();
    if list.contains(&"1".to_string()) {
        format!("m.kind IN ({},3)", list.join(","))
    } else {
        format!("m.kind IN ({})", list.join(","))
    }
}

/// Library titles of the given kinds. `source_name` is filled by the caller (`source_names`).
pub fn library(
    conn: &Connection,
    kinds: &[MediaKind],
    source_names: &dyn Fn(i64) -> String,
) -> Result<Vec<MediaLibraryEntry>> {
    let sql = format!(
        "SELECT m._id, m.kind, m.title, m.thumbnail_url, m.year, m.source_id, m.date_added, \
         (SELECT COUNT(*) FROM media_episode e WHERE e.media_id = m._id), \
         (SELECT COUNT(*) FROM media_episode e WHERE e.media_id = m._id AND e.seen = 1), \
         (SELECT COUNT(*) FROM media_episode e WHERE e.media_id = m._id AND e.seen = 0 AND e.date_fetch > m.date_added \
            AND e.date_fetch > COALESCE((SELECT MAX(h.last_seen) FROM media_history h JOIN media_episode x ON x._id = h.episode_id WHERE x.media_id = m._id), 0)), \
         COALESCE((SELECT MAX(h.last_seen) FROM media_history h JOIN media_episode x ON x._id = h.episode_id WHERE x.media_id = m._id), 0), \
         m.status, (SELECT GROUP_CONCAT(t.status) FROM media_track t WHERE t.media_id = m._id), \
         (SELECT p.category FROM desktop_media_pref p WHERE p.media_id = m._id) \
         FROM media m WHERE m.favorite = 1 AND {} ORDER BY m.title COLLATE NOCASE",
        kinds_clause(kinds)
    );
    let mut stmt = conn.prepare(&sql)?;
    let rows = stmt
        .query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, i64>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, Option<String>>(3)?,
                r.get::<_, Option<i64>>(4)?,
                r.get::<_, i64>(5)?,
                r.get::<_, i64>(6)?,
                r.get::<_, i64>(7)?,
                r.get::<_, i64>(8)?,
                r.get::<_, i64>(9)?,
                r.get::<_, i64>(10)?,
                r.get::<_, i64>(11)?,
                r.get::<_, Option<String>>(12)?,
                r.get::<_, Option<String>>(13)?,
            ))
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    rows.into_iter()
        .map(
            |(id, kind, title, thumb, year, source, added, total, seen, new, last, status, tracks, lang)| {
                Ok(MediaLibraryEntry {
                    id: id as u32,
                    kind: MediaKind::from_db(kind),
                    title,
                    thumbnail_url: thumb,
                    year: year.map(|y| y as f64),
                    source_name: source_names(source),
                    source_id: source.to_string(),
                    category_ids: category_ids(conn, id)?,
                    total_episodes: total as u32,
                    seen_episodes: seen as u32,
                    new_episodes: new as u32,
                    date_added: added as f64,
                    last_seen_at: last as f64,
                    status: status.max(0) as u32,
                    track_statuses: tracks
                        .unwrap_or_default()
                        .split(',')
                        .filter_map(|s| s.trim().parse().ok())
                        .collect(),
                    language: lang.filter(|l| l == "sub" || l == "dub"),
                })
            },
        )
        .collect()
}

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ContinueItem {
    pub media_id: u32,
    pub episode_id: u32,
    pub kind: MediaKind,
    pub title: String,
    pub episode_label: Option<String>,
    pub still_url: Option<String>,
    pub thumbnail_url: Option<String>,
    pub position_ms: f64,
    pub duration_ms: f64,
    pub last_seen_at: f64,
}

/// Started, unfinished episodes by recency, one per title.
pub fn continue_watching(conn: &Connection, kinds: &[MediaKind], limit: i64) -> Result<Vec<ContinueItem>> {
    let sql = format!(
        "SELECT m._id, e._id, m.kind, m.title, e.episode_number, e.season_number, e.name, \
         COALESCE(e.preview_url, m.background_url, m.thumbnail_url), m.thumbnail_url, e.position_ms, e.duration_ms, h.last_seen \
         FROM media_history h JOIN media_episode e ON e._id = h.episode_id JOIN media m ON m._id = e.media_id \
         WHERE e.seen = 0 AND e.position_ms > 0 AND {} \
         AND h.last_seen = (SELECT MAX(h2.last_seen) FROM media_history h2 JOIN media_episode e2 ON e2._id = h2.episode_id \
                            WHERE e2.media_id = m._id) \
         ORDER BY h.last_seen DESC LIMIT ?",
        kinds_clause(kinds)
    );
    let mut stmt = conn.prepare(&sql)?;
    let rows = stmt
        .query_map([limit], |r| {
            let kind = MediaKind::from_db(r.get(2)?);
            let number: f64 = r.get(4)?;
            let season: f64 = r.get(5)?;
            let name: String = r.get(6)?;
            Ok(ContinueItem {
                media_id: r.get::<_, i64>(0)? as u32,
                episode_id: r.get::<_, i64>(1)? as u32,
                kind,
                title: r.get(3)?,
                episode_label: (kind != MediaKind::Movie).then(|| episode_label(season, number, &name)),
                still_url: r.get(7)?,
                thumbnail_url: r.get(8)?,
                position_ms: r.get::<_, i64>(9)? as f64,
                duration_ms: r.get::<_, i64>(10)? as f64,
                last_seen_at: r.get::<_, i64>(11)? as f64,
            })
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

/// `S1·E5 · Title` / `E5 · Title`; the title is dropped when it is only "Episode 5".
pub fn episode_label(season: f64, number: f64, name: &str) -> String {
    let n = if number >= 0.0 {
        if number.fract() == 0.0 {
            format!("E{}", number as i64)
        } else {
            format!("E{number}")
        }
    } else {
        String::new()
    };
    let head = if season > 0.0 {
        format!("S{}·{n}", season as i64)
    } else {
        n
    };
    let plain = name.trim().is_empty()
        || name.trim().eq_ignore_ascii_case(&format!("episode {}", number as i64))
        || name.trim().eq_ignore_ascii_case(&format!("ep {}", number as i64));
    match (head.is_empty(), plain) {
        (true, _) => name.to_string(),
        (false, true) => head,
        (false, false) => format!("{head} · {}", name.trim()),
    }
}

// ── categories ────────────────────────────────────────────────────────────────────────────────

#[derive(Debug, Clone, Serialize, Deserialize, Type, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MediaCategory {
    pub id: u32,
    pub name: String,
    pub sort: i32,
    /// The library it belongs to on this computer (`anime` or `movies`); `None` shows it in both (made on a phone,
    /// or before sections existed). Local only (`desktop_media_category_section`), never synced.
    pub section: Option<String>,
}

/// A library a media category can belong to.
pub fn valid_section(section: &str) -> bool {
    matches!(section, "anime" | "movies")
}

pub fn categories(conn: &Connection) -> Result<Vec<MediaCategory>> {
    let mut stmt = conn.prepare(
        "SELECT c._id, c.name, c.sort, s.section FROM media_category c \
         LEFT JOIN desktop_media_category_section s ON s.category_id = c._id ORDER BY c.sort, c._id",
    )?;
    let rows = stmt
        .query_map([], |r| {
            Ok(MediaCategory {
                id: r.get::<_, i64>(0)? as u32,
                name: r.get(1)?,
                sort: r.get(2)?,
                section: r.get(3)?,
            })
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

/// The categories one library shows: its own and the shared ones (no section).
pub fn categories_in(conn: &Connection, section: &str) -> Result<Vec<MediaCategory>> {
    Ok(categories(conn)?
        .into_iter()
        .filter(|c| c.section.as_deref().is_none_or(|s| s == section))
        .collect())
}

pub fn create_category(conn: &Connection, name: &str) -> Result<MediaCategory> {
    create_category_in(conn, name, None)
}

/// A new category at the end, in one library (`section`) or shared by both (`None`).
pub fn create_category_in(conn: &Connection, name: &str, section: Option<&str>) -> Result<MediaCategory> {
    let sort: i32 = conn.query_row("SELECT COALESCE(MAX(sort), -1) + 1 FROM media_category", [], |r| {
        r.get(0)
    })?;
    conn.execute(
        "INSERT INTO media_category(name, sort) VALUES (?, ?)",
        params![name, sort],
    )?;
    let id = conn.last_insert_rowid();
    set_category_section(conn, id, section)?;
    Ok(MediaCategory {
        id: id as u32,
        name: name.to_string(),
        sort,
        section: section.filter(|s| valid_section(s)).map(str::to_string),
    })
}

/// Moves a category to one library, or makes it shared by both (`None`; an unknown section counts as `None`).
pub fn set_category_section(conn: &Connection, id: i64, section: Option<&str>) -> Result<()> {
    match section.filter(|s| valid_section(s)) {
        Some(s) => conn.execute(
            "INSERT INTO desktop_media_category_section(category_id, section) VALUES (?, ?) \
             ON CONFLICT(category_id) DO UPDATE SET section = excluded.section",
            params![id, s],
        )?,
        None => conn.execute("DELETE FROM desktop_media_category_section WHERE category_id = ?", [id])?,
    };
    Ok(())
}

pub fn rename_category(conn: &Connection, id: i64, name: &str) -> Result<()> {
    conn.execute("UPDATE media_category SET name = ? WHERE _id = ?", params![name, id])?;
    Ok(())
}

pub fn delete_category(conn: &Connection, id: i64) -> Result<()> {
    conn.execute("DELETE FROM media_category WHERE _id = ?", [id])?;
    Ok(())
}

pub fn reorder_categories(conn: &Connection, ids: &[i64]) -> Result<()> {
    for (i, id) in ids.iter().enumerate() {
        conn.execute(
            "UPDATE media_category SET sort = ? WHERE _id = ?",
            params![i as i64, id],
        )?;
    }
    Ok(())
}

pub fn set_categories(conn: &Connection, media_ids: &[i64], category_ids: &[i64]) -> Result<()> {
    for m in media_ids {
        conn.execute("DELETE FROM media_categories WHERE media_id = ?", [m])?;
        for c in category_ids {
            conn.execute(
                "INSERT OR IGNORE INTO media_categories(media_id, category_id) VALUES (?, ?)",
                params![m, c],
            )?;
        }
    }
    Ok(())
}

pub fn remove_from_library(conn: &Connection, ids: &[i64]) -> Result<()> {
    for id in ids {
        conn.execute("UPDATE media SET favorite = 0 WHERE _id = ?", [id])?;
        conn.execute("DELETE FROM media_categories WHERE media_id = ?", [id])?;
    }
    Ok(())
}

// ── external ids, mappings, prefs, meta ───────────────────────────────────────────────────────

pub fn external_ids(conn: &Connection, media_id: i64) -> Result<Vec<(String, String)>> {
    let mut stmt =
        conn.prepare("SELECT provider, value FROM media_external_id WHERE media_id = ? ORDER BY provider")?;
    let rows = stmt
        .query_map([media_id], |r| Ok((r.get(0)?, r.get(1)?)))?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn set_external_id(conn: &Connection, media_id: i64, provider: &str, value: &str) -> Result<()> {
    conn.execute(
        "INSERT INTO media_external_id(media_id, provider, value) VALUES (?, ?, ?) \
         ON CONFLICT(media_id, provider) DO UPDATE SET value = excluded.value",
        params![media_id, provider, value],
    )?;
    Ok(())
}

/// A catalog title matched to a source's url (`media_mapping`); the user's choice (`manual`) wins.
pub fn mapping(
    conn: &Connection,
    catalog_provider: &str,
    catalog_id: &str,
    source_id: i64,
) -> Result<Option<(String, bool)>> {
    Ok(conn
        .query_row(
            "SELECT url, manual FROM media_mapping WHERE catalog_provider = ? AND catalog_id = ? AND source_id = ?",
            params![catalog_provider, catalog_id, source_id],
            |r| Ok((r.get(0)?, r.get::<_, i64>(1)? != 0)),
        )
        .optional()?)
}

pub fn set_mapping(
    conn: &Connection,
    catalog_provider: &str,
    catalog_id: &str,
    source_id: i64,
    url: &str,
    manual: bool,
) -> Result<()> {
    conn.execute(
        "INSERT INTO media_mapping(catalog_provider, catalog_id, source_id, url, manual, updated_at) VALUES (?, ?, ?, ?, ?, ?)",
        params![catalog_provider, catalog_id, source_id, url, manual as i64, now_ms()],
    )?;
    Ok(())
}

/// The remembered stream for a title.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct StreamPref {
    pub provider: Option<String>,
    pub quality: Option<String>,
    pub category: Option<String>,
    pub binge_group: Option<String>,
    /// The release that played last (the app's JSON `ReleaseKey`), for the next episode.
    pub release: Option<String>,
}

pub fn stream_pref(conn: &Connection, media_id: i64) -> Result<StreamPref> {
    Ok(conn
        .query_row(
            "SELECT provider, quality, category, binge_group, release FROM desktop_media_pref WHERE media_id = ?",
            [media_id],
            |r| {
                Ok(StreamPref {
                    provider: r.get(0)?,
                    quality: r.get(1)?,
                    category: r.get(2)?,
                    binge_group: r.get(3)?,
                    release: r.get(4)?,
                })
            },
        )
        .optional()?
        .unwrap_or_default())
}

pub fn set_stream_pref(conn: &Connection, media_id: i64, pref: &StreamPref) -> Result<()> {
    conn.execute(
        "INSERT INTO desktop_media_pref(media_id, provider, quality, category, binge_group, release, updated_at) \
         VALUES (?, ?, ?, ?, ?, ?, ?) \
         ON CONFLICT(media_id) DO UPDATE SET provider = excluded.provider, quality = excluded.quality, \
         category = excluded.category, binge_group = excluded.binge_group, release = excluded.release, \
         updated_at = excluded.updated_at",
        params![
            media_id,
            pref.provider,
            pref.quality,
            pref.category,
            pref.binge_group,
            pref.release,
            now_ms()
        ],
    )?;
    Ok(())
}

pub fn meta_json(conn: &Connection, media_id: i64) -> Result<Option<String>> {
    Ok(conn
        .query_row(
            "SELECT json FROM desktop_media_meta WHERE media_id = ?",
            [media_id],
            |r| r.get(0),
        )
        .optional()?)
}

pub fn set_meta_json(conn: &Connection, media_id: i64, json: &str) -> Result<()> {
    conn.execute(
        "INSERT INTO desktop_media_meta(media_id, json, fetched_at) VALUES (?, ?, ?) \
         ON CONFLICT(media_id) DO UPDATE SET json = excluded.json, fetched_at = excluded.fetched_at",
        params![media_id, json, now_ms()],
    )?;
    Ok(())
}

// ── flags, source settings, repos, add-ons ────────────────────────────────────────────────────

pub fn flag(conn: &Connection, key: &str) -> Result<bool> {
    Ok(conn
        .query_row("SELECT 1 FROM desktop_media_flag WHERE key = ?", [key], |_| Ok(()))
        .optional()?
        .is_some())
}

pub fn set_flag(conn: &Connection, key: &str) -> Result<()> {
    conn.execute("INSERT OR IGNORE INTO desktop_media_flag(key) VALUES (?)", [key])?;
    Ok(())
}

pub fn clear_flag(conn: &Connection, key: &str) -> Result<()> {
    conn.execute("DELETE FROM desktop_media_flag WHERE key = ?", [key])?;
    Ok(())
}

pub fn setting(conn: &Connection, source_id: i64, key: &str) -> Result<Option<String>> {
    Ok(conn
        .query_row(
            "SELECT value_json FROM desktop_media_setting WHERE source_id = ? AND key = ?",
            params![source_id, key],
            |r| r.get(0),
        )
        .optional()?)
}

/// Every `(key, value_json)` under `source_id` whose key starts with `prefix`.
pub fn settings_with_prefix(conn: &Connection, source_id: i64, prefix: &str) -> Result<Vec<(String, String)>> {
    let mut stmt = conn
        .prepare("SELECT key, value_json FROM desktop_media_setting WHERE source_id = ? AND substr(key, 1, ?) = ?")?;
    let rows = stmt
        .query_map(params![source_id, prefix.chars().count() as i64, prefix], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn set_setting(conn: &Connection, source_id: i64, key: &str, json: Option<&str>) -> Result<()> {
    match json {
        Some(v) => conn.execute(
            "INSERT INTO desktop_media_setting(source_id, key, value_json) VALUES (?, ?, ?) \
             ON CONFLICT(source_id, key) DO UPDATE SET value_json = excluded.value_json",
            params![source_id, key, v],
        )?,
        None => conn.execute(
            "DELETE FROM desktop_media_setting WHERE source_id = ? AND key = ?",
            params![source_id, key],
        )?,
    };
    Ok(())
}

/// A row of `media_source_repo`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SourceRepoRow {
    pub url: String,
    pub name: String,
    pub kind: String,
}

pub fn source_repos(conn: &Connection) -> Result<Vec<SourceRepoRow>> {
    let mut stmt = conn.prepare("SELECT url, name, kind FROM media_source_repo ORDER BY rowid")?;
    let rows = stmt
        .query_map([], |r| {
            Ok(SourceRepoRow {
                url: r.get(0)?,
                name: r.get(1)?,
                kind: r.get(2)?,
            })
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn save_source_repo(conn: &Connection, repo: &SourceRepoRow) -> Result<()> {
    conn.execute(
        "INSERT INTO media_source_repo(url, name, kind) VALUES (?, ?, ?) \
         ON CONFLICT(url) DO UPDATE SET name = excluded.name, kind = excluded.kind",
        params![repo.url, repo.name, repo.kind],
    )?;
    Ok(())
}

pub fn remove_source_repo(conn: &Connection, url: &str) -> Result<()> {
    conn.execute("DELETE FROM media_source_repo WHERE url = ?", [url])?;
    Ok(())
}

/// A row of `stremio_addon`. `transport_url` is the manifest URL, or the `stremio-secret://` placeholder for a
/// configured URL (whose real value is in the keychain).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AddonRow {
    pub transport_url: String,
    pub manifest_json: String,
    pub position: i64,
    pub enabled: bool,
    pub added_at: i64,
}

pub fn addons(conn: &Connection) -> Result<Vec<AddonRow>> {
    let mut stmt = conn.prepare(
        "SELECT transport_url, manifest_json, position, enabled, added_at FROM stremio_addon ORDER BY position, added_at",
    )?;
    let rows = stmt
        .query_map([], |r| {
            Ok(AddonRow {
                transport_url: r.get(0)?,
                manifest_json: r.get(1)?,
                position: r.get(2)?,
                enabled: r.get::<_, i64>(3)? != 0,
                added_at: r.get(4)?,
            })
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(rows)
}

pub fn save_addon(conn: &Connection, a: &AddonRow) -> Result<()> {
    conn.execute(
        "INSERT INTO stremio_addon(transport_url, manifest_json, position, enabled, added_at) VALUES (?, ?, ?, ?, ?) \
         ON CONFLICT(transport_url) DO UPDATE SET manifest_json = excluded.manifest_json, position = excluded.position, \
         enabled = excluded.enabled",
        params![a.transport_url, a.manifest_json, a.position, a.enabled as i64, a.added_at],
    )?;
    Ok(())
}

pub fn remove_addon(conn: &Connection, transport_url: &str) -> Result<()> {
    conn.execute("DELETE FROM stremio_addon WHERE transport_url = ?", [transport_url])?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn db() -> Connection {
        crate::open_in_memory().unwrap()
    }

    fn ep(url: &str, n: f64) -> NetworkEpisode {
        NetworkEpisode {
            url: url.into(),
            name: format!("Episode {n}"),
            number: n,
            season: 1.0,
            ..Default::default()
        }
    }

    #[test]
    fn library_episodes_progress_and_continue() {
        let mut conn = db();
        let m = upsert(&conn, 42, "series/tt1", MediaKind::Tv, "Caminandes", None).unwrap();
        assert!(!m.favorite);
        assert_eq!(
            upsert(&conn, 42, "series/tt1", MediaKind::Tv, "Caminandes", None)
                .unwrap()
                .id,
            m.id
        );
        assert_eq!(
            sync_episodes(&mut conn, m.id, &[ep("a", 1.0), ep("b", 2.0), ep("c", 3.0)]).unwrap(),
            3
        );
        assert_eq!(
            sync_episodes(&mut conn, m.id, &[ep("a", 1.0), ep("b", 2.0)]).unwrap(),
            0
        );
        let eps = episodes(&conn, m.id).unwrap();
        assert_eq!(eps.len(), 3);

        let cat = create_category(&conn, "Watching").unwrap();
        set_favorite(&conn, m.id, true, &[cat.id as i64]).unwrap();
        conn.execute(
            "INSERT INTO media_track(media_id, tracker_id, status) VALUES (?, 2, 2), (?, 1, 1)",
            params![m.id, m.id],
        )
        .unwrap();
        record_progress(&conn, eps[1].id as i64, 61_000, 300_000, false).unwrap();
        let lib = library(&conn, &[MediaKind::Tv, MediaKind::Movie], &|_| "Cinemeta".into()).unwrap();
        assert_eq!(lib.len(), 1);
        assert_eq!(lib[0].total_episodes, 3);
        assert_eq!(lib[0].category_ids, vec![cat.id]);
        let mut tracks = lib[0].track_statuses.clone();
        tracks.sort();
        assert_eq!(tracks, vec![1, 2]);
        assert_eq!(lib[0].language, None);
        assert!(library(&conn, &[MediaKind::Anime], &|_| String::new())
            .unwrap()
            .is_empty());

        let cont = continue_watching(&conn, &[MediaKind::Tv], 10).unwrap();
        assert_eq!(cont.len(), 1);
        assert_eq!(cont[0].episode_label.as_deref(), Some("S1·E2"));
        assert_eq!(cont[0].position_ms, 61_000.0);

        // The watched rule's write: seen, no position, out of Continue.
        record_progress(&conn, eps[1].id as i64, 290_000, 300_000, true).unwrap();
        assert!(episode(&conn, eps[1].id as i64).unwrap().unwrap().seen);
        assert!(continue_watching(&conn, &[MediaKind::Tv], 10).unwrap().is_empty());

        mark_previous_seen(&conn, eps[2].id as i64).unwrap();
        assert!(episode(&conn, eps[0].id as i64).unwrap().unwrap().seen);
        remove_from_library(&conn, &[m.id]).unwrap();
        assert!(library(&conn, &[MediaKind::Tv], &|_| String::new()).unwrap().is_empty());
    }

    #[test]
    fn category_sections_split_the_libraries() {
        let conn = db();
        let shared = create_category(&conn, "Watching").unwrap();
        let anime = create_category_in(&conn, "Seasonal", Some("anime")).unwrap();
        let movies = create_category_in(&conn, "Noir", Some("movies")).unwrap();
        let odd = create_category_in(&conn, "Odd", Some("books")).unwrap();
        assert_eq!(anime.section.as_deref(), Some("anime"));
        assert_eq!(odd.section, None);
        let names = |s: &str| -> Vec<String> { categories_in(&conn, s).unwrap().into_iter().map(|c| c.name).collect() };
        assert_eq!(names("anime"), ["Watching", "Seasonal", "Odd"]);
        assert_eq!(names("movies"), ["Watching", "Noir", "Odd"]);
        assert_eq!(categories(&conn).unwrap().len(), 4);

        set_category_section(&conn, shared.id as i64, Some("movies")).unwrap();
        set_category_section(&conn, movies.id as i64, None).unwrap();
        assert_eq!(names("anime"), ["Seasonal", "Noir", "Odd"]);
        // Deleting a category drops its section row with it.
        delete_category(&conn, anime.id as i64).unwrap();
        let rows: i64 = conn
            .query_row("SELECT COUNT(*) FROM desktop_media_category_section", [], |r| r.get(0))
            .unwrap();
        assert_eq!(rows, 1);
        reorder_categories(&conn, &[odd.id as i64, shared.id as i64, movies.id as i64]).unwrap();
        assert_eq!(names("movies"), ["Odd", "Watching", "Noir"]);
    }

    #[test]
    fn prefs_mappings_addons_and_labels() {
        let conn = db();
        let m = upsert(&conn, 7, "/watch/x", MediaKind::Anime, "Sprite Fright", None).unwrap();
        set_stream_pref(
            &conn,
            m.id,
            &StreamPref {
                provider: Some("source:1".into()),
                quality: Some("1080p".into()),
                release: Some("{\"group\":\"GroupA\"}".into()),
                ..Default::default()
            },
        )
        .unwrap();
        let p = stream_pref(&conn, m.id).unwrap();
        assert_eq!(p.quality.as_deref(), Some("1080p"));
        assert_eq!(p.release.as_deref(), Some(r#"{"group":"GroupA"}"#));
        set_mapping(&conn, "anilist", "1", 7, "/watch/x", false).unwrap();
        set_mapping(&conn, "anilist", "1", 7, "/watch/y", true).unwrap();
        assert_eq!(
            mapping(&conn, "anilist", "1", 7).unwrap(),
            Some(("/watch/y".into(), true))
        );
        save_addon(
            &conn,
            &AddonRow {
                transport_url: "https://a/manifest.json".into(),
                manifest_json: "{}".into(),
                position: 0,
                enabled: true,
                added_at: 1,
            },
        )
        .unwrap();
        assert_eq!(addons(&conn).unwrap().len(), 1);
        assert!(!flag(&conn, "x").unwrap());
        set_flag(&conn, "x").unwrap();
        assert!(flag(&conn, "x").unwrap());
        assert_eq!(episode_label(0.0, 5.0, "The Hero's Statue"), "E5 · The Hero's Statue");
        assert_eq!(episode_label(2.0, 1.0, "Episode 1"), "S2·E1");
    }

    #[test]
    fn move_keeps_progress_per_number() {
        let mut conn = db();
        let m = upsert(&conn, 42, "/a", MediaKind::Anime, "A", None).unwrap();
        let id = m.id;
        sync_episodes(&mut conn, id, &[ep("/a/1", 1.0), ep("/a/2", 2.0), ep("/a/3", 3.0)]).unwrap();
        let first = episodes(&conn, id).unwrap()[0].id as i64;
        set_seen(&conn, &[first], true).unwrap();
        move_media(&mut conn, id, 7, "/b", &[ep("/b/1", 1.0), ep("/b/2", 2.0)]).unwrap();
        let after = episodes(&conn, id).unwrap();
        assert_eq!(
            after.iter().map(|e| e.url.as_str()).collect::<Vec<_>>(),
            ["/b/1", "/b/2"]
        );
        assert_eq!(after[0].id as i64, first);
        assert!(after[0].seen);
        assert_eq!(media_by_url(&conn, 7, "/b").unwrap().unwrap().id, id);
    }

    #[test]
    fn remap_pairs_in_order_when_numbers_differ() {
        let stored = vec![
            EpisodeRow {
                id: 1,
                number: 13.0,
                season: 1.0,
                ..row_default()
            },
            EpisodeRow {
                id: 2,
                number: 14.0,
                season: 1.0,
                ..row_default()
            },
        ];
        let (pairs, deletes) = remap_episodes(&stored, &[ep("/b/1", 1.0), ep("/b/2", 2.0)]);
        assert_eq!(pairs, vec![Some(1), Some(2)]);
        assert!(deletes.is_empty());
    }

    fn row_default() -> EpisodeRow {
        EpisodeRow {
            id: 0,
            media_id: 1,
            url: String::new(),
            name: String::new(),
            number: 0.0,
            season: 0.0,
            seen: false,
            bookmark: false,
            filler: false,
            position_ms: 0.0,
            duration_ms: 0.0,
            summary: None,
            preview_url: None,
            date_upload: 0.0,
            rating: None,
        }
    }
}
