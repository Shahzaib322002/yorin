//! The shared tracker model: ids (the iOS/Android/backup ids), which trackers follow which kind, the stored
//! statuses and scores, the entry every tracker reads and writes, and the errors.

use serde::{Deserialize, Serialize};
use specta::Type;

/// Tracker ids as stored in `manga_sync.sync_id`, `media_track.tracker_id` and backups (iOS `TrackerID`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Type)]
#[serde(rename_all = "lowercase")]
pub enum TrackerId {
    MyAnimeList,
    AniList,
    Kitsu,
    MangaUpdates,
    Simkl,
    Trakt,
}

/// What a title is, for tracker scope and progress units.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Type)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Manga,
    Anime,
    Tv,
    Movie,
}

/// How the user logs in.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Type)]
#[serde(rename_all = "lowercase")]
pub enum LoginKind {
    /// A browser page that redirects back to the app (loopback).
    Browser,
    /// Username and password in the app.
    Password,
    /// A code shown in the app, entered on the tracker's site (Simkl).
    Pin,
}

impl TrackerId {
    pub const ALL: [TrackerId; 6] = [
        TrackerId::AniList,
        TrackerId::MyAnimeList,
        TrackerId::Kitsu,
        TrackerId::MangaUpdates,
        TrackerId::Trakt,
        TrackerId::Simkl,
    ];

    pub fn id(self) -> i64 {
        match self {
            TrackerId::MyAnimeList => 1,
            TrackerId::AniList => 2,
            TrackerId::Kitsu => 3,
            TrackerId::MangaUpdates => 7,
            TrackerId::Simkl => 101,
            TrackerId::Trakt => 7701,
        }
    }

    pub fn from_id(id: i64) -> Option<Self> {
        Self::ALL.into_iter().find(|t| t.id() == id)
    }

    pub fn name(self) -> &'static str {
        match self {
            TrackerId::MyAnimeList => "MyAnimeList",
            TrackerId::AniList => "AniList",
            TrackerId::Kitsu => "Kitsu",
            TrackerId::MangaUpdates => "MangaUpdates",
            TrackerId::Simkl => "Simkl",
            TrackerId::Trakt => "Trakt",
        }
    }

    /// The chip's monogram ("AL").
    pub fn short(self) -> &'static str {
        match self {
            TrackerId::MyAnimeList => "MAL",
            TrackerId::AniList => "AL",
            TrackerId::Kitsu => "KT",
            TrackerId::MangaUpdates => "MU",
            TrackerId::Simkl => "SK",
            TrackerId::Trakt => "TR",
        }
    }

    /// The brand colour behind the monogram (iOS `TrackerID.color`; MangaUpdates gets its orange).
    pub fn color(self) -> &'static str {
        match self {
            TrackerId::MyAnimeList => "#2E52A2",
            TrackerId::AniList => "#02A9FF",
            TrackerId::Kitsu => "#F75239",
            TrackerId::MangaUpdates => "#FF7E1D",
            TrackerId::Simkl => "#1C1C1E",
            TrackerId::Trakt => "#ED1C24",
        }
    }

    pub fn login_kind(self) -> LoginKind {
        match self {
            TrackerId::Kitsu | TrackerId::MangaUpdates => LoginKind::Password,
            TrackerId::Simkl => LoginKind::Pin,
            _ => LoginKind::Browser,
        }
    }

    /// The trackers a title of `kind` uses, in display order: anime only AniList/MAL/Kitsu, movies and TV only
    /// Trakt/Simkl (iOS `TrackerScope`).
    pub fn for_kind(kind: Kind) -> &'static [TrackerId] {
        match kind {
            Kind::Manga => &[
                TrackerId::AniList,
                TrackerId::MyAnimeList,
                TrackerId::Kitsu,
                TrackerId::MangaUpdates,
            ],
            Kind::Anime => &[TrackerId::AniList, TrackerId::MyAnimeList, TrackerId::Kitsu],
            Kind::Tv | Kind::Movie => &[TrackerId::Trakt, TrackerId::Simkl],
        }
    }

    pub fn allows(self, kind: Kind) -> bool {
        Self::for_kind(kind).contains(&self)
    }

    /// The kinds this tracker follows.
    pub fn kinds(self) -> Vec<Kind> {
        [Kind::Manga, Kind::Anime, Kind::Tv, Kind::Movie]
            .into_iter()
            .filter(|k| self.allows(*k))
            .collect()
    }
}

/// Anime, TV and movie statuses as stored in `media_track.status` (the same 1–6 for every tracker, as Android).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub enum WatchStatus {
    Watching = 1,
    Completed = 2,
    OnHold = 3,
    Dropped = 4,
    PlanToWatch = 5,
    Rewatching = 6,
}

impl WatchStatus {
    pub const ORDERED: [WatchStatus; 6] = [
        WatchStatus::Watching,
        WatchStatus::PlanToWatch,
        WatchStatus::Completed,
        WatchStatus::Rewatching,
        WatchStatus::OnHold,
        WatchStatus::Dropped,
    ];

    pub fn from_stored(v: i64) -> Self {
        match v {
            2 => WatchStatus::Completed,
            3 => WatchStatus::OnHold,
            4 => WatchStatus::Dropped,
            5 => WatchStatus::PlanToWatch,
            6 => WatchStatus::Rewatching,
            _ => WatchStatus::Watching,
        }
    }

    pub fn stored(self) -> i64 {
        self as i64
    }

    pub fn title(self, tracker: TrackerId) -> &'static str {
        match self {
            WatchStatus::Watching => "Watching",
            WatchStatus::Completed => "Completed",
            WatchStatus::OnHold if tracker == TrackerId::AniList => "Paused",
            WatchStatus::OnHold => "On hold",
            WatchStatus::Dropped => "Dropped",
            WatchStatus::PlanToWatch => "Plan to watch",
            WatchStatus::Rewatching => "Rewatching",
        }
    }

    pub fn anilist(self) -> &'static str {
        match self {
            WatchStatus::Watching => "CURRENT",
            WatchStatus::Completed => "COMPLETED",
            WatchStatus::OnHold => "PAUSED",
            WatchStatus::Dropped => "DROPPED",
            WatchStatus::PlanToWatch => "PLANNING",
            WatchStatus::Rewatching => "REPEATING",
        }
    }

    pub fn from_anilist(s: &str) -> Option<Self> {
        Self::ORDERED.into_iter().find(|w| w.anilist() == s)
    }
}

/// Manga statuses as J2K stores them per tracker (`manga_sync.status`).
pub mod manga_status {
    use super::TrackerId;

    /// (stored value, title) in J2K's display order.
    pub fn list(tracker: TrackerId) -> Vec<(i64, &'static str)> {
        match tracker {
            TrackerId::MyAnimeList => vec![
                (1, "Reading"),
                (2, "Completed"),
                (3, "On hold"),
                (4, "Dropped"),
                (6, "Plan to read"),
                (7, "Rereading"),
            ],
            TrackerId::Kitsu => vec![
                (1, "Currently reading"),
                (5, "Want to read"),
                (2, "Completed"),
                (3, "On hold"),
                (4, "Dropped"),
            ],
            TrackerId::MangaUpdates => vec![
                (0, "Reading list"),
                (2, "Complete list"),
                (4, "On hold list"),
                (3, "Unfinished list"),
                (1, "Wish list"),
            ],
            _ => vec![
                (1, "Reading"),
                (5, "Plan to read"),
                (2, "Completed"),
                (6, "Rereading"),
                (3, "Paused"),
                (4, "Dropped"),
            ],
        }
    }

    pub fn reading(tracker: TrackerId) -> i64 {
        match tracker {
            TrackerId::MangaUpdates => 0,
            _ => 1,
        }
    }

    pub fn completed(_tracker: TrackerId) -> i64 {
        2
    }

    pub fn planning(tracker: TrackerId) -> i64 {
        match tracker {
            TrackerId::MyAnimeList => 6,
            TrackerId::MangaUpdates => 1,
            _ => 5,
        }
    }

    pub fn paused(tracker: TrackerId) -> i64 {
        match tracker {
            TrackerId::MangaUpdates => 4,
            _ => 3,
        }
    }

    pub fn title(tracker: TrackerId, value: i64) -> &'static str {
        list(tracker)
            .into_iter()
            .find(|(v, _)| *v == value)
            .map(|(_, t)| t)
            .unwrap_or("Reading")
    }
}

/// The statuses the sheet offers for `tracker` on a title of `kind`, as (stored value, title).
pub fn statuses(tracker: TrackerId, kind: Kind) -> Vec<(i64, String)> {
    match kind {
        Kind::Manga => manga_status::list(tracker)
            .into_iter()
            .map(|(v, t)| (v, t.to_string()))
            .collect(),
        Kind::Movie => [WatchStatus::PlanToWatch, WatchStatus::Completed, WatchStatus::Dropped]
            .into_iter()
            .map(|s| (s.stored(), s.title(tracker).to_string()))
            .collect(),
        _ => WatchStatus::ORDERED
            .into_iter()
            .map(|s| (s.stored(), s.title(tracker).to_string()))
            .collect(),
    }
}

pub fn status_title(tracker: TrackerId, kind: Kind, value: i64) -> String {
    match kind {
        Kind::Manga => manga_status::title(tracker, value).to_string(),
        _ => WatchStatus::from_stored(value).title(tracker).to_string(),
    }
}

/// The scores the sheet offers, as (stored value, label). Stored units: AniList manga keeps J2K's POINT_100 value,
/// everything else 0–10 (iOS `MediaTrackRules.scaleUnits`).
pub fn score_choices(tracker: TrackerId, kind: Kind) -> Vec<(f64, String)> {
    let step = if tracker == TrackerId::AniList && kind == Kind::Manga {
        10.0
    } else {
        1.0
    };
    (0..=10)
        .map(|i| (i as f64 * step, if i == 0 { "–".into() } else { i.to_string() }))
        .collect()
}

/// The score on a 0–10 scale for display ("★8").
pub fn score_10(tracker: TrackerId, kind: Kind, stored: f64) -> f64 {
    if tracker == TrackerId::AniList && kind == Kind::Manga {
        stored / 10.0
    } else {
        stored
    }
}

/// One title on one tracker: the columns `manga_sync` and `media_track` share. `progress` is chapters read, episodes
/// seen, a TV season code (`season × 1000 + episode`) or 1 for a watched movie.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct TrackEntry {
    #[specta(type = f64)]
    pub tracker_id: i64,
    /// The tracker's media id (Kitsu: the library entry id, as J2K; Trakt/Simkl: their show/movie id).
    #[specta(type = f64)]
    pub remote_id: i64,
    /// The user's list entry id when the tracker has one.
    #[specta(type = Option<f64>)]
    pub library_id: Option<i64>,
    pub title: String,
    pub progress: f64,
    #[specta(type = f64)]
    pub total: i64,
    #[specta(type = f64)]
    pub status: i64,
    pub score: f64,
    pub remote_url: String,
    #[specta(type = f64)]
    pub start_date: i64,
    #[specta(type = f64)]
    pub finish_date: i64,
    pub private: bool,
    /// When the tracker last changed the entry (ms), 0 when it doesn't say.
    #[specta(type = f64)]
    pub remote_updated_at: i64,
}

impl TrackEntry {
    pub fn tracker(&self) -> Option<TrackerId> {
        TrackerId::from_id(self.tracker_id)
    }

    /// Whether the user-facing fields differ (not title/total/url).
    pub fn differs(&self, other: &TrackEntry) -> bool {
        self.progress != other.progress
            || self.status != other.status
            || self.score != other.score
            || self.start_date != other.start_date
            || self.finish_date != other.finish_date
            || self.private != other.private
    }
}

/// A search result (or a Discover card) on a tracker.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SearchHit {
    #[specta(type = f64)]
    pub tracker_id: i64,
    #[specta(type = f64)]
    pub remote_id: i64,
    pub title: String,
    pub cover_url: Option<String>,
    pub summary: Option<String>,
    /// "TV", "Movie", "Manga", "One-shot", …
    pub format: Option<String>,
    #[specta(type = Option<f64>)]
    pub year: Option<i64>,
    /// Chapters or episodes, 0 when unknown.
    #[specta(type = f64)]
    pub total: i64,
    /// "Releasing", "Finished", …
    pub status: Option<String>,
    pub url: String,
    /// Cross ids where known: ("imdb", "tt…"), ("tmdb", "…"), ("mal", "…"), ("anilist", "…").
    pub ids: Vec<(String, String)>,
    /// AniList's English title, kept only when it differs from `title` (iOS `Recommendation.englishTitle`); shown
    /// instead of it when "English titles" is on. Defaults, so hits cached before it still load.
    #[serde(default)]
    pub english_title: Option<String>,
}

impl SearchHit {
    /// The English title to keep beside `main`: `None` when there is none, or it's the same title apart from case
    /// and surrounding spaces (iOS `RecommendationMapping.englishSubtitle`).
    pub fn english_subtitle(main: &str, english: Option<&str>) -> Option<String> {
        let english = english.map(str::trim).filter(|e| !e.is_empty())?;
        (english.to_lowercase() != main.trim().to_lowercase()).then(|| english.to_string())
    }

    pub fn id_for(&self, provider: &str) -> Option<&str> {
        self.ids.iter().find(|(k, _)| k == provider).map(|(_, v)| v.as_str())
    }
}

/// A logged-in account. Kept as JSON in the OS keychain; only `username` and `user_id` reach the webview.
#[derive(Debug, Clone, PartialEq, Default, Serialize, Deserialize)]
pub struct Session {
    pub access_token: String,
    #[serde(default)]
    pub refresh_token: String,
    /// Expiry (ms since the epoch), 0 when the token doesn't expire or the tracker doesn't say.
    #[serde(default)]
    pub expires_at: i64,
    #[serde(default)]
    pub user_id: String,
    #[serde(default)]
    pub username: String,
    /// Tracker extras (AniList's score format, …).
    #[serde(default)]
    pub extra: serde_json::Map<String, serde_json::Value>,
}

impl Session {
    pub fn expired(&self, now: i64) -> bool {
        // Refresh a minute early.
        self.expires_at > 0 && now + 60_000 >= self.expires_at
    }
}

#[derive(Debug, Clone, PartialEq, thiserror::Error)]
pub enum TrackError {
    /// Offline, DNS, timeout, 5xx: retried later.
    #[error("{0}")]
    Network(String),
    /// The token was refused (HTTP 401). The caller refreshes once, then reports `LoginExpired`.
    #[error("The tracker refused the login")]
    Unauthorized,
    #[error("{0} login expired. Log in again in Settings › Tracking.")]
    LoginExpired(String),
    #[error("Log in to this tracker in Settings › Tracking first.")]
    NotLoggedIn,
    #[error("{0} is busy (too many requests). Try again in a minute.")]
    RateLimited(String),
    #[error("{0}")]
    Api(String),
    /// The desktop client id for a browser login isn't set (see the README, "Tracker clients").
    #[error("{0}")]
    NotConfigured(String),
}

/// How a failed push is handled (iOS `MediaTrackFailure`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Type)]
#[serde(rename_all = "lowercase")]
pub enum FailureClass {
    /// Queued and retried with backoff.
    Transient,
    /// Failed until the user logs in again.
    Login,
    /// The tracker refused it; failed until the user retries.
    Rejected,
}

impl TrackError {
    pub fn class(&self) -> FailureClass {
        match self {
            TrackError::Network(_) | TrackError::RateLimited(_) => FailureClass::Transient,
            TrackError::Unauthorized | TrackError::LoginExpired(_) | TrackError::NotLoggedIn => FailureClass::Login,
            TrackError::NotConfigured(_) => FailureClass::Login,
            TrackError::Api(text) => {
                let lowered = text.to_lowercase();
                let transient = ["offline", "timed out", "http 5", "connection"];
                if transient.iter().any(|t| lowered.contains(t)) {
                    FailureClass::Transient
                } else {
                    FailureClass::Rejected
                }
            }
        }
    }
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// `YYYY-MM-DD` (UTC) for a ms timestamp, None for 0.
pub fn iso_date(ms: i64) -> Option<String> {
    if ms <= 0 {
        return None;
    }
    let (y, m, d) = civil_from_days(ms.div_euclid(86_400_000));
    Some(format!("{y:04}-{m:02}-{d:02}"))
}

/// ms at UTC midnight of `YYYY-MM-DD` (or a longer ISO string), 0 when it doesn't parse.
pub fn ms_from_iso(s: &str) -> i64 {
    day_ms(s).unwrap_or(0)
}

fn day_ms(s: &str) -> Option<i64> {
    let mut it = s.get(..10).unwrap_or(s).split('-');
    let (y, m, d) = (it.next()?, it.next()?, it.next()?);
    let (Ok(y), Ok(m), Ok(d)) = (y.parse::<i64>(), m.parse::<i64>(), d.parse::<i64>()) else {
        return None;
    };
    Some(days_from_civil(y, m, d) * 86_400_000)
}

/// ms for an ISO timestamp with time (`2024-05-01T10:20:30.000Z`), seconds precision, UTC only.
pub fn ms_from_iso_datetime(s: &str) -> i64 {
    let Some(day) = day_ms(s) else {
        return 0;
    };
    let time = s.get(11..19).unwrap_or("00:00:00");
    let mut parts = time.split(':').map(|p| p.parse::<i64>().unwrap_or(0));
    let (h, m, sec) = (
        parts.next().unwrap_or(0),
        parts.next().unwrap_or(0),
        parts.next().unwrap_or(0),
    );
    day + ((h * 60 + m) * 60 + sec) * 1000
}

// Howard Hinnant's civil calendar algorithms.
fn civil_from_days(z: i64) -> (i64, i64, i64) {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (if m <= 2 { y + 1 } else { y }, m, d)
}

fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y.rem_euclid(400);
    let mp = if m > 2 { m - 3 } else { m + 9 };
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ids_round_trip_and_scope() {
        for t in TrackerId::ALL {
            assert_eq!(TrackerId::from_id(t.id()), Some(t));
        }
        assert_eq!(TrackerId::Trakt.id(), 7701);
        assert!(!TrackerId::Trakt.allows(Kind::Anime));
        assert!(!TrackerId::AniList.allows(Kind::Movie));
        assert!(!TrackerId::MangaUpdates.allows(Kind::Anime));
        assert!(TrackerId::Simkl.allows(Kind::Movie));
    }

    #[test]
    fn dates() {
        assert_eq!(iso_date(ms_from_iso("2023-09-29")).as_deref(), Some("2023-09-29"));
        assert_eq!(ms_from_iso("1970-01-02"), 86_400_000);
        assert_eq!(ms_from_iso("nope"), 0);
        assert_eq!(ms_from_iso_datetime("1970-01-01T00:01:01.000Z"), 61_000);
        assert_eq!(iso_date(0), None);
    }

    #[test]
    fn failure_classes() {
        assert_eq!(TrackError::Network("x".into()).class(), FailureClass::Transient);
        assert_eq!(TrackError::Unauthorized.class(), FailureClass::Login);
        assert_eq!(TrackError::Api("Invalid status".into()).class(), FailureClass::Rejected);
    }
}
