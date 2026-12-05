//! A tiny test source written in WAT (no third-party sources), run through the real host: results, error codes,
//! and the std, html (including a change), net and defaults imports.

use std::{
    io::Write,
    sync::{Arc, Mutex},
};

use serde_json::json;

use crate::{
    package::{Package, SourceList},
    source::{app_id, AixSource, SourceEnv},
    AixError, BoxFuture, MemoryStore, Network,
};

struct FixtureNet;

impl Network for FixtureNet {
    fn send(&self, request: yorin_net::Request) -> BoxFuture<Result<yorin_net::Response, yorin_net::NetError>> {
        Box::pin(async move {
            Ok(yorin_net::Response {
                status: 200,
                url: request.url.clone(),
                headers: vec![("content-type".into(), "text/plain".into())],
                set_cookie: vec![],
                body: format!("body of {}", request.url).into_bytes().into(),
            })
        })
    }
}

fn wat_string(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("\\{b:02x}")).collect()
}

/// A result buffer: `[len][cap][postcard]`.
fn result(postcard: &[u8]) -> Vec<u8> {
    let len = (postcard.len() + 8) as i32;
    let mut out = len.to_le_bytes().to_vec();
    out.extend(len.to_le_bytes());
    out.extend_from_slice(postcard);
    out
}

fn module() -> Vec<u8> {
    let html = b"<html><body><p>Hi <span>there</span> you</p></body></html>";
    let listings = result(&[1, 3, b'p', b'o', b'p', 7, b'P', b'o', b'p', b'u', b'l', b'a', b'r', 0]);
    let empty_page = result(&[0, 0]);
    let url = b"https://example.invalid/data";
    let wat = format!(
        r#"(module
  (import "env" "print" (func $print (param i32 i32)))
  (import "std" "buffer_len" (func $buffer_len (param i32) (result i32)))
  (import "std" "read_buffer" (func $read_buffer (param i32 i32 i32) (result i32)))
  (import "html" "parse" (func $parse (param i32 i32 i32 i32) (result i32)))
  (import "html" "select_first" (func $select_first (param i32 i32 i32) (result i32)))
  (import "html" "text" (func $text (param i32) (result i32)))
  (import "html" "remove" (func $remove (param i32) (result i32)))
  (import "net" "init" (func $init (param i32) (result i32)))
  (import "net" "set_url" (func $set_url (param i32 i32 i32) (result i32)))
  (import "net" "send" (func $send (param i32) (result i32)))
  (import "net" "data_len" (func $data_len (param i32) (result i32)))
  (import "net" "read_data" (func $read_data (param i32 i32 i32) (result i32)))
  (import "defaults" "get" (func $get (param i32 i32) (result i32)))
  (import "made_up" "thing" (func $made_up (result i32)))
  (memory (export "memory") 1)
  (data (i32.const 100) "{html}")
  (data (i32.const 400) "p")
  (data (i32.const 404) "span")
  (data (i32.const 410) "body")
  (data (i32.const 420) "{url}")
  (data (i32.const 500) "greeting")
  (data (i32.const 1024) "{listings}")
  (data (i32.const 2048) "{empty_page}")
  (func $print_rid (param $rid i32)
    (local $len i32)
    (local.set $len (call $buffer_len (local.get $rid)))
    (drop (call $read_buffer (local.get $rid) (i32.const 8192) (local.get $len)))
    (call $print (i32.const 8192) (local.get $len)))
  (func (export "start"))
  (func (export "free_result") (param i32))
  (func (export "get_listings") (result i32) (i32.const 1024))
  (func (export "get_manga_list") (param i32 i32) (result i32) (i32.const -2))
  (func (export "get_search_manga_list") (param $q i32) (param $page i32) (param $f i32) (result i32)
    (local $doc i32)
    (local $req i32)
    (local $len i32)
    ;; the query
    (call $print_rid (local.get $q))
    ;; html: the paragraph's text, then again without its span
    (local.set $doc (call $parse (i32.const 100) (i32.const {html_len}) (i32.const 0) (i32.const 0)))
    (call $print_rid (call $text (call $select_first (local.get $doc) (i32.const 400) (i32.const 1))))
    (drop (call $remove (call $select_first (local.get $doc) (i32.const 404) (i32.const 4))))
    (call $print_rid (call $text (call $select_first (local.get $doc) (i32.const 410) (i32.const 4))))
    ;; net
    (local.set $req (call $init (i32.const 0)))
    (drop (call $set_url (local.get $req) (i32.const 420) (i32.const {url_len})))
    (drop (call $send (local.get $req)))
    (local.set $len (call $data_len (local.get $req)))
    (drop (call $read_data (local.get $req) (i32.const 8192) (local.get $len)))
    (call $print (i32.const 8192) (local.get $len))
    ;; defaults
    (call $print_rid (call $get (i32.const 500) (i32.const 8)))
    ;; an unknown import answers -1
    (if (i32.ne (call $made_up) (i32.const -1)) (then unreachable))
    (i32.const 2048))
  (func (export "get_manga_update") (param i32 i32 i32) (result i32) unreachable)
)"#,
        html = wat_string(html),
        html_len = html.len(),
        url = wat_string(url),
        url_len = url.len(),
        listings = wat_string(&listings),
        empty_page = wat_string(&empty_page),
    );
    wat::parse_str(wat).expect("valid WAT")
}

fn package_zip(wasm: &[u8]) -> Vec<u8> {
    let mut buf = std::io::Cursor::new(Vec::new());
    {
        let mut zip = zip::ZipWriter::new(&mut buf);
        let options = zip::write::SimpleFileOptions::default();
        zip.start_file("Payload/source.json", options).unwrap();
        zip.write_all(
            br#"{"info":{"id":"en.test","name":"Test Source","version":3,"url":"https://example.invalid","languages":["en"],"contentRating":0},
                "listings":[{"id":"Latest"}]}"#,
        )
        .unwrap();
        zip.start_file("Payload/main.wasm", options).unwrap();
        zip.write_all(wasm).unwrap();
        zip.start_file("Payload/settings.json", options).unwrap();
        zip.write_all(br#"[{"type":"text","key":"greeting","title":"Greeting","default":"hello from defaults"}]"#)
            .unwrap();
        zip.start_file("Payload/filters.json", options).unwrap();
        zip.write_all(br#"[{"type":"text","title":"Author"}]"#).unwrap();
        zip.finish().unwrap();
    }
    buf.into_inner()
}

fn source(runtime: &tokio::runtime::Runtime, log: Arc<Mutex<Vec<String>>>) -> Arc<AixSource> {
    let package = Package::parse(&package_zip(&module())).expect("package");
    assert_eq!(package.info.id, "en.test");
    assert_eq!(package.listings[0].name, "Latest");
    let env = SourceEnv {
        net: Arc::new(FixtureNet),
        runtime: runtime.handle().clone(),
        store: Arc::new(MemoryStore::default()),
        log: Arc::new(move |m: &str| log.lock().unwrap().push(m.to_string())),
        rate_limits_enabled: true,
    };
    AixSource::new(&package, vec![], env).expect("source")
}

#[test]
fn runs_a_wasm_source_through_the_host() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let log = Arc::new(Mutex::new(vec![]));
    let src = source(&runtime, log.clone());
    assert_eq!(src.id, app_id("en.test"));
    // One static listing is "Popular" (the first); Latest only shows up with the dynamic listings.
    assert!(!src.supports_latest);
    runtime.block_on(async {
        // Results and listings.
        let listings = src.listings().await.unwrap();
        assert_eq!(
            listings.iter().map(|l| l.id.as_str()).collect::<Vec<_>>(),
            ["Latest", "pop"]
        );
        // An aidoku-rs error code.
        match src.latest(1).await {
            Err(AixError::Code { code: -2, function }) => assert_eq!(function, "get_manga_list"),
            other => panic!("unexpected {other:?}"),
        }
        // A search runs every import the module uses.
        let page = src.search(1, "  one piece ", &json!(null)).await.unwrap();
        assert!(page.entries.is_empty() && !page.has_next_page);
        // A trap is reported and the next call gets a fresh instance.
        assert!(matches!(
            src.manga_update(crate::models::Manga::new("k", ""), true, true).await,
            Err(AixError::Aborted(_))
        ));
        assert_eq!(src.listings().await.unwrap().len(), 2);
    });
    let log = log.lock().unwrap().clone();
    let printed: Vec<&str> = log.iter().map(|l| l.trim_start_matches("[Test Source] ")).collect();
    assert!(printed.contains(&"one piece"), "{printed:?}");
    assert!(printed.contains(&"Hi there you"), "{printed:?}");
    assert!(printed.contains(&"Hi you"), "{printed:?}");
    assert!(printed.contains(&"body of https://example.invalid/data"), "{printed:?}");
    assert!(printed.contains(&"\u{13}hello from defaults"), "{printed:?}");
    assert!(printed
        .iter()
        .any(|l| l.contains("Unsupported host function made_up.thing")));
}

#[test]
fn settings_and_filters_come_from_the_package() {
    let runtime = tokio::runtime::Runtime::new().unwrap();
    let src = source(&runtime, Arc::default());
    let view = src.settings_view();
    assert_eq!(view[0]["key"], "greeting");
    assert_eq!(view[0]["value"], "hello from defaults");
    src.set_setting("greeting", &json!("changed")).unwrap();
    assert_eq!(src.settings_view()[0]["value"], "changed");
    let filters = runtime.block_on(src.filters_json());
    assert_eq!(filters, json!([{ "type": "text", "name": "Author", "state": "" }]));
}

#[test]
fn parses_source_lists() {
    let list = SourceList::parse(
        br#"{"name":"Test list","sources":[
            {"id":"en.a","name":"A","version":2,"iconURL":"icons/a.png","downloadURL":"sources/a.aix","languages":["en"],"contentRating":2},
            {"id":"multi.b","name":"B","version":1,"downloadURL":"https://example.invalid/b.aix","languages":["en","fr"]},
            {"broken":true}
        ]}"#,
    )
    .unwrap();
    assert_eq!(list.name.as_deref(), Some("Test list"));
    assert_eq!(list.sources.len(), 2);
    let base = "https://example.invalid/repo/index.min.json";
    assert_eq!(
        list.sources[0].package_url(base).unwrap(),
        "https://example.invalid/repo/sources/a.aix"
    );
    assert_eq!(
        list.sources[0].icon_url(base).unwrap(),
        "https://example.invalid/repo/icons/a.png"
    );
    assert!(list.sources[0].is_nsfw());
    assert_eq!(list.sources[1].lang(), "all");
    assert!(SourceList::is_aidoku_list(br#"{"sources":[]}"#));
    assert!(!SourceList::is_aidoku_list(br#"[{"pkg":"x"}]"#));
    let legacy = SourceList::parse(br#"[{"id":"en.old","file":"en.old.aix"}]"#).unwrap_err();
    assert!(legacy.to_string().contains("old versions of Aidoku"));
}

#[test]
fn source_ids_match_ios() {
    // Kotlin/iOS `generateId`; same values as yorin-js.
    assert_eq!(crate::generate_source_id("Aster Scans", "en", 1), 1931493862544259486);
}

#[test]
fn canvas_draws_scaled_crops() {
    use image::{Rgba, RgbaImage};
    let mut canvas = crate::canvas::HostCanvas::new(4.0, 4.0).unwrap();
    let red = RgbaImage::from_pixel(1, 1, Rgba([255, 0, 0, 255]));
    canvas.draw(
        &red,
        crate::canvas::Rect {
            x: 2.0,
            y: 2.0,
            w: 2.0,
            h: 2.0,
        },
    );
    assert_eq!(canvas.image.get_pixel(3, 3), &Rgba([255, 0, 0, 255]));
    assert_eq!(canvas.image.get_pixel(0, 0)[3], 0);
    let encoded = crate::canvas::HostImage::from_image(canvas.image.clone())
        .encoded()
        .unwrap();
    assert_eq!(&encoded[..4], b"\x89PNG");
}
