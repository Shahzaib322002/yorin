//! `contracts/fixtures/anime-match` against its answer key (iOS `AnimeMatchTests` and Android `AnimeMatchTest`
//! check the same).

use std::path::PathBuf;

use serde_json::{json, Value};
use yorin_media_core::anime_match::{self, AnimeCandidate, AnimeIdentity};

fn fixture(name: &str) -> Value {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../contracts/fixtures/anime-match")
        .join(name);
    serde_json::from_slice(&std::fs::read(&path).unwrap_or_else(|e| panic!("{name}: {e}"))).unwrap()
}

fn text(v: &Value) -> Option<String> {
    v.as_str().map(str::to_string)
}

fn identity(v: &Value) -> AnimeIdentity {
    AnimeIdentity {
        anilist_id: v["anilistId"].as_i64().unwrap_or(0),
        mal_id: v["malId"].as_i64(),
        romaji: text(&v["romaji"]),
        english: text(&v["english"]),
        native: text(&v["native"]),
        synonyms: v["synonyms"]
            .as_array()
            .map(|a| a.iter().filter_map(text).collect())
            .unwrap_or_default(),
        year: v["year"].as_i64(),
        format: text(&v["format"]),
        episodes: v["episodes"].as_i64(),
    }
}

fn candidate(v: &Value) -> AnimeCandidate {
    AnimeCandidate {
        url: text(&v["url"]).unwrap_or_default(),
        title: text(&v["title"]).unwrap_or_default(),
        english_title: text(&v["englishTitle"]),
        year: text(&v["year"]),
        kind: text(&v["type"]),
        episodes: v["episodes"].as_i64(),
    }
}

/// What this implementation makes of every case, in the answer key's shape.
fn computed() -> Value {
    let cases = fixture("cases.json");
    let mut out = serde_json::Map::new();
    for case in cases["cases"].as_array().unwrap() {
        let identity = identity(&case["identity"]);
        let candidates: Vec<AnimeCandidate> = case["candidates"].as_array().unwrap().iter().map(candidate).collect();
        let ranked = anime_match::rank(&identity, &candidates);
        let mut asked = vec![];
        let pick = anime_match::pick(&identity, &candidates, |c| {
            asked.push(c.url.clone());
            case["malIds"][&c.url].as_i64()
        });
        out.insert(
            case["name"].as_str().unwrap().into(),
            json!({
                "ranked": ranked.iter().map(|(c, s)| json!([c.url, s])).collect::<Vec<_>>(),
                "malAsked": asked,
                "pick": pick.map(|m| json!({"url": m.url, "score": m.score, "verified": m.verified})),
            }),
        );
    }
    let mut queries = serde_json::Map::new();
    for q in cases["queries"].as_array().unwrap() {
        queries.insert(
            q["name"].as_str().unwrap().into(),
            json!(identity(&q["identity"]).queries(q["max"].as_u64().unwrap() as usize)),
        );
    }
    json!({ "cases": out, "queries": queries })
}

#[test]
fn matches_the_answer_key() {
    let got = computed();
    let key = fixture("answers.json");
    for (name, want) in key["cases"].as_object().unwrap() {
        assert_eq!(&got["cases"][name], want, "case {name}");
    }
    for (name, want) in key["queries"].as_object().unwrap() {
        assert_eq!(&got["queries"][name], want, "queries {name}");
    }
    assert_eq!(
        key["cases"].as_object().unwrap().len(),
        got["cases"].as_object().unwrap().len(),
        "every case has an answer"
    );
}

/// `cargo test -p yorin-media-core --test anime_match -- --ignored --nocapture` prints what the answer key would be.
#[test]
#[ignore]
fn print_answers() {
    println!("{}", serde_json::to_string_pretty(&computed()).unwrap());
}
