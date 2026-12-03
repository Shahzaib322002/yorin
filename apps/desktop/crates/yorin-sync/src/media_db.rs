//! The media side of sync against the database: this device's media snapshot (`MediaSyncLocalState.swift`) and
//! writing a merge result back (`MediaSyncApply.swift`), with the triggers suppressed (`sync_flags` is shared).

use std::collections::{BTreeMap, BTreeSet, HashMap};

use serde::Serialize;
use yorin_db::rusqlite::{params, Connection, OptionalExtension};

use crate::media_model::{
    MediaSyncEntry, MediaSyncEpisode, MediaSyncEpisodeInfo, MediaSyncKey, MediaSyncSnapshot, MediaSyncTrack,
    MediaSyncTrackLink,
};
use crate::merge::{self, MediaSyncMergeResult};
use crate::model::{Millis, Stamped, SyncCategory, SyncLibraryState, SyncPositionDevice};
use crate::stamps::{self, PositionEntry, Stamps};
use crate::SyncError;

const CHANGES: &str = "media_sync_changes";
const POSITIONS: &str = "media_sync_position_devices";

/// What applying other devices' media changes did here (`MediaSyncApplyReport`).
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct MediaSyncApplyReport {
    /// Entries in another device's library that were not on this one.
    pub media_added: u32,
    /// Library membership, categories and flags.
    pub media_changed: u32,
    pub episodes_changed: u32,
    pub categories_changed: u32,
    pub tracks_changed: u32,
}

impl MediaSyncApplyReport {
    pub fn total(&self) -> u32 {
        self.media_added + self.media_changed + self.episodes_changed + self.categories_changed + self.tracks_changed
    }
}

/// This device's media state, as it would be published (`AppDatabase.mediaSyncSnapshot`).
pub fn media_snapshot(conn: &Connection, device: Option<&SyncPositionDevice>) -> Result<MediaSyncSnapshot, SyncError> {
    Ok(LocalState::read(conn, device)?.snapshot)
}

/// Merges other devices' media snapshots into the database in one transaction and returns the merged state to
/// publish (`AppDatabase.applyMediaSync`).
pub fn apply_media(
    conn: &mut Connection,
    remotes: &[&MediaSyncSnapshot],
    device: Option<&SyncPositionDevice>,
) -> Result<(MediaSyncApplyReport, MediaSyncSnapshot), SyncError> {
    let tx = conn.transaction()?;
    let local = LocalState::read(&tx, device)?;
    let mut all = vec![&local.snapshot];
    all.extend_from_slice(remotes);
    let merged = merge::merge_media(&all);
    stamps::set_suppressed(&tx, true)?;
    let mut applier = Applier {
        db: &tx,
        local,
        report: MediaSyncApplyReport::default(),
    };
    applier.apply(&merged)?;
    let report = applier.report;
    stamps::set_suppressed(&tx, false)?;
    let snapshot = LocalState::read(&tx, device)?.snapshot;
    tx.commit()?;
    Ok((report, snapshot))
}

struct LocalState {
    snapshot: MediaSyncSnapshot,
    media_ids: HashMap<MediaSyncKey, i64>,
    category_ids: HashMap<String, i64>,
    stamps: Stamps,
    positions: HashMap<String, PositionEntry>,
}

/// A `media_track` row as sync sees it (`MediaTrackRecord`).
struct TrackRow {
    tracker_id: i64,
    link: MediaSyncTrackLink,
    status: i64,
    score: f64,
    progress: f64,
    dates: Vec<i64>,
}

impl LocalState {
    fn read(conn: &Connection, device: Option<&SyncPositionDevice>) -> Result<Self, SyncError> {
        let mut state = LocalState {
            snapshot: MediaSyncSnapshot::default(),
            media_ids: HashMap::new(),
            category_ids: HashMap::new(),
            stamps: Stamps::read(conn, CHANGES)?,
            positions: stamps::read_positions(conn, POSITIONS)?,
        };
        state.snapshot.categories = state.read_categories(conn)?;
        state.snapshot.media = state.read_media(conn, device)?;
        Ok(state)
    }

    fn read_categories(&mut self, conn: &Connection) -> Result<Vec<SyncCategory>, SyncError> {
        let mut categories = Vec::new();
        let mut stmt = conn.prepare("SELECT _id, name, sort, flags, sync_uuid FROM media_category")?;
        let rows = stmt.query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, i64>(2)?,
                r.get::<_, i64>(3)?,
                r.get::<_, String>(4)?,
            ))
        })?;
        let s = &self.stamps;
        for row in rows {
            let (row_id, name, order, flags, id) = row?;
            let mut category = SyncCategory::new(&id, Stamped::new(name, s.get("category", &id, "name")));
            category.order = Stamped::new(order, s.get("category", &id, "order"));
            category.flags = Stamped::new(flags, s.get("category", &id, "flags"));
            category.deleted = Stamped::new(false, s.get("category", &id, "deleted"));
            categories.push(category);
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

    fn read_media(
        &mut self,
        conn: &Connection,
        device: Option<&SyncPositionDevice>,
    ) -> Result<Vec<MediaSyncEntry>, SyncError> {
        let mut memberships: HashMap<i64, Vec<String>> = HashMap::new();
        {
            let mut stmt = conn.prepare(
                "SELECT mc.media_id, c.sync_uuid FROM media_categories mc \
                 JOIN media_category c ON c._id = mc.category_id",
            )?;
            for row in stmt.query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?)))? {
                let (media, uuid) = row?;
                memberships.entry(media).or_default().push(uuid);
            }
        }
        let mut external_ids: HashMap<i64, BTreeMap<String, String>> = HashMap::new();
        {
            let mut stmt = conn.prepare("SELECT media_id, provider, value FROM media_external_id")?;
            for row in stmt.query_map([], |r| {
                Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?))
            })? {
                let (media, provider, value) = row?;
                external_ids.entry(media).or_default().insert(provider, value);
            }
        }
        let tracks = read_tracks(conn)?;
        let episodes = self.read_episodes(conn, device)?;
        let tombstones = self.stamps.track_tombstones();

        let mut stmt = conn.prepare(
            "SELECT m._id, m.source_id, m.url, m.kind, m.title, m.thumbnail_url, m.background_url, m.year, \
                m.favorite, m.date_added, m.episode_flags, m.viewer_flags \
             FROM media m \
             WHERE m.favorite = 1 \
                OR EXISTS (SELECT 1 FROM media_episode e JOIN media_history h ON h.episode_id = e._id \
                    WHERE e.media_id = m._id) \
                OR (m.source_id || char(10) || m.url) IN (SELECT key FROM media_sync_changes WHERE entity = 'media')",
        )?;
        let mut rows = stmt.query([])?;
        let s = &self.stamps;
        let mut media = Vec::new();
        while let Some(row) = rows.next()? {
            let id: i64 = row.get("_id")?;
            let key = MediaSyncKey {
                source: row.get("source_id")?,
                url: row.get("url")?,
            };
            let stored = key.stored();
            let mut entry = MediaSyncEntry::new(key.clone());
            entry.kind = row.get("kind")?;
            entry.title = row.get("title")?;
            entry.thumbnail_url = row.get("thumbnail_url")?;
            entry.background_url = row.get("background_url")?;
            entry.year = row.get("year")?;
            entry.external_ids = external_ids.remove(&id).unwrap_or_default();
            entry.library = Stamped::new(
                SyncLibraryState {
                    favorite: row.get("favorite")?,
                    date_added: row.get("date_added")?,
                },
                s.get("media", &stored, "favorite"),
            );
            entry.episode_flags = Stamped::new(row.get("episode_flags")?, s.get("media", &stored, "episodeFlags"));
            entry.viewer_flags = Stamped::new(row.get("viewer_flags")?, s.get("media", &stored, "viewerFlags"));
            let mut ids = memberships.get(&id).cloned().unwrap_or_default();
            ids.sort();
            entry.categories = Stamped::new(ids, s.get("media", &stored, "categories"));
            entry.tracks = self.tracks(
                tracks.get(&id).map(Vec::as_slice).unwrap_or_default(),
                tombstones.get(&stored),
                &stored,
            );
            entry.episodes = episodes.get(&id).cloned().unwrap_or_default();
            self.media_ids.insert(key, id);
            media.push(entry);
        }
        media.sort_by(|a, b| a.key.cmp(&b.key));
        Ok(media)
    }

    fn tracks(&self, records: &[TrackRow], removed: Option<&HashMap<i64, Millis>>, key: &str) -> Vec<MediaSyncTrack> {
        let s = &self.stamps;
        let mut tracks: Vec<MediaSyncTrack> = records
            .iter()
            .map(|r| {
                let stored = format!("{key}\n{}", r.tracker_id);
                MediaSyncTrack {
                    tracker_id: r.tracker_id,
                    link: Stamped::new(r.link.clone(), s.get("track", &stored, "link")),
                    status: Stamped::new(r.status, s.get("track", &stored, "status")),
                    score: Stamped::new(r.score, s.get("track", &stored, "score")),
                    progress: Stamped::new(r.progress, s.get("track", &stored, "progress")),
                    dates: Stamped::new(r.dates.clone(), s.get("track", &stored, "dates")),
                    deleted: Stamped::new(false, s.get("track", &stored, "deleted")),
                }
            })
            .collect();
        for (&tracker_id, &deleted) in removed.into_iter().flatten() {
            if tracks.iter().any(|t| t.tracker_id == tracker_id) {
                continue;
            }
            tracks.push(MediaSyncTrack {
                tracker_id,
                link: Stamped::unset(MediaSyncTrackLink::empty()),
                status: Stamped::unset(0),
                score: Stamped::unset(0.0),
                progress: Stamped::unset(0.0),
                dates: Stamped::unset(vec![0, 0]),
                deleted: Stamped::new(true, deleted),
            });
        }
        tracks.sort_by_key(|t| t.tracker_id);
        tracks
    }

    /// Episodes with any state worth syncing: seen, bookmarked, started, in history, or changed.
    fn read_episodes(
        &self,
        conn: &Connection,
        device: Option<&SyncPositionDevice>,
    ) -> Result<HashMap<i64, Vec<MediaSyncEpisode>>, SyncError> {
        let mut stmt = conn.prepare(
            "SELECT e.media_id, e.url, e.name, e.episode_number, e.season_number, e.source_order, e.date_upload, \
                e.seen, e.bookmark, e.position_ms, e.duration_ms, m.source_id, m.url AS media_url, \
                h.last_seen, h.watch_duration_ms \
             FROM media_episode e \
             JOIN media m ON m._id = e.media_id \
             LEFT JOIN media_history h ON h.episode_id = e._id \
             WHERE e.seen = 1 OR e.bookmark = 1 OR e.position_ms > 0 OR h._id IS NOT NULL \
                OR EXISTS (SELECT 1 FROM media_sync_changes s WHERE s.entity = 'episode' \
                    AND s.key = m.source_id || char(10) || m.url || char(10) || e.url)",
        )?;
        let mut rows = stmt.query([])?;
        let s = &self.stamps;
        let mut result: HashMap<i64, Vec<MediaSyncEpisode>> = HashMap::new();
        while let Some(row) = rows.next()? {
            let url: String = row.get("url")?;
            let source: i64 = row.get("source_id")?;
            let media_url: String = row.get("media_url")?;
            let key = format!("{source}\n{media_url}\n{url}");
            let mut episode = MediaSyncEpisode::new(&url);
            episode.info = Some(MediaSyncEpisodeInfo {
                name: row.get("name")?,
                number: row.get("episode_number")?,
                season: row.get("season_number")?,
                source_order: row.get("source_order")?,
                date_upload: row.get("date_upload")?,
            });
            episode.seen = Stamped::new(row.get("seen")?, s.get("episode", &key, "seen"));
            episode.bookmark = Stamped::new(row.get("bookmark")?, s.get("episode", &key, "bookmark"));
            episode.position = Stamped::new(row.get("position_ms")?, s.get("episode", &key, "position"));
            episode.position_device =
                stamps::position_device(self.positions.get(&key), episode.position.updated_at, device);
            episode.duration_ms = row.get("duration_ms")?;
            episode.last_seen = row.get::<_, Option<i64>>("last_seen")?.unwrap_or(0);
            episode.watch_ms = row.get::<_, Option<i64>>("watch_duration_ms")?.unwrap_or(0);
            episode.history_cleared = s.get("episode", &key, "historyCleared");
            result.entry(row.get("media_id")?).or_default().push(episode);
        }
        for episodes in result.values_mut() {
            episodes.sort_by(|a, b| a.url.cmp(&b.url));
        }
        Ok(result)
    }
}

fn read_tracks(conn: &Connection) -> Result<HashMap<i64, Vec<TrackRow>>, SyncError> {
    let mut stmt = conn.prepare(
        "SELECT media_id, tracker_id, remote_id, library_id, title, remote_url, total_episodes, private, status, \
            score, last_episode_seen, start_date, finish_date FROM media_track",
    )?;
    let rows = stmt.query_map([], |r| {
        Ok((
            r.get::<_, i64>(0)?,
            TrackRow {
                tracker_id: r.get(1)?,
                link: MediaSyncTrackLink {
                    remote_id: r.get(2)?,
                    library_id: r.get(3)?,
                    title: r.get(4)?,
                    url: r.get(5)?,
                    total_episodes: r.get(6)?,
                    is_private: r.get(7)?,
                },
                status: r.get(8)?,
                score: r.get(9)?,
                progress: r.get(10)?,
                dates: vec![r.get(11)?, r.get(12)?],
            },
        ))
    })?;
    let mut result: HashMap<i64, Vec<TrackRow>> = HashMap::new();
    for row in rows {
        let (media, track) = row?;
        result.entry(media).or_default().push(track);
    }
    Ok(result)
}

struct Applier<'a> {
    db: &'a Connection,
    local: LocalState,
    report: MediaSyncApplyReport,
}

impl Applier<'_> {
    fn apply(&mut self, result: &MediaSyncMergeResult) -> Result<(), SyncError> {
        self.apply_aliases(&result.category_aliases)?;
        for category in &result.snapshot.categories {
            self.apply_category(category)?;
        }
        let local_media: HashMap<MediaSyncKey, MediaSyncEntry> = self
            .local
            .snapshot
            .media
            .iter()
            .map(|m| (m.key.clone(), m.clone()))
            .collect();
        for entry in &result.snapshot.media {
            self.apply_entry(entry, local_media.get(&entry.key))?;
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

    fn apply_aliases(&mut self, aliases: &BTreeMap<String, String>) -> Result<(), SyncError> {
        for (alias, canonical) in aliases {
            let Some(&id) = self.local.category_ids.get(alias) else {
                continue;
            };
            if self.local.category_ids.contains_key(canonical) {
                continue;
            }
            self.db.execute(
                "UPDATE media_category SET sync_uuid = ? WHERE _id = ?",
                params![canonical, id],
            )?;
            self.db.execute(
                "DELETE FROM media_sync_changes WHERE entity = 'category' AND key = ?",
                [canonical],
            )?;
            self.db.execute(
                "UPDATE media_sync_changes SET key = ? WHERE entity = 'category' AND key = ?",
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
                self.db.execute("DELETE FROM media_category WHERE _id = ?", [row_id])?;
                self.report.categories_changed += 1;
            }
            return self.stamp(category.deleted.updated_at, "category", id, "deleted");
        }
        if let Some(&row_id) = self.local.category_ids.get(id) {
            let row: Option<(String, i64, i64)> = self
                .db
                .query_row(
                    "SELECT name, sort, flags FROM media_category WHERE _id = ?",
                    [row_id],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .optional()?;
            if row.as_ref().is_none_or(|(name, order, flags)| {
                *name != category.name.value || *order != category.order.value || *flags != category.flags.value
            }) {
                self.db.execute(
                    "UPDATE media_category SET name = ?, sort = ?, flags = ? WHERE _id = ?",
                    params![category.name.value, category.order.value, category.flags.value, row_id],
                )?;
                self.report.categories_changed += 1;
            }
        } else {
            self.db.execute(
                "INSERT INTO media_category (name, sort, flags, sync_uuid) VALUES (?, ?, ?, ?)",
                params![category.name.value, category.order.value, category.flags.value, id],
            )?;
            self.local.category_ids.insert(id.clone(), self.db.last_insert_rowid());
            self.report.categories_changed += 1;
        }
        self.stamp(category.name.updated_at, "category", id, "name")?;
        self.stamp(category.order.updated_at, "category", id, "order")?;
        self.stamp(category.flags.updated_at, "category", id, "flags")?;
        self.stamp(category.deleted.updated_at, "category", id, "deleted")
    }

    // MARK: Entries

    fn apply_entry(&mut self, entry: &MediaSyncEntry, current: Option<&MediaSyncEntry>) -> Result<(), SyncError> {
        let key = entry.key.stored();
        let Some((media_id, everything)) = self.local_id(entry)? else {
            return Ok(());
        };
        if !everything {
            return self.apply_episodes(&entry.episodes, media_id, &key);
        }
        let mut changed = false;
        let library = &entry.library.value;
        if current.map(|c| &c.library.value) != Some(library)
            || current.map(|c| c.episode_flags.value) != Some(entry.episode_flags.value)
            || current.map(|c| c.viewer_flags.value) != Some(entry.viewer_flags.value)
        {
            self.db.execute(
                "UPDATE media SET favorite = ?, date_added = ?, episode_flags = ?, viewer_flags = ? WHERE _id = ?",
                params![
                    library.favorite,
                    library.date_added,
                    entry.episode_flags.value,
                    entry.viewer_flags.value,
                    media_id
                ],
            )?;
            changed = current.is_some();
        }
        self.stamp(entry.library.updated_at, "media", &key, "favorite")?;
        self.stamp(entry.episode_flags.updated_at, "media", &key, "episodeFlags")?;
        self.stamp(entry.viewer_flags.updated_at, "media", &key, "viewerFlags")?;
        if self.apply_categories(&entry.categories.value, media_id)? && current.is_some() {
            changed = true;
        }
        self.stamp(entry.categories.updated_at, "media", &key, "categories")?;
        // External ids this device doesn't know yet are added; ids it has are kept.
        for (provider, value) in entry.external_ids.iter().filter(|(_, v)| !v.is_empty()) {
            self.db.execute(
                "INSERT OR IGNORE INTO media_external_id (media_id, provider, value) VALUES (?, ?, ?)",
                params![media_id, provider, value],
            )?;
        }
        if changed {
            self.report.media_changed += 1;
        }
        for track in &entry.tracks {
            let local = current.and_then(|c| c.tracks.iter().find(|t| t.tracker_id == track.tracker_id));
            self.apply_track(track, media_id, &key, local)?;
        }
        self.apply_episodes(&entry.episodes, media_id, &key)
    }

    /// The entry's row here, and whether to take everything about it or only watch state. An entry missing here
    /// is created (a stub, not initialized) only if another device has it in its library.
    fn local_id(&mut self, entry: &MediaSyncEntry) -> Result<Option<(i64, bool)>, SyncError> {
        if let Some(&id) = self.local.media_ids.get(&entry.key) {
            return Ok(Some((id, true)));
        }
        let existing: Option<i64> = self
            .db
            .query_row(
                "SELECT _id FROM media WHERE source_id = ? AND url = ?",
                params![entry.key.source, entry.key.url],
                |r| r.get(0),
            )
            .optional()?;
        if let Some(id) = existing {
            return Ok(Some((id, entry.library.value.favorite)));
        }
        if !entry.library.value.favorite {
            return Ok(None);
        }
        // `MediaKind(rawValue:) ?? .anime`.
        let kind = if (0..=3).contains(&entry.kind) { entry.kind } else { 0 };
        let title = if entry.title.is_empty() {
            &entry.key.url
        } else {
            &entry.title
        };
        self.db.execute(
            "INSERT INTO media (kind, source_id, url, title, thumbnail_url, background_url, year, favorite, \
             date_added, episode_flags, viewer_flags) VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?)",
            params![
                kind,
                entry.key.source,
                entry.key.url,
                title,
                entry.thumbnail_url,
                entry.background_url,
                entry.year,
                entry.library.value.date_added,
                entry.episode_flags.value,
                entry.viewer_flags.value
            ],
        )?;
        self.report.media_added += 1;
        Ok(Some((self.db.last_insert_rowid(), true)))
    }

    fn apply_categories(&self, ids: &[String], media_id: i64) -> Result<bool, SyncError> {
        let wanted: BTreeSet<i64> = ids
            .iter()
            .filter_map(|id| self.local.category_ids.get(id).copied())
            .collect();
        let current: BTreeSet<i64> = self
            .db
            .prepare("SELECT category_id FROM media_categories WHERE media_id = ?")?
            .query_map([media_id], |r| r.get(0))?
            .collect::<yorin_db::rusqlite::Result<_>>()?;
        if wanted == current {
            return Ok(false);
        }
        self.db
            .execute("DELETE FROM media_categories WHERE media_id = ?", [media_id])?;
        for category in wanted {
            self.db.execute(
                "INSERT INTO media_categories (media_id, category_id) VALUES (?, ?)",
                params![media_id, category],
            )?;
        }
        Ok(true)
    }

    // MARK: Tracking

    fn apply_track(
        &mut self,
        track: &MediaSyncTrack,
        media_id: i64,
        key: &str,
        entry: Option<&MediaSyncTrack>,
    ) -> Result<(), SyncError> {
        let track_key = format!("{key}\n{}", track.tracker_id);
        if track.deleted.value {
            let removed = self.db.execute(
                "DELETE FROM media_track WHERE media_id = ? AND tracker_id = ?",
                params![media_id, track.tracker_id],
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
                || e.dates.value != track.dates.value
        }) {
            let link = &track.link.value;
            let dates = &track.dates.value;
            // One record per tracker: the table's UNIQUE ... ON CONFLICT REPLACE replaces an existing one.
            self.db.execute(
                "INSERT INTO media_track (media_id, tracker_id, remote_id, library_id, title, last_episode_seen, \
                 total_episodes, status, score, remote_url, start_date, finish_date, private) \
                 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                params![
                    media_id,
                    track.tracker_id,
                    link.remote_id,
                    link.library_id,
                    link.title,
                    track.progress.value,
                    link.total_episodes,
                    track.status.value,
                    track.score.value,
                    link.url,
                    dates.first().copied().unwrap_or(0),
                    dates.get(1).copied().unwrap_or(0),
                    link.is_private
                ],
            )?;
            self.report.tracks_changed += 1;
        }
        self.stamp(track.link.updated_at, "track", &track_key, "link")?;
        self.stamp(track.status.updated_at, "track", &track_key, "status")?;
        self.stamp(track.score.updated_at, "track", &track_key, "score")?;
        self.stamp(track.progress.updated_at, "track", &track_key, "progress")?;
        self.stamp(track.dates.updated_at, "track", &track_key, "dates")?;
        self.stamp(track.deleted.updated_at, "track", &track_key, "deleted")
    }

    // MARK: Episodes

    /// An episode not here yet is created from its synced details (`date_fetch` = 0: never new in Updates).
    fn apply_episodes(&mut self, episodes: &[MediaSyncEpisode], media_id: i64, key: &str) -> Result<(), SyncError> {
        if episodes.is_empty() {
            return Ok(());
        }
        self.create_missing_episodes(episodes, media_id)?;
        struct EpisodeRow {
            id: i64,
            seen: bool,
            bookmark: bool,
            position: i64,
            duration: i64,
            history_id: Option<i64>,
            last_seen: i64,
            watch_ms: i64,
        }
        let mut by_url: HashMap<String, EpisodeRow> = HashMap::new();
        {
            let mut stmt = self.db.prepare(
                "SELECT e._id, e.url, e.seen, e.bookmark, e.position_ms, e.duration_ms, h._id AS history_id, \
                    h.last_seen, h.watch_duration_ms \
                 FROM media_episode e LEFT JOIN media_history h ON h.episode_id = e._id WHERE e.media_id = ?",
            )?;
            let rows = stmt.query_map([media_id], |r| {
                Ok((
                    r.get::<_, String>(1)?,
                    EpisodeRow {
                        id: r.get(0)?,
                        seen: r.get(2)?,
                        bookmark: r.get(3)?,
                        position: r.get(4)?,
                        duration: r.get(5)?,
                        history_id: r.get(6)?,
                        last_seen: r.get::<_, Option<i64>>(7)?.unwrap_or(0),
                        watch_ms: r.get::<_, Option<i64>>(8)?.unwrap_or(0),
                    },
                ))
            })?;
            for row in rows {
                let (url, row) = row?;
                by_url.entry(url).or_insert(row);
            }
        }
        for episode in episodes {
            let Some(row) = by_url.get(&episode.url) else { continue };
            let mut changed = false;
            let wanted_duration = row.duration.max(episode.duration_ms);
            let state_differs = row.seen != episode.seen.value
                || row.bookmark != episode.bookmark.value
                || row.position != episode.position.value;
            if state_differs || row.duration != wanted_duration {
                self.db.execute(
                    "UPDATE media_episode SET seen = ?, bookmark = ?, position_ms = ?, duration_ms = ? WHERE _id = ?",
                    params![
                        episode.seen.value,
                        episode.bookmark.value,
                        episode.position.value,
                        wanted_duration,
                        row.id
                    ],
                )?;
                changed = state_differs;
            }
            if self.apply_history(episode, row.history_id, row.last_seen, row.watch_ms, row.id)? {
                changed = true;
            }
            if changed {
                self.report.episodes_changed += 1;
            }
            let episode_key = format!("{key}\n{}", episode.url);
            // Another device's newer position: remember which device, so this one can say so.
            if episode.position.updated_at > self.local.stamps.get("episode", &episode_key, "position") {
                stamps::record_position(
                    self.db,
                    POSITIONS,
                    episode.position_device.as_ref(),
                    &episode_key,
                    episode.position.updated_at,
                )?;
            }
            self.stamp(episode.seen.updated_at, "episode", &episode_key, "seen")?;
            self.stamp(episode.bookmark.updated_at, "episode", &episode_key, "bookmark")?;
            self.stamp(episode.position.updated_at, "episode", &episode_key, "position")?;
            self.stamp(episode.history_cleared, "episode", &episode_key, "historyCleared")?;
        }
        Ok(())
    }

    fn create_missing_episodes(&self, episodes: &[MediaSyncEpisode], media_id: i64) -> Result<(), SyncError> {
        let existing: BTreeSet<String> = self
            .db
            .prepare("SELECT url FROM media_episode WHERE media_id = ?")?
            .query_map([media_id], |r| r.get(0))?
            .collect::<yorin_db::rusqlite::Result<_>>()?;
        for episode in episodes.iter().filter(|e| !existing.contains(&e.url)) {
            let Some(info) = &episode.info else { continue };
            self.db.execute(
                "INSERT INTO media_episode (media_id, url, name, episode_number, season_number, source_order, \
                 date_upload) VALUES (?, ?, ?, ?, ?, ?, ?)",
                params![
                    media_id,
                    episode.url,
                    info.name,
                    info.number,
                    info.season,
                    info.source_order,
                    info.date_upload
                ],
            )?;
        }
        Ok(())
    }

    fn apply_history(
        &self,
        episode: &MediaSyncEpisode,
        history_id: Option<i64>,
        last_seen: i64,
        watch_ms: i64,
        episode_id: i64,
    ) -> Result<bool, SyncError> {
        if !episode.has_history() {
            if history_id.is_none() {
                return Ok(false);
            }
            self.db
                .execute("DELETE FROM media_history WHERE episode_id = ?", [episode_id])?;
            return Ok(true);
        }
        if history_id.is_some() && last_seen == episode.last_seen && watch_ms == episode.watch_ms {
            return Ok(false);
        }
        self.db.execute(
            "INSERT INTO media_history (episode_id, last_seen, watch_duration_ms) VALUES (?, ?, ?) \
             ON CONFLICT(episode_id) DO UPDATE SET last_seen = excluded.last_seen, \
             watch_duration_ms = excluded.watch_duration_ms",
            params![episode_id, episode.last_seen, episode.watch_ms],
        )?;
        Ok(true)
    }
}
