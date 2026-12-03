//! The manga side of sync against the database: this device's snapshot (`SyncLocalState.swift`) and writing a
//! merge result back (`SyncApply.swift`), in one transaction with the change-tracking triggers suppressed.

use std::collections::{BTreeSet, HashMap};

use serde::Serialize;
use yorin_db::rusqlite::{params, Connection, OptionalExtension, Row};

use crate::merge::{self, SyncMergeResult};
use crate::model::{
    Millis, Stamped, SyncCategory, SyncChapter, SyncChapterInfo, SyncCustomInfo, SyncLibraryState, SyncManga,
    SyncMangaKey, SyncPositionDevice, SyncSnapshot, SyncTrack, SyncTrackLink,
};
use crate::stamps::{self, PositionEntry, Stamps};
use crate::SyncError;

const CHANGES: &str = "sync_changes";
const POSITIONS: &str = "sync_position_devices";
/// The `sync_changes` field for a manga's hidden scanlators (`SyncSchema.scanlatorsField`).
const SCANLATORS_FIELD: &str = "scanlators";

/// What applying other devices' changes did here (`SyncApplyReport`).
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct SyncApplyReport {
    /// Manga in another device's library that were not on this one.
    pub manga_added: u32,
    /// Library membership, categories, reader settings and edited details.
    pub manga_changed: u32,
    pub chapters_changed: u32,
    pub categories_changed: u32,
    pub tracks_changed: u32,
}

impl SyncApplyReport {
    pub fn total(&self) -> u32 {
        self.manga_added + self.manga_changed + self.chapters_changed + self.categories_changed + self.tracks_changed
    }
}

/// This device's manga state, as it would be published (`AppDatabase.syncSnapshot`). `device` labels the
/// reading positions set here.
pub fn manga_snapshot(conn: &Connection, device: Option<&SyncPositionDevice>) -> Result<SyncSnapshot, SyncError> {
    Ok(LocalState::read(conn, device)?.snapshot)
}

/// Merges other devices' snapshots into the database in one transaction and returns the merged state to publish
/// (`AppDatabase.applySync`). Applying the same snapshots again changes nothing.
pub fn apply_manga(
    conn: &mut Connection,
    remotes: &[&SyncSnapshot],
    device: Option<&SyncPositionDevice>,
) -> Result<(SyncApplyReport, SyncSnapshot), SyncError> {
    let tx = conn.transaction()?;
    let local = LocalState::read(&tx, device)?;
    let mut all = vec![&local.snapshot];
    all.extend_from_slice(remotes);
    let merged = merge::merge(&all);
    stamps::set_suppressed(&tx, true)?;
    let mut applier = Applier {
        db: &tx,
        local,
        report: SyncApplyReport::default(),
    };
    applier.apply(&merged)?;
    let report = applier.report;
    stamps::set_suppressed(&tx, false)?;
    let snapshot = LocalState::read(&tx, device)?.snapshot;
    tx.commit()?;
    Ok((report, snapshot))
}

/// `ScanlatorFilter.encode`: `[a][b]` as in J2K, sorted; nil when empty.
pub(crate) fn encode_scanlators(names: &[String]) -> Option<String> {
    let set: BTreeSet<&String> = names.iter().filter(|n| !n.is_empty()).collect();
    if set.is_empty() {
        return None;
    }
    Some(set.into_iter().map(|n| format!("[{n}]")).collect())
}

/// `ScanlatorFilter.decode`: the set a stored value holds; a value without brackets is one scanlator.
pub(crate) fn decode_scanlators(stored: Option<&str>) -> BTreeSet<String> {
    let Some(stored) = stored.filter(|s| !s.is_empty()) else {
        return BTreeSet::new();
    };
    if !(stored.starts_with('[') && stored.ends_with(']') && stored.chars().count() >= 2) {
        return BTreeSet::from([stored.to_owned()]);
    }
    let inner = &stored[1..stored.len() - 1];
    inner.split("][").filter(|s| !s.is_empty()).map(str::to_owned).collect()
}

/// A `manga_custom_info` row (`MangaCustomInfo`).
#[derive(Debug, Clone)]
struct CustomInfoRow {
    edits: SyncCustomInfo,
    source_title: String,
    source_author: Option<String>,
    source_artist: Option<String>,
    source_description: Option<String>,
    source_genre: Option<String>,
    source_status: i64,
}

fn read_custom_info(conn: &Connection, manga_id: Option<i64>) -> Result<HashMap<i64, CustomInfoRow>, SyncError> {
    let sql = "SELECT manga_id, title, author, artist, description, genre, status, source_title, source_author, \
               source_artist, source_description, source_genre, source_status FROM manga_custom_info";
    let mut stmt = conn.prepare(&match manga_id {
        Some(_) => format!("{sql} WHERE manga_id = ?1"),
        None => sql.to_owned(),
    })?;
    let map = |r: &Row| -> yorin_db::rusqlite::Result<(i64, CustomInfoRow)> {
        Ok((
            r.get(0)?,
            CustomInfoRow {
                edits: SyncCustomInfo {
                    title: r.get(1)?,
                    author: r.get(2)?,
                    artist: r.get(3)?,
                    description: r.get(4)?,
                    genre: r.get(5)?,
                    status: r.get(6)?,
                },
                source_title: r.get(7)?,
                source_author: r.get(8)?,
                source_artist: r.get(9)?,
                source_description: r.get(10)?,
                source_genre: r.get(11)?,
                source_status: r.get(12)?,
            },
        ))
    };
    let rows = match manga_id {
        Some(id) => stmt
            .query_map([id], map)?
            .collect::<yorin_db::rusqlite::Result<Vec<_>>>()?,
        None => stmt
            .query_map([], map)?
            .collect::<yorin_db::rusqlite::Result<Vec<_>>>()?,
    };
    // `uniquingKeysWith: first`.
    let mut result = HashMap::new();
    for (id, row) in rows {
        result.entry(id).or_insert(row);
    }
    Ok(result)
}

/// This device's side of a sync: its snapshot, and where each synced thing lives in the database
/// (`SyncLocalState`).
pub(crate) struct LocalState {
    pub(crate) snapshot: SyncSnapshot,
    manga_ids: HashMap<SyncMangaKey, i64>,
    category_ids: HashMap<String, i64>,
    stamps: Stamps,
    positions: HashMap<String, PositionEntry>,
}

impl LocalState {
    pub(crate) fn read(conn: &Connection, device: Option<&SyncPositionDevice>) -> Result<Self, SyncError> {
        let mut state = LocalState {
            snapshot: SyncSnapshot::default(),
            manga_ids: HashMap::new(),
            category_ids: HashMap::new(),
            stamps: Stamps::read(conn, CHANGES)?,
            positions: stamps::read_positions(conn, POSITIONS)?,
        };
        state.snapshot.categories = state.read_categories(conn)?;
        state.snapshot.manga = state.read_manga(conn, device)?;
        Ok(state)
    }

    fn read_categories(&mut self, conn: &Connection) -> Result<Vec<SyncCategory>, SyncError> {
        let mut categories = Vec::new();
        let mut stmt = conn.prepare(
            "SELECT _id, name, sort, flags, manga_order, sync_uuid FROM categories WHERE sync_uuid IS NOT NULL",
        )?;
        let rows = stmt.query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, i64>(2)?,
                r.get::<_, i64>(3)?,
                r.get::<_, String>(4)?,
                r.get::<_, String>(5)?,
            ))
        })?;
        let s = &self.stamps;
        for row in rows {
            let (row_id, name, order, flags, manga_order, id) = row?;
            categories.push(SyncCategory {
                name: Stamped::new(name, s.get("category", &id, "name")),
                order: Stamped::new(order, s.get("category", &id, "order")),
                flags: Stamped::new(flags, s.get("category", &id, "flags")),
                sort: Stamped::new(SyncCategory::synced_sort(&manga_order), s.get("category", &id, "sort")),
                deleted: Stamped::new(false, s.get("category", &id, "deleted")),
                id: id.clone(),
            });
            self.category_ids.insert(id, row_id);
        }
        for (id, fields) in self.stamps.entries.get("category").into_iter().flatten() {
            if self.category_ids.contains_key(id) {
                continue;
            }
            let Some(&deleted) = fields.get("deleted") else {
                continue;
            };
            let mut tombstone = SyncCategory::new(id, Stamped::unset(String::new()));
            tombstone.deleted = Stamped::new(true, deleted);
            categories.push(tombstone);
        }
        categories.sort_by(|a, b| a.id.cmp(&b.id));
        Ok(categories)
    }

    fn read_manga(
        &mut self,
        conn: &Connection,
        device: Option<&SyncPositionDevice>,
    ) -> Result<Vec<SyncManga>, SyncError> {
        let custom = read_custom_info(conn, None)?;
        let mut memberships: HashMap<i64, Vec<String>> = HashMap::new();
        {
            let mut stmt = conn.prepare(
                "SELECT mc.manga_id, c.sync_uuid FROM mangas_categories mc JOIN categories c ON c._id = mc.category_id \
                 WHERE c.sync_uuid IS NOT NULL",
            )?;
            let rows = stmt.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))?;
            for row in rows {
                let (manga, uuid) = row?;
                memberships.entry(manga).or_default().push(uuid);
            }
        }
        let tracks = read_tracks(conn)?;
        let chapters = self.read_chapters(conn, device)?;
        let tombstones = self.stamps.track_tombstones();

        let mut stmt = conn.prepare(
            "SELECT m._id, m.source, m.url, m.title, m.author, m.artist, m.genre, m.status, m.thumbnail_url, \
                m.favorite, m.date_added, m.viewer, m.chapter_flags, m.filtered_scanlators, s.name AS source_name \
             FROM mangas m LEFT JOIN sources s ON s._id = m.source \
             WHERE m.favorite = 1 \
                OR EXISTS (SELECT 1 FROM chapters c JOIN history h ON h.history_chapter_id = c._id \
                    WHERE c.manga_id = m._id) \
                OR (m.source || char(10) || m.url) IN (SELECT key FROM sync_changes WHERE entity = 'manga')",
        )?;
        let mut rows = stmt.query([])?;
        let s = &self.stamps;
        let mut manga = Vec::new();
        while let Some(row) = rows.next()? {
            let id: i64 = row.get("_id")?;
            let key = SyncMangaKey {
                source: row.get("source")?,
                url: row.get("url")?,
            };
            let stored = key.stored();
            let info = custom.get(&id);
            let mut entry = SyncManga::new(key.clone());
            // The details are the source's: edits travel separately, as `custom_info`.
            if let Some(info) = info {
                entry.title = info.source_title.clone();
                entry.author = info.source_author.clone();
                entry.artist = info.source_artist.clone();
                entry.genre = info.source_genre.clone();
                entry.status = info.source_status;
            } else {
                entry.title = row.get("title")?;
                entry.author = row.get("author")?;
                entry.artist = row.get("artist")?;
                entry.genre = row.get("genre")?;
                entry.status = row.get("status")?;
            }
            entry.thumbnail_url = row.get("thumbnail_url")?;
            entry.source_name = row.get("source_name")?;
            entry.library = Stamped::new(
                SyncLibraryState {
                    favorite: row.get("favorite")?,
                    date_added: row.get::<_, Option<i64>>("date_added")?.unwrap_or(0),
                },
                s.get("manga", &stored, "favorite"),
            );
            entry.viewer_flags = Stamped::new(row.get("viewer")?, s.get("manga", &stored, "viewer"));
            entry.chapter_flags = Stamped::new(row.get("chapter_flags")?, s.get("manga", &stored, "chapterFlags"));
            let filtered: Option<String> = row.get("filtered_scanlators")?;
            entry.excluded_scanlators = Stamped::new(
                decode_scanlators(filtered.as_deref()).into_iter().collect(),
                s.get("manga", &stored, SCANLATORS_FIELD),
            );
            let mut ids = memberships.get(&id).cloned().unwrap_or_default();
            ids.sort();
            entry.categories = Stamped::new(ids, s.get("manga", &stored, "categories"));
            entry.custom_info = Stamped::new(info.map(|i| i.edits.clone()), s.get("manga", &stored, "custom"));
            entry.tracks = self.tracks(
                tracks.get(&id).map(Vec::as_slice).unwrap_or_default(),
                tombstones.get(&stored),
                &stored,
            );
            entry.chapters = chapters.get(&id).cloned().unwrap_or_default();
            self.manga_ids.insert(key, id);
            manga.push(entry);
        }
        manga.sort_by(|a, b| a.key.cmp(&b.key));
        Ok(manga)
    }

    /// Tracker entries, and the ones removed here (by tracker) as tombstones.
    fn tracks(&self, records: &[TrackRow], removed: Option<&HashMap<i64, Millis>>, key: &str) -> Vec<SyncTrack> {
        let s = &self.stamps;
        let mut tracks: Vec<SyncTrack> = records
            .iter()
            .map(|r| {
                let stored = format!("{key}\n{}", r.sync_id);
                SyncTrack {
                    sync_id: r.sync_id,
                    link: Stamped::new(r.link.clone(), s.get("track", &stored, "link")),
                    status: Stamped::new(r.status, s.get("track", &stored, "status")),
                    score: Stamped::new(r.score, s.get("track", &stored, "score")),
                    progress: Stamped::new(r.progress, s.get("track", &stored, "progress")),
                    deleted: Stamped::new(false, s.get("track", &stored, "deleted")),
                }
            })
            .collect();
        for (&sync_id, &deleted) in removed.into_iter().flatten() {
            if tracks.iter().any(|t| t.sync_id == sync_id) {
                continue;
            }
            tracks.push(SyncTrack {
                sync_id,
                link: Stamped::unset(SyncTrackLink::empty()),
                status: Stamped::unset(0),
                score: Stamped::unset(0.0),
                progress: Stamped::unset(0.0),
                deleted: Stamped::new(true, deleted),
            });
        }
        tracks.sort_by_key(|t| t.sync_id);
        tracks
    }

    /// Chapters with any state worth syncing: read, bookmarked, started, in history, or changed.
    fn read_chapters(
        &self,
        conn: &Connection,
        device: Option<&SyncPositionDevice>,
    ) -> Result<HashMap<i64, Vec<SyncChapter>>, SyncError> {
        let mut stmt = conn.prepare(
            "SELECT c.manga_id, c.url, c.name, c.chapter_number, c.scanlator, c.date_upload, c.source_order, \
                c.date_fetch, m.date_added, c.read, c.bookmark, c.last_page_read, m.source, m.url AS manga_url, \
                h.history_last_read, h.history_time_read \
             FROM chapters c \
             JOIN mangas m ON m._id = c.manga_id \
             LEFT JOIN history h ON h.history_chapter_id = c._id \
             WHERE c.read = 1 OR c.bookmark = 1 OR c.last_page_read > 0 OR h.history_id IS NOT NULL \
                OR EXISTS (SELECT 1 FROM sync_changes s WHERE s.entity = 'chapter' \
                    AND s.key = m.source || char(10) || m.url || char(10) || c.url)",
        )?;
        let mut rows = stmt.query([])?;
        let s = &self.stamps;
        let mut result: HashMap<i64, Vec<SyncChapter>> = HashMap::new();
        while let Some(row) = rows.next()? {
            let url: String = row.get("url")?;
            let source: i64 = row.get("source")?;
            let manga_url: String = row.get("manga_url")?;
            let key = format!("{source}\n{manga_url}\n{url}");
            let fetched: i64 = row.get("date_fetch")?;
            let added = row.get::<_, Option<i64>>("date_added")?.unwrap_or(0);
            let mut chapter = SyncChapter::new(&url);
            chapter.info = Some(SyncChapterInfo {
                name: row.get("name")?,
                number: row.get("chapter_number")?,
                scanlator: row.get("scanlator")?,
                date_upload: row.get("date_upload")?,
                source_order: row.get("source_order")?,
                // Only a chapter that arrived as an update (after the manga was added) carries its fetch time.
                date_fetch: (fetched > added).then_some(fetched),
            });
            chapter.read = Stamped::new(row.get("read")?, s.get("chapter", &key, "read"));
            chapter.bookmark = Stamped::new(row.get("bookmark")?, s.get("chapter", &key, "bookmark"));
            chapter.last_page_read = Stamped::new(row.get("last_page_read")?, s.get("chapter", &key, "lastPage"));
            chapter.last_page_device =
                stamps::position_device(self.positions.get(&key), chapter.last_page_read.updated_at, device);
            chapter.last_read = row.get::<_, Option<i64>>("history_last_read")?.unwrap_or(0);
            chapter.time_read = row.get::<_, Option<i64>>("history_time_read")?.unwrap_or(0);
            chapter.history_cleared = s.get("chapter", &key, "historyCleared");
            result.entry(row.get("manga_id")?).or_default().push(chapter);
        }
        for chapters in result.values_mut() {
            chapters.sort_by(|a, b| a.url.cmp(&b.url));
        }
        Ok(result)
    }
}

/// A `manga_sync` row as sync sees it (`TrackRecord`).
struct TrackRow {
    sync_id: i64,
    link: SyncTrackLink,
    status: i64,
    score: f64,
    progress: f64,
}

fn read_tracks(conn: &Connection) -> Result<HashMap<i64, Vec<TrackRow>>, SyncError> {
    let mut stmt = conn.prepare(
        "SELECT manga_id, sync_id, remote_id, library_id, title, remote_url, total_chapters, private, status, \
            score, last_chapter_read FROM manga_sync",
    )?;
    let rows = stmt.query_map([], |r| {
        Ok((
            r.get::<_, i64>(0)?,
            TrackRow {
                sync_id: r.get(1)?,
                link: SyncTrackLink {
                    media_id: r.get(2)?,
                    library_id: r.get(3)?,
                    title: r.get(4)?,
                    url: r.get(5)?,
                    total_chapters: r.get(6)?,
                    is_private: r.get(7)?,
                },
                status: r.get(8)?,
                score: r.get(9)?,
                progress: r.get(10)?,
            },
        ))
    })?;
    let mut result: HashMap<i64, Vec<TrackRow>> = HashMap::new();
    for row in rows {
        let (manga, track) = row?;
        result.entry(manga).or_default().push(track);
    }
    Ok(result)
}

/// Writes a merge result into the database where it differs, with the merged times as the change times
/// (`SyncApplier`).
struct Applier<'a> {
    db: &'a Connection,
    local: LocalState,
    report: SyncApplyReport,
}

impl Applier<'_> {
    fn apply(&mut self, result: &SyncMergeResult) -> Result<(), SyncError> {
        self.apply_aliases(&result.category_aliases)?;
        for category in &result.snapshot.categories {
            self.apply_category(category)?;
        }
        let local_manga: HashMap<SyncMangaKey, SyncManga> = self
            .local
            .snapshot
            .manga
            .iter()
            .map(|m| (m.key.clone(), m.clone()))
            .collect();
        for manga in &result.snapshot.manga {
            self.apply_manga(manga, local_manga.get(&manga.key))?;
        }
        Ok(())
    }

    fn stamp(&self, time: Millis, entity: &str, key: &str, field: &str) -> Result<(), SyncError> {
        Ok(stamps::stamp(
            self.db,
            CHANGES,
            &self.local.stamps,
            time,
            entity,
            key,
            field,
        )?)
    }

    // MARK: Categories

    /// A category another device made under the same name takes over this one's id.
    fn apply_aliases(&mut self, aliases: &std::collections::BTreeMap<String, String>) -> Result<(), SyncError> {
        for (alias, canonical) in aliases {
            let Some(&id) = self.local.category_ids.get(alias) else {
                continue;
            };
            if self.local.category_ids.contains_key(canonical) {
                continue;
            }
            self.db.execute(
                "UPDATE categories SET sync_uuid = ? WHERE _id = ?",
                params![canonical, id],
            )?;
            self.db.execute(
                "DELETE FROM sync_changes WHERE entity = 'category' AND key = ?",
                [canonical],
            )?;
            self.db.execute(
                "UPDATE sync_changes SET key = ? WHERE entity = 'category' AND key = ?",
                params![canonical, alias],
            )?;
            self.local.category_ids.insert(canonical.clone(), id);
            self.local.category_ids.remove(alias);
        }
        Ok(())
    }

    fn apply_category(&mut self, category: &SyncCategory) -> Result<(), SyncError> {
        let id = &category.id;
        if category.deleted.value {
            if let Some(row_id) = self.local.category_ids.remove(id) {
                self.db.execute("DELETE FROM categories WHERE _id = ?", [row_id])?;
                self.report.categories_changed += 1;
            }
            return self.stamp(category.deleted.updated_at, "category", id, "deleted");
        }
        if let Some(&row_id) = self.local.category_ids.get(id) {
            let row: Option<(String, i64, i64, String)> = self
                .db
                .query_row(
                    "SELECT name, sort, flags, manga_order FROM categories WHERE _id = ?",
                    [row_id],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
                )
                .optional()?;
            let manga_order = row.as_ref().map(|r| r.3.clone()).unwrap_or_default();
            // A manual order stays unless another device picked a sort since.
            let sort_changed = SyncCategory::synced_sort(&manga_order) != category.sort.value;
            let differs = row.as_ref().is_none_or(|(name, order, flags, _)| {
                *name != category.name.value || *order != category.order.value || *flags != category.flags.value
            });
            if differs || sort_changed {
                self.db.execute(
                    "UPDATE categories SET name = ?, sort = ?, flags = ?, manga_order = ? WHERE _id = ?",
                    params![
                        category.name.value,
                        category.order.value,
                        category.flags.value,
                        if sort_changed {
                            &category.sort.value
                        } else {
                            &manga_order
                        },
                        row_id
                    ],
                )?;
                self.report.categories_changed += 1;
            }
        } else {
            self.db.execute(
                "INSERT INTO categories (name, sort, flags, manga_order, sync_uuid) VALUES (?, ?, ?, ?, ?)",
                params![
                    category.name.value,
                    category.order.value,
                    category.flags.value,
                    category.sort.value,
                    id
                ],
            )?;
            self.local.category_ids.insert(id.clone(), self.db.last_insert_rowid());
            self.report.categories_changed += 1;
        }
        self.stamp(category.name.updated_at, "category", id, "name")?;
        self.stamp(category.order.updated_at, "category", id, "order")?;
        self.stamp(category.flags.updated_at, "category", id, "flags")?;
        self.stamp(category.sort.updated_at, "category", id, "sort")?;
        self.stamp(category.deleted.updated_at, "category", id, "deleted")
    }

    // MARK: Manga

    fn apply_manga(&mut self, manga: &SyncManga, entry: Option<&SyncManga>) -> Result<(), SyncError> {
        let key = manga.key.stored();
        let Some((manga_id, everything)) = self.local_id(manga)? else {
            return Ok(());
        };
        if !everything {
            return self.apply_chapters(&manga.chapters, manga_id, &key);
        }
        let mut changed = false;
        let library = &manga.library.value;
        if entry.map(|e| &e.library.value) != Some(library)
            || entry.map(|e| e.viewer_flags.value) != Some(manga.viewer_flags.value)
            || entry.map(|e| e.chapter_flags.value) != Some(manga.chapter_flags.value)
        {
            self.db.execute(
                "UPDATE mangas SET favorite = ?, date_added = ?, viewer = ?, chapter_flags = ? WHERE _id = ?",
                params![
                    library.favorite,
                    library.date_added,
                    manga.viewer_flags.value,
                    manga.chapter_flags.value,
                    manga_id
                ],
            )?;
            changed = entry.is_some();
        }
        self.stamp(manga.library.updated_at, "manga", &key, "favorite")?;
        self.stamp(manga.viewer_flags.updated_at, "manga", &key, "viewer")?;
        self.stamp(manga.chapter_flags.updated_at, "manga", &key, "chapterFlags")?;

        // The hidden scanlators (last change wins, as merged).
        if entry.map(|e| &e.excluded_scanlators.value) != Some(&manga.excluded_scanlators.value) {
            self.db.execute(
                "UPDATE mangas SET filtered_scanlators = ? WHERE _id = ?",
                params![encode_scanlators(&manga.excluded_scanlators.value), manga_id],
            )?;
            if entry.is_some() {
                changed = true;
            }
        }
        self.stamp(manga.excluded_scanlators.updated_at, "manga", &key, SCANLATORS_FIELD)?;

        if self.apply_categories(&manga.categories.value, manga_id)? && entry.is_some() {
            changed = true;
        }
        self.stamp(manga.categories.updated_at, "manga", &key, "categories")?;

        if entry.and_then(|e| e.custom_info.value.as_ref()) != manga.custom_info.value.as_ref() {
            self.apply_custom_info(manga.custom_info.value.as_ref(), manga_id)?;
            changed = entry.is_some();
        }
        self.stamp(manga.custom_info.updated_at, "manga", &key, "custom")?;
        if changed {
            self.report.manga_changed += 1;
        }

        for track in &manga.tracks {
            let local = entry.and_then(|e| e.tracks.iter().find(|t| t.sync_id == track.sync_id));
            self.apply_track(track, manga_id, &key, local)?;
        }
        self.apply_chapters(&manga.chapters, manga_id, &key)
    }

    /// The manga's row here, and whether to take everything about it or only reading state. A manga missing
    /// here is created only if another device has it in its library.
    fn local_id(&mut self, manga: &SyncManga) -> Result<Option<(i64, bool)>, SyncError> {
        if let Some(&id) = self.local.manga_ids.get(&manga.key) {
            return Ok(Some((id, true)));
        }
        let existing: Option<i64> = self
            .db
            .query_row(
                "SELECT _id FROM mangas WHERE source = ? AND url = ?",
                params![manga.key.source, manga.key.url],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(id) = existing {
            // Here but not published (not in the library, never read): only reading state is taken, unless
            // another device has it in its library.
            return Ok(Some((id, manga.library.value.favorite)));
        }
        if !manga.library.value.favorite {
            return Ok(None);
        }
        let id = self.insert_stub(manga)?;
        self.report.manga_added += 1;
        Ok(Some((id, true)))
    }

    /// A manga from another device's library: enough to show it, `initialized = 0` so the source fills in the
    /// details and chapters when it is opened (`insertStub`).
    fn insert_stub(&self, manga: &SyncManga) -> Result<i64, SyncError> {
        let title = if manga.title.is_empty() {
            &manga.key.url
        } else {
            &manga.title
        };
        // `MangaStatus(rawValue:) ?? .unknown`.
        let status = if (0..=6).contains(&manga.status) {
            manga.status
        } else {
            0
        };
        self.db.execute(
            "INSERT INTO mangas (source, url, artist, author, description, genre, title, status, thumbnail_url, \
             favorite, last_update, initialized, viewer, hideTitle, chapter_flags, date_added, filtered_scanlators, \
             update_strategy, memo) VALUES (?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, 0, 0, ?, 0, ?, ?, ?, 0, '{}')",
            params![
                manga.key.source,
                manga.key.url,
                manga.artist,
                manga.author,
                manga.genre,
                title,
                status,
                manga.thumbnail_url,
                manga.library.value.favorite,
                manga.viewer_flags.value,
                manga.chapter_flags.value,
                manga.library.value.date_added,
                encode_scanlators(&manga.excluded_scanlators.value),
            ],
        )?;
        let id = self.db.last_insert_rowid();
        if let Some(name) = manga.source_name.as_deref().filter(|n| !n.is_empty()) {
            self.db.execute(
                "INSERT OR IGNORE INTO sources (_id, name, lang) VALUES (?, ?, '')",
                params![manga.key.source, name],
            )?;
        }
        Ok(id)
    }

    /// Returns whether the manga's categories changed.
    fn apply_categories(&self, ids: &[String], manga_id: i64) -> Result<bool, SyncError> {
        let wanted: BTreeSet<i64> = ids
            .iter()
            .filter_map(|id| self.local.category_ids.get(id).copied())
            .collect();
        let current: BTreeSet<i64> = self
            .db
            .prepare("SELECT category_id FROM mangas_categories WHERE manga_id = ?")?
            .query_map([manga_id], |r| r.get(0))?
            .collect::<yorin_db::rusqlite::Result<_>>()?;
        if wanted == current {
            return Ok(false);
        }
        self.db
            .execute("DELETE FROM mangas_categories WHERE manga_id = ?", [manga_id])?;
        for category in wanted {
            self.db.execute(
                "INSERT INTO mangas_categories (manga_id, category_id) VALUES (?, ?)",
                params![manga_id, category],
            )?;
        }
        Ok(true)
    }

    /// The edits over the source's values (`applyCustomInfo`, with `MangaCustomInfo.restoreSource/applyEdits`).
    fn apply_custom_info(&self, edits: Option<&SyncCustomInfo>, manga_id: i64) -> Result<(), SyncError> {
        type Details = (
            String,
            Option<String>,
            Option<String>,
            Option<String>,
            Option<String>,
            i64,
        );
        let Some(mut manga): Option<Details> = self
            .db
            .query_row(
                "SELECT title, author, artist, description, genre, status FROM mangas WHERE _id = ?",
                [manga_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?, r.get(5)?)),
            )
            .optional()?
        else {
            return Ok(());
        };
        let existing = read_custom_info(self.db, Some(manga_id))?.remove(&manga_id);
        if let Some(info) = &existing {
            manga = (
                info.source_title.clone(),
                info.source_author.clone(),
                info.source_artist.clone(),
                info.source_description.clone(),
                info.source_genre.clone(),
                info.source_status,
            );
        }
        if let Some(edits) = edits {
            // The source's values: what the existing row remembers, else the manga as it is now.
            let source = existing.clone().map_or_else(
                || manga.clone(),
                |i| {
                    (
                        i.source_title,
                        i.source_author,
                        i.source_artist,
                        i.source_description,
                        i.source_genre,
                        i.source_status,
                    )
                },
            );
            self.db.execute(
                "INSERT INTO manga_custom_info (manga_id, title, author, artist, description, genre, status, \
                 source_title, source_author, source_artist, source_description, source_genre, source_status) \
                 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(manga_id) DO UPDATE SET \
                 title = excluded.title, author = excluded.author, artist = excluded.artist, \
                 description = excluded.description, genre = excluded.genre, status = excluded.status, \
                 source_title = excluded.source_title, source_author = excluded.source_author, \
                 source_artist = excluded.source_artist, source_description = excluded.source_description, \
                 source_genre = excluded.source_genre, source_status = excluded.source_status",
                params![
                    manga_id,
                    edits.title,
                    edits.author,
                    edits.artist,
                    edits.description,
                    edits.genre,
                    edits.status,
                    source.0,
                    source.1,
                    source.2,
                    source.3,
                    source.4,
                    source.5
                ],
            )?;
            manga = (
                edits.title.clone().unwrap_or(source.0),
                edits.author.clone().or(source.1),
                edits.artist.clone().or(source.2),
                edits.description.clone().or(source.3),
                edits.genre.clone().or(source.4),
                edits.status.unwrap_or(source.5),
            );
        } else if existing.is_some() {
            self.db
                .execute("DELETE FROM manga_custom_info WHERE manga_id = ?", [manga_id])?;
        }
        self.db.execute(
            "UPDATE mangas SET title = ?, author = ?, artist = ?, description = ?, genre = ?, status = ? WHERE _id = ?",
            params![manga.0, manga.1, manga.2, manga.3, manga.4, manga.5, manga_id],
        )?;
        Ok(())
    }

    // MARK: Tracking

    fn apply_track(
        &mut self,
        track: &SyncTrack,
        manga_id: i64,
        key: &str,
        entry: Option<&SyncTrack>,
    ) -> Result<(), SyncError> {
        let track_key = format!("{key}\n{}", track.sync_id);
        if track.deleted.value {
            let removed = self.db.execute(
                "DELETE FROM manga_sync WHERE manga_id = ? AND sync_id = ?",
                params![manga_id, track.sync_id],
            )?;
            if removed > 0 {
                self.report.tracks_changed += 1;
            }
        } else if entry.is_none_or(|e| {
            e.deleted.value
                || e.link.value != track.link.value
                || e.status.value != track.status.value
                || e.score.value != track.score.value
                || e.progress.value != track.progress.value
        }) {
            let link = &track.link.value;
            let existing: Option<i64> = self
                .db
                .query_row(
                    "SELECT _id FROM manga_sync WHERE manga_id = ? AND sync_id = ?",
                    params![manga_id, track.sync_id],
                    |r| r.get(0),
                )
                .optional()?;
            match existing {
                Some(id) => self.db.execute(
                    "UPDATE manga_sync SET remote_id = ?, library_id = ?, title = ?, remote_url = ?, \
                     total_chapters = ?, private = ?, status = ?, score = ?, last_chapter_read = ? WHERE _id = ?",
                    params![
                        link.media_id,
                        link.library_id,
                        link.title,
                        link.url,
                        link.total_chapters,
                        link.is_private,
                        track.status.value,
                        track.score.value,
                        track.progress.value,
                        id
                    ],
                )?,
                None => self.db.execute(
                    "INSERT INTO manga_sync (manga_id, sync_id, remote_id, library_id, title, last_chapter_read, \
                     total_chapters, status, score, remote_url, start_date, finish_date, private) \
                     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 0, ?)",
                    params![
                        manga_id,
                        track.sync_id,
                        link.media_id,
                        link.library_id,
                        link.title,
                        track.progress.value,
                        link.total_chapters,
                        track.status.value,
                        track.score.value,
                        link.url,
                        link.is_private
                    ],
                )?,
            };
            self.report.tracks_changed += 1;
        }
        self.stamp(track.link.updated_at, "track", &track_key, "link")?;
        self.stamp(track.status.updated_at, "track", &track_key, "status")?;
        self.stamp(track.score.updated_at, "track", &track_key, "score")?;
        self.stamp(track.progress.updated_at, "track", &track_key, "progress")?;
        self.stamp(track.deleted.updated_at, "track", &track_key, "deleted")
    }

    // MARK: Chapters

    /// A chapter not here yet is created from its synced details (as a backup restore does), so its read state
    /// and history arrive now. Chapters without details (older files) wait for a source refresh.
    fn apply_chapters(&mut self, chapters: &[SyncChapter], manga_id: i64, key: &str) -> Result<(), SyncError> {
        if chapters.is_empty() {
            return Ok(());
        }
        let date_added: Millis = self
            .db
            .query_row("SELECT date_added FROM mangas WHERE _id = ?", [manga_id], |r| {
                r.get::<_, Option<i64>>(0)
            })
            .optional()?
            .flatten()
            .unwrap_or(0);
        self.create_missing_chapters(chapters, manga_id, date_added)?;
        struct ChapterRow {
            id: i64,
            read: bool,
            bookmark: bool,
            last_page: i64,
            date_fetch: i64,
            history_id: Option<i64>,
            last_read: i64,
            time_read: i64,
        }
        let mut by_url: HashMap<String, ChapterRow> = HashMap::new();
        {
            let mut stmt = self.db.prepare(
                "SELECT c._id, c.url, c.read, c.bookmark, c.last_page_read, c.date_fetch, h.history_id, \
                    h.history_last_read, h.history_time_read \
                 FROM chapters c LEFT JOIN history h ON h.history_chapter_id = c._id WHERE c.manga_id = ?",
            )?;
            let rows = stmt.query_map([manga_id], |r| {
                Ok((
                    r.get::<_, String>(1)?,
                    ChapterRow {
                        id: r.get(0)?,
                        read: r.get(2)?,
                        bookmark: r.get(3)?,
                        last_page: r.get(4)?,
                        date_fetch: r.get(5)?,
                        history_id: r.get(6)?,
                        last_read: r.get::<_, Option<i64>>(7)?.unwrap_or(0),
                        time_read: r.get::<_, Option<i64>>(8)?.unwrap_or(0),
                    },
                ))
            })?;
            for row in rows {
                let (url, row) = row?;
                by_url.entry(url).or_insert(row);
            }
        }
        for chapter in chapters {
            let Some(row) = by_url.get(&chapter.url) else { continue };
            let mut changed = false;
            if row.read != chapter.read.value
                || row.bookmark != chapter.bookmark.value
                || row.last_page != chapter.last_page_read.value
            {
                self.db.execute(
                    "UPDATE chapters SET read = ?, bookmark = ?, last_page_read = ? WHERE _id = ?",
                    params![
                        chapter.read.value,
                        chapter.bookmark.value,
                        chapter.last_page_read.value,
                        row.id
                    ],
                )?;
                changed = true;
            }
            if self.apply_history(chapter, row.history_id, row.last_read, row.time_read, row.id)? {
                changed = true;
            }
            // A chapter here only as "came with the manga" takes another device's update fetch time, so updates
            // history converges; a real fetch time here is kept. Not counted as a change.
            if let Some(remote) = chapter.info.as_ref().and_then(|i| i.date_fetch) {
                if remote > date_added && row.date_fetch <= date_added {
                    self.db.execute(
                        "UPDATE chapters SET date_fetch = ? WHERE _id = ?",
                        params![remote, row.id],
                    )?;
                }
            }
            if changed {
                self.report.chapters_changed += 1;
            }
            let chapter_key = format!("{key}\n{}", chapter.url);
            // Another device's newer position: remember which device, so this one can say so.
            if chapter.last_page_read.updated_at > self.local.stamps.get("chapter", &chapter_key, "lastPage") {
                stamps::record_position(
                    self.db,
                    POSITIONS,
                    chapter.last_page_device.as_ref(),
                    &chapter_key,
                    chapter.last_page_read.updated_at,
                )?;
            }
            self.stamp(chapter.read.updated_at, "chapter", &chapter_key, "read")?;
            self.stamp(chapter.bookmark.updated_at, "chapter", &chapter_key, "bookmark")?;
            self.stamp(chapter.last_page_read.updated_at, "chapter", &chapter_key, "lastPage")?;
            self.stamp(chapter.history_cleared, "chapter", &chapter_key, "historyCleared")?;
        }
        Ok(())
    }

    fn create_missing_chapters(
        &self,
        chapters: &[SyncChapter],
        manga_id: i64,
        date_added: Millis,
    ) -> Result<(), SyncError> {
        let existing: BTreeSet<String> = self
            .db
            .prepare("SELECT url FROM chapters WHERE manga_id = ?")?
            .query_map([manga_id], |r| r.get(0))?
            .collect::<yorin_db::rusqlite::Result<_>>()?;
        for chapter in chapters.iter().filter(|c| !existing.contains(&c.url)) {
            let Some(info) = &chapter.info else { continue };
            self.db.execute(
                "INSERT INTO chapters (manga_id, url, name, scanlator, read, bookmark, last_page_read, pages_left, \
                 chapter_number, source_order, date_fetch, date_upload, memo) \
                 VALUES (?, ?, ?, ?, 0, 0, 0, 0, ?, ?, ?, ?, '{}')",
                params![
                    manga_id,
                    chapter.url,
                    info.name,
                    info.scanlator,
                    // iOS goes through `SChapter.chapterNumber: Float`.
                    info.number as f32 as f64,
                    info.source_order,
                    // When another device fetched it as an update; else "when added", so it is not new in Updates.
                    info.date_fetch.unwrap_or(date_added),
                    info.date_upload
                ],
            )?;
        }
        Ok(())
    }

    /// Returns whether the chapter's history changed.
    fn apply_history(
        &self,
        chapter: &SyncChapter,
        history_id: Option<i64>,
        last_read: i64,
        time_read: i64,
        chapter_id: i64,
    ) -> Result<bool, SyncError> {
        if !chapter.has_history() {
            if history_id.is_none() {
                return Ok(false);
            }
            self.db
                .execute("DELETE FROM history WHERE history_chapter_id = ?", [chapter_id])?;
            return Ok(true);
        }
        if history_id.is_some() && last_read == chapter.last_read && time_read == chapter.time_read {
            return Ok(false);
        }
        self.db.execute(
            "INSERT INTO history (history_chapter_id, history_last_read, history_time_read) VALUES (?, ?, ?) \
             ON CONFLICT(history_chapter_id) DO UPDATE SET history_last_read = excluded.history_last_read, \
             history_time_read = excluded.history_time_read",
            params![chapter_id, chapter.last_read, chapter.time_read],
        )?;
        Ok(true)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scanlator_filter_matches_ios() {
        assert_eq!(
            encode_scanlators(&["b".into(), "a".into(), String::new()]),
            Some("[a][b]".into())
        );
        assert_eq!(encode_scanlators(&[]), None);
        assert_eq!(
            decode_scanlators(Some("[a][b]")),
            BTreeSet::from(["a".into(), "b".into()])
        );
        assert_eq!(decode_scanlators(Some("solo")), BTreeSet::from(["solo".into()]));
        assert!(decode_scanlators(None).is_empty());
    }
}
