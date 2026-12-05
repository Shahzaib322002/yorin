//! The shared Nuvio-format cases (`contracts/fixtures/nuvio/cases.json`) through the real runtime, against the
//! local test server (`support`) that answers `server/routes.json`.

mod support;

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant},
};

use serde_json::{Map, Value};
use support::{read_json, ServerTransport};
use yorin_net::Request;
use yorin_nuvio::{
    manifest::{self, Manifest},
    MediaType, PluginError, Provider, RunGlobals, StreamRequest, Transport,
};

fn fixtures() -> PathBuf {
    support::fixtures("nuvio")
}

async fn start() -> (yorin_nuvio::HostEnv, Arc<ServerTransport>) {
    support::start("nuvio").await
}

async fn get(transport: &Arc<ServerTransport>, url: &str) -> String {
    let response = transport.send(Request::get(url)).await.unwrap();
    assert_eq!(response.status, 200, "{url}");
    response.text()
}

/// Every provider of the fixture repository, downloaded the way the app does it.
async fn install(transport: &Arc<ServerTransport>) -> (Manifest, HashMap<String, Provider>) {
    let cases = read_json(&fixtures().join("cases.json"));
    let manifest_url = manifest::manifest_url(cases["repoLink"].as_str().unwrap()).unwrap();
    assert_eq!(manifest_url, cases["manifestUrl"].as_str().unwrap());
    let manifest = Manifest::parse(&get(transport, &manifest_url).await).unwrap();
    let mut providers = HashMap::new();
    for entry in &manifest.providers {
        let url = manifest::provider_url(&manifest_url, &entry.filename).unwrap();
        let code = get(transport, &url).await;
        providers.insert(
            entry.id.clone(),
            Provider {
                id: entry.id.clone(),
                name: entry.name.clone(),
                code: code.into(),
                wants_series: entry.wants_series,
            },
        );
    }
    (manifest, providers)
}

fn request_of(v: &Value) -> StreamRequest {
    StreamRequest {
        tmdb_id: v["tmdbId"].as_str().unwrap().into(),
        media_type: MediaType::parse(v["mediaType"].as_str().unwrap()).unwrap(),
        season: v["season"].as_u64().map(|n| n as u32),
        episode: v["episode"].as_u64().map(|n| n as u32),
    }
}

fn globals_of(v: &Value) -> RunGlobals {
    RunGlobals {
        tmdb_api_key: v["globals"]["TMDB_API_KEY"].as_str().map(str::to_string),
        settings: Map::new(),
        title: None,
    }
}

/// Only the expected fields are compared; an expected `null` must be missing (or null).
fn assert_subset(case: &str, index: usize, expected: &Value, actual: &Value) {
    for (key, want) in expected.as_object().unwrap() {
        let got = actual.get(key).unwrap_or(&Value::Null);
        assert_eq!(
            got, want,
            "{case}: stream {index}, field {key}\nfull stream: {actual:#}"
        );
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn the_manifest_reads_as_the_cases_say() {
    let (_, transport) = start().await;
    let cases = read_json(&fixtures().join("cases.json"));
    let (manifest, _) = install(&transport).await;
    let want = &cases["manifest"];
    assert_eq!(manifest.name, want["name"].as_str().unwrap());
    assert_eq!(manifest.version.as_deref(), want["version"].as_str());
    let ids: Vec<&str> = manifest.providers.iter().map(|p| p.id.as_str()).collect();
    let want_ids: Vec<&str> = want["providerIds"]
        .as_array()
        .unwrap()
        .iter()
        .map(|v| v.as_str().unwrap())
        .collect();
    assert_eq!(ids, want_ids);
    let manifest_url = cases["manifestUrl"].as_str().unwrap();
    for (id, url) in want["providerUrls"].as_object().unwrap() {
        let entry = manifest.providers.iter().find(|p| p.id == *id).unwrap();
        assert_eq!(
            manifest::provider_url(manifest_url, &entry.filename).as_deref(),
            url.as_str()
        );
    }
    let list = |key: &str| -> Vec<String> {
        want[key]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_str().unwrap().to_string())
            .collect()
    };
    for p in &manifest.providers {
        assert_eq!(!p.enabled, list("offByRepository").contains(&p.id), "{}", p.id);
        assert_eq!(
            p.disabled_on("desktop"),
            list("notOnDesktop").contains(&p.id),
            "{}",
            p.id
        );
        assert_eq!(p.wants_series, list("series").contains(&p.id), "{}", p.id);
        assert_eq!(
            !p.supports(MediaType::Tv),
            list("moviesOnly").contains(&p.id),
            "{}",
            p.id
        );
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn every_case_passes() {
    let (env, transport) = start().await;
    let (_, providers) = install(&transport).await;
    let cases = read_json(&fixtures().join("cases.json"));
    for case in cases["cases"].as_array().unwrap() {
        let name = case["name"].as_str().unwrap();
        let provider = &providers[case["provider"].as_str().unwrap()];
        let started = Instant::now();
        let result = yorin_nuvio::run(&env, provider, &request_of(&case["request"]), &globals_of(case)).await;
        if let Some(error) = case.get("error") {
            let err = result.expect_err(name);
            match error["kind"].as_str().unwrap() {
                "timeout" => {
                    assert!(matches!(err, PluginError::Timeout(_)), "{name}: {err:?}");
                    assert!(
                        started.elapsed() < env.limits.provider_timeout + Duration::from_secs(1),
                        "{name}: stopped late"
                    );
                }
                "script" => {
                    let PluginError::Script(message) = &err else {
                        panic!("{name}: {err:?}")
                    };
                    assert!(
                        message.contains(error["contains"].as_str().unwrap()),
                        "{name}: {message}"
                    );
                }
                other => panic!("unknown error kind {other}"),
            }
            continue;
        }
        let streams = result.unwrap_or_else(|e| panic!("{name}: {e}"));
        let expected = case["streams"].as_array().unwrap();
        assert_eq!(streams.len(), expected.len(), "{name}: {streams:#?}");
        for (i, (want, got)) in expected.iter().zip(&streams).enumerate() {
            assert_subset(name, i, want, &serde_json::to_value(got).unwrap());
        }
    }
    // Nothing reached the network but example.test hosts (the probes were refused before any socket).
    let log = transport.log.lock().unwrap();
    assert!(log.iter().all(|u| u.contains(".example.test/")), "{log:#?}");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn providers_run_in_parallel_and_failures_stay_on_their_row() {
    let (mut env, transport) = start().await;
    env.limits.provider_timeout = Duration::from_secs(3);
    env.limits.overall_timeout = Duration::from_millis(1500);
    let (_, providers) = install(&transport).await;
    let globals = RunGlobals {
        tmdb_api_key: Some("fixture-key".into()),
        settings: Map::new(),
        title: None,
    };
    let list: Vec<(Provider, RunGlobals)> = [
        "example-slow",
        "example-json",
        "example-loop",
        "example-throws",
        "example-junk",
    ]
    .iter()
    .map(|id| (providers[*id].clone(), globals.clone()))
    .collect();
    let started = Instant::now();
    let outcomes = yorin_nuvio::run_all(&env, &list, &StreamRequest::movie("1001")).await;
    // The overall deadline holds even though two providers would run 3 s.
    assert!(
        started.elapsed() < Duration::from_millis(2500),
        "{:?}",
        started.elapsed()
    );
    let ids: Vec<&str> = outcomes.iter().map(|o| o.provider_id.as_str()).collect();
    assert_eq!(
        ids,
        [
            "example-slow",
            "example-json",
            "example-loop",
            "example-throws",
            "example-junk"
        ]
    );
    assert!(matches!(outcomes[0].result, Err(PluginError::Timeout(_))));
    assert_eq!(outcomes[1].result.as_ref().unwrap().len(), 2);
    assert!(matches!(outcomes[2].result, Err(PluginError::Timeout(_))));
    assert!(matches!(outcomes[3].result, Err(PluginError::Script(_))));
    assert_eq!(outcomes[4].result.as_ref().unwrap().len(), 1);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn memory_and_bad_scripts_never_take_the_host_down() {
    let (mut env, _) = start().await;
    env.limits.memory_bytes = 16 * 1024 * 1024;
    env.limits.provider_timeout = Duration::from_secs(5);
    let run = |code: &str| {
        let env = env.clone();
        let provider = Provider {
            id: "inline".into(),
            name: "Inline".into(),
            code: code.into(),
            wants_series: false,
        };
        async move { yorin_nuvio::run(&env, &provider, &StreamRequest::movie("1"), &RunGlobals::default()).await }
    };
    let hog =
        run("module.exports.getStreams = function () { var a = []; for (;;) a.push(new Array(100000).fill('x')); };")
            .await;
    assert!(hog.is_err(), "{hog:?}");
    let syntax = run("function getStreams( {").await;
    assert!(matches!(syntax, Err(PluginError::Script(_))), "{syntax:?}");
    let none = run("var x = 1;").await;
    assert!(
        matches!(&none, Err(PluginError::Script(m)) if m.contains("getStreams")),
        "{none:?}"
    );
    let not_array = run("module.exports.getStreams = async () => ({ url: 'https://a.example.test/x.mp4' });").await;
    assert!(matches!(not_array, Err(PluginError::Script(_))), "{not_array:?}");
    let null = run("module.exports.getStreams = async () => null;").await;
    assert_eq!(null, Ok(vec![]));
    let global = run("function getStreams() { return [{ url: 'https://a.example.test/x.mp4', name: 'G' }]; }").await;
    assert_eq!(global.unwrap().len(), 1);
    // The engine still works afterwards.
    let ok = run("module.exports = { getStreams: async (id, type) => [{ url: 'https://a.example.test/' + id + '.mp4', title: type }] };").await;
    assert_eq!(ok.unwrap()[0].title.as_deref(), Some("movie"));
}
