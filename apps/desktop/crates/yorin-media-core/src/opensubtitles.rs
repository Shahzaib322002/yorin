//! The OpenSubtitles v3 Stremio add-on (iOS `OpenSubtitlesAddon.swift`): subtitles by IMDb id (plus season and
//! episode for series). The app does the HTTP; anything but a 200 means no subtitles.

use std::collections::{HashMap, HashSet};

use serde_json::Value;

use crate::{language::display_name, models::SubtitleRef};

pub const BASE_URL: &str = "https://opensubtitles-v3.strem.io";

/// Series when both season and episode are given, otherwise movie.
pub fn url(imdb_id: &str, season: Option<i64>, episode: Option<i64>) -> String {
    match (season, episode) {
        (Some(s), Some(e)) => format!("{BASE_URL}/subtitles/series/{imdb_id}:{s}:{e}.json"),
        _ => format!("{BASE_URL}/subtitles/movie/{imdb_id}.json"),
    }
}

/// Entries without a URL and repeated URLs are dropped. Labels are language names; repeats get " 2", " 3" ….
pub fn parse(data: &[u8]) -> Vec<SubtitleRef> {
    let Ok(root) = serde_json::from_slice::<Value>(data) else {
        return vec![];
    };
    let Some(items) = root.get("subtitles").and_then(Value::as_array) else {
        return vec![];
    };
    let mut seen = HashSet::new();
    let mut counts: HashMap<String, usize> = HashMap::new();
    let mut out = vec![];
    for item in items {
        let Some(url) = item.get("url").and_then(Value::as_str).filter(|u| !u.is_empty()) else {
            continue;
        };
        if !seen.insert(url.to_string()) {
            continue;
        }
        let lang = item
            .get("lang")
            .and_then(Value::as_str)
            .filter(|l| !l.is_empty())
            .map(str::to_string);
        let name = display_name(lang.as_deref());
        let count = counts.entry(name.clone()).or_insert(0);
        *count += 1;
        let label = if *count == 1 { name } else { format!("{name} {count}") };
        out.push(SubtitleRef::new(url, label, lang));
    }
    out
}
