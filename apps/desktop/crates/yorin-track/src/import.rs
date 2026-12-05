//! "Import from trackers": the pure rules. A tracker list entry becomes an [`ImportItem`] with the library status
//! it lands in ([`bucket`]); entries of the same title on several trackers merge ([`dedupe`]); a source's search
//! result is taken only on a good title match against every name the tracker knows ([`good_match`]).

use serde::{Deserialize, Serialize};
use specta::Type;

use crate::{
    model::{manga_status, Kind, TrackEntry, TrackerId, WatchStatus},
    ListItem,
};

/// A title score (0–100, `yorin_media_core::titles::score`) at or above this is a good match.
pub const GOOD_MATCH: i32 = 88;

/// One title to import, merged over the trackers that list it.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct ImportItem {
    /// Stable within one preview: `<kind>:<first id>`.
    pub key: String,
    pub kind: Kind,
    /// The library status it lands in: "Reading", "Plan to read", … for manga; "Watching", "Plan to watch", …
    /// otherwise.
    pub bucket: String,
    pub title: String,
    /// Every name to match against (the title first).
    pub names: Vec<String>,
    pub cover_url: Option<String>,
    /// The furthest progress over the merged entries (chapters, episodes, `season * 1000 + episode` for TV).
    pub progress: f64,
    /// Cross ids: ("anilist", …), ("mal", …), ("imdb", …), ("tmdb", …).
    pub ids: Vec<(String, String)>,
    /// One entry per tracker that lists it (linked on import).
    pub links: Vec<TrackEntry>,
}

/// Manga library statuses, in display order.
pub const MANGA_BUCKETS: [&str; 5] = ["Reading", "Plan to read", "Completed", "Paused", "Dropped"];
/// Anime / Movies & TV statuses (`src/lib/media/library-view.ts` `statusNames`), in display order.
pub const WATCH_BUCKETS: [&str; 5] = ["Watching", "Plan to watch", "Completed", "On hold", "Dropped"];

/// The library status for a stored tracker status. Rereading / rewatching count as reading / watching.
pub fn bucket(tracker: TrackerId, kind: Kind, status: i64) -> &'static str {
    if kind == Kind::Manga {
        let dropped = if tracker == TrackerId::MangaUpdates { 3 } else { 4 };
        return if status == manga_status::completed(tracker) {
            "Completed"
        } else if status == manga_status::planning(tracker) {
            "Plan to read"
        } else if status == manga_status::paused(tracker) {
            "Paused"
        } else if status == dropped {
            "Dropped"
        } else {
            "Reading"
        };
    }
    match WatchStatus::from_stored(status) {
        WatchStatus::Watching | WatchStatus::Rewatching => "Watching",
        WatchStatus::PlanToWatch => "Plan to watch",
        WatchStatus::Completed => "Completed",
        WatchStatus::OnHold => "On hold",
        WatchStatus::Dropped => "Dropped",
    }
}

/// How far along a bucket is, for picking the status of a merged title (the furthest wins).
fn rank(bucket: &str) -> u8 {
    match bucket {
        "Completed" => 4,
        "Reading" | "Watching" => 3,
        "Paused" | "On hold" => 2,
        "Dropped" => 1,
        _ => 0,
    }
}

/// A list entry → an import item.
pub fn from_list(tracker: TrackerId, item: ListItem) -> ImportItem {
    let mut ids = item.media.ids.clone();
    let own = match tracker {
        TrackerId::AniList => "anilist",
        TrackerId::MyAnimeList => "mal",
        TrackerId::Kitsu => "kitsu",
        TrackerId::MangaUpdates => "mangaupdates",
        TrackerId::Trakt => "trakt",
        TrackerId::Simkl => "simkl",
    };
    if item.media.remote_id > 0 && !ids.iter().any(|(k, _)| k == own) {
        ids.insert(0, (own.to_string(), item.media.remote_id.to_string()));
    }
    let mut names = vec![item.media.title.clone()];
    names.extend(item.media.english_title.clone());
    names.extend(item.alt_titles.iter().cloned());
    let names = unique_names(names);
    let key = format!(
        "{}:{}",
        kind_key(item.kind),
        ids.first()
            .map(|(k, v)| format!("{k}:{v}"))
            .unwrap_or_else(|| yorin_core::titles::normalise(&item.media.title))
    );
    ImportItem {
        key,
        kind: item.kind,
        bucket: bucket(tracker, item.kind, item.entry.status).to_string(),
        title: item.media.title.clone(),
        names,
        cover_url: item.media.cover_url.clone(),
        progress: item.entry.progress,
        ids,
        links: vec![item.entry],
    }
}

fn kind_key(kind: Kind) -> &'static str {
    match kind {
        Kind::Manga => "manga",
        Kind::Anime => "anime",
        Kind::Tv => "tv",
        Kind::Movie => "movie",
    }
}

fn unique_names(names: Vec<String>) -> Vec<String> {
    let mut seen = std::collections::HashSet::new();
    names
        .into_iter()
        .map(|n| n.trim().to_string())
        .filter(|n| !n.is_empty() && seen.insert(yorin_core::titles::normalise(n)))
        .collect()
}

/// The best score of `candidate` against any of `names`, 0–100.
pub fn title_score(candidate: &str, names: &[String]) -> i32 {
    names
        .iter()
        .map(|n| yorin_media_core::titles::score(candidate, n))
        .max()
        .unwrap_or(0)
}

/// Whether a search result's title is the same title as one of `names`.
pub fn good_match(candidate: &str, names: &[String]) -> bool {
    title_score(candidate, names) >= GOOD_MATCH
}

/// The best good match among `candidates` (titles), as its index.
pub fn best_match<'a>(candidates: impl IntoIterator<Item = &'a str>, names: &[String]) -> Option<usize> {
    candidates
        .into_iter()
        .enumerate()
        .map(|(i, c)| (i, title_score(c, names)))
        .filter(|(_, s)| *s >= GOOD_MATCH)
        .max_by_key(|(i, s)| (*s, std::cmp::Reverse(*i)))
        .map(|(i, _)| i)
}

fn same_title(a: &ImportItem, b: &ImportItem) -> bool {
    let shared_id = a.ids.iter().any(|(k, v)| {
        matches!(k.as_str(), "anilist" | "mal" | "imdb" | "tmdb" | "tvdb")
            && b.ids.iter().any(|(k2, v2)| k == k2 && v == v2)
    });
    let conflicting_id = a.ids.iter().any(|(k, v)| {
        matches!(k.as_str(), "anilist" | "mal" | "imdb" | "tmdb") && b.ids.iter().any(|(k2, v2)| k == k2 && v != v2)
    });
    if shared_id {
        return true;
    }
    if conflicting_id {
        return false;
    }
    a.names.iter().any(|n| {
        b.names
            .iter()
            .any(|m| yorin_core::titles::normalise(n) == yorin_core::titles::normalise(m))
    })
}

/// Merges the same title listed on several trackers (shared AniList/MAL/IMDb/TMDB id, or the same normalised name
/// with no conflicting id): one item with every tracker's entry, the furthest progress and status, all names and
/// ids. Order follows first appearance.
pub fn dedupe(items: Vec<ImportItem>) -> Vec<ImportItem> {
    let mut out: Vec<ImportItem> = vec![];
    for item in items {
        match out.iter_mut().find(|o| o.kind == item.kind && same_title(o, &item)) {
            Some(o) => {
                if rank(&item.bucket) > rank(&o.bucket) {
                    o.bucket = item.bucket.clone();
                }
                o.progress = o.progress.max(item.progress);
                if o.cover_url.is_none() {
                    o.cover_url = item.cover_url.clone();
                }
                for id in item.ids {
                    if !o.ids.iter().any(|(k, _)| *k == id.0) {
                        o.ids.push(id);
                    }
                }
                o.names = unique_names(o.names.drain(..).chain(item.names).collect());
                for l in item.links {
                    if !o.links.iter().any(|x| x.tracker_id == l.tracker_id) {
                        o.links.push(l);
                    }
                }
            }
            None => out.push(item),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::SearchHit;

    fn list(tracker: TrackerId, kind: Kind, id: i64, title: &str, status: i64, progress: f64) -> ListItem {
        ListItem {
            kind,
            entry: TrackEntry {
                tracker_id: tracker.id(),
                remote_id: id,
                title: title.into(),
                status,
                progress,
                ..Default::default()
            },
            media: SearchHit {
                tracker_id: tracker.id(),
                remote_id: id,
                title: title.into(),
                ..Default::default()
            },
            alt_titles: vec![],
        }
    }

    #[test]
    fn maps_statuses_to_library_buckets() {
        use TrackerId::*;
        assert_eq!(bucket(AniList, Kind::Manga, 1), "Reading");
        assert_eq!(bucket(AniList, Kind::Manga, 6), "Reading");
        assert_eq!(bucket(AniList, Kind::Manga, 5), "Plan to read");
        assert_eq!(bucket(MyAnimeList, Kind::Manga, 6), "Plan to read");
        assert_eq!(bucket(MyAnimeList, Kind::Manga, 7), "Reading");
        assert_eq!(bucket(Kitsu, Kind::Manga, 3), "Paused");
        assert_eq!(bucket(MangaUpdates, Kind::Manga, 0), "Reading");
        assert_eq!(bucket(MangaUpdates, Kind::Manga, 1), "Plan to read");
        assert_eq!(bucket(MangaUpdates, Kind::Manga, 3), "Dropped");
        assert_eq!(bucket(MangaUpdates, Kind::Manga, 4), "Paused");
        assert_eq!(bucket(AniList, Kind::Manga, 2), "Completed");
        assert_eq!(bucket(AniList, Kind::Anime, 6), "Watching");
        assert_eq!(bucket(AniList, Kind::Anime, 5), "Plan to watch");
        assert_eq!(bucket(Trakt, Kind::Movie, 2), "Completed");
        assert_eq!(bucket(Simkl, Kind::Tv, 3), "On hold");
        assert_eq!(bucket(Simkl, Kind::Tv, 4), "Dropped");
    }

    #[test]
    fn scores_titles_against_every_name() {
        let names = vec!["Shingeki no Kyojin".to_string(), "Attack on Titan".to_string()];
        assert!(good_match("Attack on Titan", &names));
        assert!(good_match("shingeki no kyojin", &names));
        assert!(!good_match("Attack on Titan: Junior High", &names));
        assert!(!good_match("Attack on Titan 2", &names));
        assert_eq!(
            best_match(["Something Else", "Attack On Titan", "Attack on Titan"], &names),
            Some(1)
        );
        assert_eq!(best_match(["Nope"], &names), None);
    }

    #[test]
    fn builds_items_with_names_and_ids() {
        let mut l = list(TrackerId::AniList, Kind::Anime, 16498, "Shingeki no Kyojin", 1, 12.0);
        l.media.english_title = Some("Attack on Titan".into());
        l.alt_titles = vec!["Shingeki no Kyojin".into(), "進撃の巨人".into()];
        let i = from_list(TrackerId::AniList, l);
        assert_eq!(i.key, "anime:anilist:16498");
        assert_eq!(i.names, vec!["Shingeki no Kyojin", "Attack on Titan", "進撃の巨人"]);
        assert_eq!(i.bucket, "Watching");
        assert_eq!(i.links.len(), 1);
    }

    #[test]
    fn merges_the_same_title_across_trackers() {
        let mut a = list(TrackerId::AniList, Kind::Manga, 30013, "One Piece", 1, 1000.0);
        a.media.ids = vec![("anilist".into(), "30013".into()), ("mal".into(), "13".into())];
        let mut m = list(TrackerId::MyAnimeList, Kind::Manga, 13, "One Piece", 2, 1100.0);
        m.media.ids = vec![("mal".into(), "13".into())];
        let k = list(TrackerId::Kitsu, Kind::Manga, 99, "one piece!", 1, 10.0);
        let other = list(TrackerId::Kitsu, Kind::Manga, 7, "Berserk", 1, 10.0);
        let anime = list(TrackerId::AniList, Kind::Anime, 21, "One Piece", 1, 10.0);
        let out = dedupe(
            [
                (TrackerId::AniList, a),
                (TrackerId::MyAnimeList, m),
                (TrackerId::Kitsu, k),
                (TrackerId::Kitsu, other),
                (TrackerId::AniList, anime),
            ]
            .into_iter()
            .map(|(t, l)| from_list(t, l))
            .collect(),
        );
        assert_eq!(out.len(), 3);
        assert_eq!(out[0].links.len(), 3);
        assert_eq!(out[0].progress, 1100.0);
        assert_eq!(out[0].bucket, "Completed");
        assert_eq!(out[1].title, "Berserk");
        assert_eq!(out[2].kind, Kind::Anime);
    }

    #[test]
    fn keeps_titles_with_conflicting_ids_apart() {
        let mut a = list(TrackerId::AniList, Kind::Anime, 1, "Hunter x Hunter", 1, 1.0);
        a.media.ids = vec![("anilist".into(), "1".into())];
        let mut b = list(TrackerId::AniList, Kind::Anime, 2, "Hunter x Hunter", 1, 1.0);
        b.media.ids = vec![("anilist".into(), "2".into())];
        let out = dedupe(vec![from_list(TrackerId::AniList, a), from_list(TrackerId::AniList, b)]);
        assert_eq!(out.len(), 2);
    }
}
