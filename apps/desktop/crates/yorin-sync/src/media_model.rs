//! What one device tells the others about watching (anime, TV, movies), as iOS `MediaSyncModels.swift` defines
//! it and `docs/media-sync.md` documents it. The same rules and encoding as the manga snapshot.

use std::collections::BTreeMap;

use serde::Serialize;
use serde_json::Value;

use crate::json::{as_arr, as_obj, boolean, double, int, opt, opt_int, opt_string, req, string, DResult, Obj, J};
use crate::model::{
    decode_list, decode_stamped, put_unless_zero, Millis, Stamped, SyncCategory, SyncLibraryState, SyncPositionDevice,
    SyncValue,
};

/// Cross-device identity of a media entry: its source and URL (`MediaSyncKey`). Stremio items share one fixed
/// synthetic source id, so they match across devices too.
#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize)]
pub struct MediaSyncKey {
    pub source: i64,
    pub url: String,
}

impl MediaSyncKey {
    /// As `media_sync_changes.key` stores it: `source_id \n url`.
    pub fn stored(&self) -> String {
        format!("{}\n{}", self.source, self.url)
    }
}

/// What a device needs to create an episode it doesn't have yet (`MediaSyncEpisodeInfo`; every key required).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct MediaSyncEpisodeInfo {
    pub name: String,
    pub number: f64,
    pub season: f64,
    pub source_order: i64,
    pub date_upload: Millis,
}

impl MediaSyncEpisodeInfo {
    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("n", J::str(&self.name));
        o.put("e", J::Double(self.number));
        o.put("s", J::Double(self.season));
        o.put("o", J::Int(self.source_order));
        o.put("d", J::Int(self.date_upload));
        o.done()
    }

    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "episode info")?;
        Ok(Self {
            name: string(req(o, "n")?, "n")?,
            number: double(req(o, "e")?, "e")?,
            season: double(req(o, "s")?, "s")?,
            source_order: int(req(o, "o")?, "o")?,
            date_upload: int(req(o, "d")?, "d")?,
        })
    }
}

/// An episode's watch state and history (`MediaSyncEpisode`).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct MediaSyncEpisode {
    pub url: String,
    pub info: Option<MediaSyncEpisodeInfo>,
    /// Last writer wins; on a tie seen beats unseen. Never touched publishes time 0, so a seen anywhere lands.
    pub seen: Stamped<bool>,
    pub bookmark: Stamped<bool>,
    /// Milliseconds into the episode.
    pub position: Stamped<i64>,
    /// Where `position` was set; it travels with it.
    pub position_device: Option<SyncPositionDevice>,
    /// Episode length in milliseconds, the largest any device measured (0 unknown).
    pub duration_ms: Millis,
    pub last_seen: Millis,
    pub watch_ms: Millis,
    pub history_cleared: Millis,
}

impl MediaSyncEpisode {
    pub fn new(url: &str) -> Self {
        Self {
            url: url.to_owned(),
            info: None,
            seen: Stamped::unset(false),
            bookmark: Stamped::unset(false),
            position: Stamped::unset(0),
            position_device: None,
            duration_ms: 0,
            last_seen: 0,
            watch_ms: 0,
            history_cleared: 0,
        }
    }

    /// The history the merged values leave: none if it was cleared after the last watch.
    pub fn has_history(&self) -> bool {
        self.last_seen > 0 && self.last_seen > self.history_cleared
    }

    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("u", J::str(&self.url));
        o.put_opt("i", self.info.as_ref().map(MediaSyncEpisodeInfo::to_j));
        self.seen.encode_unless(&mut o, "w", &false);
        self.bookmark.encode_unless(&mut o, "b", &false);
        self.position.encode_unless(&mut o, "p", &0);
        o.put_opt("pd", self.position_device.as_ref().map(SyncPositionDevice::to_j));
        put_unless_zero(&mut o, "du", self.duration_ms);
        put_unless_zero(&mut o, "h", self.last_seen);
        put_unless_zero(&mut o, "ht", self.watch_ms);
        put_unless_zero(&mut o, "hc", self.history_cleared);
        o.done()
    }

    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "episode")?;
        Ok(Self {
            url: string(req(o, "u")?, "u")?,
            info: opt(o, "i").map(MediaSyncEpisodeInfo::from_j).transpose()?,
            seen: Stamped::decode_or(o, "w", false)?,
            bookmark: Stamped::decode_or(o, "b", false)?,
            position: Stamped::decode_or(o, "p", 0)?,
            position_device: SyncPositionDevice::lenient(o.get("pd")),
            duration_ms: opt_int(o, "du")?.unwrap_or(0),
            last_seen: opt_int(o, "h")?.unwrap_or(0),
            watch_ms: opt_int(o, "ht")?.unwrap_or(0),
            history_cleared: opt_int(o, "hc")?.unwrap_or(0),
        })
    }
}

/// Which entry on a tracker; tokens never leave the device (`MediaSyncTrackLink`).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct MediaSyncTrackLink {
    pub remote_id: i64,
    pub library_id: Option<i64>,
    pub title: String,
    pub url: String,
    pub total_episodes: i64,
    pub is_private: bool,
}

impl MediaSyncTrackLink {
    pub(crate) fn empty() -> Self {
        Self {
            remote_id: 0,
            library_id: None,
            title: String::new(),
            url: String::new(),
            total_episodes: 0,
            is_private: false,
        }
    }
}

impl SyncValue for MediaSyncTrackLink {
    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("r", J::Int(self.remote_id));
        o.put_opt("l", self.library_id.map(J::Int));
        o.put("t", J::str(&self.title));
        o.put("u", J::str(&self.url));
        o.put("n", J::Int(self.total_episodes));
        o.put("p", J::Bool(self.is_private));
        o.done()
    }
    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "media track link")?;
        Ok(Self {
            remote_id: int(req(o, "r")?, "r")?,
            library_id: opt_int(o, "l")?,
            title: string(req(o, "t")?, "t")?,
            url: string(req(o, "u")?, "u")?,
            total_episodes: int(req(o, "n")?, "n")?,
            is_private: boolean(req(o, "p")?, "p")?,
        })
    }
}

/// A media tracker entry (`media_track`), by tracker id (`MediaSyncTrack`; every key required).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct MediaSyncTrack {
    pub tracker_id: i64,
    pub link: Stamped<MediaSyncTrackLink>,
    pub status: Stamped<i64>,
    pub score: Stamped<f64>,
    pub progress: Stamped<f64>,
    /// Start and finish dates in milliseconds, as `[start, finish]`.
    pub dates: Stamped<Vec<i64>>,
    pub deleted: Stamped<bool>,
}

impl MediaSyncTrack {
    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("id", J::Int(self.tracker_id));
        o.put("l", self.link.to_j());
        o.put("s", self.status.to_j());
        o.put("sc", self.score.to_j());
        o.put("p", self.progress.to_j());
        o.put("d", self.dates.to_j());
        o.put("x", self.deleted.to_j());
        o.done()
    }

    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "media track")?;
        Ok(Self {
            tracker_id: int(req(o, "id")?, "id")?,
            link: decode_stamped(o, "l")?,
            status: decode_stamped(o, "s")?,
            score: decode_stamped(o, "sc")?,
            progress: decode_stamped(o, "p")?,
            dates: decode_stamped(o, "d")?,
            deleted: decode_stamped(o, "x")?,
        })
    }
}

/// One media entry (`MediaSyncEntry`).
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct MediaSyncEntry {
    pub key: MediaSyncKey,
    /// 0 anime, 1 TV, 2 movie, 3 other.
    pub kind: i64,
    pub title: String,
    pub thumbnail_url: Option<String>,
    pub background_url: Option<String>,
    pub year: Option<i64>,
    /// `media_external_id` (mal, anilist, imdb, tmdb, ...), merged as a union.
    pub external_ids: BTreeMap<String, String>,
    pub library: Stamped<SyncLibraryState>,
    pub episode_flags: Stamped<i64>,
    pub viewer_flags: Stamped<i64>,
    /// Media category ids (`media_category.sync_uuid`), sorted.
    pub categories: Stamped<Vec<String>>,
    pub tracks: Vec<MediaSyncTrack>,
    pub episodes: Vec<MediaSyncEpisode>,
}

impl MediaSyncEntry {
    pub fn new(key: MediaSyncKey) -> Self {
        Self {
            key,
            kind: 0,
            title: String::new(),
            thumbnail_url: None,
            background_url: None,
            year: None,
            external_ids: BTreeMap::new(),
            library: SyncLibraryState::none(),
            episode_flags: Stamped::unset(0),
            viewer_flags: Stamped::unset(0),
            categories: Stamped::unset(Vec::new()),
            tracks: Vec::new(),
            episodes: Vec::new(),
        }
    }

    fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("s", J::Int(self.key.source));
        o.put("u", J::str(&self.key.url));
        if self.kind != 0 {
            o.put("k", J::Int(self.kind));
        }
        o.put("t", J::str(&self.title));
        o.put_opt("th", self.thumbnail_url.as_deref().map(J::str));
        o.put_opt("bg", self.background_url.as_deref().map(J::str));
        o.put_opt("y", self.year.map(J::Int));
        if !self.external_ids.is_empty() {
            o.put(
                "ids",
                J::Obj(self.external_ids.iter().map(|(k, v)| (k.clone(), J::str(v))).collect()),
            );
        }
        o.put("l", self.library.to_j());
        self.episode_flags.encode_unless(&mut o, "ef", &0);
        self.viewer_flags.encode_unless(&mut o, "v", &0);
        self.categories.encode_unless(&mut o, "c", &Vec::new());
        if !self.tracks.is_empty() {
            o.put("tr", J::Arr(self.tracks.iter().map(MediaSyncTrack::to_j).collect()));
        }
        if !self.episodes.is_empty() {
            o.put("ep", J::Arr(self.episodes.iter().map(MediaSyncEpisode::to_j).collect()));
        }
        o.done()
    }

    fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "media")?;
        let mut external_ids = BTreeMap::new();
        if let Some(ids) = opt(o, "ids") {
            for (k, v) in as_obj(ids, "ids")? {
                external_ids.insert(k.clone(), string(v, "ids")?);
            }
        }
        Ok(Self {
            key: MediaSyncKey {
                source: int(req(o, "s")?, "s")?,
                url: string(req(o, "u")?, "u")?,
            },
            kind: opt_int(o, "k")?.unwrap_or(0),
            title: opt_string(o, "t")?.unwrap_or_default(),
            thumbnail_url: opt_string(o, "th")?,
            background_url: opt_string(o, "bg")?,
            year: opt_int(o, "y")?,
            external_ids,
            library: Stamped::decode_or(o, "l", SyncLibraryState::none().value)?,
            episode_flags: Stamped::decode_or(o, "ef", 0)?,
            viewer_flags: Stamped::decode_or(o, "v", 0)?,
            categories: Stamped::decode_or(o, "c", Vec::new())?,
            tracks: decode_list(o, "tr", MediaSyncTrack::from_j)?,
            episodes: decode_list(o, "ep", MediaSyncEpisode::from_j)?,
        })
    }
}

/// One device's media categories and entries (`MediaSyncSnapshot`).
#[derive(Debug, Clone, PartialEq, Default, Serialize)]
pub struct MediaSyncSnapshot {
    /// Media categories; `sort` is unused (always "").
    pub categories: Vec<SyncCategory>,
    pub media: Vec<MediaSyncEntry>,
}

impl MediaSyncSnapshot {
    pub fn is_empty(&self) -> bool {
        self.categories.is_empty() && self.media.is_empty()
    }

    pub(crate) fn to_j(&self) -> J {
        let mut o = Obj::new();
        o.put("c", J::Arr(self.categories.iter().map(SyncCategory::to_j).collect()));
        o.put("m", J::Arr(self.media.iter().map(MediaSyncEntry::to_j).collect()));
        o.done()
    }

    pub(crate) fn from_j(value: &Value) -> DResult<Self> {
        let o = as_obj(value, "media snapshot")?;
        Ok(Self {
            categories: as_arr(req(o, "c")?, "c")?
                .iter()
                .map(SyncCategory::from_j)
                .collect::<DResult<_>>()?,
            media: as_arr(req(o, "m")?, "m")?
                .iter()
                .map(MediaSyncEntry::from_j)
                .collect::<DResult<_>>()?,
        })
    }
}
