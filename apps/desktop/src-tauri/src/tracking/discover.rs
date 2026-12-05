//! Discover per mode (plan §5): AniList for anime and manga (trending, the season, upcoming, top), Trakt for movies
//! and TV (trending, anticipated, your recommendations), TMDB with the user's own key, the airing schedule, and
//! "Because you watched/read X". Lists are cached 6 h in `desktop_discover_cache`, so a second visit is instant and
//! an offline one still shows the last rows.

use std::sync::Arc;

use serde::{Deserialize, Serialize};
use specta::Type;
use tauri::State;
use yorin_db::track as tdb;
use yorin_track::{
    anilist::{self, Airing, Browse},
    discover as tdiscover,
    model::{now_ms, Kind, SearchHit, TrackerId},
};

use super::TrackingState;
use crate::{commands::AppError, manga::protocol::img_url, media::commands::MediaCard};

type St<'a> = State<'a, Arc<TrackingState>>;

const TTL: i64 = 6 * 3_600_000;
const SCHEDULE_TTL: i64 = 3_600_000;
pub const TMDB_ACCOUNT: &str = "discover/tmdb-key";

/// A Discover card: what to show and how it opens. Movies and shows with an IMDb id open as a Cinemeta title
/// (`card`); anime and manga open a search of the user's sources (`query`).
#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct DiscoverCard {
    pub title: String,
    /// AniList's English title when it differs from `title`; the UI shows it instead with "English titles" on.
    pub english_title: Option<String>,
    pub cover: Option<String>,
    pub year: Option<f64>,
    pub caption: Option<String>,
    pub summary: Option<String>,
    pub kind: Kind,
    pub card: Option<MediaCard>,
    pub query: String,
    pub url: String,
    pub because: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct DiscoverRow {
    pub id: String,
    pub title: String,
    pub caption: Option<String>,
    pub items: Vec<DiscoverCard>,
}

#[derive(Debug, Clone, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct AiringSlot {
    /// ms since the epoch.
    pub at: f64,
    pub episode: u32,
    pub item: DiscoverCard,
}

fn card(hit: &SearchHit, kind: Kind, because: Option<String>) -> DiscoverCard {
    let mut caption = vec![];
    if let Some(f) = hit.format.as_deref().filter(|f| !f.is_empty()) {
        caption.push(f.to_string());
    }
    if let Some(y) = hit.year {
        caption.push(y.to_string());
    }
    if hit.total > 0 && matches!(kind, Kind::Anime | Kind::Manga) {
        caption.push(format!(
            "{} {}",
            hit.total,
            if kind == Kind::Manga { "ch" } else { "eps" }
        ));
    }
    let media_card = match (kind, hit.id_for("imdb")) {
        (Kind::Tv | Kind::Movie, Some(imdb)) => {
            let skind = if kind == Kind::Movie { "movie" } else { "series" };
            Some(MediaCard {
                provider: "stremio".into(),
                url: yorin_stremio::library::entry_url(skind, imdb),
                title: hit.title.clone(),
                kind: if kind == Kind::Movie {
                    yorin_db::media::MediaKind::Movie
                } else {
                    yorin_db::media::MediaKind::Tv
                },
                thumbnail_url: img_url(hit.cover_url.as_deref()),
                year: hit.year.map(|y| y as f64),
                media_id: None,
                in_library: false,
                caption: None,
            })
        }
        _ => None,
    };
    DiscoverCard {
        title: hit.title.clone(),
        english_title: hit.english_title.clone(),
        cover: img_url(hit.cover_url.as_deref()),
        year: hit.year.map(|y| y as f64),
        caption: (!caption.is_empty()).then(|| caption.join(" · ")),
        summary: hit.summary.clone(),
        kind,
        card: media_card,
        query: hit.title.clone(),
        url: hit.url.clone(),
        because,
    }
}

/// The cache key under the current shape of what's cached. Bumped when `SearchHit` gains a field (v2: English
/// titles), so older lists are fetched again rather than shown without it (iOS `anilist_recommendations_v2`).
fn cache_key(key: &str) -> String {
    format!("v2:{key}")
}

impl TrackingState {
    fn cached<T: for<'de> Deserialize<'de>>(&self, key: &str, ttl: i64) -> Option<T> {
        let json = tdb::cache_get(&self.conn(), &cache_key(key), ttl, now_ms())
            .ok()
            .flatten()?;
        serde_json::from_str(&json).ok()
    }

    fn stale<T: for<'de> Deserialize<'de>>(&self, key: &str) -> Option<T> {
        let json = tdb::cache_get_stale(&self.conn(), &cache_key(key)).ok().flatten()?;
        serde_json::from_str(&json).ok()
    }

    fn store<T: Serialize>(&self, key: &str, v: &T) {
        if let Ok(json) = serde_json::to_string(v) {
            let _ = tdb::cache_put(&self.conn(), &cache_key(key), &json, now_ms());
        }
    }

    /// A list from the cache, or fetched and cached; on a network failure the last copy, however old.
    async fn hits<F>(&self, key: &str, fetch: F) -> Vec<SearchHit>
    where
        F: std::future::Future<Output = yorin_track::Result<Vec<SearchHit>>>,
    {
        if let Some(v) = self.cached::<Vec<SearchHit>>(key, TTL) {
            return v;
        }
        match fetch.await {
            Ok(v) if !v.is_empty() => {
                self.store(key, &v);
                v
            }
            _ => self.stale(key).unwrap_or_default(),
        }
    }

    pub fn tmdb_key(&self) -> Option<String> {
        use crate::media::Secrets;
        crate::media::Keychain.get(TMDB_ACCOUNT).filter(|k| !k.is_empty())
    }
}

fn season_now() -> (&'static str, i64) {
    let days = now_ms() / 86_400_000;
    // Civil month from days since the epoch (good enough for a season pick).
    let date = yorin_track::model::iso_date(days * 86_400_000 + 1).unwrap_or_default();
    let year: i64 = date.get(..4).and_then(|y| y.parse().ok()).unwrap_or(2026);
    let month: i64 = date.get(5..7).and_then(|m| m.parse().ok()).unwrap_or(1);
    let season = match month {
        1..=3 => "WINTER",
        4..=6 => "SPRING",
        7..=9 => "SUMMER",
        _ => "FALL",
    };
    (season, year)
}

fn season_title(s: &str, y: i64) -> String {
    let name = match s {
        "WINTER" => "Winter",
        "SPRING" => "Spring",
        "SUMMER" => "Summer",
        _ => "Fall",
    };
    format!("{name} {y}")
}

fn row(id: &str, title: &str, caption: Option<String>, kind: Kind, hits: &[SearchHit]) -> Option<DiscoverRow> {
    (!hits.is_empty()).then(|| DiscoverRow {
        id: id.into(),
        title: title.into(),
        caption,
        items: hits.iter().map(|h| card(h, kind, None)).collect(),
    })
}

/// Search's "Popular anime" row and its "Show all" grid: AniList's trending titles for `anime` or `manga`, one
/// 1-based page of 30 at a time (cached like the Discover rows).
#[tauri::command]
#[specta::specta]
pub async fn discover_trending(state: St<'_>, mode: String, page: u32) -> Result<Vec<DiscoverCard>, AppError> {
    let kind = if mode == "manga" { Kind::Manga } else { Kind::Anime };
    let page = i64::from(page.max(1));
    let ctx = state.ctx();
    let hits = state
        .hits(
            &format!("al:{mode}:trending:p{page}"),
            anilist::browse(
                &ctx,
                kind,
                &Browse {
                    sort: "TRENDING_DESC",
                    per_page: 30,
                    page,
                    ..Default::default()
                },
            ),
        )
        .await;
    Ok(hits.iter().map(|h| card(h, kind, None)).collect())
}

/// The Discover rows for a mode (`manga`, `anime`, `movies`).
#[tauri::command]
#[specta::specta]
pub async fn discover_rows(state: St<'_>, mode: String) -> Result<Vec<DiscoverRow>, AppError> {
    let ctx = state.ctx();
    let mut rows = vec![];
    match mode.as_str() {
        "anime" | "manga" => {
            let kind = if mode == "anime" { Kind::Anime } else { Kind::Manga };
            let trending = state
                .hits(
                    &format!("al:{mode}:trending"),
                    anilist::browse(
                        &ctx,
                        kind,
                        &Browse {
                            sort: "TRENDING_DESC",
                            ..Default::default()
                        },
                    ),
                )
                .await;
            rows.extend(row("trending", "Trending now", Some("AniList".into()), kind, &trending));
            if kind == Kind::Anime {
                let (season, year) = season_now();
                let current = state
                    .hits(
                        &format!("al:anime:season:{season}{year}"),
                        anilist::browse(
                            &ctx,
                            kind,
                            &Browse {
                                sort: "POPULARITY_DESC",
                                season: Some((season, year)),
                                ..Default::default()
                            },
                        ),
                    )
                    .await;
                rows.extend(row(
                    "season",
                    "This season",
                    Some(season_title(season, year)),
                    kind,
                    &current,
                ));
                let upcoming = state
                    .hits(
                        "al:anime:upcoming",
                        anilist::browse(
                            &ctx,
                            kind,
                            &Browse {
                                sort: "POPULARITY_DESC",
                                status: Some("NOT_YET_RELEASED"),
                                ..Default::default()
                            },
                        ),
                    )
                    .await;
                rows.extend(row(
                    "upcoming",
                    "Coming soon",
                    Some("Most anticipated".into()),
                    kind,
                    &upcoming,
                ));
            } else {
                let popular = state
                    .hits(
                        "al:manga:popular",
                        anilist::browse(
                            &ctx,
                            kind,
                            &Browse {
                                sort: "POPULARITY_DESC",
                                status: Some("RELEASING"),
                                ..Default::default()
                            },
                        ),
                    )
                    .await;
                rows.extend(row(
                    "popular",
                    "Popular right now",
                    Some("Releasing".into()),
                    kind,
                    &popular,
                ));
            }
            let top = state
                .hits(
                    &format!("al:{mode}:top"),
                    anilist::browse(
                        &ctx,
                        kind,
                        &Browse {
                            sort: "SCORE_DESC",
                            ..Default::default()
                        },
                    ),
                )
                .await;
            rows.extend(row(
                "top",
                "All-time favourites",
                Some("Top rated on AniList".into()),
                kind,
                &top,
            ));
        }
        _ => {
            let session = state.session(TrackerId::Trakt);
            for (id, title, kind, list) in [
                ("trending-shows", "Trending shows", Kind::Tv, "trending"),
                ("trending-movies", "Trending movies", Kind::Movie, "trending"),
                ("anticipated-movies", "Anticipated movies", Kind::Movie, "anticipated"),
            ] {
                let hits = state
                    .hits(
                        &format!("trakt:{id}"),
                        yorin_track::trakt::discover(&ctx, None, kind, list),
                    )
                    .await;
                rows.extend(row(id, title, Some("Trakt".into()), kind, &hits));
            }
            if let Some(s) = session.as_ref() {
                for (id, kind) in [("recs-shows", Kind::Tv), ("recs-movies", Kind::Movie)] {
                    let hits = state
                        .hits(
                            &format!("trakt:{id}:{}", s.user_id),
                            yorin_track::trakt::discover(&ctx, Some(s), kind, "recommendations"),
                        )
                        .await;
                    let title = if kind == Kind::Tv {
                        "Recommended shows"
                    } else {
                        "Recommended movies"
                    };
                    rows.extend(row(id, title, Some("For you on Trakt".into()), kind, &hits));
                }
            }
            if let Some(key) = state.tmdb_key() {
                let hits = state
                    .hits(
                        "tmdb:upcoming",
                        tdiscover::tmdb_list(&ctx, &key, Kind::Movie, "movie/upcoming"),
                    )
                    .await;
                // TMDB has no IMDb id in lists: these open the TMDB page until matched.
                rows.extend(row(
                    "tmdb-upcoming",
                    "In cinemas soon",
                    Some("TMDB".into()),
                    Kind::Movie,
                    &hits,
                ));
            }
        }
    }
    Ok(rows)
}

/// Anime airing from `from` (ms) for `days` days, soonest first (AniList schedule, cached 1 h).
#[tauri::command]
#[specta::specta]
pub async fn discover_schedule(state: St<'_>, from: f64, days: u32) -> Result<Vec<AiringSlot>, AppError> {
    let from_s = (from as i64) / 1000;
    let to_s = from_s + i64::from(days.clamp(1, 8)) * 86_400;
    let key = format!("al:schedule:{}:{}", from_s / 3600, days);
    let list: Vec<Airing> = match state.cached(&key, SCHEDULE_TTL) {
        Some(v) => v,
        None => match anilist::schedule(&state.ctx(), from_s, to_s).await {
            Ok(v) => {
                state.store(&key, &v);
                v
            }
            Err(e) => state.stale(&key).ok_or(e)?,
        },
    };
    Ok(list
        .iter()
        .map(|a| AiringSlot {
            at: (a.airing_at * 1000) as f64,
            episode: a.episode as u32,
            item: card(&a.media, Kind::Anime, None),
        })
        .collect())
}

/// "Because you watched/read X": recommendations seeded by the most recent tracked titles of the mode (AniList for
/// anime and manga, Trakt related titles for movies and TV), library titles removed.
#[tauri::command]
#[specta::specta]
pub async fn discover_because(state: St<'_>, mode: String) -> Result<Vec<DiscoverCard>, AppError> {
    let titles = tdb::tracked_titles(&state.conn())?;
    let want = |k: Kind| match mode.as_str() {
        "manga" => k == Kind::Manga,
        "anime" => k == Kind::Anime,
        _ => matches!(k, Kind::Tv | Kind::Movie),
    };
    let mut seeds: Vec<(i64, String, Kind, TrackerId, i64, String)> = vec![];
    for t in &titles {
        let kind = if t.owner == "manga" {
            Kind::Manga
        } else {
            super::kind_of_media(t.media_kind)
        };
        let Some(tracker) = TrackerId::from_id(t.track.tracker_id) else {
            continue;
        };
        let usable = matches!(
            (kind, tracker),
            (Kind::Manga | Kind::Anime, TrackerId::AniList) | (Kind::Tv | Kind::Movie, TrackerId::Trakt)
        );
        if !want(kind) || !usable || seeds.iter().any(|s| s.1 == t.title) {
            continue;
        }
        let liked = t.track.score >= 7.0 || t.track.status == 2 || t.last_activity > 0;
        if liked {
            let slug = t.track.remote_url.rsplit('/').next().unwrap_or_default().to_string();
            seeds.push((
                t.last_activity.max(t.track.finish_date),
                t.title.clone(),
                kind,
                tracker,
                t.track.remote_id,
                slug,
            ));
        }
    }
    seeds.sort_by_key(|s| std::cmp::Reverse(s.0));
    seeds.truncate(4);
    let ctx = state.ctx();
    let mut lists = vec![];
    let mut kinds = std::collections::HashMap::new();
    for (_, title, kind, tracker, remote_id, slug) in &seeds {
        let key = format!("because:{}:{remote_id}", tracker.id());
        let hits = if *tracker == TrackerId::AniList {
            state
                .hits(&key, anilist::recommendations(&ctx, *kind, *remote_id))
                .await
        } else {
            let id = if slug.is_empty() {
                remote_id.to_string()
            } else {
                slug.clone()
            };
            state.hits(&key, yorin_track::trakt::related(&ctx, *kind, &id)).await
        };
        kinds.insert(title.clone(), *kind);
        lists.push((title.clone(), hits));
    }
    let owned: Vec<String> = titles.iter().map(|t| t.title.clone()).collect();
    Ok(tdiscover::because(lists, &owned, 24)
        .into_iter()
        .map(|b| {
            let kind = kinds.get(&b.because).copied().unwrap_or(Kind::Anime);
            card(&b.media, kind, Some(b.because))
        })
        .collect())
}

#[tauri::command]
#[specta::specta]
pub async fn discover_tmdb_key_set(state: St<'_>) -> Result<bool, AppError> {
    Ok(state.tmdb_key().is_some())
}

/// Stores (or clears) the user's own TMDB v3 key in the keychain.
#[tauri::command]
#[specta::specta]
pub async fn discover_set_tmdb_key(key: Option<String>) -> Result<(), AppError> {
    use crate::media::Secrets;
    crate::media::Keychain.set(TMDB_ACCOUNT, key.as_deref().map(str::trim).filter(|k| !k.is_empty()));
    Ok(())
}
