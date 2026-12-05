//! `contracts/fixtures/webdav` against its answer key, `expected.json` (iOS and Android check the same).

use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Duration,
};

use serde_json::Value;
use yorin_shares::{listing, propfind, share, BoxFuture, Http, ShareError, WebDavClient};

fn read(name: &str) -> String {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../contracts/fixtures/webdav")
        .join(name);
    std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

fn expected() -> Value {
    serde_json::from_str(&read("expected.json")).unwrap()
}

fn s<'a>(v: &'a Value, key: &str) -> &'a str {
    v[key].as_str().unwrap()
}

#[test]
fn urls_names_ids_and_auth() {
    let e = expected();
    for case in e["sourceId"].as_array().unwrap() {
        assert_eq!(
            share::source_id(s(case, "kind"), s(case, "url"), s(case, "user")),
            case["value"].as_i64().unwrap(),
            "{case}"
        );
    }
    for case in e["normalizeShareUrl"].as_array().unwrap() {
        assert_eq!(
            share::normalize_share_url(s(case, "input")).as_deref(),
            case["output"].as_str(),
            "{case}"
        );
    }
    for case in e["shareName"].as_array().unwrap() {
        assert_eq!(share::share_name(s(case, "url")), s(case, "name"), "{case}");
    }
    for case in e["basicAuth"].as_array().unwrap() {
        assert_eq!(
            share::basic_auth(s(case, "user"), s(case, "password")).as_deref(),
            case["header"].as_str(),
            "{case}"
        );
    }
    for case in e["fileUrl"].as_array().unwrap() {
        assert_eq!(
            share::file_url(s(case, "base"), s(case, "path"), case["folder"].as_bool().unwrap()),
            s(case, "url"),
            "{case}"
        );
    }
    assert_eq!(propfind::BODY, s(&e["propfind"], "body"));
    assert_eq!(propfind::CONTENT_TYPE, s(&e["propfind"]["headers"], "Content-Type"));
}

#[test]
fn listings_search_and_titles() {
    let e = expected();
    for case in e["listings"].as_array().unwrap() {
        let entries = propfind::entries(&read(s(case, "file")), s(case, "base"), s(case, "folder")).unwrap();
        assert_eq!(
            serde_json::to_value(&entries).unwrap(),
            case["entries"],
            "{}",
            s(case, "file")
        );
    }
    for case in e["search"].as_array().unwrap() {
        let listing = e["listings"]
            .as_array()
            .unwrap()
            .iter()
            .find(|l| l["file"] == case["file"])
            .unwrap();
        let entries = propfind::entries(&read(s(case, "file")), s(listing, "base"), s(listing, "folder")).unwrap();
        let names: Vec<String> = listing::search(&entries, s(case, "query"))
            .into_iter()
            .map(|x| x.name)
            .collect();
        assert_eq!(serde_json::to_value(names).unwrap(), case["names"], "{case}");
    }
    for case in e["titles"].as_array().unwrap() {
        assert_eq!(listing::file_title(s(case, "name")), s(case, "title"), "{case}");
    }
    assert!(propfind::parse("<html><body>Hello</body></html>").is_err());
}

/// Method, URL, headers, body.
type Sent = (String, String, Vec<(String, String)>, Option<Vec<u8>>);

/// Records requests and answers with one canned response.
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
        self.seen
            .lock()
            .unwrap()
            .push((method.into(), url.into(), headers, body));
        let answer = (self.status, self.body.clone().into_bytes());
        Box::pin(async move { Ok(answer) })
    }
}

#[tokio::test]
async fn client_lists_with_auth_and_maps_errors() {
    let e = expected();
    let stream = &e["stream"];
    let stub = Arc::new(Stub {
        status: 207,
        body: read(s(stream, "file")),
        seen: Mutex::new(vec![]),
    });
    let client = WebDavClient::new(stub.clone(), s(stream, "base"), "sample-user", "not-a-real-pass");
    let entries = client.list(s(stream, "folder")).await.unwrap();
    {
        let seen = stub.seen.lock().unwrap();
        let (method, url, headers, body) = &seen[0];
        assert_eq!(method, "PROPFIND");
        assert_eq!(url, &format!("{}/Movies/", s(stream, "base")));
        assert!(headers.contains(&("Depth".into(), "1".into())));
        assert!(headers.contains(&(
            "Authorization".into(),
            "Basic c2FtcGxlLXVzZXI6bm90LWEtcmVhbC1wYXNz".into()
        )));
        assert!(!url.contains("not-a-real-pass"));
        assert_eq!(body.as_deref(), Some(propfind::BODY.as_bytes()));
    }
    let video = entries.iter().find(|x| x.name == s(stream, "name")).unwrap();
    assert_eq!(client.url(&video.path, false), s(stream, "url"));
    let subs: Vec<Value> = video
        .subtitles
        .iter()
        .map(|x| {
            serde_json::json!({
                "url": client.url(&x.path, false),
                "format": listing::extension(&x.name),
                "lang": x.lang,
            })
        })
        .collect();
    assert_eq!(Value::Array(subs), stream["subtitles"]);
    assert!(!format!("{client:?}").contains("not-a-real-pass"));

    for (status, body, want) in [
        (401, "", ShareError::Unauthorized),
        (404, "", ShareError::NotFound),
        (405, "", ShareError::NotWebDav),
        (200, "<html></html>", ShareError::NotWebDav),
        (500, "", ShareError::Http(500)),
    ] {
        let stub = Arc::new(Stub {
            status,
            body: body.into(),
            seen: Mutex::new(vec![]),
        });
        let client = WebDavClient::new(stub, "https://nas.example.invalid/dav", "", "");
        assert_eq!(client.list("/").await.unwrap_err(), want);
        assert!(client.headers().is_empty());
    }
}
