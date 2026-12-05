//! `contracts/fixtures/torbox` against its answer key, `expected.json` (iOS and Android check the same).

use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
};

use serde_json::Value;
use yorin_torbox::{api, pick_file, BoxFuture, Http, HttpRequest, Method, TorBoxClient, TorBoxError};

fn raw(name: &str) -> Vec<u8> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../contracts/fixtures/torbox")
        .join(name);
    std::fs::read(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

fn expected() -> Value {
    serde_json::from_slice(&raw("expected.json")).unwrap()
}

fn s<'a>(v: &'a Value, key: &str) -> &'a str {
    v[key].as_str().unwrap()
}

#[test]
fn hashes_are_normalised() {
    for case in expected()["normalizeHash"].as_array().unwrap() {
        assert_eq!(
            api::normalize_hash(s(case, "input")).as_deref(),
            case["output"].as_str(),
            "{case}"
        );
    }
}

#[test]
fn request_urls_and_bodies() {
    let e = expected();
    let r = &e["requests"];
    let key = s(&e, "apiKey");
    assert_eq!(api::user_url(), s(&r["user"], "url"));
    assert_eq!(api::check_cached_url(), s(&r["checkCached"], "url"));
    assert_eq!(api::my_list_url(), s(&r["myList"], "url"));
    assert_eq!(api::torrent_url(5550003), s(&r["myListById"], "url"));
    assert_eq!(api::create_url(), s(&r["createTorrent"], "url"));
    assert_eq!(api::request_dl_url(key, 5550001, 1), s(&r["requestDl"], "url"));
    let form = api::create_form(&api::normalize_hash("aerukz4jvpg66ajdivtytk6n54asgrlh").unwrap());
    let want: Vec<(String, String)> = r["createTorrent"]["form"]
        .as_object()
        .unwrap()
        .iter()
        .map(|(k, v)| (k.clone(), v.as_str().unwrap().to_string()))
        .collect();
    let mut got = form.clone();
    got.sort();
    let mut want = want;
    want.sort();
    assert_eq!(got, want);

    let c = &e["checkCached"];
    let asked: Vec<&str> = c["asked"]
        .as_array()
        .unwrap()
        .iter()
        .map(|v| v.as_str().unwrap())
        .collect();
    let hashes = api::check_cached_hashes(asked.iter().copied());
    let body: Value = serde_json::from_slice(&api::check_cached_body(&hashes)).unwrap();
    assert_eq!(body, c["body"]);
}

#[test]
fn cached_sets() {
    for case in expected()["checkCached"]["cached"].as_array().unwrap() {
        let got: Vec<String> = api::cached_hashes(&raw(s(case, "file"))).unwrap().into_iter().collect();
        let want: Vec<String> = case["hashes"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_str().unwrap().to_string())
            .collect();
        assert_eq!(got, want, "{case}");
    }
}

#[test]
fn account_and_plans() {
    let e = expected();
    let a = api::account(&raw(s(&e["account"], "file"))).unwrap();
    assert_eq!(a.plan, e["account"]["plan"].as_i64());
    assert_eq!(a.plan_name.as_deref(), e["account"]["planName"].as_str());
    assert_eq!(
        a.premium_expires_at.as_deref(),
        e["account"]["premiumExpiresAt"].as_str()
    );
    for case in e["planNames"].as_array().unwrap() {
        assert_eq!(
            api::plan_name(case["plan"].as_i64().unwrap()),
            case["name"].as_str(),
            "{case}"
        );
    }
}

#[test]
fn torrents_in_the_account() {
    let e = expected();
    for case in e["findInList"].as_array().unwrap() {
        let list = api::torrents(&raw(s(case, "file"))).unwrap();
        let found = api::find(&list, s(case, "hash"));
        assert_eq!(found.map(|t| t.id), case["torrentId"].as_u64(), "{case}");
        assert_eq!(
            found.map_or(0, |t| t.files.len()) as u64,
            case["files"].as_u64().unwrap(),
            "{case}"
        );
    }
    let by_id = &e["torrentById"];
    let list = api::torrents(&raw(s(by_id, "file"))).unwrap();
    assert_eq!(list.len(), 1);
    assert_eq!(list[0].id, by_id["torrentId"].as_u64().unwrap());
    assert_eq!(list[0].hash, s(by_id, "hash"));
    assert_eq!(list[0].files.len() as u64, by_id["files"].as_u64().unwrap());
    assert_eq!(
        api::created_id(&raw(s(&e["createTorrent"], "file"))).unwrap(),
        e["createTorrent"]["torrentId"].as_u64().unwrap()
    );
    assert_eq!(
        api::download_url(&raw(s(&e["downloadUrl"], "file"))).unwrap(),
        s(&e["downloadUrl"], "url")
    );
}

#[test]
fn file_picks() {
    for case in expected()["pickFile"].as_array().unwrap() {
        let list = api::torrents(&raw(s(case, "file"))).unwrap();
        let t = api::find(&list, s(case, "hash")).unwrap();
        let episode = case["episode"]
            .as_array()
            .map(|a| (a[0].as_u64().unwrap() as u32, a[1].as_u64().unwrap() as u32));
        assert_eq!(
            pick_file(&t.files, case["fileIdx"].as_i64(), case["filename"].as_str(), episode),
            case["fileId"].as_u64(),
            "{}",
            case["_case"]
        );
    }
}

#[test]
fn error_kinds() {
    for case in expected()["errors"].as_array().unwrap() {
        let body = case["file"].as_str().map(raw).unwrap_or_default();
        let e = api::error_of(case["status"].as_u64().unwrap() as u16, &body).expect("an error");
        assert_eq!(e.kind(), s(case, "kind"), "{case}");
    }
}

/// Answers from the fixtures by URL; records every request.
#[derive(Default)]
struct Stub {
    sent: Mutex<Vec<HttpRequest>>,
    /// `mylist` answers this file (the first call), then `mylist_by_id.json` for `?id=`.
    list: &'static str,
}

impl Http for Stub {
    fn send(&self, request: HttpRequest) -> BoxFuture<Result<(u16, Vec<u8>), String>> {
        let url = request.url.clone();
        self.sent.lock().unwrap().push(request);
        let file = if url.contains("/user/me") {
            "user_me.json"
        } else if url.contains("/checkcached") {
            "checkcached.json"
        } else if url.contains("/mylist?id=") {
            "mylist_by_id.json"
        } else if url.contains("/mylist") {
            self.list
        } else if url.contains("/createtorrent") {
            "createtorrent.json"
        } else {
            "requestdl.json"
        };
        let body = raw(file);
        Box::pin(async move { Ok((200, body)) })
    }
}

fn auth_of(r: &HttpRequest) -> Option<String> {
    r.headers
        .iter()
        .find(|(k, _)| k.eq_ignore_ascii_case("authorization"))
        .map(|(_, v)| v.clone())
}

#[tokio::test]
async fn the_client_sends_the_key_only_where_it_belongs() {
    let e = expected();
    let key = s(&e, "apiKey");
    let stub = Arc::new(Stub {
        list: "mylist.json",
        ..Default::default()
    });
    let client = TorBoxClient::new(stub.clone(), key);
    assert_eq!(client.account().await.unwrap().plan_name.as_deref(), Some("Pro"));
    let asked: Vec<&str> = e["checkCached"]["asked"]
        .as_array()
        .unwrap()
        .iter()
        .map(|v| v.as_str().unwrap())
        .collect();
    let cached = client.cached(asked.iter().copied()).await.unwrap();
    assert_eq!(cached.len(), 2);
    // A season pack already in the account: mylist, then the link.
    let url = client
        .link("A1B2C3D4E5F60718293A4B5C6D7E8F9012345678", None, None, Some((1, 2)))
        .await
        .unwrap();
    assert_eq!(url, s(&e["downloadUrl"], "url"));
    // The same torrent again: only requestdl.
    client
        .link("a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", None, None, Some((1, 3)))
        .await
        .unwrap();
    let sent = stub.sent.lock().unwrap();
    let urls: Vec<&str> = sent.iter().map(|r| r.url.as_str()).collect();
    let r = &e["requests"];
    assert_eq!(urls[0], s(&r["user"], "url"));
    assert_eq!(urls[1], s(&r["checkCached"], "url"));
    assert_eq!(sent[1].method, Method::Post);
    let body: Value = serde_json::from_slice(sent[1].body.as_ref().unwrap()).unwrap();
    assert_eq!(body, e["checkCached"]["body"]);
    assert_eq!(urls[2], s(&r["myList"], "url"));
    assert_eq!(urls[3], s(&r["requestDl"], "url"));
    assert_eq!(urls.len(), 5, "the second link needs no mylist");
    assert!(urls[4].ends_with("&torrent_id=5550001&file_id=2"));
    for (i, request) in sent.iter().enumerate() {
        if request.url.contains("/requestdl") {
            assert_eq!(auth_of(request), None, "requestdl has no Authorization header");
        } else {
            assert!(!request.url.contains(key), "the key is never in another URL");
            assert_eq!(
                auth_of(request).as_deref(),
                r["user"]["authorization"].as_str(),
                "request {i}"
            );
        }
    }
}

#[tokio::test]
async fn a_cached_torrent_not_in_the_account_is_added_first() {
    let e = expected();
    let stub = Arc::new(Stub {
        list: "checkcached_empty.json",
        ..Default::default()
    });
    let client = TorBoxClient::new(stub.clone(), s(&e, "apiKey"));
    client
        .link("aerukz4jvpg66ajdivtytk6n54asgrlh", None, None, None)
        .await
        .unwrap();
    let sent = stub.sent.lock().unwrap();
    let r = &e["requests"];
    let urls: Vec<&str> = sent.iter().map(|r| r.url.as_str()).collect();
    assert_eq!(
        urls,
        vec![
            s(&r["myList"], "url"),
            s(&r["createTorrent"], "url"),
            s(&r["myListById"], "url"),
            &format!(
                "{}/torrents/requestdl?token={}&torrent_id=5550003&file_id=0",
                s(&e, "base"),
                s(&e, "apiKey")
            ),
        ]
    );
    let form = String::from_utf8(sent[1].body.clone().unwrap()).unwrap();
    for (k, v) in r["createTorrent"]["form"].as_object().unwrap() {
        assert!(
            form.contains(&format!("name=\"{k}\"\r\n\r\n{}\r\n", v.as_str().unwrap())),
            "{k}"
        );
    }
}

#[tokio::test]
async fn failures_are_errors_without_the_url() {
    struct Down;
    impl Http for Down {
        fn send(&self, request: HttpRequest) -> BoxFuture<Result<(u16, Vec<u8>), String>> {
            let url = request.url;
            Box::pin(async move { Err(format!("error sending request for url ({url})")) })
        }
    }
    let client = TorBoxClient::new(Arc::new(Down), "synthetic-torbox-key-0000");
    let err = client.request_dl(1, 2).await.unwrap_err();
    assert_eq!(err, TorBoxError::Network);
    assert!(!err.to_string().contains("synthetic"));
    assert!(!format!("{client:?}").contains("synthetic"));
}
