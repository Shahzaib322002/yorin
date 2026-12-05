//! `contracts/fixtures/anime-detect` (iOS `AnimeDetectTests` and Android `AnimeDetectTest` check the same cases).

use std::path::PathBuf;

use serde_json::{json, Value};
use yorin_media_core::anime_detect::{self, Answer, Detection, StremioTitle};

fn fixture() -> Value {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../../contracts/fixtures/anime-detect/cases.json");
    serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap()
}

fn title(v: &Value) -> StremioTitle {
    StremioTitle {
        imdb_id: v["imdbId"].as_str().unwrap().into(),
        movie: v["type"] == "movie",
        name: v["name"].as_str().unwrap().into(),
        year: v["year"].as_i64(),
        genres: v["genres"]
            .as_array()
            .map(|a| a.iter().filter_map(|g| g.as_str().map(str::to_string)).collect())
            .unwrap_or_default(),
        country: v["country"].as_str().map(str::to_string),
    }
}

/// The three steps as the app runs them, with the case's answers standing in for the network.
fn run(case: &Value, asks: &mut Vec<&'static str>) -> Detection {
    let t = title(&case["meta"]);
    if let Some(d) = anime_detect::before_lookup(&t) {
        return d;
    }
    asks.push("anizip");
    let anizip = match &case["anizip"] {
        Value::String(s) if s == "failed" => Answer::Failed,
        v if v["status"] == 200 => Answer::Found(v["body"].clone()),
        v if v["status"] == 404 => Answer::NotFound,
        other => panic!("{}: ani.zip asked but not in the case: {other}", case["name"]),
    };
    let anizip_failed = matches!(anizip, Answer::Failed);
    match anime_detect::after_anizip(&t, &anizip) {
        Some(d) => d,
        None => {
            asks.push("anilist");
            let anilist = match &case["anilist"] {
                Value::String(s) if s == "failed" => Answer::Failed,
                Value::Array(list) => Answer::Found(list.iter().filter_map(anime_detect::anilist_candidate).collect()),
                other => panic!("{}: AniList asked but not in the case: {other}", case["name"]),
            };
            anime_detect::after_anilist(&t, anizip_failed, &anilist)
        }
    }
}

#[test]
fn fixture_cases() {
    for case in fixture()["cases"].as_array().unwrap() {
        let mut asks = vec![];
        let got = match run(case, &mut asks) {
            Detection::Anime(ids) => json!({
                "result": "anime",
                "anilistId": ids.anilist_id,
                "malId": ids.mal_id,
                "kitsuId": ids.kitsu_id,
                "via": ids.via.as_str(),
                "score": ids.score,
                "asks": asks,
            }),
            Detection::NotAnime => json!({ "result": "notAnime", "asks": asks }),
            Detection::Unknown => json!({ "result": "unknown", "asks": asks }),
        };
        assert_eq!(got, case["expect"], "{}", case["name"]);
    }
}

#[test]
fn years() {
    for y in fixture()["years"].as_array().unwrap() {
        assert_eq!(
            anime_detect::stremio_year(y["raw"].as_str()),
            y["year"].as_i64(),
            "{}",
            y["raw"]
        );
    }
}
