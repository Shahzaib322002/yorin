//! The merge of several devices' snapshots (`SyncMerge.swift`, `MediaSyncMerge.swift`): per field the latest
//! change wins, ties broken the same way everywhere, so the result does not depend on the order the snapshots
//! come in and merging a result again changes nothing.

use std::collections::{BTreeMap, BTreeSet, HashMap};

use crate::media_model::{MediaSyncEntry, MediaSyncEpisode, MediaSyncKey, MediaSyncSnapshot, MediaSyncTrack};
use crate::model::{
    Stamped, SyncCategory, SyncChapter, SyncManga, SyncMangaKey, SyncPositionDevice, SyncSnapshot, SyncTrack,
};

/// A manga merge (`SyncMergeResult`).
#[derive(Debug, Clone, PartialEq)]
pub struct SyncMergeResult {
    pub snapshot: SyncSnapshot,
    /// Categories made separately on two devices under the same name are one: each maps to the smallest id.
    pub category_aliases: BTreeMap<String, String>,
}

/// A media merge (`MediaSyncMergeResult`).
#[derive(Debug, Clone, PartialEq)]
pub struct MediaSyncMergeResult {
    pub snapshot: MediaSyncSnapshot,
    pub category_aliases: BTreeMap<String, String>,
}

/// `SyncMerge.merge`.
pub fn merge(snapshots: &[&SyncSnapshot]) -> SyncMergeResult {
    let (categories, aliases) = merge_categories(snapshots.iter().flat_map(|s| s.categories.iter()));
    let mut manga: HashMap<SyncMangaKey, SyncManga> = HashMap::new();
    for entry in snapshots.iter().flat_map(|s| s.manga.iter()) {
        let merged = match manga.get(&entry.key) {
            Some(existing) => merge_manga(existing, entry),
            None => normalized(entry),
        };
        manga.insert(entry.key.clone(), merged);
    }
    let mut merged: Vec<SyncManga> = manga
        .into_values()
        .map(|mut entry| {
            entry.categories.value = realias(&entry.categories.value, &aliases);
            entry
        })
        .collect();
    merged.sort_by(|a, b| a.key.cmp(&b.key));
    SyncMergeResult {
        snapshot: SyncSnapshot {
            categories,
            manga: merged,
        },
        category_aliases: aliases,
    }
}

/// `MediaSyncMerge.merge`.
pub fn merge_media(snapshots: &[&MediaSyncSnapshot]) -> MediaSyncMergeResult {
    let (categories, aliases) = merge_categories(snapshots.iter().flat_map(|s| s.categories.iter()));
    let mut media: HashMap<MediaSyncKey, MediaSyncEntry> = HashMap::new();
    for entry in snapshots.iter().flat_map(|s| s.media.iter()) {
        let merged = match media.get(&entry.key) {
            Some(existing) => merge_media_entry(existing, entry),
            None => normalized_media(entry),
        };
        media.insert(entry.key.clone(), merged);
    }
    let mut merged: Vec<MediaSyncEntry> = media
        .into_values()
        .map(|mut entry| {
            entry.categories.value = realias(&entry.categories.value, &aliases);
            entry
        })
        .collect();
    merged.sort_by(|a, b| a.key.cmp(&b.key));
    MediaSyncMergeResult {
        snapshot: MediaSyncSnapshot {
            categories,
            media: merged,
        },
        category_aliases: aliases,
    }
}

fn realias(ids: &[String], aliases: &BTreeMap<String, String>) -> Vec<String> {
    let set: BTreeSet<String> = ids.iter().map(|id| aliases.get(id).unwrap_or(id).clone()).collect();
    set.into_iter().collect()
}

/// Swift's `trimmingCharacters(in: .whitespaces)`: spaces and tabs (Unicode `Zs` plus tab), not line breaks.
fn trim_whitespaces(s: &str) -> &str {
    s.trim_matches(|c: char| {
        c == '\t'
            || (c.is_whitespace() && !matches!(c, '\n' | '\r' | '\u{b}' | '\u{c}' | '\u{85}' | '\u{2028}' | '\u{2029}'))
    })
}

/// `SyncMerge.mergeCategories`: by id per field, then live categories with the same trimmed, lowercased name
/// become the one with the smallest id.
pub(crate) fn merge_categories<'a>(
    all: impl Iterator<Item = &'a SyncCategory>,
) -> (Vec<SyncCategory>, BTreeMap<String, String>) {
    let mut by_id: BTreeMap<String, SyncCategory> = BTreeMap::new();
    for category in all {
        let merged = match by_id.get(&category.id) {
            None => category.clone(),
            Some(existing) => SyncCategory {
                id: category.id.clone(),
                name: existing.name.merged(&category.name),
                order: existing.order.merged(&category.order),
                flags: existing.flags.merged(&category.flags),
                sort: existing.sort.merged(&category.sort),
                deleted: existing.deleted.merged(&category.deleted),
            },
        };
        by_id.insert(category.id.clone(), merged);
    }
    let mut by_name: HashMap<String, Vec<String>> = HashMap::new();
    for category in by_id.values().filter(|c| !c.deleted.value) {
        by_name
            .entry(trim_whitespaces(&category.name.value).to_lowercase())
            .or_default()
            .push(category.id.clone());
    }
    let mut aliases = BTreeMap::new();
    for mut ids in by_name.into_values().filter(|g| g.len() > 1) {
        ids.sort();
        for id in &ids[1..] {
            aliases.insert(id.clone(), ids[0].clone());
            by_id.remove(id);
        }
    }
    (by_id.into_values().collect(), aliases)
}

// MARK: Manga

fn merge_manga(lhs: &SyncManga, rhs: &SyncManga) -> SyncManga {
    // Details for showing a manga not yet on this device: from whichever side last changed its library state
    // (the larger title on a tie, so the choice is the same everywhere).
    let rhs_details = rhs.library.updated_at > lhs.library.updated_at
        || (rhs.library.updated_at == lhs.library.updated_at && rhs.title > lhs.title);
    let mut result = if rhs_details { rhs.clone() } else { lhs.clone() };
    result.library = lhs.library.merged(&rhs.library);
    result.viewer_flags = lhs.viewer_flags.merged(&rhs.viewer_flags);
    result.chapter_flags = lhs.chapter_flags.merged(&rhs.chapter_flags);
    result.excluded_scanlators = lhs.excluded_scanlators.merged(&rhs.excluded_scanlators);
    result.categories = lhs.categories.merged(&rhs.categories);
    result.custom_info = lhs.custom_info.merged(&rhs.custom_info);
    result.tracks = merge_tracks(lhs.tracks.iter().chain(&rhs.tracks));
    result.chapters = merge_chapters(lhs.chapters.iter().chain(&rhs.chapters));
    result
}

/// A single snapshot's entry in the shape a merge produces (sorted, deduplicated).
fn normalized(entry: &SyncManga) -> SyncManga {
    let mut entry = entry.clone();
    entry.tracks = merge_tracks(entry.tracks.iter());
    entry.chapters = merge_chapters(entry.chapters.iter());
    entry
}

fn merge_tracks<'a>(all: impl Iterator<Item = &'a SyncTrack>) -> Vec<SyncTrack> {
    let mut by_sync: BTreeMap<i64, SyncTrack> = BTreeMap::new();
    for track in all {
        let merged = match by_sync.get(&track.sync_id) {
            None => track.clone(),
            Some(existing) => SyncTrack {
                sync_id: track.sync_id,
                link: existing.link.merged(&track.link),
                status: existing.status.merged(&track.status),
                score: existing.score.merged(&track.score),
                progress: existing.progress.merged(&track.progress),
                deleted: existing.deleted.merged(&track.deleted),
            },
        };
        by_sync.insert(track.sync_id, merged);
    }
    by_sync.into_values().collect()
}

/// `SyncMerge.mergeChapters`.
pub fn merge_chapters<'a>(all: impl Iterator<Item = &'a SyncChapter>) -> Vec<SyncChapter> {
    let mut by_url: BTreeMap<String, SyncChapter> = BTreeMap::new();
    for chapter in all {
        let Some(existing) = by_url.get_mut(&chapter.url) else {
            by_url.insert(chapter.url.clone(), chapter.clone());
            continue;
        };
        if existing.info.is_none() {
            existing.info = chapter.info.clone();
        }
        // The latest fetch any device recorded as an update.
        let fetched = [
            existing.info.as_ref().and_then(|i| i.date_fetch),
            chapter.info.as_ref().and_then(|i| i.date_fetch),
        ]
        .into_iter()
        .flatten()
        .max();
        if let Some(info) = existing.info.as_mut() {
            info.date_fetch = fetched;
        }
        existing.read = existing.read.merged(&chapter.read);
        existing.bookmark = existing.bookmark.merged(&chapter.bookmark);
        let last_page = existing.last_page_read.merged(&chapter.last_page_read);
        existing.last_page_device = position_device(
            (&existing.last_page_read, existing.last_page_device.as_ref()),
            (&chapter.last_page_read, chapter.last_page_device.as_ref()),
            &last_page,
        );
        existing.last_page_read = last_page;
        existing.last_read = existing.last_read.max(chapter.last_read);
        // Total time read per device only grows; the largest is the best estimate.
        existing.time_read = existing.time_read.max(chapter.time_read);
        existing.history_cleared = existing.history_cleared.max(chapter.history_cleared);
    }
    by_url.into_values().collect()
}

/// The device behind the merged position: the one whose position won. On a tie (the same position relayed by
/// another device) a known device beats an unknown one and the smaller id breaks a clash
/// (`SyncMerge.positionDevice`, `MediaSyncMerge.positionDevice`).
fn position_device(
    (left, left_device): (&Stamped<i64>, Option<&SyncPositionDevice>),
    (right, right_device): (&Stamped<i64>, Option<&SyncPositionDevice>),
    merged: &Stamped<i64>,
) -> Option<SyncPositionDevice> {
    if left.updated_at != right.updated_at {
        return if left.updated_at > right.updated_at {
            left_device
        } else {
            right_device
        }
        .cloned();
    }
    if left.value != right.value {
        return if merged.value == left.value {
            left_device
        } else {
            right_device
        }
        .cloned();
    }
    match (left_device, right_device) {
        (Some(first), Some(second)) => Some(if first.id <= second.id { first } else { second }.clone()),
        (Some(first), None) => Some(first.clone()),
        (None, second) => second.cloned(),
    }
}

// MARK: Media

fn merge_media_entry(lhs: &MediaSyncEntry, rhs: &MediaSyncEntry) -> MediaSyncEntry {
    let rhs_details = rhs.library.updated_at > lhs.library.updated_at
        || (rhs.library.updated_at == lhs.library.updated_at && rhs.title > lhs.title);
    let (mut result, other) = if rhs_details {
        (rhs.clone(), lhs)
    } else {
        (lhs.clone(), rhs)
    };
    // External ids: a union, the details side's value kept on a clash.
    for (provider, value) in &other.external_ids {
        result
            .external_ids
            .entry(provider.clone())
            .or_insert_with(|| value.clone());
    }
    result.library = lhs.library.merged(&rhs.library);
    result.episode_flags = lhs.episode_flags.merged(&rhs.episode_flags);
    result.viewer_flags = lhs.viewer_flags.merged(&rhs.viewer_flags);
    result.categories = lhs.categories.merged(&rhs.categories);
    result.tracks = merge_media_tracks(lhs.tracks.iter().chain(&rhs.tracks));
    result.episodes = merge_episodes(lhs.episodes.iter().chain(&rhs.episodes));
    result
}

fn normalized_media(entry: &MediaSyncEntry) -> MediaSyncEntry {
    let mut entry = entry.clone();
    entry.tracks = merge_media_tracks(entry.tracks.iter());
    entry.episodes = merge_episodes(entry.episodes.iter());
    entry
}

fn merge_media_tracks<'a>(all: impl Iterator<Item = &'a MediaSyncTrack>) -> Vec<MediaSyncTrack> {
    let mut by_tracker: BTreeMap<i64, MediaSyncTrack> = BTreeMap::new();
    for track in all {
        let merged = match by_tracker.get(&track.tracker_id) {
            None => track.clone(),
            Some(existing) => MediaSyncTrack {
                tracker_id: track.tracker_id,
                link: existing.link.merged(&track.link),
                status: existing.status.merged(&track.status),
                score: existing.score.merged(&track.score),
                progress: existing.progress.merged(&track.progress),
                dates: existing.dates.merged(&track.dates),
                deleted: existing.deleted.merged(&track.deleted),
            },
        };
        by_tracker.insert(track.tracker_id, merged);
    }
    by_tracker.into_values().collect()
}

/// `MediaSyncMerge.mergeEpisodes`.
pub fn merge_episodes<'a>(all: impl Iterator<Item = &'a MediaSyncEpisode>) -> Vec<MediaSyncEpisode> {
    let mut by_url: BTreeMap<String, MediaSyncEpisode> = BTreeMap::new();
    for episode in all {
        let Some(existing) = by_url.get_mut(&episode.url) else {
            by_url.insert(episode.url.clone(), episode.clone());
            continue;
        };
        if existing.info.is_none() {
            existing.info = episode.info.clone();
        }
        existing.seen = existing.seen.merged(&episode.seen);
        existing.bookmark = existing.bookmark.merged(&episode.bookmark);
        let position = existing.position.merged(&episode.position);
        existing.position_device = position_device(
            (&existing.position, existing.position_device.as_ref()),
            (&episode.position, episode.position_device.as_ref()),
            &position,
        );
        existing.position = position;
        existing.duration_ms = existing.duration_ms.max(episode.duration_ms);
        existing.last_seen = existing.last_seen.max(episode.last_seen);
        existing.watch_ms = existing.watch_ms.max(episode.watch_ms);
        existing.history_cleared = existing.history_cleared.max(episode.history_cleared);
    }
    by_url.into_values().collect()
}
