//! The media sources' `tests.json` cases and the Zangetsu compatibility suite, run in Rust against their saved
//! fixtures (plan §2.3, the M2 gate).
//!
//! Same semantics as the extension repo's Node harness (`scripts/lib/media-runner.mjs`, `expect.mjs`) and the iOS
//! `MediaRuntimeTests`: the real `media-prelude.js` and the script in a fresh context; routes match the exact URL or a
//! `"match": "prefix"` (fragment ignored, `status`/`headers` optional, anything else is a 404); a compat entry's
//! `rewrite` maps old domains first; fetching a media segment fails the case (sources hand segments to the player).
//!
//! `tests/media/en.testmedia` (SDK format) and `tests/media/compat/testmedia.js` (Zangetsu format) are synthetic,
//! hand-written sources against `*.media.example.test` (no real site). They exercise the prelude contract: search,
//! detail, episodes, settings, HLS master parsing, native AES and normalised video sources with subtitles.

use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};

use regex::RegexBuilder;
use serde_json::{json, Value};
use yorin_media_src::{BoxFuture, HostEnv, MediaError, MediaSource, Transport};
use yorin_net::{NetError, Request, Response};

fn media_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/media")
}

fn read_json(path: &Path) -> Value {
    serde_json::from_slice(&std::fs::read(path).unwrap_or_else(|e| panic!("{}: {e}", path.display())))
        .unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

struct Route {
    url: String,
    prefix: bool,
    status: u16,
    headers: Vec<(String, String)>,
    data: Vec<u8>,
    file: String,
}

/// Serves tests.json routes like `mediaFixtureTransport`; records unmatched URLs and segment requests.
struct FixtureTransport {
    routes: Vec<Route>,
    rewrite: Vec<(String, String)>,
    log: Arc<Mutex<Vec<String>>>,
}

const SEGMENT_EXTENSIONS: [&str; 12] = [
    "ts", "m4s", "aac", "m4a", "m4v", "mp4", "fmp4", "cmfv", "cmfa", "mkv", "webm", "TS",
];

fn is_segment(url: &str) -> bool {
    let path = url.split(['?', '#']).next().unwrap_or_default();
    path.rsplit_once('.')
        .is_some_and(|(_, ext)| SEGMENT_EXTENSIONS.iter().any(|e| e.eq_ignore_ascii_case(ext)))
}

impl FixtureTransport {
    fn new(spec: &Value, dir: &Path, rewrite: &Value) -> Self {
        let routes = spec["routes"]
            .as_array()
            .map(|routes| {
                routes
                    .iter()
                    .map(|r| {
                        let file = r["file"].as_str().unwrap_or_default().to_string();
                        Route {
                            url: r["url"].as_str().unwrap_or_default().to_string(),
                            prefix: r["match"].as_str() == Some("prefix"),
                            status: r["status"].as_u64().unwrap_or(200) as u16,
                            headers: r["headers"]
                                .as_object()
                                .map(|h| {
                                    h.iter()
                                        .map(|(k, v)| {
                                            (k.to_ascii_lowercase(), v.as_str().unwrap_or_default().to_string())
                                        })
                                        .collect()
                                })
                                .unwrap_or_default(),
                            data: std::fs::read(dir.join(&file)).unwrap_or_else(|e| panic!("{file}: {e}")),
                            file,
                        }
                    })
                    .collect()
            })
            .unwrap_or_default();
        let rewrite = rewrite
            .as_object()
            .map(|m| {
                m.iter()
                    .map(|(k, v)| (k.clone(), v.as_str().unwrap_or_default().to_string()))
                    .collect()
            })
            .unwrap_or_default();
        Self {
            routes,
            rewrite,
            log: Arc::default(),
        }
    }
}

fn content_type(file: &str) -> &'static str {
    match file.rsplit_once('.').map(|(_, e)| e) {
        Some("json") => "application/json",
        Some("m3u8") => "application/vnd.apple.mpegurl",
        Some("vtt") => "text/vtt",
        Some("xml") => "application/xml",
        Some("js") => "application/javascript",
        _ => "text/html; charset=utf-8",
    }
}

impl Transport for FixtureTransport {
    fn send(&self, request: Request) -> BoxFuture<Result<Response, NetError>> {
        let mut url = request.url.split('#').next().unwrap_or_default().to_string();
        for (from, to) in &self.rewrite {
            if url.starts_with(from.as_str()) {
                url = format!("{to}{}", &url[from.len()..]);
            }
        }
        if is_segment(&url) {
            self.log.lock().unwrap().push(format!("segment requested: {url}"));
            return Box::pin(async move {
                Err(NetError::Network(format!(
                    "segment requested: {url} (sources must never fetch media segments)"
                )))
            });
        }
        let found = self.routes.iter().find(|r| {
            if r.prefix {
                url.starts_with(&r.url)
            } else {
                url == r.url
            }
        });
        let response = match found {
            Some(route) => {
                let mut headers = vec![("content-type".to_string(), content_type(&route.file).to_string())];
                for (k, v) in &route.headers {
                    headers.retain(|(n, _)| n != k);
                    headers.push((k.clone(), v.clone()));
                }
                Response {
                    status: route.status,
                    url: url.clone(),
                    headers,
                    set_cookie: vec![],
                    body: route.data.clone().into(),
                }
            }
            None => {
                self.log
                    .lock()
                    .unwrap()
                    .push(format!("no route for {} {url}", request.method));
                Response {
                    status: 404,
                    url: url.clone(),
                    headers: vec![("content-type".into(), "text/plain".into())],
                    set_cookie: vec![],
                    body: format!("No fixture for {url}").into_bytes().into(),
                }
            }
        };
        Box::pin(async move { Ok(response) })
    }
}

// ── expectations (media-runner.mjs `checkMediaExpectations`, expect.mjs `checkExpectations`) ─────────────

fn regex(pattern: &str) -> regex::Regex {
    RegexBuilder::new(pattern)
        .case_insensitive(true)
        .build()
        .unwrap_or_else(|e| panic!("bad pattern {pattern}: {e}"))
}

fn resolve<'a>(value: &'a Value, path: &str) -> Option<Value> {
    if path.is_empty() {
        return Some(value.clone());
    }
    let mut current: &'a Value = value;
    for key in path.split('.') {
        match current {
            Value::Array(items) => {
                if key == "length" {
                    return Some(json!(items.len()));
                }
                current = items.get(key.parse::<usize>().ok()?)?;
            }
            Value::Object(map) => {
                current = map.get(key)?;
                if current.is_null() {
                    return None;
                }
            }
            _ => return None,
        }
    }
    Some(current.clone())
}

/// NSObject.isEqual on JSON values: numbers and booleans compare as numbers; null fields are ignored in objects.
fn equal(actual: &Value, expected: &Value) -> bool {
    let num = |v: &Value| match v {
        Value::Bool(b) => Some(if *b { 1.0 } else { 0.0 }),
        Value::Number(n) => n.as_f64(),
        _ => None,
    };
    match (actual, expected) {
        (Value::Null, e) => e.is_null(),
        (a, e) if num(a).is_some() && num(e).is_some() => num(a) == num(e),
        (Value::Array(a), Value::Array(e)) => a.len() == e.len() && a.iter().zip(e).all(|(x, y)| equal(x, y)),
        (Value::Object(a), Value::Object(e)) => {
            let present = a.values().filter(|v| !v.is_null()).count();
            e.len() == present && e.iter().all(|(k, v)| a.get(k).is_some_and(|x| equal(x, v)))
        }
        (a, e) => a == e,
    }
}

fn show(v: &Option<Value>) -> String {
    v.as_ref().map(Value::to_string).unwrap_or_else(|| "nil".into())
}

fn check_paths(result: &Value, expect: &Value) -> Vec<String> {
    let mut failures = vec![];
    let sorted: BTreeMap<&String, &Value> = expect.as_object().map(|m| m.iter().collect()).unwrap_or_default();
    for (path, wanted) in sorted {
        let actual = resolve(result, path);
        let label = if path.is_empty() { "result" } else { path.as_str() };
        if let Some(op) = wanted.as_object().filter(|o| o.len() == 1) {
            let (name, operand) = op.iter().next().unwrap();
            match name.as_str() {
                "contains" => {
                    let ok = actual
                        .as_ref()
                        .and_then(Value::as_str)
                        .is_some_and(|s| s.contains(operand.as_str().unwrap_or_default()));
                    if !ok {
                        failures.push(format!("{label} = {} should contain {operand}", show(&actual)));
                    }
                    continue;
                }
                "gt" => {
                    let ok = actual
                        .as_ref()
                        .and_then(Value::as_f64)
                        .is_some_and(|n| n > operand.as_f64().unwrap_or(f64::MAX));
                    if !ok {
                        failures.push(format!("{label} = {} should be > {operand}", show(&actual)));
                    }
                    continue;
                }
                "localDate" => {
                    failures.push(format!("{label}: localDate is not used by media cases"));
                    continue;
                }
                other => {
                    failures.push(format!("Unknown expectation {other} for {label}"));
                    continue;
                }
            }
        }
        if !actual.as_ref().is_some_and(|a| equal(a, wanted)) {
            failures.push(format!("{label} = {}, expected {wanted}", show(&actual)));
        }
    }
    failures
}

fn header<'a>(headers: &'a Value, name: &str) -> Option<&'a Value> {
    headers
        .as_object()?
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case(name))
        .map(|(_, v)| v)
}

fn check_media(call: &str, result: &Value, expect: &Value) -> Vec<String> {
    let mut failures = vec![];
    let list = result.as_array();
    let episodes: Option<Vec<Value>> = match call {
        "getDetail" => Some(result["episodes"].as_array().cloned().unwrap_or_default()),
        "getEpisodes" => Some(list.cloned().unwrap_or_default()),
        _ => None,
    };
    for (name, wanted) in expect.as_object().into_iter().flatten() {
        match name.as_str() {
            "minResults" => {
                let n = wanted.as_u64().unwrap_or(0) as usize;
                if list.is_none_or(|l| l.len() < n) {
                    failures.push(format!(
                        "expected at least {n} result(s), got {}",
                        list.map(|l| l.len().to_string()).unwrap_or_else(|| result.to_string())
                    ));
                }
            }
            "firstTitleMatches" => {
                let title = list
                    .and_then(|l| l.first())
                    .and_then(|f| f["title"].as_str())
                    .unwrap_or("");
                if !regex(wanted.as_str().unwrap_or_default()).is_match(title) {
                    failures.push(format!("first title {title:?} does not match /{wanted}/i"));
                }
            }
            "titleMatches" => {
                let title = result["title"].as_str().unwrap_or("");
                if !regex(wanted.as_str().unwrap_or_default()).is_match(title) {
                    failures.push(format!("title {title:?} does not match /{wanted}/i"));
                }
            }
            "hasEpisodes" => {
                let has = episodes.as_ref().is_some_and(|e| !e.is_empty());
                if has != wanted.as_bool().unwrap_or(false) {
                    failures.push(format!("expected episodes = {wanted}, got {has}"));
                }
            }
            "malId" => {
                if !equal(&result["malId"], wanted) {
                    failures.push(format!("malId = {}, expected {wanted}", result["malId"]));
                }
            }
            "count" => {
                let n = episodes.as_ref().map(Vec::len).or(list.map(Vec::len));
                if n != wanted.as_u64().map(|w| w as usize) {
                    failures.push(format!("expected {wanted} item(s), got {n:?}"));
                }
            }
            "monotonic" => {
                let numbers: Vec<f64> = episodes
                    .iter()
                    .flatten()
                    .map(|e| e["number"].as_f64().unwrap_or(f64::NAN))
                    .collect();
                let bad = (1..numbers.len())
                    .find(|&i| numbers[i].partial_cmp(&numbers[i - 1]) != Some(std::cmp::Ordering::Greater));
                if wanted.as_bool() == Some(true) && (numbers.is_empty() || bad.is_some()) {
                    failures.push(format!("episode numbers are not increasing (at {bad:?})"));
                }
            }
            "someHls" => {
                let some = list.is_some_and(|l| l.iter().any(|s| s["container"] == "hls"));
                if some != wanted.as_bool().unwrap_or(false) {
                    failures.push(format!("expected someHls = {wanted}"));
                }
            }
            "headersHaveReferer" => {
                let all =
                    list.is_some_and(|l| !l.is_empty() && l.iter().all(|s| header(&s["headers"], "referer").is_some()));
                if wanted.as_bool() == Some(true) && !all {
                    failures.push("every source should carry a Referer header".into());
                }
            }
            "subtitleLangs" => {
                let langs: Vec<String> = list
                    .iter()
                    .flat_map(|l| l.iter())
                    .flat_map(|s| s["subtitles"].as_array().cloned().unwrap_or_default())
                    .filter_map(|t| t["lang"].as_str().map(str::to_string))
                    .collect();
                for lang in wanted.as_array().into_iter().flatten().filter_map(Value::as_str) {
                    if !langs.iter().any(|l| l == lang) {
                        failures.push(format!("missing subtitle language {lang}; have {langs:?}"));
                    }
                }
            }
            "paths" => failures.extend(check_paths(result, wanted)),
            "error" => {}
            other => failures.push(format!("unknown expectation {other}")),
        }
    }
    failures
}

fn media_args(call: &str, args: &[Value]) -> Value {
    let arg = |i: usize, default: Value| args.get(i).cloned().unwrap_or(default);
    match call {
        "search" => json!([arg(0, json!("")), arg(1, json!(1)), arg(2, json!({}))]),
        "getHome" => json!([arg(0, json!({}))]),
        "getHomePage" => json!([arg(0, json!("")), arg(1, json!(2)), arg(2, json!({}))]),
        "getDetail" | "getEpisodes" | "getVideoSources" => json!([arg(0, json!("")), arg(1, json!({}))]),
        _ => Value::Array(args.to_vec()),
    }
}

const CALLS: [&str; 8] = [
    "getInfo",
    "getHome",
    "getHomePage",
    "search",
    "getDetail",
    "getEpisodes",
    "getVideoSources",
    "getSettings",
];

/// Runs one case; returns failures plus the unrouted-request log on failure.
async fn run_case(code: &str, source_id: &str, dir: &Path, spec: &Value, case: &Value, rewrite: &Value) -> Vec<String> {
    let transport = Arc::new(FixtureTransport::new(spec, dir, rewrite));
    let log = transport.log.clone();
    let call = case["call"].as_str().unwrap_or_default().to_string();
    if !CALLS.contains(&call.as_str()) {
        return vec![format!("unknown call {call}")];
    }
    let settings = case["settings"].as_object().cloned().unwrap_or_default();
    let env = HostEnv::new(transport, tokio::runtime::Handle::current());
    let code = code.to_string();
    let id = source_id.to_string();
    let source = match tokio::task::spawn_blocking(move || MediaSource::load(&code, &id, &id, settings, env))
        .await
        .unwrap()
    {
        Ok(s) => s,
        Err(e) => return vec![format!("load failed: {e}")],
    };
    let expect = case.get("expect").cloned().unwrap_or(json!({}));
    let args = media_args(&call, case["args"].as_array().map(Vec::as_slice).unwrap_or(&[]));
    let mut failures = match source.invoke(&call, args).await {
        Ok(result) => match expect["error"].as_str() {
            Some(pattern) => vec![format!("expected an error matching /{pattern}/i, got a result")],
            None => check_media(&call, &result, &expect),
        },
        Err(error) => {
            let message = match &error {
                MediaError::Source { message, .. } => message.clone(),
                other => other.to_string(),
            };
            match expect["error"].as_str() {
                Some(pattern) if regex(pattern).is_match(&message) || regex(pattern).is_match(&error.to_string()) => {
                    vec![]
                }
                _ => vec![format!("{call} failed: {message}")],
            }
        }
    };
    let log = log.lock().unwrap().clone();
    failures.extend(log.iter().filter(|l| l.starts_with("segment requested")).cloned());
    if !failures.is_empty() {
        failures.extend(log.into_iter().map(|l| format!("  {l}")));
    }
    failures
}

fn pkgs() -> Vec<(String, PathBuf)> {
    let mut list: Vec<(String, PathBuf)> = std::fs::read_dir(media_dir())
        .unwrap()
        .filter_map(Result::ok)
        .filter(|e| e.path().join("tests.json").exists())
        .map(|e| (e.file_name().to_string_lossy().into_owned(), e.path()))
        .collect();
    list.sort();
    list
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn media_cases_pass() {
    let mut passed = 0;
    let mut failed = vec![];
    for (pkg, dir) in pkgs() {
        let spec = read_json(&dir.join("tests.json"));
        let code = std::fs::read_to_string(dir.join("script.js")).unwrap();
        let source_id = pkg.split_once('.').map(|(_, n)| n).unwrap_or(&pkg).to_string();
        for case in spec["media"].as_array().into_iter().flatten() {
            let failures = run_case(&code, &source_id, &dir, &spec, case, &Value::Null).await;
            let name = format!("{pkg}: {}", case["name"].as_str().unwrap_or_default());
            if failures.is_empty() {
                passed += 1;
                println!("ok    {name}");
            } else {
                println!("FAIL  {name}\n      {}", failures.join("\n      "));
                failed.push(name);
            }
        }
    }
    println!("\n{passed} passed, {} failed", failed.len());
    assert!(passed >= 6, "expected the test source's media cases, ran {passed}");
    assert!(failed.is_empty(), "failing media cases: {failed:#?}");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 4)]
async fn zangetsu_compat_suite_passes() {
    let dir = media_dir().join("compat");
    let manifest = read_json(&dir.join("compat.json"));
    let mut passed = 0;
    let mut skipped = 0;
    let mut failed = vec![];
    for (file, entry) in manifest.as_object().unwrap() {
        let pkg = entry["pkg"].as_str().unwrap();
        let pkg_dir = media_dir().join(pkg);
        let spec = read_json(&pkg_dir.join("tests.json"));
        let code = std::fs::read_to_string(dir.join(file)).unwrap();
        let source_id = file.trim_end_matches(".js");
        for case in spec["media"].as_array().into_iter().flatten() {
            let case_name = case["name"].as_str().unwrap_or_default();
            let name = format!("zangetsu/{file} on {pkg}: {case_name}");
            if entry["skip"].get(case_name).is_some() {
                skipped += 1;
                println!("skip  {name}");
                continue;
            }
            let failures = run_case(&code, source_id, &pkg_dir, &spec, case, &entry["rewrite"]).await;
            if failures.is_empty() {
                passed += 1;
                println!("ok    {name}");
            } else {
                println!("FAIL  {name}\n      {}", failures.join("\n      "));
                failed.push(name);
            }
        }
    }
    println!("\n{passed} passed, {} failed, {skipped} skipped", failed.len());
    assert!(passed >= 6, "expected the compat cases, ran {passed}");
    assert!(failed.is_empty(), "failing compat cases: {failed:#?}");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn describe_reads_settings_and_methods() {
    let dir = media_dir().join("en.testmedia");
    let code = std::fs::read_to_string(dir.join("script.js")).unwrap();
    let env = HostEnv::new(
        Arc::new(FixtureTransport::new(&json!({}), &dir, &Value::Null)),
        tokio::runtime::Handle::current(),
    );
    let source = tokio::task::spawn_blocking(move || {
        MediaSource::load(&code, "en.testmedia", "testmedia", serde_json::Map::new(), env)
    })
    .await
    .unwrap()
    .unwrap();
    assert_eq!(source.description.media_api, 1);
    assert_eq!(source.description.format, "sdk");
    assert!(source.description.methods.iter().any(|m| m == "getVideoSources"));
    assert_eq!(source.description.settings[0].key, "baseUrl");
    let info = source.get_info().await.unwrap();
    assert_eq!(info["name"], "Test Media");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn settings_reach_the_script() {
    // With baseUrl pointed elsewhere, the search asks that host (and finds no fixture there).
    let dir = media_dir().join("en.testmedia");
    let spec = read_json(&dir.join("tests.json"));
    let code = std::fs::read_to_string(dir.join("script.js")).unwrap();
    let transport = Arc::new(FixtureTransport::new(&spec, &dir, &Value::Null));
    let log = transport.log.clone();
    let env = HostEnv::new(transport, tokio::runtime::Handle::current());
    let source = tokio::task::spawn_blocking(move || {
        MediaSource::load(&code, "en.testmedia", "testmedia", serde_json::Map::new(), env)
    })
    .await
    .unwrap()
    .unwrap();
    let mut values = serde_json::Map::new();
    values.insert("baseUrl".into(), json!("https://elsewhere.example.test"));
    source.set_settings(values);
    let _ = source.search("test show", 1, &Default::default()).await;
    let log = log.lock().unwrap().clone();
    assert!(
        log.iter().any(|l| l.contains("https://elsewhere.example.test/")),
        "the new base URL was not used: {log:?}"
    );
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_challenge_becomes_a_challenge_error() {
    struct Challenged;
    impl Transport for Challenged {
        fn send(&self, request: Request) -> BoxFuture<Result<Response, NetError>> {
            let host = url::Url::parse(&request.url).unwrap().host_str().unwrap().to_string();
            Box::pin(async move {
                Err(NetError::Challenge {
                    url: format!("https://{host}/"),
                    host,
                })
            })
        }
    }
    let code = std::fs::read_to_string(media_dir().join("en.testmedia/script.js")).unwrap();
    let env = HostEnv::new(Arc::new(Challenged), tokio::runtime::Handle::current());
    let source = tokio::task::spawn_blocking(move || {
        MediaSource::load(&code, "en.testmedia", "testmedia", serde_json::Map::new(), env)
    })
    .await
    .unwrap()
    .unwrap();
    let error = source.search("test show", 1, &Default::default()).await.unwrap_err();
    assert_eq!(
        error,
        MediaError::Challenge {
            host: "media.example.test".into(),
            url: "https://media.example.test/".into()
        }
    );
}
