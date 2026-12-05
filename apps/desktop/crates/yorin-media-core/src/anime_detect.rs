//! Whether a Stremio (Cinemeta) title is anime (`docs/stremio-anime-detect.md`, shared with iOS `AnimeDetect` and
//! Android `AnimeDetect`, checked against `contracts/fixtures/anime-detect`).
//!
//! Three steps, each pure so every platform decides the same: [`before_lookup`] (the genre gate, no network),
//! [`after_anizip`] (ani.zip's answer for the IMDb id, then the country gate) and [`after_anilist`] (an AniList title
//! search scored with the anime matcher).

use serde_json::Value;

use crate::anime_match::{self, AnimeCandidate, AnimeIdentity};
use crate::titles::MATCH_ACCEPT;

/// What the Stremio meta says about the title.
#[derive(Debug, Clone, Default)]
pub struct StremioTitle {
    pub imdb_id: String,
    pub movie: bool,
    pub name: String,
    pub year: Option<i64>,
    pub genres: Vec<String>,
    /// Cinemeta's `country`: "Japan", "United States", "Japan, United States"; none when unknown.
    pub country: Option<String>,
}

/// An AniList search result (`Media`).
#[derive(Debug, Clone, Default)]
pub struct AniListCandidate {
    pub id: i64,
    pub mal_id: Option<i64>,
    pub format: Option<String>,
    pub country: Option<String>,
    pub year: Option<i64>,
    pub episodes: Option<i64>,
    pub romaji: Option<String>,
    pub english: Option<String>,
    pub native: Option<String>,
    pub synonyms: Vec<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Via {
    AniZip,
    AniList,
}

impl Via {
    pub fn as_str(self) -> &'static str {
        match self {
            Via::AniZip => "anizip",
            Via::AniList => "anilist",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AnimeIds {
    pub anilist_id: i64,
    pub mal_id: Option<i64>,
    pub kitsu_id: Option<i64>,
    pub via: Via,
    /// The AniList title score (100 for an ani.zip hit).
    pub score: i32,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Detection {
    Anime(AnimeIds),
    NotAnime,
    /// A lookup failed before anything was certain: not cached, asked again next time.
    Unknown,
}

/// One lookup's outcome.
#[derive(Debug, Clone)]
pub enum Answer<T> {
    Found(T),
    /// ani.zip 404 (it doesn't know the IMDb id); for AniList, an empty result list is `Found(vec![])`.
    NotFound,
    Failed,
}

/// Genres that make a title worth looking up.
const ANIMATION_GENRES: [&str; 2] = ["animation", "anime"];
/// Countries anime comes from, as Cinemeta writes them (lower case, matched as words of the country list).
const ANIME_COUNTRIES: [&str; 6] = ["japan", "china", "korea", "south korea", "taiwan", "hong kong"];
/// AniList `countryOfOrigin` codes accepted from the title search.
const ANILIST_COUNTRIES: [&str; 4] = ["JP", "CN", "KR", "TW"];

/// Step 1, no network: a title whose genres are known and include no animation genre is not anime.
pub fn before_lookup(t: &StremioTitle) -> Option<Detection> {
    if !t.imdb_id.starts_with("tt") {
        return Some(Detection::NotAnime);
    }
    let known: Vec<String> = t
        .genres
        .iter()
        .map(|g| g.trim().to_lowercase())
        .filter(|g| !g.is_empty())
        .collect();
    if !known.is_empty() && !known.iter().any(|g| ANIMATION_GENRES.contains(&g.as_str())) {
        return Some(Detection::NotAnime);
    }
    None
}

/// ani.zip's ids from a `mappings?imdb_id=` body (an AniList id is required).
pub fn anizip_ids(body: &Value) -> Option<AnimeIds> {
    let m = body.get("mappings")?;
    let int = |k: &str| match m.get(k)? {
        Value::Number(n) => n.as_i64(),
        Value::String(s) => s.trim().parse().ok(),
        _ => None,
    };
    Some(AnimeIds {
        anilist_id: int("anilist_id").filter(|id| *id > 0)?,
        mal_id: int("mal_id").filter(|id| *id > 0),
        kitsu_id: int("kitsu_id").filter(|id| *id > 0),
        via: Via::AniZip,
        score: 100,
    })
}

/// Cinemeta's country, when known, names a country anime comes from.
pub fn country_allows(t: &StremioTitle) -> bool {
    let Some(country) = t.country.as_deref().map(str::trim).filter(|c| !c.is_empty()) else {
        return true;
    };
    country
        .split([',', '/', ';'])
        .map(|c| c.trim().to_lowercase())
        .any(|c| ANIME_COUNTRIES.contains(&c.as_str()))
}

/// Step 2: ani.zip knows the IMDb id → anime. Otherwise `None` = ask AniList, unless the country rules it out.
pub fn after_anizip(t: &StremioTitle, anizip: &Answer<Value>) -> Option<Detection> {
    if let Answer::Found(body) = anizip {
        if let Some(ids) = anizip_ids(body) {
            return Some(Detection::Anime(ids));
        }
    }
    if !country_allows(t) {
        return Some(Detection::NotAnime);
    }
    None
}

/// The AniList format fits the Stremio type. A series: TV, TV_SHORT or ONA (web series like Overgeared are ONA),
/// or an OVA with more than one episode. A movie: MOVIE, or a one-episode ONA, OVA or special Cinemeta lists as a
/// movie. An unknown episode count doesn't rule a candidate out; an unknown format fits both.
pub fn format_fits(movie: bool, format: Option<&str>, episodes: Option<i64>) -> bool {
    let Some(f) = format else { return true };
    let f = f.to_uppercase();
    let one = episodes.is_none_or(|n| n <= 1);
    let many = episodes.is_none_or(|n| n > 1);
    if movie {
        f == "MOVIE" || (matches!(f.as_str(), "ONA" | "OVA" | "SPECIAL") && one)
    } else {
        matches!(f.as_str(), "TV" | "TV_SHORT" | "ONA") || (f == "OVA" && many)
    }
}

/// The candidate's score for the Stremio title: the anime matcher with the candidate as the identity and the
/// Stremio name, year and type as the result.
pub fn score(t: &StremioTitle, c: &AniListCandidate) -> i32 {
    let identity = AnimeIdentity {
        anilist_id: c.id,
        mal_id: c.mal_id,
        romaji: c.romaji.clone(),
        english: c.english.clone(),
        native: c.native.clone(),
        synonyms: c.synonyms.clone(),
        year: c.year,
        format: c.format.clone(),
        episodes: None,
    };
    anime_match::score(
        &identity,
        &AnimeCandidate {
            url: String::new(),
            title: t.name.clone(),
            english_title: None,
            year: t.year.map(|y| y.to_string()),
            kind: Some(if t.movie { "Movie" } else { "TV" }.into()),
            episodes: None,
        },
    )
}

/// The best accepted candidate: score at least [`MATCH_ACCEPT`], a fitting format and an anime country of origin.
/// Ties keep AniList's order.
pub fn pick_anilist<'a>(t: &StremioTitle, candidates: &'a [AniListCandidate]) -> Option<(&'a AniListCandidate, i32)> {
    let mut best: Option<(&AniListCandidate, i32)> = None;
    for c in candidates {
        if !format_fits(t.movie, c.format.as_deref(), c.episodes) {
            continue;
        }
        if !c
            .country
            .as_deref()
            .is_some_and(|code| ANILIST_COUNTRIES.contains(&code.to_uppercase().as_str()))
        {
            continue;
        }
        let s = score(t, c);
        if s >= MATCH_ACCEPT && best.is_none_or(|(_, b)| s > b) {
            best = Some((c, s));
        }
    }
    best
}

/// Step 3: AniList's search answer (`Failed` when the request failed). `anizip_failed`: ani.zip couldn't be asked, so
/// "no match" stays unknown.
pub fn after_anilist(t: &StremioTitle, anizip_failed: bool, anilist: &Answer<Vec<AniListCandidate>>) -> Detection {
    let list = match anilist {
        Answer::Found(list) => list.as_slice(),
        Answer::NotFound => &[],
        Answer::Failed => return Detection::Unknown,
    };
    match pick_anilist(t, list) {
        Some((c, s)) => Detection::Anime(AnimeIds {
            anilist_id: c.id,
            mal_id: c.mal_id,
            kitsu_id: None,
            via: Via::AniList,
            score: s,
        }),
        None if anizip_failed => Detection::Unknown,
        None => Detection::NotAnime,
    }
}

/// AniList `Media` JSON (the search query's fields) as a candidate.
pub fn anilist_candidate(v: &Value) -> Option<AniListCandidate> {
    let text = |v: &Value| v.as_str().map(str::trim).filter(|s| !s.is_empty()).map(str::to_string);
    Some(AniListCandidate {
        id: v.get("id")?.as_i64()?,
        mal_id: v.get("idMal").and_then(Value::as_i64),
        format: v.get("format").and_then(text),
        country: v.get("countryOfOrigin").and_then(text),
        year: v
            .pointer("/startDate/year")
            .and_then(Value::as_i64)
            .or_else(|| v.get("seasonYear").and_then(Value::as_i64)),
        episodes: v.get("episodes").and_then(Value::as_i64),
        romaji: v.pointer("/title/romaji").and_then(text),
        english: v.pointer("/title/english").and_then(text),
        native: v.pointer("/title/native").and_then(text),
        synonyms: v
            .get("synonyms")
            .and_then(Value::as_array)
            .map(|a| a.iter().filter_map(text).collect())
            .unwrap_or_default(),
    })
}

/// The AniList search request's query (variables: `search`, `type` is fixed to ANIME).
pub const ANILIST_QUERY: &str = "query ($search: String) { Page(perPage: 8) { media(search: $search, type: ANIME) { \
id idMal format countryOfOrigin seasonYear startDate { year } episodes title { romaji english native } synonyms } } }";

/// The year Cinemeta gives (`"2026–"`, `"2013–2023"`, `"2016"`).
pub fn stremio_year(raw: Option<&str>) -> Option<i64> {
    let raw = raw?.trim();
    raw.get(..4)
        .filter(|y| y.chars().all(|c| c.is_ascii_digit()))?
        .parse()
        .ok()
}

/// How long a detection is trusted (`Unknown` is never cached).
pub fn cache_days(d: &Detection) -> Option<u32> {
    match d {
        Detection::Anime(_) => Some(30),
        Detection::NotAnime => Some(1),
        Detection::Unknown => None,
    }
}

#[cfg(test)]
mod format_tests {
    use super::format_fits;

    #[test]
    fn series_take_tv_tv_short_ona_and_multi_episode_ova() {
        for f in ["TV", "TV_SHORT", "ONA", "ona"] {
            assert!(format_fits(false, Some(f), Some(12)), "{f}");
        }
        assert!(format_fits(false, Some("ONA"), None), "Overgeared: ONA, count unknown");
        assert!(format_fits(false, Some("OVA"), Some(6)));
        assert!(!format_fits(false, Some("OVA"), Some(1)));
        assert!(!format_fits(false, Some("MOVIE"), Some(1)));
        assert!(!format_fits(false, Some("SPECIAL"), Some(1)));
        assert!(format_fits(false, None, None));
    }

    #[test]
    fn movies_take_movie_and_one_episode_ona_ova_special() {
        assert!(format_fits(true, Some("MOVIE"), Some(1)));
        for f in ["ONA", "OVA", "SPECIAL"] {
            assert!(format_fits(true, Some(f), Some(1)), "{f}");
            assert!(format_fits(true, Some(f), None), "{f}");
            assert!(!format_fits(true, Some(f), Some(12)), "{f}");
        }
        assert!(!format_fits(true, Some("TV"), Some(1)));
        assert!(!format_fits(true, Some("TV_SHORT"), Some(1)));
    }
}
