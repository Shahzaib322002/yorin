//! AniList-backed anime (`docs/anilist-search.md`): Anime search's Catalog row opens a title backed by AniList
//! (`anilist` provider, url `anime/<id>`, also its path on anilist.co). Its details come from AniList, its episodes
//! from the episode count or airing schedule (titles and stills from ani.zip), and its streams from every installed
//! anime source that strictly matches the title, next to the Stremio add-ons on for anime (which need the AniList id
//! the entry carries).

use std::{
    collections::HashMap,
    sync::{Mutex, OnceLock},
    time::Duration,
};

use serde_json::{json, Value};
use yorin_media_core::titles::{match_score, CandidateTitle, CatalogTitle, MATCH_ACCEPT};
use yorin_media_src::CallOptions;

use super::MediaState;

/// `md5("anilist/anime/1")`, as iOS and Android.
pub const SOURCE_ID: i64 = 3_808_240_170_661_014_678;
pub const PROVIDER: &str = "anilist";
pub const NAME: &str = "AniList";
const API: &str = "https://graphql.anilist.co";
const ANIZIP: &str = "https://api.ani.zip/mappings?anilist_id=";
const FIELDS: &str = "id idMal title { romaji english native userPreferred } synonyms format status episodes \
                      seasonYear startDate { year } genres coverImage { extraLarge large } bannerImage description \
                      nextAiringEpisode { episode }";

pub fn url(id: i64) -> String {
    format!("anime/{id}")
}

pub fn episode_url(id: i64, number: i64) -> String {
    format!("anime/{id}/{number}")
}

pub fn id_of(url: &str) -> Option<i64> {
    let mut parts = url.trim_start_matches('/').split('/');
    (parts.next()? == "anime").then_some(())?;
    parts.next()?.parse().ok()
}

fn s<'a>(v: &'a Value, key: &str) -> Option<&'a str> {
    v.get(key)?.as_str().map(str::trim).filter(|t| !t.is_empty())
}

/// The title the user reads: AniList's English one with "English titles" on.
pub fn display_title(entry: &Value, english: bool) -> String {
    let t = &entry["title"];
    let main = s(t, "userPreferred")
        .or_else(|| s(t, "romaji"))
        .or_else(|| s(t, "english"));
    let pick = if english { s(t, "english").or(main) } else { main };
    pick.unwrap_or_default().to_string()
}

/// Every title worth matching against, main first.
pub fn titles(entry: &Value) -> Vec<String> {
    let t = &entry["title"];
    let mut out: Vec<String> = vec![];
    let synonyms = entry["synonyms"].as_array().cloned().unwrap_or_default();
    for title in [s(t, "romaji"), s(t, "english"), s(t, "userPreferred")]
        .into_iter()
        .flatten()
        .chain(synonyms.iter().filter_map(Value::as_str))
    {
        if !out.iter().any(|o| o.eq_ignore_ascii_case(title)) {
            out.push(title.to_string());
        }
    }
    out
}

/// Aired episodes: up to the next one airing, else AniList's count, else ani.zip's; 1 for a released movie.
pub fn episode_count(entry: &Value, anizip_count: Option<i64>) -> i64 {
    let status = s(entry, "status").unwrap_or_default();
    let count = if status == "NOT_YET_RELEASED" {
        0
    } else if let Some(next) = entry["nextAiringEpisode"]["episode"].as_i64() {
        next - 1
    } else {
        entry["episodes"].as_i64().or(anizip_count).unwrap_or(0)
    };
    if count == 0 && s(entry, "format") == Some("MOVIE") && status == "FINISHED" {
        1
    } else {
        count.max(0)
    }
}

/// ani.zip's English (else romaji) title and still per entry episode.
pub fn anizip_episodes(body: &[u8]) -> HashMap<i64, (Option<String>, Option<String>)> {
    let root: Value = serde_json::from_slice(body).unwrap_or(Value::Null);
    root["episodes"]
        .as_object()
        .into_iter()
        .flatten()
        .filter_map(|(key, e)| {
            let number: i64 = key.parse().ok()?;
            let title = s(&e["title"], "en")
                .or_else(|| s(&e["title"], "x-jat"))
                .map(str::to_string);
            Some((number, (title, s(e, "image").map(str::to_string))))
        })
        .collect()
}

fn year(entry: &Value) -> Option<i64> {
    entry["startDate"]["year"]
        .as_i64()
        .or_else(|| entry["seasonYear"].as_i64())
}

/// "TV · 2023 · 28 eps".
pub fn caption(entry: &Value) -> String {
    [
        s(entry, "format").map(|f| f.replace('_', " ")),
        year(entry).map(|y| y.to_string()),
        entry["episodes"].as_i64().map(|n| format!("{n} eps")),
    ]
    .into_iter()
    .flatten()
    .collect::<Vec<_>>()
    .join(" · ")
}

/// The entry as a media source's `getDetail` answer, episodes included, so it's stored like one.
pub fn detail(entry: &Value, anizip: Option<&[u8]>, english: bool) -> Value {
    let id = entry["id"].as_i64().unwrap_or(0);
    let extras = anizip.map(anizip_episodes).unwrap_or_default();
    let count = episode_count(entry, extras.keys().max().copied());
    let episodes: Vec<Value> = (1..=count)
        .map(|n| {
            let (title, still) = extras.get(&n).cloned().unwrap_or_default();
            json!({ "url": episode_url(id, n), "number": n, "title": title, "thumbnail": still })
        })
        .collect();
    let description = s(entry, "description").map(yorin_track::anilist::strip_html);
    json!({
        "id": id.to_string(),
        "url": url(id),
        "title": display_title(entry, english),
        "cover": entry["coverImage"]["extraLarge"].as_str().or_else(|| entry["coverImage"]["large"].as_str()),
        "banner": s(entry, "bannerImage"),
        "description": description,
        "genres": entry["genres"].clone(),
        "status": s(entry, "status"),
        "year": year(entry),
        "anilistId": id,
        "malId": entry["idMal"].as_i64(),
        "episodes": episodes,
    })
}

/// The source's episode for the entry's `number`: the same number, else (a source counting on from the previous
/// seasons) the `number`th when its list starts past 1.
pub fn source_episode(list: &[Value], number: i64) -> Option<Value> {
    let num = |e: &Value| e.get("number").and_then(Value::as_f64);
    if let Some(same) = list.iter().find(|e| num(e) == Some(number as f64)) {
        return Some(same.clone());
    }
    let mut ordered: Vec<&Value> = list
        .iter()
        .filter(|e| num(e).is_some_and(|n| n >= 1.0 && n.fract() == 0.0))
        .collect();
    ordered.sort_by(|a, b| num(a).partial_cmp(&num(b)).unwrap_or(std::cmp::Ordering::Equal));
    let first = num(ordered.first()?)?;
    (first > 1.0 && number >= 1)
        .then(|| ordered.get(number as usize - 1).map(|e| (*e).clone()))
        .flatten()
}

/// One installed anime source that has the title.
#[derive(Debug, Clone)]
pub struct Match {
    pub source_id: i64,
    pub name: String,
    pub url: String,
    pub title: String,
}

async fn post(state: &MediaState, query: &str, variables: Value) -> Result<Value, String> {
    let mut request = yorin_net::Request::get(API)
        .header("Content-Type", "application/json")
        .header("Accept", "application/json");
    request.method = "POST".into();
    request.body = Some(
        json!({ "query": query, "variables": variables })
            .to_string()
            .into_bytes(),
    );
    request.timeout = Some(Duration::from_secs(12));
    let response = state.net.send(request).await.map_err(|e| e.to_string())?;
    if response.status == 404 {
        return Ok(Value::Null);
    }
    if !(200..300).contains(&response.status) {
        return Err(format!("AniList HTTP {}", response.status));
    }
    let body: Value = serde_json::from_slice(&response.body).map_err(|e| e.to_string())?;
    Ok(body["data"].clone())
}

/// AniList's anime for a search, best match first.
pub async fn search(state: &MediaState, query: &str) -> Result<Vec<Value>, String> {
    let q = format!(
        "query ($search: String) {{ Page(perPage: 20) {{ media(search: $search, type: ANIME, sort: SEARCH_MATCH, \
         isAdult: false) {{ {FIELDS} }} }} }}"
    );
    let data = post(state, &q, json!({ "search": query })).await?;
    Ok(data["Page"]["media"].as_array().cloned().unwrap_or_default())
}

pub async fn entry(state: &MediaState, id: i64) -> Result<Option<Value>, String> {
    let q = format!("query ($id: Int) {{ Media(id: $id, type: ANIME) {{ {FIELDS} }} }}");
    let data = post(state, &q, json!({ "id": id })).await?;
    Ok(Some(data["Media"].clone()).filter(|m| m.is_object()))
}

pub async fn anizip(state: &MediaState, id: i64) -> Option<Vec<u8>> {
    let mut request = yorin_net::Request::get(format!("{ANIZIP}{id}"));
    request.timeout = Some(Duration::from_secs(10));
    let r = state.net.send(request).await.ok()?;
    (r.status == 200).then(|| r.body.to_vec())
}

/// The strict match on one source: AniList's titles searched (stopping at the first strong hit), the best result
/// scoring at least [`MATCH_ACCEPT`].
pub async fn match_on(state: &MediaState, entry: &Value, source_id: i64) -> Option<Match> {
    let installed = state.sources.get(source_id)?;
    let catalog = CatalogTitle {
        titles: titles(entry),
        start_year: year(entry),
        format: s(entry, "format").map(str::to_string),
    };
    let mut best: Option<(i32, Match)> = None;
    for query in catalog.titles.iter().take(3) {
        let Ok(results) = installed.source.search(query, 1, &CallOptions::default()).await else {
            continue;
        };
        for item in results.as_array().into_iter().flatten().take(8) {
            let (Some(title), Some(url)) = (s(item, "title"), s(item, "url")) else {
                continue;
            };
            let score = match_score(
                &catalog,
                &CandidateTitle {
                    title: title.to_string(),
                    english_title: s(item, "englishTitle").map(str::to_string),
                    year: item.get("year").map(|y| y.to_string().trim_matches('"').to_string()),
                    kind: None,
                },
            );
            if score >= MATCH_ACCEPT && best.as_ref().is_none_or(|(b, _)| score > *b) {
                best = Some((
                    score,
                    Match {
                        source_id,
                        name: installed.entry.name.clone(),
                        url: url.to_string(),
                        title: title.to_string(),
                    },
                ));
            }
        }
        if best.is_some() {
            break;
        }
    }
    best.map(|(_, m)| m)
}

fn cache() -> &'static Mutex<HashMap<i64, Vec<Match>>> {
    static CACHE: OnceLock<Mutex<HashMap<i64, Vec<Match>>>> = OnceLock::new();
    CACHE.get_or_init(Default::default)
}

/// Every installed anime source's strict match for the AniList title (searched once per launch).
pub async fn matches(state: &MediaState, id: i64) -> Vec<Match> {
    if let Some(found) = cache().lock().unwrap_or_else(|e| e.into_inner()).get(&id) {
        return found.clone();
    }
    let Ok(Some(entry)) = self::entry(state, id).await else {
        return vec![];
    };
    let sources: Vec<i64> = state
        .sources
        .installed()
        .into_iter()
        .filter(|i| i.entry.types.iter().any(|t| t == "anime"))
        .map(|i| i.id())
        .collect();
    let found: Vec<Match> = futures_util::future::join_all(sources.into_iter().map(|sid| match_on(state, &entry, sid)))
        .await
        .into_iter()
        .flatten()
        .collect();
    cache()
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .insert(id, found.clone());
    found
}

/// The flag for "Watching from: Stremio add-ons" on an AniList title (its streams from the add-ons only).
pub fn addons_only_flag(media_id: i64) -> String {
    format!("anilist.addonsOnly:{media_id}")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn frieren() -> Value {
        json!({
            "id": 154587, "idMal": 52991,
            "title": { "romaji": "Sousou no Frieren", "english": "Frieren: Beyond Journey's End",
                       "userPreferred": "Sousou no Frieren" },
            "synonyms": ["Frieren"], "format": "TV", "status": "FINISHED", "episodes": 28,
            "startDate": { "year": 2023 }, "genres": ["Adventure"], "bannerImage": "https://img/b.jpg",
            "coverImage": { "large": "https://img/c.jpg" }
        })
    }

    #[test]
    fn urls_round_trip() {
        assert_eq!(url(154587), "anime/154587");
        assert_eq!(id_of("anime/154587"), Some(154587));
        assert_eq!(episode_url(154587, 3), "anime/154587/3");
        // md5("anilist/anime/1"), the id the phones use.
        assert_eq!(SOURCE_ID, 3_808_240_170_661_014_678);
    }

    #[test]
    fn episode_count_follows_the_schedule() {
        let mut e = frieren();
        assert_eq!(episode_count(&e, None), 28);
        e["status"] = json!("RELEASING");
        e["nextAiringEpisode"] = json!({ "episode": 5 });
        assert_eq!(episode_count(&e, None), 4);
        let mut movie = frieren();
        movie["format"] = json!("MOVIE");
        movie["episodes"] = Value::Null;
        assert_eq!(episode_count(&movie, None), 1);
    }

    #[test]
    fn detail_carries_ids_titles_and_episodes() {
        let zip = br#"{"episodes":{"1":{"title":{"en":"The Journey's End"},"image":"https://img/1.jpg"},"S1":{}}}"#;
        let d = detail(&frieren(), Some(zip), true);
        assert_eq!(d["title"], "Frieren: Beyond Journey's End");
        assert_eq!(d["anilistId"], 154587);
        assert_eq!(d["malId"], 52991);
        assert_eq!(d["episodes"].as_array().unwrap().len(), 28);
        assert_eq!(d["episodes"][0]["title"], "The Journey's End");
        assert_eq!(d["episodes"][0]["url"], "anime/154587/1");
        assert_eq!(detail(&frieren(), None, false)["title"], "Sousou no Frieren");
    }

    #[test]
    fn source_episode_by_number_or_position() {
        let list = |r: std::ops::RangeInclusive<i64>| -> Vec<Value> {
            r.map(|n| json!({ "url": format!("src/{n}"), "number": n })).collect()
        };
        assert_eq!(source_episode(&list(1..=12), 3).unwrap()["url"], "src/3");
        assert!(source_episode(&list(1..=12), 13).is_none());
        assert_eq!(source_episode(&list(13..=24), 2).unwrap()["url"], "src/14");
    }

    #[test]
    fn labels_and_titles() {
        assert_eq!(
            titles(&frieren()),
            ["Sousou no Frieren", "Frieren: Beyond Journey's End", "Frieren"]
        );
        assert_eq!(caption(&frieren()), "TV · 2023 · 28 eps");
    }
}
