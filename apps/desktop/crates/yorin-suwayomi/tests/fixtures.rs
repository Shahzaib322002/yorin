//! `contracts/fixtures/suwayomi` against its answer key, `expected.json` (iOS and Android check the same).

use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Duration,
};

use serde_json::Value;
use yorin_suwayomi::{
    client::decode, models, queries, server, BoxFuture, BrowseType, ExtensionAction, Http, SuwayomiClient,
    SuwayomiError,
};

fn read(name: &str) -> String {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../contracts/fixtures/suwayomi")
        .join(name);
    std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

fn expected() -> Value {
    serde_json::from_str(&read("expected.json")).unwrap()
}

fn data(name: &str) -> Value {
    decode(200, read(name).as_bytes()).unwrap()
}

fn s<'a>(v: &'a Value, key: &str) -> &'a str {
    v[key].as_str().unwrap()
}

#[test]
fn addresses_ids_and_auth() {
    let e = expected();
    for case in e["normalizeUrl"].as_array().unwrap() {
        assert_eq!(
            server::normalize_url(s(case, "input")).as_deref(),
            case["output"].as_str(),
            "{case}"
        );
    }
    for case in e["serverId"].as_array().unwrap() {
        assert_eq!(
            format!("suwayomi/{}/{}", s(case, "url"), s(case, "user")),
            s(case, "key")
        );
        assert_eq!(
            server::server_id(s(case, "url"), s(case, "user")),
            case["value"].as_i64().unwrap(),
            "{case}"
        );
    }
    for case in e["sourceId"].as_array().unwrap() {
        let server_id = case["serverId"].as_i64().unwrap();
        assert_eq!(
            format!("suwayomi/{server_id}/{}", s(case, "remoteSourceId")),
            s(case, "key")
        );
        assert_eq!(
            server::source_id(server_id, s(case, "remoteSourceId")),
            case["value"].as_i64().unwrap(),
            "{case}"
        );
    }
    for case in e["authHeader"].as_array().unwrap() {
        assert_eq!(
            server::basic_auth(s(case, "user"), s(case, "password")).as_deref(),
            case["value"].as_str(),
            "{case}"
        );
    }
    assert_eq!(server::GRAPHQL_PATH, s(&e, "graphqlPath"));
}

#[test]
fn answers_parse_with_the_shared_rules() {
    let e = expected();
    let base = s(&e, "base");

    let about = models::about(&data("about.json")).unwrap();
    assert_eq!(about.name, s(&e["about"], "name"));
    assert_eq!(about.version, s(&e["about"], "version"));

    let sources = serde_json::to_value(models::sources(&data("sources.json"))).unwrap();
    assert_eq!(sources, e["sources"]);

    let page = models::browse(&data("browse.json"), base);
    assert_eq!(page.has_next_page, e["browse"]["hasNextPage"].as_bool().unwrap());
    let want = e["browse"]["mangas"].as_array().unwrap();
    assert_eq!(page.mangas.len(), want.len());
    for (m, w) in page.mangas.iter().zip(want) {
        check_manga(m, w);
    }

    let manga = models::manga_details(&data("manga.json"), base).unwrap();
    check_manga(&manga, &e["manga"]);
    assert_eq!(manga.author.as_deref(), e["manga"]["author"].as_str());
    assert_eq!(manga.artist.as_deref(), e["manga"]["artist"].as_str());
    assert_eq!(manga.description.as_deref(), e["manga"]["description"].as_str());

    let chapters = models::chapters(&data("chapters.json"));
    let want = e["chapters"].as_array().unwrap();
    assert_eq!(chapters.len(), want.len());
    for (c, w) in chapters.iter().zip(want) {
        assert_eq!(c.url, s(w, "url"));
        assert_eq!(c.name, s(w, "name"));
        assert_eq!(c.chapter_number, w["chapterNumber"].as_f64().unwrap());
        assert_eq!(c.scanlator.as_deref(), w["scanlator"].as_str());
        assert_eq!(c.date_upload, w["dateUpload"].as_i64().unwrap());
    }

    let pages = models::pages(&data("pages.json"), base);
    let want: Vec<&str> = e["pages"]
        .as_array()
        .unwrap()
        .iter()
        .map(|p| p.as_str().unwrap())
        .collect();
    assert_eq!(pages, want);

    let exts = models::extensions(&data("extensions.json"), base);
    let want = e["extensions"].as_array().unwrap();
    assert_eq!(exts.len(), want.len());
    for (x, w) in exts.iter().zip(want) {
        assert_eq!(x.pkg_name, s(w, "pkgName"));
        assert_eq!(x.name, s(w, "name"));
        assert_eq!(x.is_installed, w["isInstalled"].as_bool().unwrap());
        assert_eq!(x.has_update, w["hasUpdate"].as_bool().unwrap());
        assert_eq!(x.icon_url.as_deref(), w["iconUrl"].as_str());
    }
}

fn check_manga(m: &models::Manga, w: &Value) {
    assert_eq!(m.url, s(w, "url"));
    assert_eq!(m.title, s(w, "title"));
    assert_eq!(m.thumbnail_url.as_deref(), w["thumbnailUrl"].as_str());
    assert_eq!(i64::from(m.status), w["status"].as_i64().unwrap());
    assert_eq!(m.genre.as_deref(), w["genre"].as_str());
    assert_eq!(m.initialized, w["initialized"].as_bool().unwrap());
}

#[test]
fn errors() {
    let e = expected();
    assert_eq!(
        decode(200, read("error.json").as_bytes()),
        Err(SuwayomiError::Server(s(&e, "errorMessage").to_string()))
    );
    assert_eq!(decode(401, b"Unauthorized"), Err(SuwayomiError::Unauthorized));
    assert_eq!(SuwayomiError::Unauthorized.to_string(), "Wrong username or password");
    assert_eq!(
        decode(200, b"<!doctype html><html></html>"),
        Err(SuwayomiError::NotSuwayomi)
    );
    assert_eq!(
        SuwayomiError::NotSuwayomi.to_string(),
        "No Suwayomi server at this address"
    );
    assert_eq!(decode(200, br#"{"hello":"world"}"#), Err(SuwayomiError::NotSuwayomi));
}

/// Method, URL, headers and the JSON body of a request.
type Sent = (String, String, Vec<(String, String)>, Value);

/// Answers every request with one fixture (or a status) and remembers what was sent.
struct Stub {
    status: u16,
    body: String,
    seen: Mutex<Vec<Sent>>,
}

impl Http for Stub {
    fn send(
        &self,
        method: &str,
        url: &str,
        headers: Vec<(String, String)>,
        body: Option<Vec<u8>>,
        _timeout: Duration,
    ) -> BoxFuture<Result<(u16, Vec<u8>), String>> {
        let sent: Value = serde_json::from_slice(&body.unwrap_or_default()).unwrap();
        self.seen
            .lock()
            .unwrap()
            .push((method.to_string(), url.to_string(), headers, sent));
        let answer = (self.status, self.body.clone().into_bytes());
        Box::pin(async move { Ok(answer) })
    }
}

fn stub(status: u16, body: String) -> Arc<Stub> {
    Arc::new(Stub {
        status,
        body,
        seen: Mutex::new(vec![]),
    })
}

#[tokio::test]
async fn the_client_sends_the_documents_with_auth_and_long_strings() {
    let e = expected();
    let base = s(&e, "base");
    let http = stub(200, read("browse.json"));
    let client = SuwayomiClient::new(http.clone(), base, "sample-user", "not-a-real-pass");
    let page = client
        .browse("7000000000000000001", BrowseType::Search, 2, Some("moon"))
        .await
        .unwrap();
    assert_eq!(page.mangas[0].url, "412");
    let seen = http.seen.lock().unwrap().clone();
    let (method, url, headers, body) = &seen[0];
    assert_eq!(method, "POST");
    assert_eq!(url, &format!("{base}/api/graphql"));
    assert!(headers.contains(&(
        "Authorization".to_string(),
        "Basic c2FtcGxlLXVzZXI6bm90LWEtcmVhbC1wYXNz".to_string()
    )));
    assert!(headers.contains(&("Content-Type".to_string(), "application/json".to_string())));
    assert_eq!(body["query"].as_str().unwrap(), queries::fetch_source_manga());
    // LongString: the source id is a JSON string in the variables too.
    assert_eq!(body["variables"]["source"], Value::String("7000000000000000001".into()));
    assert_eq!(body["variables"]["type"], "SEARCH");
    assert_eq!(body["variables"]["page"], 2);
    assert_eq!(body["variables"]["query"], "moon");

    let http = stub(200, read("about.json"));
    let about = SuwayomiClient::new(http.clone(), base, "", "").about().await.unwrap();
    assert_eq!(about.version, "v2.4.2373");
    let seen = http.seen.lock().unwrap().clone();
    assert!(
        seen[0].2.iter().all(|(k, _)| k != "Authorization"),
        "no header without a user"
    );
    assert_eq!(seen[0].3["query"], queries::ABOUT);

    let http = stub(
        200,
        r#"{"data":{"updateExtension":{"extension":{"pkgName":"x","isInstalled":true,"hasUpdate":false}}}}"#.into(),
    );
    SuwayomiClient::new(http.clone(), base, "", "")
        .extension_action("x", ExtensionAction::Install)
        .await
        .unwrap();
    let body = http.seen.lock().unwrap()[0].3.clone();
    assert_eq!(body["query"], queries::UPDATE_EXTENSION);
    assert_eq!(body["variables"]["id"], "x");
    assert_eq!(body["variables"]["install"], true);
    assert!(body["variables"]["uninstall"].is_null());
}

#[tokio::test]
async fn a_401_is_a_wrong_password() {
    let http = stub(401, String::new());
    let err = SuwayomiClient::new(http, "http://192.168.1.20:4567", "sample-user", "wrong")
        .about()
        .await
        .unwrap_err();
    assert_eq!(err, SuwayomiError::Unauthorized);
    assert_eq!(err.to_string(), "Wrong username or password");

    let http = stub(200, read("error.json"));
    let err = SuwayomiClient::new(http, "http://192.168.1.20:4567", "", "")
        .browse("123", BrowseType::Popular, 1, None)
        .await
        .unwrap_err();
    assert_eq!(err.to_string(), "No source with id 123");
}
