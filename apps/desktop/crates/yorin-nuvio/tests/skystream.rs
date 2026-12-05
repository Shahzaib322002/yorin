//! The shared SkyStream-format cases (`contracts/fixtures/skystream/cases.json`): repositories read into the Yorin
//! form (CloudStream refused), `.sky` files opened, and plugins run behind the adapter through the real runtime,
//! against the local test server (`support`).

mod support;

use std::{collections::HashMap, io::Read, sync::Arc, time::Instant};

use serde_json::{Map, Value};
use support::{read_json, ServerTransport};
use yorin_nuvio::{
    manifest::{self, ManifestError},
    skystream::{self, TitleHint},
    MediaType, PluginError, Provider, RunGlobals, StreamRequest,
};

const NAME: &str = "skystream";

fn cases() -> Value {
    read_json(&support::fixtures(NAME).join("cases.json"))
}

fn fetcher(
    transport: &Arc<ServerTransport>,
) -> impl Fn(String) -> futures_util::future::BoxFuture<'static, Result<String, String>> {
    let transport = transport.clone();
    move |url: String| {
        let transport = transport.clone();
        Box::pin(async move {
            let (status, body) = support::fetch(&transport, &url).await;
            if status != 200 {
                return Err(format!("HTTP {status} from {url}"));
            }
            if body.len() > manifest::MAX_MANIFEST_BYTES {
                return Err("too large".into());
            }
            Ok(String::from_utf8_lossy(&body).into_owned())
        })
    }
}

/// Every provider of the first repository, installed the way the app does it.
async fn install(transport: &Arc<ServerTransport>) -> HashMap<String, Provider> {
    let link = cases()["repositories"][0]["link"].as_str().unwrap().to_string();
    let repo = skystream::load_repository(&link, fetcher(transport)).await.unwrap();
    let mut providers = HashMap::new();
    for entry in &repo.manifest.providers {
        let (status, sky) = support::fetch(transport, &entry.filename).await;
        assert_eq!(status, 200, "{}", entry.filename);
        let script = skystream::plugin_js(&sky).unwrap();
        providers.insert(entry.id.clone(), Provider::from_entry(entry.id.clone(), entry, &script));
    }
    providers
}

/// Only the expected fields are compared; an expected `null` must be missing (or null).
fn assert_subset(context: &str, expected: &Value, actual: &Value) {
    for (key, want) in expected.as_object().unwrap() {
        let got = actual.get(key).unwrap_or(&Value::Null);
        if want.is_object() && key == "skystream" {
            assert_subset(&format!("{context}.{key}"), want, got);
            continue;
        }
        assert_eq!(got, want, "{context}, field {key}\nfull: {actual:#}");
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn repositories_read_as_the_cases_say() {
    let (_, transport) = support::start(NAME).await;
    for repo in cases()["repositories"].as_array().unwrap() {
        let link = repo["link"].as_str().unwrap();
        let result = skystream::load_repository(link, fetcher(&transport)).await;
        if let Some(error) = repo.get("error") {
            let err = result.expect_err(link);
            match error.as_str().unwrap() {
                "cloudstream" => assert_eq!(err, ManifestError::CloudStream, "{link}"),
                "noMediaPlugins" => assert_eq!(err, ManifestError::NoMediaPlugins, "{link}"),
                other => panic!("unknown error {other}"),
            }
            continue;
        }
        let r = result.unwrap_or_else(|e| panic!("{link}: {e}"));
        assert_eq!(r.url, repo["url"].as_str().unwrap());
        let want = &repo["expect"];
        let form: Value = serde_json::from_str(&r.text).unwrap();
        assert_eq!(r.manifest.name, want["name"].as_str().unwrap(), "{link}");
        assert_eq!(r.manifest.format.as_deref(), want["format"].as_str(), "{link}");
        if let Some(d) = want.get("description") {
            assert_eq!(r.manifest.description.as_deref(), d.as_str(), "{link}");
        }
        let ids: Vec<&str> = r.manifest.providers.iter().map(|p| p.id.as_str()).collect();
        let want_ids: Vec<&str> = want["providerIds"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_str().unwrap())
            .collect();
        assert_eq!(ids, want_ids, "{link}");
        if let Some(providers) = want.get("providers").and_then(Value::as_object) {
            for (id, expected) in providers {
                let scraper = form["scrapers"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .find(|s| s["id"] == *id)
                    .unwrap_or_else(|| panic!("{id} missing"));
                assert_subset(id, expected, scraper);
                // The parsed entry agrees with the stored form.
                let entry = r.manifest.providers.iter().find(|p| p.id == *id).unwrap();
                assert_eq!(entry.skystream.as_ref(), scraper.get("skystream"), "{id}");
                assert_eq!(
                    entry.supports(MediaType::Movie),
                    scraper["supportedTypes"].as_array().unwrap().contains(&"movie".into())
                );
                assert_eq!(
                    entry.supports(MediaType::Tv),
                    scraper["supportedTypes"].as_array().unwrap().contains(&"tv".into())
                );
            }
        }
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn sky_files_hold_the_plugin_sources() {
    let dir = support::fixtures(NAME).join("repo");
    for entry in std::fs::read_dir(dir.join("plugins")).unwrap() {
        let folder = entry.unwrap().path();
        let manifest = read_json(&folder.join("plugin.json"));
        let package = manifest["packageName"].as_str().unwrap();
        let sky = std::fs::read(dir.join("dist").join(format!("{package}.sky"))).unwrap();
        let script = std::fs::read_to_string(folder.join("plugin.js")).unwrap();
        assert_eq!(skystream::plugin_js(&sky).unwrap(), script, "{package}: run pack.py");
        let mut archive = zip::ZipArchive::new(std::io::Cursor::new(&sky)).unwrap();
        let mut json = String::new();
        archive
            .by_name("plugin.json")
            .unwrap()
            .read_to_string(&mut json)
            .unwrap();
        assert_eq!(
            json,
            std::fs::read_to_string(folder.join("plugin.json")).unwrap(),
            "{package}"
        );
    }
    assert!(skystream::plugin_js(b"not a zip").is_err());
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn every_case_passes() {
    let (env, transport) = support::start(NAME).await;
    let providers = install(&transport).await;
    for case in cases()["cases"].as_array().unwrap() {
        let name = case["name"].as_str().unwrap();
        let provider = &providers[case["provider"].as_str().unwrap()];
        let r = &case["request"];
        let request = StreamRequest {
            tmdb_id: r["tmdbId"].as_str().unwrap().into(),
            media_type: MediaType::parse(r["mediaType"].as_str().unwrap()).unwrap(),
            season: r["season"].as_u64().map(|n| n as u32),
            episode: r["episode"].as_u64().map(|n| n as u32),
        };
        let title: Option<TitleHint> = case.get("title").map(|t| serde_json::from_value(t.clone()).unwrap());
        let globals = RunGlobals {
            tmdb_api_key: None,
            settings: Map::new(),
            title,
        };
        let started = Instant::now();
        let result = yorin_nuvio::run(&env, provider, &request, &globals).await;
        if let Some(error) = case.get("error") {
            let err = result.expect_err(name);
            match error["kind"].as_str().unwrap() {
                "timeout" => {
                    assert!(matches!(err, PluginError::Timeout(_)), "{name}: {err:?}");
                    assert!(
                        started.elapsed() < env.limits.provider_timeout + std::time::Duration::from_secs(1),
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
            assert_subset(
                &format!("{name}: stream {i}"),
                want,
                &serde_json::to_value(got).unwrap(),
            );
        }
    }
    let log = transport.log.lock().unwrap();
    assert!(log.iter().all(|u| u.contains(".example.test/")), "{log:#?}");
}
