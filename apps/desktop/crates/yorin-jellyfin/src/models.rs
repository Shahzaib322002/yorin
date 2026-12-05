//! Parsing and mapping of server answers (`docs/MEDIA_SERVERS.md`, Shared rules). Everything reads loosely from
//! `serde_json::Value`: a field that's missing or the wrong type is skipped, never an error.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use yorin_media_core::{MediaStream, StreamContainer, StreamKind, SubtitleRef};

use crate::paths;

pub(crate) fn text(v: &Value, key: &str) -> Option<String> {
    match v.get(key)? {
        Value::String(s) if !s.trim().is_empty() => Some(s.trim().to_string()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn int(v: &Value, key: &str) -> Option<i64> {
    let x = v.get(key)?;
    x.as_i64().or_else(|| x.as_f64().map(|f| f as i64))
}

fn items(v: &Value) -> &[Value] {
    match v {
        Value::Array(a) => a,
        _ => v
            .get("Items")
            .and_then(Value::as_array)
            .map(Vec::as_slice)
            .unwrap_or(&[]),
    }
}

fn image_tag(v: &Value, kind: &str) -> Option<String> {
    v.get("ImageTags").and_then(|t| text(t, kind))
}

/// Jellyfin time is in ticks of 100 ns.
pub fn ticks_to_ms(ticks: i64) -> i64 {
    ticks / 10_000
}

pub fn ms_to_ticks(ms: i64) -> i64 {
    ms * 10_000
}

/// An ISO date (`2021-09-03T00:00:00.0000000Z`) as UTC epoch ms, read from its first 19 characters.
pub fn date_ms(raw: &str) -> Option<i64> {
    let s = raw.get(..19)?;
    let num = |a: usize, b: usize| s.get(a..b)?.parse::<i64>().ok();
    let (y, mo, d) = (num(0, 4)?, num(5, 7)?, num(8, 10)?);
    let (h, mi, se) = (num(11, 13)?, num(14, 16)?, num(17, 19)?);
    if !(1..=12).contains(&mo) || !(1..=31).contains(&d) {
        return None;
    }
    // Days from the civil date (Howard Hinnant's algorithm).
    let y2 = if mo <= 2 { y - 1 } else { y };
    let era = y2.div_euclid(400);
    let yoe = y2 - era * 400;
    let m = if mo > 2 { mo - 3 } else { mo + 9 };
    let doy = (153 * m + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    Some(((days * 24 + h) * 60 + mi) * 60_000 + se * 1000)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Movie,
    Tv,
}

/// A library the user can browse (`/Users/{u}/Views`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Library {
    pub id: String,
    pub name: String,
    pub collection_type: Option<String>,
}

/// Movies, shows, home videos, mixed folders; never music, books, photos, playlists or live TV.
pub fn libraries(v: &Value) -> Vec<Library> {
    items(v)
        .iter()
        .filter_map(|it| {
            let kind = text(it, "CollectionType").map(|c| c.to_lowercase());
            if !matches!(
                kind.as_deref(),
                None | Some("movies" | "tvshows" | "homevideos" | "mixed")
            ) {
                return None;
            }
            Some(Library {
                id: text(it, "Id")?,
                name: text(it, "Name").unwrap_or_default(),
                collection_type: kind,
            })
        })
        .collect()
}

/// A poster in a row or grid. An episode stands for its show (`episode_id` says which episode to start).
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Card {
    pub url: String,
    pub title: String,
    pub kind: Kind,
    pub year: Option<i64>,
    pub poster_url: Option<String>,
    pub caption: Option<String>,
    pub episode_id: Option<String>,
}

pub fn card(base: &str, it: &Value) -> Option<Card> {
    let ty = text(it, "Type")?;
    let year = int(it, "ProductionYear");
    match ty.as_str() {
        "Movie" | "Video" | "Series" => {
            let id = text(it, "Id")?;
            Some(Card {
                poster_url: image_tag(it, "Primary").map(|t| paths::poster(base, &id, &t)),
                title: text(it, "Name")?,
                kind: if ty == "Series" { Kind::Tv } else { Kind::Movie },
                year,
                caption: None,
                episode_id: None,
                url: id,
            })
        }
        "Episode" => {
            let series = text(it, "SeriesId")?;
            let caption = match (int(it, "ParentIndexNumber"), int(it, "IndexNumber")) {
                (Some(s), Some(e)) => Some(format!("S{s} · E{e}")),
                (None, Some(e)) => Some(format!("E{e}")),
                _ => None,
            };
            Some(Card {
                poster_url: text(it, "SeriesPrimaryImageTag").map(|t| paths::poster(base, &series, &t)),
                title: text(it, "SeriesName").or_else(|| text(it, "Name"))?,
                kind: Kind::Tv,
                year,
                caption,
                episode_id: text(it, "Id"),
                url: series,
            })
        }
        _ => None,
    }
}

/// Cards for a list answer, de-duplicated by url (first wins).
pub fn cards(base: &str, v: &Value) -> Vec<Card> {
    let mut out: Vec<Card> = vec![];
    for c in items(v).iter().filter_map(|it| card(base, it)) {
        if !out.iter().any(|x| x.url == c.url) {
            out.push(c);
        }
    }
    out
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CastMember {
    pub name: String,
    pub role: Option<String>,
}

/// A title's page.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Details {
    pub title: String,
    pub kind: Kind,
    pub year: Option<i64>,
    pub description: Option<String>,
    pub genres: Vec<String>,
    pub rating: Option<f64>,
    pub certification: Option<String>,
    pub status: Option<String>,
    pub poster_url: Option<String>,
    pub backdrop_url: Option<String>,
    pub external_ids: BTreeMap<String, String>,
    pub cast: Vec<CastMember>,
    pub director: Option<String>,
    pub studio: Option<String>,
    pub runtime_minutes: Option<i64>,
}

pub fn details(base: &str, it: &Value) -> Option<Details> {
    let id = text(it, "Id")?;
    let people = it.get("People").and_then(Value::as_array).cloned().unwrap_or_default();
    let person_of = |ty: &str| {
        people
            .iter()
            .filter(|p| text(p, "Type").as_deref() == Some(ty))
            .filter_map(|p| {
                Some(CastMember {
                    name: text(p, "Name")?,
                    role: text(p, "Role"),
                })
            })
            .collect::<Vec<_>>()
    };
    let mut external_ids = BTreeMap::new();
    if let Some(Value::Object(ids)) = it.get("ProviderIds") {
        for (k, v) in ids {
            let key = k.to_lowercase();
            if matches!(key.as_str(), "imdb" | "tmdb" | "tvdb") {
                if let Some(v) = v.as_str().filter(|v| !v.is_empty()) {
                    external_ids.insert(key, v.to_string());
                }
            }
        }
    }
    let backdrop = it
        .get("BackdropImageTags")
        .and_then(Value::as_array)
        .and_then(|a| a.first())
        .and_then(Value::as_str)
        .map(|t| paths::backdrop(base, &id, t));
    let series = text(it, "Type").as_deref() == Some("Series");
    Some(Details {
        title: text(it, "Name")?,
        kind: if series { Kind::Tv } else { Kind::Movie },
        year: int(it, "ProductionYear"),
        description: text(it, "Overview"),
        genres: it
            .get("Genres")
            .and_then(Value::as_array)
            .map(|g| g.iter().filter_map(|x| x.as_str().map(str::to_string)).collect())
            .unwrap_or_default(),
        rating: it.get("CommunityRating").and_then(Value::as_f64),
        certification: text(it, "OfficialRating"),
        status: if series { text(it, "Status") } else { None },
        poster_url: image_tag(it, "Primary").map(|t| paths::poster(base, &id, &t)),
        backdrop_url: backdrop,
        external_ids,
        cast: person_of("Actor"),
        director: person_of("Director").into_iter().next().map(|p| p.name),
        studio: it
            .get("Studios")
            .and_then(Value::as_array)
            .and_then(|s| s.first())
            .and_then(|s| text(s, "Name")),
        runtime_minutes: int(it, "RunTimeTicks")
            .filter(|t| *t > 0)
            .map(|t| (t as f64 / 600_000_000.0).round() as i64),
    })
}

/// An episode row, with the server's watch state.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Episode {
    pub url: String,
    pub season: Option<i64>,
    pub number: f64,
    pub title: String,
    pub still_url: Option<String>,
    pub summary: Option<String>,
    pub air_date_ms: Option<i64>,
    pub duration_ms: Option<i64>,
    pub position_ms: i64,
    pub played: bool,
}

fn user_data(it: &Value) -> (i64, bool) {
    let ud = it.get("UserData").cloned().unwrap_or(Value::Null);
    (
        int(&ud, "PlaybackPositionTicks").map(ticks_to_ms).unwrap_or(0),
        ud.get("Played").and_then(Value::as_bool).unwrap_or(false),
    )
}

/// A show's episodes in the server's order, without specials (season 0) and missing ones (`Virtual`).
pub fn episodes(base: &str, v: &Value) -> Vec<Episode> {
    items(v)
        .iter()
        .enumerate()
        .filter(|(_, it)| int(it, "ParentIndexNumber") != Some(0))
        .filter(|(_, it)| text(it, "LocationType").as_deref() != Some("Virtual"))
        .filter_map(|(i, it)| {
            let id = text(it, "Id")?;
            let (position_ms, played) = user_data(it);
            Some(Episode {
                still_url: image_tag(it, "Primary").map(|t| paths::still(base, &id, &t)),
                season: int(it, "ParentIndexNumber"),
                number: int(it, "IndexNumber").map(|n| n as f64).unwrap_or((i + 1) as f64),
                title: text(it, "Name").unwrap_or_default(),
                summary: text(it, "Overview"),
                air_date_ms: text(it, "PremiereDate").and_then(|d| date_ms(&d)),
                duration_ms: int(it, "RunTimeTicks").filter(|t| *t > 0).map(ticks_to_ms),
                position_ms,
                played,
                url: id,
            })
        })
        .collect()
}

/// A movie (or video) as its single episode.
pub fn movie_episode(it: &Value) -> Option<Episode> {
    let (position_ms, played) = user_data(it);
    Some(Episode {
        url: text(it, "Id")?,
        season: None,
        number: 1.0,
        title: text(it, "Name").unwrap_or_default(),
        still_url: None,
        summary: None,
        air_date_ms: text(it, "PremiereDate").and_then(|d| date_ms(&d)),
        duration_ms: int(it, "RunTimeTicks").filter(|t| *t > 0).map(ticks_to_ms),
        position_ms,
        played,
    })
}

/// A local episode's watch state after a refresh: seen is never undone; the server's position wins when it has one.
pub fn merge_watch_state(
    local_seen: bool,
    local_position_ms: i64,
    played: bool,
    server_position_ms: i64,
) -> (bool, i64) {
    let seen = local_seen || played;
    let position = if seen {
        0
    } else if server_position_ms > 0 {
        server_position_ms
    } else {
        local_position_ms
    };
    (seen, position)
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Subtitle {
    pub label: String,
    pub lang: Option<String>,
    pub url: String,
    pub is_default: bool,
}

/// One media source (a version of the file) as a direct stream.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Stream {
    pub media_source_id: String,
    pub url: String,
    pub container: String,
    pub quality: Option<String>,
    pub label: Option<String>,
    pub size_bytes: Option<i64>,
    pub audio_langs: Vec<String>,
    pub subtitles: Vec<Subtitle>,
}

impl Stream {
    /// The player's stream, with the auth headers (the token never goes in the URL).
    pub fn to_media_stream(&self, headers: &[(String, String)]) -> MediaStream {
        let mut s = MediaStream::new(self.url.clone());
        s.container = StreamContainer::parse(&self.container);
        s.quality = self.quality.clone();
        s.label = self.label.clone();
        s.kind = StreamKind::Raw;
        s.audio_lang = self.audio_langs.first().cloned();
        s.headers = headers.iter().cloned().collect();
        s.subtitles = self
            .subtitles
            .iter()
            .map(|x| SubtitleRef {
                url: x.url.clone(),
                label: x.label.clone(),
                lang: x.lang.clone(),
                format: Some("vtt".into()),
                is_default: Some(x.is_default),
            })
            .collect();
        s
    }
}

/// The server's container list as one name: `mp4` when the list names it, else its first entry.
pub fn container(raw: &str) -> String {
    let list: Vec<String> = raw
        .split(',')
        .map(|s| s.trim().to_lowercase())
        .filter(|s| !s.is_empty())
        .collect();
    if list.iter().any(|c| c == "mp4") {
        return "mp4".into();
    }
    list.into_iter().next().unwrap_or_else(|| "mkv".into())
}

/// The height bucket a video track's size falls in.
pub fn quality(width: i64, height: i64) -> Option<String> {
    if width >= 3800 || height >= 2000 {
        Some("2160p".into())
    } else if width >= 1900 || height >= 1000 {
        Some("1080p".into())
    } else if width >= 1260 || height >= 700 {
        Some("720p".into())
    } else if height > 0 {
        Some(format!("{height}p"))
    } else {
        None
    }
}

/// `PlaybackInfo` (or an item that carries `MediaSources`): the streams and the play session.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaybackInfo {
    pub play_session_id: Option<String>,
    pub streams: Vec<Stream>,
}

pub fn playback_info(base: &str, item_id: &str, v: &Value) -> PlaybackInfo {
    let sources = v
        .get("MediaSources")
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    let streams = sources
        .iter()
        .filter_map(|ms| {
            let source_id = text(ms, "Id")?;
            let container = container(&text(ms, "Container").unwrap_or_default());
            let tracks = ms
                .get("MediaStreams")
                .and_then(Value::as_array)
                .cloned()
                .unwrap_or_default();
            let of = |ty: &'static str| tracks.iter().filter(move |t| text(t, "Type").as_deref() == Some(ty));
            let quality = of("Video")
                .next()
                .and_then(|v| quality(int(v, "Width").unwrap_or(0), int(v, "Height").unwrap_or(0)));
            let mut audio_langs: Vec<String> = vec![];
            for lang in of("Audio").filter_map(|a| text(a, "Language")) {
                if !audio_langs.contains(&lang) {
                    audio_langs.push(lang);
                }
            }
            let subtitles = of("Subtitle")
                .filter(|s| s.get("IsExternal").and_then(Value::as_bool) == Some(true))
                .filter(|s| s.get("IsTextSubtitleStream").and_then(Value::as_bool) == Some(true))
                .filter_map(|s| {
                    let index = int(s, "Index")?;
                    let lang = text(s, "Language");
                    Some(Subtitle {
                        label: text(s, "DisplayTitle")
                            .or_else(|| text(s, "Title"))
                            .or_else(|| lang.clone())
                            .unwrap_or_else(|| format!("Track {index}")),
                        lang,
                        url: paths::subtitle(base, item_id, &source_id, index),
                        is_default: s.get("IsDefault").and_then(Value::as_bool).unwrap_or(false),
                    })
                })
                .collect();
            Some(Stream {
                url: paths::stream(base, item_id, &source_id, &container),
                container,
                quality,
                label: text(ms, "Name"),
                size_bytes: int(ms, "Size"),
                audio_langs,
                subtitles,
                media_source_id: source_id,
            })
        })
        .collect();
    PlaybackInfo {
        play_session_id: text(v, "PlaySessionId"),
        streams,
    }
}

/// What a playback report is about.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReportInput {
    pub item_id: String,
    pub media_source_id: String,
    pub play_session_id: Option<String>,
    pub position_ms: i64,
}

impl ReportInput {
    fn base(&self) -> Map<String, Value> {
        let mut m = Map::new();
        m.insert("ItemId".into(), json!(self.item_id));
        m.insert("MediaSourceId".into(), json!(self.media_source_id));
        if let Some(p) = &self.play_session_id {
            m.insert("PlaySessionId".into(), json!(p));
        }
        m.insert("PositionTicks".into(), json!(ms_to_ticks(self.position_ms.max(0))));
        m
    }

    /// `POST /Sessions/Playing`.
    pub fn playing(&self) -> Value {
        let mut m = self.base();
        m.insert("IsPaused".into(), json!(false));
        m.insert("CanSeek".into(), json!(true));
        m.insert("PlayMethod".into(), json!("DirectStream"));
        Value::Object(m)
    }

    /// `POST /Sessions/Playing/Progress`.
    pub fn progress(&self, paused: bool) -> Value {
        let mut m = self.base();
        m.insert("IsPaused".into(), json!(paused));
        m.insert("CanSeek".into(), json!(true));
        m.insert("PlayMethod".into(), json!("DirectStream"));
        m.insert("EventName".into(), json!(if paused { "Pause" } else { "TimeUpdate" }));
        Value::Object(m)
    }

    /// `POST /Sessions/Playing/Stopped`.
    pub fn stopped(&self) -> Value {
        Value::Object(self.base())
    }
}

/// `POST /Users/AuthenticateByName`'s answer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AuthResult {
    pub token: String,
    pub user_id: String,
    pub user_name: String,
    pub server_id: Option<String>,
}

pub fn auth_result(v: &Value) -> Option<AuthResult> {
    let user = v.get("User")?;
    Some(AuthResult {
        token: text(v, "AccessToken")?,
        user_id: text(user, "Id")?,
        user_name: text(user, "Name").unwrap_or_default(),
        server_id: text(v, "ServerId").or_else(|| text(user, "ServerId")),
    })
}

/// `GET /Items/Counts`: the movies and shows the user can see (the Library's server card).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ItemCounts {
    pub movies: u32,
    pub shows: u32,
}

pub fn item_counts(v: &Value) -> Option<ItemCounts> {
    let n = |k: &str| v.get(k).and_then(Value::as_u64).map(|n| n.min(u32::MAX as u64) as u32);
    let (movies, shows) = (n("MovieCount"), n("SeriesCount"));
    if movies.is_none() && shows.is_none() {
        return None;
    }
    Some(ItemCounts {
        movies: movies.unwrap_or(0),
        shows: shows.unwrap_or(0),
    })
}

#[cfg(test)]
mod counts_tests {
    use super::*;

    #[test]
    fn reads_movie_and_series_counts() {
        let v = json!({ "MovieCount": 1240, "SeriesCount": 86, "EpisodeCount": 4100, "SongCount": 0 });
        assert_eq!(
            item_counts(&v),
            Some(ItemCounts {
                movies: 1240,
                shows: 86
            })
        );
        assert_eq!(
            item_counts(&json!({ "SeriesCount": 3 })),
            Some(ItemCounts { movies: 0, shows: 3 })
        );
        assert_eq!(item_counts(&json!({})), None);
        assert_eq!(paths::counts("u1"), "/Items/Counts?UserId=u1");
    }
}
