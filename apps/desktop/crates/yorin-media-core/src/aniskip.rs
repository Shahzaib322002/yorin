//! AniSkip (iOS `AniSkipClient.swift`): the request URL, the cache key/TTL and response parsing. The app does the
//! HTTP: any failure means no segments; a 404 with `found: false` is a real (empty) answer and may be cached.

use serde_json::Value;

use crate::{
    models::SkipSegment,
    skip::{classify, sanitize},
};

/// Seven days per (MAL id, episode).
pub const CACHE_TTL_MS: i64 = 7 * 24 * 60 * 60 * 1000;

/// `episode` is relative to the MAL entry (`EpisodeMapping::tracker_episode`).
pub fn url(mal_id: i64, episode: i64, duration_ms: i64) -> String {
    format!(
        "https://api.aniskip.com/v2/skip-times/{mal_id}/{episode}?types=op&types=ed&types=mixed-op&types=mixed-ed&types=recap&episodeLength={}",
        duration_ms.max(0) / 1000
    )
}

pub fn cache_key(mal_id: i64, episode: i64) -> String {
    format!("aniskip:{mal_id}:{episode}")
}

/// Whether an HTTP status is an answer worth parsing and caching (200, or 404 = not known).
pub fn is_answer(status: u16) -> bool {
    status == 200 || status == 404
}

/// Segments from an AniSkip body: nothing unless `found` is true; unknown types and broken intervals dropped;
/// seconds rounded to milliseconds; then sanitised.
pub fn parse(data: &[u8], duration_ms: i64) -> Vec<SkipSegment> {
    let Ok(root) = serde_json::from_slice::<Value>(data) else {
        return vec![];
    };
    if root.get("found").and_then(Value::as_bool) != Some(true) {
        return vec![];
    }
    let Some(results) = root.get("results").and_then(Value::as_array) else {
        return vec![];
    };
    let segments: Vec<SkipSegment> = results
        .iter()
        .filter_map(|r| {
            let kind = classify(r.get("skipType")?.as_str()?)?;
            let interval = r.get("interval")?;
            let start = interval.get("startTime")?.as_f64()?;
            let end = interval.get("endTime")?.as_f64()?;
            Some(SkipSegment::new(
                kind,
                (start * 1000.0).round() as i64,
                (end * 1000.0).round() as i64,
            ))
        })
        .collect();
    sanitize(&segments, duration_ms)
}
