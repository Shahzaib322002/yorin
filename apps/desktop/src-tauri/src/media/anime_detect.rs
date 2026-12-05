//! Stremio titles that are anime (`docs/stremio-anime-detect.md`): ani.zip by IMDb id, else an AniList title
//! search, decided by `yorin_media_core::anime_detect`. Answers are cached on disk by IMDb id (anime 30 days, not
//! anime 1 day, unknown never) and one detection runs at a time.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex, OnceLock},
    time::Duration,
};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use yorin_media_core::anime_detect::{self as core, AnimeIds, Answer, Detection, StremioTitle, Via};

use super::MediaState;

const ANIZIP: &str = "https://api.ani.zip/mappings?imdb_id=";
const ANILIST: &str = "https://graphql.anilist.co";
const DAY_MS: i64 = 86_400_000;
/// The answers on disk. `-v2`: batch E's format rule (series ONA/TV_SHORT, multi-episode OVA) — "not anime" answers
/// from the old rule (Overgeared, an ONA) are not read again.
const CACHE_FILE: &str = "anime-detect-v2.json";
/// Cards looked up in the background per catalog or search answer.
const WARM_MAX: usize = 8;

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Entry {
    at: i64,
    /// None: not anime.
    anilist: Option<i64>,
    mal: Option<i64>,
    kitsu: Option<i64>,
}

fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

fn memory() -> &'static Mutex<Option<HashMap<String, Entry>>> {
    static M: OnceLock<Mutex<Option<HashMap<String, Entry>>>> = OnceLock::new();
    M.get_or_init(|| Mutex::new(None))
}

fn with_cache<T>(state: &MediaState, f: impl FnOnce(&mut HashMap<String, Entry>) -> T) -> T {
    let mut guard = memory().lock().unwrap_or_else(|e| e.into_inner());
    let map = guard.get_or_insert_with(|| {
        std::fs::read(state.cache_dir.join(CACHE_FILE))
            .ok()
            .and_then(|b| serde_json::from_slice(&b).ok())
            .unwrap_or_default()
    });
    f(map)
}

fn fresh(e: &Entry, now: i64) -> bool {
    let days = if e.anilist.is_some() { 30 } else { 1 };
    now - e.at < days * DAY_MS
}

/// The cached answer for an IMDb id: `Some(Some(ids))` anime, `Some(None)` not anime, `None` not known (yet).
pub fn cached(state: &MediaState, imdb: &str) -> Option<Option<AnimeIds>> {
    let now = now_ms();
    with_cache(state, |map| {
        let e = map.get(imdb).filter(|e| fresh(e, now))?;
        Some(e.anilist.map(|anilist_id| AnimeIds {
            anilist_id,
            mal_id: e.mal,
            kitsu_id: e.kitsu,
            via: Via::AniZip,
            score: 100,
        }))
    })
}

/// A card's label: the cache says anime.
pub fn cached_anime(state: &MediaState, imdb: &str) -> bool {
    matches!(cached(state, imdb), Some(Some(_)))
}

fn remember(state: &MediaState, imdb: &str, d: &Detection) {
    let entry = match d {
        Detection::Anime(ids) => Entry {
            at: now_ms(),
            anilist: Some(ids.anilist_id),
            mal: ids.mal_id,
            kitsu: ids.kitsu_id,
        },
        Detection::NotAnime => Entry {
            at: now_ms(),
            anilist: None,
            mal: None,
            kitsu: None,
        },
        Detection::Unknown => return,
    };
    let now = now_ms();
    let body = with_cache(state, |map| {
        map.retain(|_, e| fresh(e, now));
        map.insert(imdb.to_string(), entry);
        serde_json::to_vec(map).ok()
    });
    if let Some(body) = body {
        let _ = std::fs::create_dir_all(&state.cache_dir);
        let _ = std::fs::write(state.cache_dir.join(CACHE_FILE), body);
    }
}

fn gate() -> &'static tokio::sync::Mutex<()> {
    static G: OnceLock<tokio::sync::Mutex<()>> = OnceLock::new();
    G.get_or_init(|| tokio::sync::Mutex::new(()))
}

async fn anizip(state: &MediaState, imdb: &str) -> Answer<Value> {
    let mut request = yorin_net::Request::get(format!("{ANIZIP}{imdb}"));
    request.timeout = Some(Duration::from_secs(10));
    match state.net.send(request).await {
        Ok(r) if r.status == 200 => serde_json::from_slice(&r.body)
            .map(Answer::Found)
            .unwrap_or(Answer::Failed),
        Ok(r) if r.status == 404 => Answer::NotFound,
        _ => Answer::Failed,
    }
}

async fn anilist_search(state: &MediaState, name: &str) -> Answer<Vec<core::AniListCandidate>> {
    let mut request = yorin_net::Request::get(ANILIST)
        .header("Content-Type", "application/json")
        .header("Accept", "application/json");
    request.method = "POST".into();
    request.body = Some(
        json!({ "query": core::ANILIST_QUERY, "variables": { "search": name } })
            .to_string()
            .into_bytes(),
    );
    request.timeout = Some(Duration::from_secs(10));
    let Ok(response) = state.net.send(request).await else {
        return Answer::Failed;
    };
    if !(200..300).contains(&response.status) {
        return Answer::Failed;
    }
    let Ok(body) = serde_json::from_slice::<Value>(&response.body) else {
        return Answer::Failed;
    };
    match body.pointer("/data/Page/media").and_then(Value::as_array) {
        Some(list) => Answer::Found(list.iter().filter_map(core::anilist_candidate).collect()),
        None => Answer::Failed,
    }
}

/// Is this Stremio title anime? The cache first, then the lookups (one detection at a time).
pub async fn detect(state: &MediaState, t: &StremioTitle) -> Detection {
    if let Some(d) = core::before_lookup(t) {
        return d;
    }
    let from_cache = |c: Option<AnimeIds>| c.map_or(Detection::NotAnime, Detection::Anime);
    if let Some(c) = cached(state, &t.imdb_id) {
        return from_cache(c);
    }
    let _one = gate().lock().await;
    if let Some(c) = cached(state, &t.imdb_id) {
        return from_cache(c);
    }
    let answer = anizip(state, &t.imdb_id).await;
    let anizip_failed = matches!(answer, Answer::Failed);
    let d = match core::after_anizip(t, &answer) {
        Some(d) => d,
        None => core::after_anilist(t, anizip_failed, &anilist_search(state, &t.name).await),
    };
    remember(state, &t.imdb_id, &d);
    d
}

/// Looks up, in the background, the cards whose genres say animation and whose answer isn't cached, so their label
/// says Anime the next time the row is drawn.
pub fn warm(state: Arc<MediaState>, titles: Vec<StremioTitle>) {
    let todo: Vec<StremioTitle> = titles
        .into_iter()
        .filter(|t| {
            t.genres
                .iter()
                .any(|g| matches!(g.trim().to_lowercase().as_str(), "animation" | "anime"))
                && core::before_lookup(t).is_none()
                && cached(&state, &t.imdb_id).is_none()
        })
        .take(WARM_MAX)
        .collect();
    if todo.is_empty() {
        return;
    }
    tauri::async_runtime::spawn(async move {
        for t in todo {
            detect(&state, &t).await;
        }
    });
}
