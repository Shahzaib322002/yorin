//! Restoring a backup into the iOS schema, merging with what is there.
//!
//! Manga follows iOS `BackupService.restore` (itself J2K's `BackupRestorer`), media follows
//! `MediaBackupRestore.swift`; the rules are listed in `docs/media-backup-format.md` ("Restore rules"):
//!
//! - sources: names go into `sources` when the backup has one and the table doesn't;
//! - categories match by name, case-insensitively; missing ones are created after the last `sort`;
//! - manga match on (source, url); a new or never-initialized manga takes the backup's details, favorite is
//!   OR-ed, date added (when > 0), chapter flags, viewer and update strategy come from the backup, excluded
//!   scanlators are a union;
//! - chapters match on url: read and bookmark are OR-ed, a higher last page wins unless the chapter is read, and
//!   a chapter whose fetch time is not after the manga's date added adopts the backup's fetch time; new chapters
//!   take the backup's fetch time or `now`;
//! - history: the latest read and the longest reading time win; tracks upsert on (manga, tracker);
//! - media: the same shape, plus filler OR-ed, the longer duration wins, external ids replace per provider,
//!   seasons (502/503 ids of the writing app) are mapped to local ids after every entry is in, add-ons and repos
//!   are a union (what is installed stays as it is).
//!
//! Everything runs in one transaction. Each entry runs in a savepoint: an entry that fails is rolled back and
//! reported in `errors` (iOS keeps going the same way), the rest of the restore still commits.

use std::collections::{HashMap, HashSet};

use yorin_db::rusqlite::{params, Connection, OptionalExtension, Transaction};

use crate::model::{Backup, BackupAnime, BackupCategory, BackupChapter, BackupHistory, BackupManga, SettingValue};
use crate::{scanlators, Error, RestoreOptions, RestoreSummary, RestoredSetting, SourceName};

/// Sources by id in first-seen order, later names overwriting earlier ones (iOS' dictionary).
#[derive(Default)]
struct SourceNames {
    order: Vec<i64>,
    names: HashMap<i64, String>,
}

impl SourceNames {
    fn set(&mut self, id: i64, name: &str) {
        if self.names.insert(id, name.to_owned()).is_none() {
            self.order.push(id);
        }
    }

    fn set_if_missing(&mut self, id: i64) {
        if !self.names.contains_key(&id) {
            self.set(id, "");
        }
    }

    fn into_vec(self) -> Vec<SourceName> {
        let SourceNames { order, mut names } = self;
        order
            .into_iter()
            .map(|id| SourceName {
                id: id.to_string(),
                name: names.remove(&id).unwrap_or_default(),
            })
            .collect()
    }
}

pub(crate) fn restore(
    conn: &mut Connection,
    backup: &Backup,
    options: &RestoreOptions,
    now: i64,
) -> Result<RestoreSummary, Error> {
    let tx = conn.transaction()?;
    let mut summary = RestoreSummary::default();
    if options.manga {
        restore_manga_part(&tx, backup, now, &mut summary)?;
    }
    if options.media {
        restore_media_part(&tx, backup, now, &mut summary)?;
    }
    if options.settings {
        if let Some(extras) = &backup.extras {
            summary.settings = extras.settings.iter().map(RestoredSetting::from).collect();
        }
    }
    tx.commit()?;
    Ok(summary)
}

/// Runs `body` in a savepoint; an error rolls the savepoint back and is returned as a message.
fn in_savepoint<T>(tx: &Transaction, body: impl FnOnce() -> Result<T, Error>) -> Result<Result<T, String>, Error> {
    tx.execute_batch("SAVEPOINT backup_entry")?;
    match body() {
        Ok(value) => {
            tx.execute_batch("RELEASE backup_entry")?;
            Ok(Ok(value))
        }
        Err(error) => {
            tx.execute_batch("ROLLBACK TO backup_entry; RELEASE backup_entry")?;
            Ok(Err(error.to_string()))
        }
    }
}

fn same_name(a: &str, b: &str) -> bool {
    a == b || a.to_lowercase() == b.to_lowercase()
}

/// Backup category order → local category id, creating missing categories (manga or media table).
fn restore_categories(
    tx: &Transaction,
    categories: &[BackupCategory],
    table: &str,
    insert: &str,
    created: &mut u32,
) -> Result<HashMap<i64, i64>, Error> {
    let mut existing: Vec<(i64, String, i64)> = {
        let mut stmt = tx.prepare(&format!("SELECT _id, name, sort FROM {table}"))?;
        let rows = stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
        rows.collect::<Result<_, _>>()?
    };
    let mut ids = HashMap::new();
    for category in categories {
        if let Some((id, _, _)) = existing.iter().find(|(_, name, _)| same_name(name, &category.name)) {
            ids.insert(category.order, *id);
            continue;
        }
        let next_order = existing.iter().map(|(_, _, sort)| *sort).max().unwrap_or(-1) + 1;
        tx.execute(insert, params![category.name, next_order, category.flags])?;
        let id = tx.last_insert_rowid();
        existing.push((id, category.name.clone(), next_order));
        ids.insert(category.order, id);
        *created += 1;
    }
    Ok(ids)
}

fn restore_manga_part(tx: &Transaction, backup: &Backup, now: i64, summary: &mut RestoreSummary) -> Result<(), Error> {
    let mut sources = SourceNames::default();
    for source in &backup.sources {
        sources.set(source.source_id, &source.name);
        if !source.name.is_empty() {
            tx.execute(
                "INSERT INTO sources (_id, name, lang) SELECT ?1, ?2, '' \
                 WHERE NOT EXISTS (SELECT 1 FROM sources WHERE _id = ?1)",
                params![source.source_id, source.name],
            )?;
        }
    }
    let category_ids = restore_categories(
        tx,
        &backup.categories,
        "categories",
        "INSERT INTO categories (name, sort, flags, manga_order) VALUES (?1, ?2, ?3, '')",
        &mut summary.categories_created,
    )?;
    for entry in &backup.manga {
        sources.set_if_missing(entry.source);
        let mut counts = MangaCounts::default();
        match in_savepoint(tx, || restore_manga(tx, entry, &category_ids, now, &mut counts))? {
            Ok(()) => {
                summary.mangas += 1;
                summary.chapters_added += counts.chapters_added;
                summary.history += counts.history;
                summary.tracks += counts.tracks;
            }
            Err(message) => summary.errors.push(format!("{}: {message}", entry.title)),
        }
    }
    summary.sources = sources.into_vec();
    Ok(())
}

#[derive(Default)]
struct MangaCounts {
    chapters_added: u32,
    history: u32,
    tracks: u32,
}

struct StoredManga {
    id: i64,
    title: String,
    thumbnail_url: Option<String>,
    favorite: bool,
    initialized: bool,
    date_added: i64,
    filtered_scanlators: Option<String>,
    viewer: i64,
}

fn restore_manga(
    tx: &Transaction,
    entry: &BackupManga,
    category_ids: &HashMap<i64, i64>,
    now: i64,
    counts: &mut MangaCounts,
) -> Result<(), Error> {
    let stored = tx
        .prepare_cached(
            "SELECT _id, title, thumbnail_url, favorite, initialized, date_added, filtered_scanlators, viewer \
             FROM mangas WHERE url = ?1 AND source = ?2",
        )?
        .query_row(params![entry.url, entry.source], |r| {
            Ok(StoredManga {
                id: r.get(0)?,
                title: r.get(1)?,
                thumbnail_url: r.get(2)?,
                favorite: r.get(3)?,
                initialized: r.get(4)?,
                date_added: r.get::<_, Option<i64>>(5)?.unwrap_or(0),
                filtered_scanlators: r.get(6)?,
                viewer: r.get(7)?,
            })
        })
        .optional()?;

    let favorite = stored.as_ref().is_some_and(|s| s.favorite) || entry.favorite;
    let date_added = if entry.date_added > 0 {
        entry.date_added
    } else {
        stored.as_ref().map_or(0, |s| s.date_added)
    };
    let mut excluded = scanlators::decode(stored.as_ref().and_then(|s| s.filtered_scanlators.as_deref()));
    excluded.extend(entry.excluded_scanlators.iter().cloned());
    let filtered = scanlators::encode(&excluded);
    let viewer = entry.viewer_flags.unwrap_or(stored.as_ref().map_or(0, |s| s.viewer));
    let take_details = stored.as_ref().is_none_or(|s| !s.initialized);
    let genre = (!entry.genre.is_empty()).then(|| entry.genre.join(", "));

    let manga_id = match &stored {
        None => {
            tx.prepare_cached(
                "INSERT INTO mangas (source, url, artist, author, description, genre, title, status, thumbnail_url, \
                 favorite, last_update, initialized, viewer, hideTitle, chapter_flags, date_added, \
                 filtered_scanlators, update_strategy, memo) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, 0, ?11, ?12, 0, ?13, ?14, ?15, ?16, '{}')",
            )?
            .execute(params![
                entry.source,
                entry.url,
                entry.artist,
                entry.author,
                entry.description,
                genre,
                entry.title,
                entry.status,
                entry.thumbnail_url,
                favorite,
                entry.description.is_some(),
                viewer,
                entry.chapter_flags,
                date_added,
                filtered,
                entry.update_strategy,
            ])?;
            tx.last_insert_rowid()
        }
        Some(s) => {
            if take_details {
                let title = if entry.title.is_empty() { &s.title } else { &entry.title };
                let thumbnail = entry.thumbnail_url.as_ref().or(s.thumbnail_url.as_ref());
                tx.prepare_cached(
                    "UPDATE mangas SET title = ?2, artist = ?3, author = ?4, description = ?5, genre = ?6, \
                     status = ?7, thumbnail_url = ?8, initialized = ?9 WHERE _id = ?1",
                )?
                .execute(params![
                    s.id,
                    title,
                    entry.artist,
                    entry.author,
                    entry.description,
                    genre,
                    entry.status,
                    thumbnail,
                    entry.description.is_some(),
                ])?;
            }
            tx.prepare_cached(
                "UPDATE mangas SET favorite = ?2, date_added = ?3, chapter_flags = ?4, filtered_scanlators = ?5, \
                 viewer = ?6, update_strategy = ?7 WHERE _id = ?1",
            )?
            .execute(params![
                s.id,
                favorite,
                date_added,
                entry.chapter_flags,
                filtered,
                viewer,
                entry.update_strategy
            ])?;
            s.id
        }
    };

    let chapter_ids = restore_chapters(tx, &entry.chapters, manga_id, date_added, now, counts)?;

    let mut linked: HashSet<i64> = {
        let mut stmt = tx.prepare_cached("SELECT category_id FROM mangas_categories WHERE manga_id = ?1")?;
        let rows = stmt.query_map([manga_id], |r| r.get(0))?;
        rows.collect::<Result<_, _>>()?
    };
    for order in &entry.categories {
        let Some(&category_id) = category_ids.get(order) else {
            continue;
        };
        if linked.insert(category_id) {
            tx.prepare_cached("INSERT INTO mangas_categories (manga_id, category_id) VALUES (?1, ?2)")?
                .execute([manga_id, category_id])?;
        }
    }

    counts.history += restore_history(
        tx,
        &entry.history,
        &chapter_ids,
        "INSERT INTO history (history_chapter_id, history_last_read, history_time_read) VALUES (?1, ?2, ?3) \
         ON CONFLICT(history_chapter_id) DO UPDATE SET \
         history_last_read = MAX(COALESCE(history_last_read, 0), excluded.history_last_read), \
         history_time_read = MAX(COALESCE(history_time_read, 0), excluded.history_time_read)",
    )?;

    for t in &entry.tracking {
        // The table replaces on (manga, tracker), as J2K's.
        tx.prepare_cached(
            "INSERT INTO manga_sync (manga_id, sync_id, remote_id, library_id, title, last_chapter_read, \
             total_chapters, status, score, remote_url, start_date, finish_date, private) \
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
        )?
        .execute(params![
            manga_id,
            t.sync_id,
            t.media_id,
            (t.library_id != 0).then_some(t.library_id),
            t.title,
            f64::from(t.last_chapter_read),
            t.total_chapters,
            t.status,
            f64::from(t.score),
            t.tracking_url,
            t.started_date,
            t.finished_date,
            t.is_private,
        ])?;
        counts.tracks += 1;
    }
    Ok(())
}

struct StoredChapter {
    id: i64,
    read: bool,
    bookmark: bool,
    last_page_read: i64,
    pages_left: i64,
    date_fetch: i64,
}

/// Merges chapters; returns chapter url → local id (the first chapter with that url, as iOS' `first(where:)`).
fn restore_chapters(
    tx: &Transaction,
    backups: &[BackupChapter],
    manga_id: i64,
    date_added: i64,
    now: i64,
    counts: &mut MangaCounts,
) -> Result<HashMap<String, i64>, Error> {
    let mut by_url: HashMap<String, StoredChapter> = HashMap::new();
    {
        let mut stmt = tx.prepare_cached(
            "SELECT _id, url, read, bookmark, last_page_read, pages_left, date_fetch FROM chapters \
             WHERE manga_id = ?1 ORDER BY _id",
        )?;
        let mut rows = stmt.query([manga_id])?;
        while let Some(r) = rows.next()? {
            let url: String = r.get(1)?;
            by_url.entry(url).or_insert(StoredChapter {
                id: r.get(0)?,
                read: r.get(2)?,
                bookmark: r.get(3)?,
                last_page_read: r.get(4)?,
                pages_left: r.get(5)?,
                date_fetch: r.get(6)?,
            });
        }
    }
    for backup in backups {
        if let Some(stored) = by_url.get_mut(&backup.url) {
            stored.read = stored.read || backup.read;
            stored.bookmark = stored.bookmark || backup.bookmark;
            if !stored.read && backup.last_page_read > stored.last_page_read {
                stored.last_page_read = backup.last_page_read;
                stored.pages_left = backup.pages_left;
            }
            // A chapter this device never saw arrive as an update takes the backup's fetch time, so the
            // backup's updates history shows in Recents (iOS' deviation from J2K).
            if backup.date_fetch > 0 && stored.date_fetch <= date_added {
                stored.date_fetch = backup.date_fetch;
            }
            tx.prepare_cached(
                "UPDATE chapters SET read = ?2, bookmark = ?3, last_page_read = ?4, pages_left = ?5, \
                 date_fetch = ?6 WHERE _id = ?1",
            )?
            .execute(params![
                stored.id,
                stored.read,
                stored.bookmark,
                stored.last_page_read,
                stored.pages_left,
                stored.date_fetch
            ])?;
        } else {
            let date_fetch = if backup.date_fetch > 0 { backup.date_fetch } else { now };
            tx.prepare_cached(
                "INSERT INTO chapters (manga_id, url, name, scanlator, read, bookmark, last_page_read, pages_left, \
                 chapter_number, source_order, date_fetch, date_upload, memo) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, '{}')",
            )?
            .execute(params![
                manga_id,
                backup.url,
                backup.name,
                backup.scanlator,
                backup.read,
                backup.bookmark,
                backup.last_page_read,
                backup.pages_left,
                f64::from(backup.chapter_number),
                backup.source_order,
                date_fetch,
                backup.date_upload,
            ])?;
            by_url.insert(
                backup.url.clone(),
                StoredChapter {
                    id: tx.last_insert_rowid(),
                    read: backup.read,
                    bookmark: backup.bookmark,
                    last_page_read: backup.last_page_read,
                    pages_left: backup.pages_left,
                    date_fetch,
                },
            );
            counts.chapters_added += 1;
        }
    }
    Ok(by_url.into_iter().map(|(url, c)| (url, c.id)).collect())
}

/// Upserts history rows whose url is a known chapter/episode; returns how many it wrote.
fn restore_history(
    tx: &Transaction,
    history: &[BackupHistory],
    ids: &HashMap<String, i64>,
    sql: &str,
) -> Result<u32, Error> {
    let mut written = 0;
    for h in history {
        let Some(id) = ids.get(&h.url) else { continue };
        tx.prepare_cached(sql)?
            .execute(params![id, h.last_read, h.read_duration])?;
        written += 1;
    }
    Ok(written)
}

fn restore_media_part(tx: &Transaction, backup: &Backup, now: i64, summary: &mut RestoreSummary) -> Result<(), Error> {
    let mut sources = SourceNames::default();
    for source in &backup.anime_sources {
        sources.set(source.source_id, &source.name);
    }
    let category_ids = restore_categories(
        tx,
        &backup.anime_categories,
        "media_category",
        "INSERT INTO media_category (name, sort, flags) VALUES (?1, ?2, ?3)",
        &mut summary.media_categories_created,
    )?;
    let mut local_ids: HashMap<i64, i64> = HashMap::new();
    let mut parents: Vec<(i64, i64)> = Vec::new();
    for entry in &backup.anime {
        sources.set_if_missing(entry.source);
        let mut counts = MediaCounts::default();
        match in_savepoint(tx, || restore_media_entry(tx, entry, &category_ids, now, &mut counts))? {
            Ok(local) => {
                summary.media += 1;
                summary.episodes_added += counts.episodes_added;
                summary.media_history += counts.history;
                summary.media_tracks += counts.tracks;
                if let Some(backup_id) = entry.id {
                    local_ids.insert(backup_id, local);
                }
                if let Some(parent) = entry.parent_id {
                    parents.push((local, parent));
                }
            }
            Err(message) => summary.errors.push(format!("{}: {message}", entry.title)),
        }
    }
    // Seasons point at their parent by the writing app's ids; map them to ours.
    for (local, parent) in parents {
        let Some(&parent_id) = local_ids.get(&parent) else {
            continue;
        };
        if parent_id != local {
            tx.execute("UPDATE media SET parent_id = ?1 WHERE _id = ?2", [parent_id, local])?;
        }
    }
    if let Some(extras) = &backup.extras {
        for addon in extras.stremio_addons.iter().filter(|a| !a.transport_url.is_empty()) {
            summary.stremio_addons_added += tx.execute(
                "INSERT OR IGNORE INTO stremio_addon (transport_url, manifest_json, position, enabled, added_at) \
                 VALUES (?1, ?2, ?3, ?4, ?5)",
                params![
                    addon.transport_url,
                    addon.manifest_json,
                    addon.position,
                    addon.enabled,
                    addon.added_at
                ],
            )? as u32;
        }
        for repo in extras.media_source_repos.iter().filter(|r| !r.url.is_empty()) {
            let kind = if repo.kind.is_empty() {
                "shiori"
            } else {
                repo.kind.as_str()
            };
            summary.media_repos_added += tx.execute(
                "INSERT OR IGNORE INTO media_source_repo (url, name, kind, signing_key) VALUES (?1, ?2, ?3, ?4)",
                params![repo.url, repo.name, kind, repo.signing_key],
            )? as u32;
        }
    }
    summary.media_sources = sources.into_vec();
    Ok(())
}

#[derive(Default)]
struct MediaCounts {
    episodes_added: u32,
    history: u32,
    tracks: u32,
}

struct StoredMedia {
    id: i64,
    title: String,
    thumbnail_url: Option<String>,
    background_url: Option<String>,
    year: Option<i64>,
    favorite: bool,
    initialized: bool,
    date_added: i64,
    season_number: f64,
}

fn restore_media_entry(
    tx: &Transaction,
    entry: &BackupAnime,
    category_ids: &HashMap<i64, i64>,
    now: i64,
    counts: &mut MediaCounts,
) -> Result<i64, Error> {
    let stored = tx
        .prepare_cached(
            "SELECT _id, title, thumbnail_url, background_url, year, favorite, initialized, date_added, \
             season_number FROM media WHERE source_id = ?1 AND url = ?2",
        )?
        .query_row(params![entry.source, entry.url], |r| {
            Ok(StoredMedia {
                id: r.get(0)?,
                title: r.get(1)?,
                thumbnail_url: r.get(2)?,
                background_url: r.get(3)?,
                year: r.get(4)?,
                favorite: r.get(5)?,
                initialized: r.get(6)?,
                date_added: r.get(7)?,
                season_number: r.get(8)?,
            })
        })
        .optional()?;
    let favorite = stored.as_ref().is_some_and(|s| s.favorite) || entry.favorite;
    let date_added = if entry.date_added > 0 {
        entry.date_added
    } else {
        stored.as_ref().map_or(0, |s| s.date_added)
    };
    let season_number = if entry.season_number != -1.0 {
        entry.season_number
    } else {
        stored.as_ref().map_or(-1.0, |s| s.season_number)
    };
    let genre = (!entry.genre.is_empty()).then(|| entry.genre.join(", "));

    let media_id = match &stored {
        None => {
            // Unknown kinds become "other", as `MediaKind(rawValue:) ?? .other`.
            let kind = if (0..=3).contains(&entry.kind) { entry.kind } else { 3 };
            tx.prepare_cached(
                "INSERT INTO media (kind, source_id, url, title, description, genre, status, thumbnail_url, \
                 background_url, year, favorite, date_added, episode_flags, viewer_flags, update_strategy, \
                 initialized, last_update, parent_id, season_number, fetch_type, notes) \
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, 0, NULL, ?17, ?18, '')",
            )?
            .execute(params![
                kind,
                entry.source,
                entry.url,
                entry.title,
                entry.description,
                genre,
                entry.status,
                entry.thumbnail_url,
                entry.background_url,
                entry.year,
                favorite,
                date_added,
                entry.episode_flags,
                entry.viewer_flags,
                entry.update_strategy,
                entry.description.is_some(),
                season_number,
                entry.fetch_type,
            ])?;
            tx.last_insert_rowid()
        }
        Some(s) => {
            if !s.initialized {
                let title = if entry.title.is_empty() { &s.title } else { &entry.title };
                tx.prepare_cached(
                    "UPDATE media SET title = ?2, description = ?3, genre = ?4, status = ?5, thumbnail_url = ?6, \
                     background_url = ?7, year = ?8, initialized = ?9 WHERE _id = ?1",
                )?
                .execute(params![
                    s.id,
                    title,
                    entry.description,
                    genre,
                    entry.status,
                    entry.thumbnail_url.as_ref().or(s.thumbnail_url.as_ref()),
                    entry.background_url.as_ref().or(s.background_url.as_ref()),
                    entry.year.or(s.year),
                    entry.description.is_some(),
                ])?;
            }
            tx.prepare_cached(
                "UPDATE media SET favorite = ?2, date_added = ?3, episode_flags = ?4, viewer_flags = ?5, \
                 update_strategy = ?6, fetch_type = ?7, season_number = ?8 WHERE _id = ?1",
            )?
            .execute(params![
                s.id,
                favorite,
                date_added,
                entry.episode_flags,
                entry.viewer_flags,
                entry.update_strategy,
                entry.fetch_type,
                season_number,
            ])?;
            s.id
        }
    };

    // External ids: the last value per provider wins, replacing what is stored.
    let mut external: Vec<(&str, &str)> = Vec::new();
    for x in &entry.external_ids {
        match external.iter_mut().find(|(p, _)| *p == x.provider) {
            Some(slot) => slot.1 = &x.value,
            None => external.push((&x.provider, &x.value)),
        }
    }
    for (provider, value) in external {
        tx.prepare_cached("INSERT OR REPLACE INTO media_external_id (media_id, provider, value) VALUES (?1, ?2, ?3)")?
            .execute(params![media_id, provider, value])?;
    }

    let episode_ids = restore_episodes(tx, entry, media_id, now, counts)?;

    for order in &entry.categories {
        let Some(&category_id) = category_ids.get(order) else {
            continue;
        };
        tx.prepare_cached("INSERT OR IGNORE INTO media_categories (media_id, category_id) VALUES (?1, ?2)")?
            .execute([media_id, category_id])?;
    }

    counts.history += restore_history(
        tx,
        &entry.history,
        &episode_ids,
        "INSERT INTO media_history (episode_id, last_seen, watch_duration_ms) VALUES (?1, ?2, ?3) \
         ON CONFLICT(episode_id) DO UPDATE SET last_seen = MAX(last_seen, excluded.last_seen), \
         watch_duration_ms = MAX(watch_duration_ms, excluded.watch_duration_ms)",
    )?;

    for t in &entry.tracking {
        tx.prepare_cached(
            "INSERT INTO media_track (media_id, tracker_id, remote_id, library_id, title, last_episode_seen, \
             total_episodes, status, score, remote_url, start_date, finish_date, private) \
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13)",
        )?
        .execute(params![
            media_id,
            t.sync_id,
            t.media_id,
            (t.library_id != 0).then_some(t.library_id),
            t.title,
            f64::from(t.last_chapter_read),
            t.total_chapters,
            t.status,
            f64::from(t.score),
            t.tracking_url,
            t.started_date,
            t.finished_date,
            t.is_private,
        ])?;
        counts.tracks += 1;
    }
    Ok(media_id)
}

struct StoredEpisode {
    id: i64,
    seen: bool,
    bookmark: bool,
    filler: bool,
    position_ms: i64,
    duration_ms: i64,
}

/// Merges episodes; returns episode url → local id.
fn restore_episodes(
    tx: &Transaction,
    entry: &BackupAnime,
    media_id: i64,
    now: i64,
    counts: &mut MediaCounts,
) -> Result<HashMap<String, i64>, Error> {
    let mut by_url: HashMap<String, StoredEpisode> = HashMap::new();
    {
        let mut stmt = tx.prepare_cached(
            "SELECT _id, url, seen, bookmark, filler, position_ms, duration_ms FROM media_episode \
             WHERE media_id = ?1 ORDER BY _id",
        )?;
        let mut rows = stmt.query([media_id])?;
        while let Some(r) = rows.next()? {
            let url: String = r.get(1)?;
            by_url.entry(url).or_insert(StoredEpisode {
                id: r.get(0)?,
                seen: r.get(2)?,
                bookmark: r.get(3)?,
                filler: r.get(4)?,
                position_ms: r.get(5)?,
                duration_ms: r.get(6)?,
            });
        }
    }
    for backup in &entry.episodes {
        if let Some(e) = by_url.get_mut(&backup.url) {
            e.seen = e.seen || backup.seen;
            e.bookmark = e.bookmark || backup.bookmark;
            e.filler = e.filler || backup.fillermark;
            if !e.seen && backup.last_second_seen > e.position_ms {
                e.position_ms = backup.last_second_seen;
            }
            e.duration_ms = e.duration_ms.max(backup.total_seconds);
            tx.prepare_cached(
                "UPDATE media_episode SET seen = ?2, bookmark = ?3, filler = ?4, position_ms = ?5, duration_ms = ?6 \
                 WHERE _id = ?1",
            )?
            .execute(params![
                e.id,
                e.seen,
                e.bookmark,
                e.filler,
                e.position_ms,
                e.duration_ms
            ])?;
        } else {
            let date_fetch = if backup.date_fetch > 0 { backup.date_fetch } else { now };
            tx.prepare_cached(
                "INSERT INTO media_episode (media_id, url, name, scanlator, episode_number, season_number, \
                 source_order, date_upload, date_fetch, seen, bookmark, filler, position_ms, duration_ms, summary, \
                 preview_url) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16)",
            )?
            .execute(params![
                media_id,
                backup.url,
                backup.name,
                backup.scanlator,
                f64::from(backup.episode_number),
                backup.season_number,
                backup.source_order,
                backup.date_upload,
                date_fetch,
                backup.seen,
                backup.bookmark,
                backup.fillermark,
                backup.last_second_seen,
                backup.total_seconds,
                backup.summary,
                backup.preview_url,
            ])?;
            by_url.insert(
                backup.url.clone(),
                StoredEpisode {
                    id: tx.last_insert_rowid(),
                    seen: backup.seen,
                    bookmark: backup.bookmark,
                    filler: backup.fillermark,
                    position_ms: backup.last_second_seen,
                    duration_ms: backup.total_seconds,
                },
            );
            counts.episodes_added += 1;
        }
    }
    Ok(by_url.into_iter().map(|(url, e)| (url, e.id)).collect())
}

impl From<&crate::model::BackupSetting> for RestoredSetting {
    fn from(setting: &crate::model::BackupSetting) -> Self {
        let mut out = RestoredSetting {
            key: setting.key.clone(),
            ..Default::default()
        };
        match &setting.value {
            SettingValue::Bool(v) => {
                out.value_type = "bool".into();
                out.bool_value = Some(*v);
            }
            SettingValue::Int(v) => {
                out.value_type = "sint64".into();
                out.int_value = Some(*v);
            }
            SettingValue::Double(v) => {
                out.value_type = "double".into();
                out.double_value = Some(*v);
            }
            SettingValue::String(v) => {
                out.value_type = "string".into();
                out.string_value = Some(v.clone());
            }
            SettingValue::Strings(v) => {
                out.value_type = "strings".into();
                out.strings_value = Some(v.clone());
            }
        }
        out
    }
}
