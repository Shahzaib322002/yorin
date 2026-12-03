//! The `tests.json` conformance cases, run in Rust against saved fixtures (plan §2.3, the M1 gate).
//!
//! Same semantics as the iOS `ExtensionConformanceTests` and the Android `JsExtensionConformanceTest`: routes match
//! the exact URL or a `"match": "prefix"`, the fragment is ignored, anything else is a 404; results are shaped like
//! the app's JSON; expectations are dotted paths with `contains`, `gt` and `localDate`.
//!
//! `tests/extensions/en.testsource` is a synthetic, hand-written extension against `manga.example.test` (no real
//! site): it exercises the host API (HTTP, HTML, JSON, filters, details, chapters, pages) rather than any source.

use std::{
    path::{Path, PathBuf},
    sync::Arc,
};

use serde_json::{json, Map, Value};
use yorin_js::{BoxFuture, Extension, HostEnv, JsError, Transport};
use yorin_net::{NetError, Request, Response};

fn extensions_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/extensions")
}

struct Route {
    url: String,
    prefix: bool,
    data: Vec<u8>,
    file: String,
}

/// Serves tests.json routes the way the app's conformance tests do.
struct FixtureTransport {
    routes: Vec<Route>,
}

impl FixtureTransport {
    fn new(spec: &Value, dir: &Path) -> Self {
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
                            data: std::fs::read(dir.join(&file)).unwrap_or_else(|e| panic!("{file}: {e}")),
                            file,
                        }
                    })
                    .collect()
            })
            .unwrap_or_default();
        Self { routes }
    }
}

impl Transport for FixtureTransport {
    fn send(&self, request: Request) -> BoxFuture<Result<Response, NetError>> {
        let url = request.url.split('#').next().unwrap_or_default().to_string();
        let found = self.routes.iter().find(|r| {
            if r.prefix {
                url.starts_with(&r.url)
            } else {
                url == r.url
            }
        });
        let response = match found {
            Some(route) => Response {
                status: 200,
                url: request.url.clone(),
                headers: vec![(
                    "content-type".into(),
                    if route.file.ends_with(".json") {
                        "application/json"
                    } else {
                        "text/html; charset=utf-8"
                    }
                    .into(),
                )],
                set_cookie: vec![],
                body: route.data.clone().into(),
            },
            None => Response {
                status: 404,
                url: request.url.clone(),
                headers: vec![("content-type".into(), "text/plain".into())],
                set_cookie: vec![],
                body: format!("No fixture for {}", request.url).into_bytes().into(),
            },
        };
        Box::pin(async move { Ok(response) })
    }
}

const MANGA_FIELDS: [&str; 10] = [
    "url",
    "title",
    "artist",
    "author",
    "description",
    "genre",
    "status",
    "thumbnail_url",
    "update_strategy",
    "initialized",
];

fn compact(pairs: Vec<(&str, Value)>) -> Value {
    Value::Object(
        pairs
            .into_iter()
            .filter(|(_, v)| !v.is_null())
            .map(|(k, v)| (k.to_string(), v))
            .collect(),
    )
}

fn app_manga(m: &Value) -> Value {
    compact(
        MANGA_FIELDS
            .iter()
            .map(|f| (*f, m.get(*f).cloned().unwrap_or(Value::Null)))
            .collect(),
    )
}

/// Swift's `Float`: about 7 digits, printed in the shortest form that round-trips.
fn float32(v: f64) -> Value {
    let short: f64 = format!("{}", v as f32).parse().unwrap_or(v);
    json!(short)
}

fn app_chapter(c: &Value) -> Value {
    compact(vec![
        ("url", c["url"].clone()),
        ("name", c["name"].clone()),
        (
            "date_upload",
            json!(c["date_upload"].as_f64().unwrap_or(0.0).trunc() as i64),
        ),
        ("chapter_number", float32(c["chapter_number"].as_f64().unwrap_or(-1.0))),
        ("scanlator", c["scanlator"].clone()),
    ])
}

fn app_page(p: &Value) -> Value {
    compact(vec![
        ("index", p["index"].clone()),
        (
            "url",
            if p["url"].is_null() {
                json!("")
            } else {
                p["url"].clone()
            },
        ),
        ("imageUrl", p["imageUrl"].clone()),
    ])
}

fn input_manga(arg: &Value) -> Value {
    json!({
        "url": arg["url"].as_str().unwrap_or_default(),
        "title": arg["title"].as_str().unwrap_or_default(),
        "status": 0, "update_strategy": 0, "initialized": false
    })
}

fn merge_manga(base: &Value, other: &Value) -> Value {
    let mut m = base.as_object().cloned().unwrap_or_default();
    for f in ["url", "title"] {
        if other[f].as_str().is_some_and(|s| !s.is_empty()) {
            m.insert(f.into(), other[f].clone());
        }
    }
    for f in ["author", "artist", "description", "genre", "thumbnail_url"] {
        if !other[f].is_null() {
            m.insert(f.into(), other[f].clone());
        }
    }
    m.insert(
        "status".into(),
        other
            .get("status")
            .cloned()
            .filter(|v| !v.is_null())
            .unwrap_or(json!(0)),
    );
    m.insert(
        "update_strategy".into(),
        other
            .get("update_strategy")
            .cloned()
            .filter(|v| !v.is_null())
            .unwrap_or(json!(0)),
    );
    m.insert("initialized".into(), json!(true));
    Value::Object(m)
}

async fn invoke(ext: &Extension, source: usize, method: &str, args: Value) -> Result<Value, JsError> {
    let json = ext.invoke(source, method, &args).await?;
    serde_json::from_str(&json).map_err(|e| JsError::Script(e.to_string()))
}

async fn perform(ext: &Extension, source: usize, call: &str, args: &[Value]) -> Result<Value, String> {
    let arg = |i: usize| args.get(i).cloned().unwrap_or(Value::Null);
    let page = |r: Value| {
        json!({
            "mangas": r["mangas"].as_array().map(|a| a.iter().map(app_manga).collect::<Vec<_>>()).unwrap_or_default(),
            "hasNextPage": r["hasNextPage"].as_bool().unwrap_or(false),
        })
    };
    let info = &ext
        .sources
        .get(source)
        .ok_or_else(|| format!("no source {source}"))?
        .info;
    let e = |e: JsError| e.to_string();
    Ok(match call {
        "popular" => page(
            invoke(ext, source, "getPopularManga", json!([arg(0).as_u64().unwrap_or(1)]))
                .await
                .map_err(e)?,
        ),
        "latest" => {
            if !info.supports_latest {
                return Err("Latest updates are not supported by this source".into());
            }
            page(
                invoke(ext, source, "getLatestUpdates", json!([arg(0).as_u64().unwrap_or(1)]))
                    .await
                    .map_err(e)?,
            )
        }
        "search" => {
            let filters = if arg(2).is_null() { json!([]) } else { arg(2) };
            let query = arg(1).as_str().unwrap_or_default().to_string();
            page(
                invoke(
                    ext,
                    source,
                    "getSearchManga",
                    json!([arg(0).as_u64().unwrap_or(1), query, filters]),
                )
                .await
                .map_err(e)?,
            )
        }
        "details" => {
            let manga = input_manga(&arg(0));
            let update = invoke(ext, source, "getMangaUpdate", json!([manga, [], true, false]))
                .await
                .map_err(e)?;
            app_manga(&merge_manga(&manga, &update["manga"]))
        }
        "chapters" => {
            let update = invoke(
                ext,
                source,
                "getMangaUpdate",
                json!([input_manga(&arg(0)), [], false, true]),
            )
            .await
            .map_err(e)?;
            Value::Array(
                update["chapters"]
                    .as_array()
                    .cloned()
                    .unwrap_or_default()
                    .iter()
                    .map(app_chapter)
                    .collect(),
            )
        }
        "mangaUpdate" => {
            let update = invoke(
                ext,
                source,
                "getMangaUpdate",
                json!([input_manga(&arg(0)), [], true, true]),
            )
            .await
            .map_err(e)?;
            json!({
                "manga": app_manga(&update["manga"]),
                "chapters": update["chapters"].as_array().cloned().unwrap_or_default().iter().map(app_chapter).collect::<Vec<_>>(),
            })
        }
        "pages" => {
            let a = arg(0);
            let chapter = json!({
                "url": a["url"].as_str().unwrap_or_default(), "name": a["name"].as_str().unwrap_or_default(),
                "date_upload": 0, "chapter_number": -1
            });
            let pages = invoke(ext, source, "getPageList", json!([chapter])).await.map_err(e)?;
            Value::Array(
                pages
                    .as_array()
                    .cloned()
                    .unwrap_or_default()
                    .iter()
                    .map(app_page)
                    .collect(),
            )
        }
        "imageURL" => {
            let a = arg(0);
            invoke(
                ext,
                source,
                "getImageUrl",
                json!([{ "index": a["index"].as_i64().unwrap_or(0), "url": a["url"].as_str().unwrap_or_default() }]),
            )
            .await
            .map_err(e)?
        }
        "imageTransform" => {
            let a = arg(0);
            let page_arg = json!({ "index": a["index"].as_i64().unwrap_or(0), "url": a["url"].as_str().unwrap_or_default(), "imageUrl": a["imageUrl"] });
            invoke(ext, source, "getImageTransform", json!([page_arg, arg(1), arg(2)]))
                .await
                .map_err(e)?
        }
        other => return Err(format!("Unknown call {other}")),
    })
}

fn resolve(value: &Value, path: &str) -> Option<Value> {
    if path.is_empty() {
        return Some(value.clone());
    }
    let mut current = value;
    let keys: Vec<&str> = path.split('.').collect();
    for (i, key) in keys.iter().enumerate() {
        match current {
            Value::Array(a) => {
                if *key == "length" {
                    return (i == keys.len() - 1).then(|| json!(a.len()));
                }
                current = key.parse::<usize>().ok().and_then(|i| a.get(i))?;
            }
            Value::Object(o) => current = o.get(*key).filter(|v| !v.is_null())?,
            _ => return None,
        }
    }
    Some(current.clone())
}

fn num(v: &Value) -> Option<f64> {
    match v {
        Value::Number(n) => n.as_f64(),
        Value::Bool(b) => Some(if *b { 1.0 } else { 0.0 }),
        _ => None,
    }
}

fn equal(actual: &Value, expected: &Value) -> bool {
    if actual.is_null() {
        return expected.is_null();
    }
    if let (Some(a), Some(b)) = (num(actual), num(expected)) {
        return a == b;
    }
    match (actual, expected) {
        (Value::Array(a), Value::Array(b)) => a.len() == b.len() && a.iter().zip(b).all(|(x, y)| equal(x, y)),
        (Value::Object(a), Value::Object(b)) => {
            let actual_keys = a.iter().filter(|(_, v)| !v.is_null()).count();
            b.len() == actual_keys && b.iter().all(|(k, v)| a.get(k).is_some_and(|x| equal(x, v)))
        }
        _ => actual == expected,
    }
}

fn local_date(millis: f64) -> String {
    use chrono::TimeZone;
    chrono::Local
        .timestamp_millis_opt(millis as i64)
        .single()
        .map(|d| d.format("%Y-%m-%d").to_string())
        .unwrap_or_default()
}

fn show(v: Option<&Value>) -> String {
    v.map(|v| v.to_string()).unwrap_or_else(|| "nil".into())
}

fn check(result: &Value, expect: &Map<String, Value>) -> Vec<String> {
    let mut failures = vec![];
    let mut paths: Vec<&String> = expect.keys().collect();
    paths.sort();
    for path in paths {
        let expected = &expect[path];
        let actual = resolve(result, path);
        let actual = actual.as_ref();
        let label = if path.is_empty() { "result" } else { path.as_str() };
        if let Value::Object(op) = expected {
            if op.len() == 1 {
                let (name, operand) = op.iter().next().unwrap();
                match name.as_str() {
                    "contains" => {
                        let needle = operand
                            .as_str()
                            .map(str::to_string)
                            .unwrap_or_else(|| operand.to_string());
                        if !actual.and_then(Value::as_str).is_some_and(|s| s.contains(&needle)) {
                            failures.push(format!("{label} = {} should contain {operand}", show(actual)));
                        }
                        continue;
                    }
                    "gt" => {
                        if !actual
                            .and_then(Value::as_f64)
                            .is_some_and(|a| a > operand.as_f64().unwrap_or(0.0))
                        {
                            failures.push(format!("{label} = {} should be > {operand}", show(actual)));
                        }
                        continue;
                    }
                    "localDate" => {
                        let got = local_date(actual.and_then(num).unwrap_or(0.0));
                        if Some(got.as_str()) != operand.as_str() {
                            failures.push(format!("{label} is {got}, expected {operand}"));
                        }
                        continue;
                    }
                    _ => {}
                }
            }
        }
        if !actual.is_some_and(|a| equal(a, expected)) {
            failures.push(format!("{label} = {}, expected {expected}", show(actual)));
        }
    }
    failures
}

struct Ext {
    pkg: String,
    dir: PathBuf,
    script: String,
    spec: Value,
}

fn load_all() -> Vec<Ext> {
    let mut out = vec![];
    let Ok(entries) = std::fs::read_dir(extensions_dir()) else {
        return out;
    };
    let mut dirs: Vec<PathBuf> = entries
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| p.is_dir())
        .collect();
    dirs.sort();
    for dir in dirs {
        let pkg = dir.file_name().unwrap().to_string_lossy().to_string();
        let script = std::fs::read_to_string(dir.join("script.js")).expect("script.js");
        let spec: Value = serde_json::from_str(&std::fs::read_to_string(dir.join("tests.json")).unwrap()).unwrap();
        out.push(Ext { pkg, dir, script, spec });
    }
    out
}

fn test_runtime() -> tokio::runtime::Runtime {
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .unwrap()
}

fn run_cases() -> (usize, Vec<String>) {
    let runtime = test_runtime();
    let filter = std::env::var("YORIN_EXT").ok();
    let mut passed = 0;
    let mut failures = vec![];
    for ext in load_all() {
        if filter.as_ref().is_some_and(|f| !ext.pkg.contains(f.as_str())) {
            continue;
        }
        let cases = ext.spec["cases"].as_array().cloned().unwrap_or_default();
        for case in cases {
            let name = case["name"].as_str().unwrap_or("?").to_string();
            let transport: Arc<dyn Transport> = Arc::new(FixtureTransport::new(&ext.spec, &ext.dir));
            let mut env = HostEnv::new(transport, runtime.handle().clone());
            env.rate_limits_enabled = false;
            env.log = Arc::new(|_, _, _| {});
            let started = std::time::Instant::now();
            let outcome = (|| {
                let loaded = Extension::load(&ext.script, &ext.pkg, env).map_err(|e| vec![e.to_string()])?;
                let source = case["source"].as_u64().unwrap_or(0) as usize;
                let call = case["call"].as_str().unwrap_or_default();
                let args = case["args"].as_array().cloned().unwrap_or_default();
                let result = runtime
                    .block_on(perform(&loaded, source, call, &args))
                    .map_err(|e| vec![format!("{call} failed: {e}")])?;
                let f = check(&result, case["expect"].as_object().unwrap_or(&Map::new()));
                if f.is_empty() {
                    Ok(())
                } else {
                    Err(f)
                }
            })();
            let ms = started.elapsed().as_millis();
            match outcome {
                Ok(()) => {
                    passed += 1;
                    println!("ok    {}: {name} ({ms} ms)", ext.pkg);
                }
                Err(f) => {
                    println!("FAIL  {}: {name}", ext.pkg);
                    for line in &f {
                        println!("        {}", line.replace('\n', "\n        "));
                    }
                    failures.push(format!("{}: {name}: {}", ext.pkg, f.join("; ")));
                }
            }
        }
    }
    (passed, failures)
}

#[test]
fn extension_fixture_cases() {
    let (passed, failures) = run_cases();
    println!("\n{passed} passed, {} failed", failures.len());
    assert!(passed >= 9, "expected the test source's cases, ran {passed}");
    assert!(
        failures.is_empty(),
        "{} case(s) failed:\n{}",
        failures.len(),
        failures.join("\n")
    );
}

/// Records every request, then answers from the test source's fixtures.
struct Recording {
    inner: FixtureTransport,
    seen: Arc<std::sync::Mutex<Vec<Request>>>,
}

impl Transport for Recording {
    fn send(&self, request: Request) -> BoxFuture<Result<Response, NetError>> {
        self.seen.lock().unwrap().push(request.clone());
        self.inner.send(request)
    }
}

fn load_test_source(
    runtime: &tokio::runtime::Runtime,
) -> (Extension, Arc<std::sync::Mutex<Vec<Request>>>) {
    let dir = extensions_dir().join("en.testsource");
    let spec: Value = serde_json::from_str(&std::fs::read_to_string(dir.join("tests.json")).unwrap()).unwrap();
    let seen = Arc::default();
    let transport = Recording {
        inner: FixtureTransport::new(&spec, &dir),
        seen: Arc::clone(&seen),
    };
    let mut env = HostEnv::new(Arc::new(transport), runtime.handle().clone());
    env.rate_limits_enabled = false;
    env.log = Arc::new(|_, _, _| {});
    let script = std::fs::read_to_string(dir.join("script.js")).unwrap();
    (Extension::load(&script, "en.testsource", env).unwrap(), seen)
}

#[test]
fn generated_source_id_and_description() {
    let runtime = test_runtime();
    let (ext, _) = load_test_source(&runtime);
    assert_eq!(ext.api, 2);
    let source = &ext.sources[0];
    // Kotlin's generateId("test source/en/1"), the same ID the Android and iOS hosts compute.
    assert_eq!(source.id, 2128163661150998060);
    assert_eq!(source.info.base_url, "https://manga.example.test");
    assert!(source.info.supports_latest);
}

#[test]
fn filters_reach_the_request_and_headers_are_sent() {
    let runtime = test_runtime();
    let (ext, seen) = load_test_source(&runtime);
    let filters = runtime.block_on(invoke(&ext, 0, "getFilterList", json!([]))).unwrap();
    assert_eq!(filters[0]["name"], "Sort");
    let mut chosen = filters.clone();
    chosen[0]["state"] = json!(1);
    chosen[1]["state"] = json!(2);
    let page = runtime
        .block_on(perform(&ext, 0, "search", &[json!(1), json!(""), chosen]))
        .unwrap();
    assert_eq!(page["mangas"][0]["title"], "Test Manga 3");
    let seen = seen.lock().unwrap();
    let request = seen.last().unwrap();
    assert_eq!(
        request.url,
        "https://manga.example.test/search?q=&sort=newest&status=completed&page=1"
    );
    let header = |name: &str| {
        request
            .headers
            .iter()
            .find(|(k, _)| k.eq_ignore_ascii_case(name))
            .map(|(_, v)| v.clone())
    };
    assert_eq!(header("referer").as_deref(), Some("https://manga.example.test/"));
    assert_eq!(header("x-test-client").as_deref(), Some("yorin-tests"));
}

#[test]
fn http_errors_and_unknown_calls_fail_cleanly() {
    let runtime = test_runtime();
    let (ext, _) = load_test_source(&runtime);
    // No fixture: the transport answers 404 and ensureSuccess turns it into an error.
    let missing = runtime.block_on(perform(
        &ext,
        0,
        "details",
        &[json!({"url": "/manga/missing", "title": "Missing"})],
    ));
    let message = missing.unwrap_err();
    assert!(message.contains("404"), "{message}");
    assert!(runtime.block_on(invoke(&ext, 0, "noSuchMethod", json!([]))).is_err());
}
