//! Building a backup from the database, as iOS `AppDatabase.createBackup` + `addMedia` do.
//!
//! What goes in: the library (`favorite = 1`) manga with chapters, category orders, tracking and history; all
//! categories; the names of the library's sources (from `sources`, overridden by names the app passes in); the
//! media library (`media.favorite = 1`) with episodes, history, tracks, external ids, season links, Stremio refs;
//! media categories (written with their local id); media source names the app passes in (there is no table of
//! them); the Stremio add-ons, media repos and the settings the app passes in, as `ShioriExtras`.
//!
//! Row order is part of the bytes. iOS uses GRDB requests whose order SQLite picks from the index it uses; the
//! queries here spell those orders out: library and chapters by `_id` (the partial favorite index and
//! `chapters_manga_id_index` walk rowid order), manga tracks by `sync_id` (the `UNIQUE(manga_id, sync_id)`
//! index), categories by `sort`, media episodes by `source_order`, media tracks by `tracker_id`, external ids by
//! `provider`, add-ons by `position`, repos by `url`.
//!
//! By default only episodes with state are written (seen, bookmarked, filler, a position, or a history row);
//! `full_episode_lists` writes every episode.

use std::collections::{HashMap, HashSet};

use yorin_db::rusqlite::{Connection, Row};

use crate::model::{
    Backup, BackupAnime, BackupCategory, BackupChapter, BackupEpisode, BackupExternalId, BackupHistory, BackupManga,
    BackupMediaSourceRepo, BackupSource, BackupStremioAddon, BackupStremioRef, BackupTracking, ShioriExtras,
};
use crate::{scanlators, Error, ExportContext, ExportOptions, DESKTOP_APP_ID, STREMIO_SOURCE_ID};

/// Genres split on commas, trimmed, empties dropped (iOS `SManga.genres` / `MediaRecord.genres`). Swift trims
/// `.whitespaces`: spaces and tabs, not line breaks.
fn genres(genre: Option<String>) -> Vec<String> {
    let is_space = |c: char| c == '\t' || (c.is_whitespace() && !matches!(c, '\n' | '\r' | '\u{0B}' | '\u{0C}'));
    genre
        .unwrap_or_default()
        .split(',')
        .map(|g| g.trim_matches(is_space))
        .filter(|g| !g.is_empty())
        .map(str::to_owned)
        .collect()
}

fn ids<T: yorin_db::rusqlite::types::FromSql>(conn: &Connection, sql: &str, id: i64) -> Result<Vec<T>, Error> {
    let mut stmt = conn.prepare_cached(sql)?;
    let rows = stmt.query_map([id], |r| r.get(0))?;
    Ok(rows.collect::<Result<_, _>>()?)
}

fn tracking(r: &Row) -> yorin_db::rusqlite::Result<BackupTracking> {
    Ok(BackupTracking {
        sync_id: r.get(0)?,
        library_id: r.get::<_, Option<i64>>(1)?.unwrap_or(0),
        media_id: r.get(2)?,
        tracking_url: r.get(3)?,
        title: r.get(4)?,
        last_chapter_read: r.get::<_, f64>(5)? as f32,
        total_chapters: r.get(6)?,
        score: r.get::<_, f64>(7)? as f32,
        status: r.get(8)?,
        started_date: r.get(9)?,
        finished_date: r.get(10)?,
        is_private: r.get(11)?,
    })
}

pub(crate) fn build(conn: &Connection, options: &ExportOptions, context: &ExportContext) -> Result<Backup, Error> {
    let mut backup = Backup::default();
    let categories: Vec<(i64, BackupCategory)> = {
        let mut stmt = conn.prepare("SELECT _id, name, sort, flags FROM categories ORDER BY sort, _id")?;
        let rows = stmt.query_map([], |r| {
            Ok((
                r.get(0)?,
                BackupCategory {
                    name: r.get(1)?,
                    order: r.get(2)?,
                    flags: r.get(3)?,
                    id: 0,
                },
            ))
        })?;
        rows.collect::<Result<_, _>>()?
    };
    let order_by_id: HashMap<i64, i64> = categories.iter().map(|(id, c)| (*id, c.order)).collect();
    if options.categories {
        backup.categories = categories.into_iter().map(|(_, c)| c).collect();
    }

    let mut source_ids: Vec<i64> = Vec::new();
    {
        let mut stmt = conn.prepare(
            "SELECT _id, source, url, title, artist, author, description, genre, status, thumbnail_url, date_added, \
             favorite, chapter_flags, filtered_scanlators, viewer, update_strategy \
             FROM mangas WHERE favorite = 1 ORDER BY _id",
        )?;
        let mut rows = stmt.query([])?;
        while let Some(r) = rows.next()? {
            let manga_id: i64 = r.get(0)?;
            let mut entry = BackupManga::new(r.get(1)?, r.get::<_, String>(2)?);
            entry.title = r.get(3)?;
            entry.artist = r.get(4)?;
            entry.author = r.get(5)?;
            entry.description = r.get(6)?;
            entry.genre = genres(r.get(7)?);
            entry.status = r.get(8)?;
            entry.thumbnail_url = r.get(9)?;
            entry.date_added = r.get::<_, Option<i64>>(10)?.unwrap_or(0);
            entry.favorite = r.get(11)?;
            entry.chapter_flags = r.get(12)?;
            entry.excluded_scanlators = scanlators::decode(r.get::<_, Option<String>>(13)?.as_deref())
                .into_iter()
                .collect();
            entry.viewer_flags = Some(r.get(14)?);
            entry.update_strategy = r.get(15)?;
            add_manga_children(conn, &mut entry, manga_id, &order_by_id, options)?;
            source_ids.push(entry.source);
            backup.manga.push(entry);
        }
    }
    source_ids.sort_unstable();
    source_ids.dedup();
    let mut names: HashMap<i64, String> = HashMap::new();
    {
        let mut stmt = conn.prepare("SELECT _id, name FROM sources ORDER BY rowid")?;
        let rows = stmt.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))?;
        for row in rows {
            let (id, name) = row?;
            names.entry(id).or_insert(name);
        }
    }
    for (id, name) in &context.source_names {
        names.insert(*id, name.clone());
    }
    backup.sources = source_ids
        .into_iter()
        .map(|id| BackupSource {
            name: names.get(&id).cloned().unwrap_or_default(),
            source_id: id,
        })
        .collect();

    if options.media {
        add_media(conn, &mut backup, options, context)?;
    }
    Ok(backup)
}

fn add_manga_children(
    conn: &Connection,
    entry: &mut BackupManga,
    manga_id: i64,
    order_by_id: &HashMap<i64, i64>,
    options: &ExportOptions,
) -> Result<(), Error> {
    if options.chapters {
        let mut stmt = conn.prepare_cached(
            "SELECT url, name, scanlator, read, bookmark, last_page_read, date_fetch, date_upload, chapter_number, \
             source_order, pages_left FROM chapters WHERE manga_id = ?1 ORDER BY _id",
        )?;
        let rows = stmt.query_map([manga_id], |r| {
            Ok(BackupChapter {
                url: r.get(0)?,
                name: r.get(1)?,
                scanlator: r.get(2)?,
                read: r.get(3)?,
                bookmark: r.get(4)?,
                last_page_read: r.get(5)?,
                date_fetch: r.get(6)?,
                date_upload: r.get(7)?,
                chapter_number: r.get::<_, f64>(8)? as f32,
                source_order: r.get(9)?,
                pages_left: r.get(10)?,
            })
        })?;
        entry.chapters = rows.collect::<Result<_, _>>()?;
    }
    if options.categories {
        let linked: Vec<i64> = ids(
            conn,
            "SELECT category_id FROM mangas_categories WHERE manga_id = ?1 ORDER BY _id",
            manga_id,
        )?;
        entry.categories = linked.iter().filter_map(|id| order_by_id.get(id).copied()).collect();
    }
    if options.tracking {
        let mut stmt = conn.prepare_cached(
            "SELECT sync_id, library_id, remote_id, remote_url, title, last_chapter_read, total_chapters, score, \
             status, start_date, finish_date, private FROM manga_sync WHERE manga_id = ?1 ORDER BY sync_id, _id",
        )?;
        let rows = stmt.query_map([manga_id], tracking)?;
        entry.tracking = rows.collect::<Result<_, _>>()?;
    }
    if options.history {
        let mut stmt = conn.prepare_cached(
            "SELECT c.url, h.history_last_read, h.history_time_read FROM history h \
             JOIN chapters c ON c._id = h.history_chapter_id WHERE c.manga_id = ?1 ORDER BY c._id",
        )?;
        let rows = stmt.query_map([manga_id], |r| {
            Ok(BackupHistory {
                url: r.get(0)?,
                last_read: r.get::<_, Option<i64>>(1)?.unwrap_or(0),
                read_duration: r.get::<_, Option<i64>>(2)?.unwrap_or(0),
            })
        })?;
        entry.history = rows.collect::<Result<_, _>>()?;
    }
    Ok(())
}

fn add_media(
    conn: &Connection,
    backup: &mut Backup,
    options: &ExportOptions,
    context: &ExportContext,
) -> Result<(), Error> {
    let categories: Vec<BackupCategory> = {
        let mut stmt = conn.prepare("SELECT _id, name, sort, flags FROM media_category ORDER BY sort, _id")?;
        let rows = stmt.query_map([], |r| {
            Ok(BackupCategory {
                id: r.get(0)?,
                name: r.get(1)?,
                order: r.get(2)?,
                flags: r.get(3)?,
            })
        })?;
        rows.collect::<Result<_, _>>()?
    };
    let mut order_by_id: HashMap<i64, i64> = HashMap::new();
    for c in &categories {
        order_by_id.entry(c.id).or_insert(c.order);
    }
    if options.categories {
        backup.anime_categories = categories;
    }

    let mut entries: Vec<BackupAnime> = Vec::new();
    {
        let mut stmt = conn.prepare(
            "SELECT _id, kind, source_id, url, title, description, genre, status, thumbnail_url, background_url, \
             year, favorite, date_added, episode_flags, viewer_flags, update_strategy, parent_id, season_number, \
             fetch_type FROM media WHERE favorite = 1 ORDER BY _id",
        )?;
        let mut rows = stmt.query([])?;
        while let Some(r) = rows.next()? {
            let media_id: i64 = r.get(0)?;
            let mut entry = BackupAnime::new(r.get(2)?, r.get::<_, String>(3)?);
            entry.kind = r.get(1)?;
            entry.title = r.get(4)?;
            entry.description = r.get(5)?;
            entry.genre = genres(r.get(6)?);
            entry.status = r.get(7)?;
            entry.thumbnail_url = r.get(8)?;
            entry.background_url = r.get(9)?;
            entry.year = r.get(10)?;
            entry.favorite = r.get(11)?;
            entry.date_added = r.get(12)?;
            entry.episode_flags = r.get(13)?;
            entry.viewer_flags = r.get(14)?;
            entry.update_strategy = r.get(15)?;
            entry.parent_id = r.get(16)?;
            entry.season_number = r.get(17)?;
            entry.fetch_type = r.get(18)?;
            entry.id = Some(media_id);
            entry.stremio_ref = stremio_ref(entry.source, &entry.url);
            add_media_children(conn, &mut entry, media_id, &order_by_id, options)?;
            entries.push(entry);
        }
    }
    let in_backup: HashSet<i64> = entries.iter().filter_map(|e| e.id).collect();
    let mut source_ids: Vec<i64> = Vec::new();
    for entry in &mut entries {
        if entry.parent_id.is_some_and(|p| !in_backup.contains(&p)) {
            entry.parent_id = None;
        }
        source_ids.push(entry.source);
    }
    source_ids.sort_unstable();
    source_ids.dedup();
    let media_names: HashMap<i64, &String> = context.media_source_names.iter().map(|(id, n)| (*id, n)).collect();
    backup.anime_sources = source_ids
        .into_iter()
        .map(|id| BackupSource {
            name: media_names.get(&id).map(|n| (*n).clone()).unwrap_or_default(),
            source_id: id,
        })
        .collect();
    backup.anime = entries;

    let mut extras = ShioriExtras::new(DESKTOP_APP_ID);
    {
        let mut stmt = conn.prepare(
            "SELECT transport_url, manifest_json, position, enabled, added_at FROM stremio_addon \
             ORDER BY position, transport_url",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok(BackupStremioAddon {
                transport_url: r.get(0)?,
                manifest_json: r.get(1)?,
                position: r.get(2)?,
                enabled: r.get(3)?,
                added_at: r.get(4)?,
            })
        })?;
        extras.stremio_addons = rows.collect::<Result<_, _>>()?;
    }
    {
        let mut stmt = conn.prepare("SELECT url, name, kind, signing_key FROM media_source_repo ORDER BY url")?;
        let rows = stmt.query_map([], |r| {
            Ok(BackupMediaSourceRepo {
                url: r.get(0)?,
                name: r.get(1)?,
                kind: r.get(2)?,
                signing_key: r.get(3)?,
            })
        })?;
        extras.media_source_repos = rows.collect::<Result<_, _>>()?;
    }
    extras.settings = context.settings.clone();
    backup.extras = (!extras.is_empty()).then_some(extras);
    Ok(())
}

/// Stremio items keep `type/id` (`series/tt0944947`) as their url; 7703 repeats the pair.
fn stremio_ref(source: i64, url: &str) -> Option<BackupStremioRef> {
    if source != STREMIO_SOURCE_ID {
        return None;
    }
    let (kind, id) = url.split_once('/')?;
    Some(BackupStremioRef::new(kind, id))
}

fn add_media_children(
    conn: &Connection,
    entry: &mut BackupAnime,
    media_id: i64,
    order_by_id: &HashMap<i64, i64>,
    options: &ExportOptions,
) -> Result<(), Error> {
    {
        let mut stmt =
            conn.prepare_cached("SELECT provider, value FROM media_external_id WHERE media_id = ?1 ORDER BY provider")?;
        let rows = stmt.query_map([media_id], |r| {
            Ok(BackupExternalId {
                provider: r.get(0)?,
                value: r.get(1)?,
            })
        })?;
        entry.external_ids = rows.collect::<Result<_, _>>()?;
    }
    if options.categories {
        let linked: Vec<i64> = ids(
            conn,
            "SELECT category_id FROM media_categories WHERE media_id = ?1 ORDER BY category_id",
            media_id,
        )?;
        entry.categories = linked.iter().filter_map(|id| order_by_id.get(id).copied()).collect();
    }
    if options.tracking {
        let mut stmt = conn.prepare_cached(
            "SELECT tracker_id, library_id, remote_id, remote_url, title, last_episode_seen, total_episodes, score, \
             status, start_date, finish_date, private FROM media_track WHERE media_id = ?1 ORDER BY tracker_id, _id",
        )?;
        let rows = stmt.query_map([media_id], tracking)?;
        entry.tracking = rows.collect::<Result<_, _>>()?;
    }
    // History decides which episodes count as "with state" even when history itself is left out.
    let history: Vec<BackupHistory> = {
        let mut stmt = conn.prepare_cached(
            "SELECT e.url, h.last_seen, h.watch_duration_ms FROM media_history h \
             JOIN media_episode e ON e._id = h.episode_id WHERE e.media_id = ?1 ORDER BY e.source_order, e._id",
        )?;
        let rows = stmt.query_map([media_id], |r| {
            Ok(BackupHistory {
                url: r.get(0)?,
                last_read: r.get(1)?,
                read_duration: r.get(2)?,
            })
        })?;
        rows.collect::<Result<_, _>>()?
    };
    let watched: HashSet<&str> = history.iter().map(|h| h.url.as_str()).collect();
    let mut episodes = Vec::new();
    if options.chapters {
        let mut stmt = conn.prepare_cached(
            "SELECT url, name, scanlator, seen, bookmark, position_ms, duration_ms, date_fetch, date_upload, \
             episode_number, source_order, filler, summary, preview_url, season_number \
             FROM media_episode WHERE media_id = ?1 ORDER BY source_order, _id",
        )?;
        let mut rows = stmt.query([media_id])?;
        while let Some(r) = rows.next()? {
            let mut e = BackupEpisode::new(r.get::<_, String>(0)?, r.get::<_, String>(1)?);
            e.scanlator = r.get(2)?;
            e.seen = r.get(3)?;
            e.bookmark = r.get(4)?;
            e.last_second_seen = r.get(5)?;
            e.total_seconds = r.get(6)?;
            e.date_fetch = r.get(7)?;
            e.date_upload = r.get(8)?;
            e.episode_number = r.get::<_, f64>(9)? as f32;
            e.source_order = r.get(10)?;
            e.fillermark = r.get(11)?;
            e.summary = r.get(12)?;
            e.preview_url = r.get(13)?;
            e.season_number = r.get(14)?;
            let has_state = e.seen || e.bookmark || e.fillermark || e.last_second_seen > 0;
            if options.full_episode_lists || has_state || watched.contains(e.url.as_str()) {
                episodes.push(e);
            }
        }
    }
    entry.episodes = episodes;
    if options.history {
        entry.history = history;
    }
    Ok(())
}
