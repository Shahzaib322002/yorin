//! `contracts/fixtures/jellyfin` against its answer key, `expected.json` (iOS and Android check the same).

use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Duration,
};

use serde_json::Value;
use yorin_jellyfin::{
    auth, models, paths, server, BoxFuture, ClientInfo, Http, JellyfinClient, JellyfinError, Method, ReportInput,
    ServerInfo, ServerKind,
};

fn fixture(name: &str) -> Value {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../contracts/fixtures/jellyfin")
        .join(name);
    let bytes = std::fs::read(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
    serde_json::from_slice(&bytes).unwrap()
}

fn expected() -> Value {
    fixture("expected.json")
}

/// Numbers compared as f64 (Rust writes `1.0` where the key says `1`).
fn norm(v: Value) -> Value {
    match v {
        Value::Number(n) => serde_json::json!(n.as_f64().unwrap()),
        Value::Array(a) => Value::Array(a.into_iter().map(norm).collect()),
        Value::Object(o) => Value::Object(o.into_iter().map(|(k, v)| (k, norm(v))).collect()),
        other => other,
    }
}

fn same(actual: impl serde::Serialize, want: &Value, what: &str) {
    assert_eq!(
        norm(serde_json::to_value(actual).unwrap()),
        norm(want.clone()),
        "{what}"
    );
}

fn s<'a>(v: &'a Value, key: &str) -> &'a str {
    v[key].as_str().unwrap()
}

#[test]
fn server_urls_kinds_and_source_id() {
    let e = expected();
    for case in e["normalizeServerUrl"].as_array().unwrap() {
        assert_eq!(
            server::normalize_server_url(s(case, "input")).as_deref(),
            case["output"].as_str(),
            "{case}"
        );
    }
    for case in e["serverKind"].as_array().unwrap() {
        let info = ServerInfo::parse(&fixture(s(case, "file"))).unwrap();
        assert_eq!(info.kind.as_str(), s(case, "kind"));
        assert_eq!(info.name, s(case, "name"));
        assert_eq!(info.id, s(case, "id"));
        assert_eq!(info.version.as_deref(), case["version"].as_str());
    }
    assert_eq!(
        server::source_id(s(&e, "serverId"), s(&e, "userId")),
        e["sourceId"]["value"].as_i64().unwrap()
    );
}

fn client_info(e: &Value) -> ClientInfo {
    let c = &e["authHeaders"]["client"];
    ClientInfo {
        client: s(c, "client").into(),
        device: s(c, "device").into(),
        device_id: s(c, "deviceId").into(),
        version: s(c, "version").into(),
    }
}

#[test]
fn auth_headers() {
    let e = expected();
    let a = &e["authHeaders"];
    let c = client_info(&e);
    let token = s(a, "token");
    let as_map = |h: Vec<(String, String)>| h.into_iter().collect::<std::collections::BTreeMap<_, _>>();
    same(
        as_map(auth::headers(ServerKind::Jellyfin, &c, Some(token))),
        &a["jellyfin"],
        "jellyfin",
    );
    same(
        as_map(auth::headers(ServerKind::Jellyfin, &c, None)),
        &a["jellyfinNoToken"],
        "jellyfin, no token",
    );
    same(
        as_map(auth::headers(ServerKind::Emby, &c, Some(token))),
        &a["emby"],
        "emby",
    );
    same(
        as_map(auth::headers(ServerKind::Emby, &c, None)),
        &a["embyNoToken"],
        "emby, no token",
    );
}

#[test]
fn request_paths() {
    let e = expected();
    let p = &e["paths"];
    let u = s(&e, "userId");
    assert_eq!(paths::SYSTEM_INFO, s(p, "systemInfo"));
    assert_eq!(paths::LOGOUT, s(p, "logout"));
    assert_eq!(paths::AUTHENTICATE, s(&e["authenticate"], "path"));
    assert_eq!(paths::views(u), s(p, "views"));
    assert_eq!(
        paths::library(u, "f137a2dd21bbc1b99aa5c0f6bf02a805", 60),
        s(p, "library")
    );
    assert_eq!(paths::latest(u, "f137a2dd21bbc1b99aa5c0f6bf02a805"), s(p, "latest"));
    assert_eq!(paths::resume(u), s(p, "resume"));
    assert_eq!(paths::next_up(u), s(p, "nextUp"));
    assert_eq!(paths::search(u, s(&p["search"], "query")), s(&p["search"], "path"));
    assert_eq!(paths::item(u, "5c2f0e4d7a1b4c3e9f8a6b5d4c3e2f1a"), s(p, "item"));
    assert_eq!(paths::episodes(u, "7e4b2a6f9c3d4e5fb1ac8d7f6e5a4b3c"), s(p, "episodes"));
    assert_eq!(
        paths::playback_info(u, "aa000000000000000000000000000102"),
        s(p, "playbackInfo")
    );
    assert_eq!(paths::played(u, "aa000000000000000000000000000102"), s(p, "played"));
    assert_eq!(paths::PLAYING, s(p, "playing"));
    assert_eq!(paths::PROGRESS, s(p, "progress"));
    assert_eq!(paths::STOPPED, s(p, "stopped"));
}

#[test]
fn sign_in_answer_and_libraries() {
    let e = expected();
    let a = models::auth_result(&fixture("authenticate_by_name.json")).unwrap();
    let want = &e["authenticate"];
    assert_eq!(a.token, s(want, "token"));
    assert_eq!(a.user_id, s(want, "userId"));
    assert_eq!(a.user_name, s(want, "userName"));
    assert_eq!(a.server_id.as_deref(), Some(s(want, "serverId")));
    same(models::libraries(&fixture("views.json")), &e["libraries"], "libraries");
}

#[test]
fn cards_details_and_episodes() {
    let e = expected();
    let base = s(&e, "base");
    for (file, want) in e["cards"].as_object().unwrap() {
        same(models::cards(base, &fixture(file)), want, file);
    }
    for (file, want) in e["details"].as_object().unwrap() {
        same(models::details(base, &fixture(file)).unwrap(), want, file);
    }
    same(
        models::episodes(base, &fixture("shows_episodes.json")),
        &e["episodes"]["shows_episodes.json"],
        "episodes",
    );
    same(
        vec![models::movie_episode(&fixture("item_movie.json")).unwrap()],
        &e["episodes"]["item_movie.json"],
        "movie episode",
    );
}

#[test]
fn streams_ticks_reports_and_merge() {
    let e = expected();
    let base = s(&e, "base");
    for (file, want) in e["streams"].as_object().unwrap() {
        let info = models::playback_info(base, s(want, "itemId"), &fixture(file));
        assert_eq!(
            info.play_session_id.as_deref(),
            want["playSessionId"].as_str(),
            "{file}"
        );
        same(&info.streams, &want["streams"], file);
    }
    for t in e["ticks"].as_array().unwrap() {
        assert_eq!(
            models::ticks_to_ms(t["ticks"].as_i64().unwrap()),
            t["ms"].as_i64().unwrap()
        );
    }
    let r = &e["reports"];
    let input: ReportInput = serde_json::from_value(r["input"].clone()).unwrap();
    same(input.playing(), &r["playing"], "playing");
    same(input.progress(false), &r["progress"], "progress");
    same(input.progress(true), &r["progressPaused"], "paused");
    same(input.stopped(), &r["stopped"], "stopped");
    let mut no_session = input.clone();
    no_session.play_session_id = None;
    assert!(no_session.stopped().get("PlaySessionId").is_none());
    for case in e["userDataMerge"].as_array().unwrap() {
        let (l, sv, want) = (&case["local"], &case["server"], &case["result"]);
        let got = models::merge_watch_state(
            l["seen"].as_bool().unwrap(),
            l["positionMs"].as_i64().unwrap(),
            sv["played"].as_bool().unwrap(),
            sv["positionMs"].as_i64().unwrap(),
        );
        assert_eq!(
            got,
            (want["seen"].as_bool().unwrap(), want["positionMs"].as_i64().unwrap()),
            "{}",
            case["name"]
        );
    }
}

#[test]
fn player_stream_carries_the_header_not_the_token_in_the_url() {
    let e = expected();
    let base = s(&e, "base");
    let info = models::playback_info(base, "aa000000000000000000000000000102", &fixture("playback_info.json"));
    let headers = auth::headers(
        ServerKind::Jellyfin,
        &client_info(&e),
        Some("synthetic-access-token-0000"),
    );
    let stream = info.streams[0].to_media_stream(&headers);
    assert!(!stream.url.contains("synthetic-access-token"));
    assert!(stream.headers["Authorization"].contains("Token=\"synthetic-access-token-0000\""));
    assert_eq!(stream.container, yorin_media_core::StreamContainer::Mkv);
    assert_eq!(stream.subtitles.len(), 2);
    assert_eq!(stream.subtitles[1].is_default, Some(true));
}

/// A recorded request: method, URL, headers, JSON body.
type Seen = (Method, String, Vec<(String, String)>, Option<Value>);

/// Answers from a table of path → (status, body file) and records every request.
struct Stub {
    answers: Vec<(&'static str, u16, &'static str)>,
    seen: Mutex<Vec<Seen>>,
}

impl Http for Stub {
    fn send(
        &self,
        method: Method,
        url: &str,
        headers: Vec<(String, String)>,
        body: Option<Vec<u8>>,
        _timeout: Duration,
    ) -> BoxFuture<Result<(u16, Vec<u8>), String>> {
        self.seen.lock().unwrap().push((
            method,
            url.to_string(),
            headers,
            body.map(|b| serde_json::from_slice(&b).unwrap()),
        ));
        let answer = self
            .answers
            .iter()
            .find(|(p, _, _)| url.ends_with(p))
            .map(|(_, status, file)| {
                let body = if file.is_empty() {
                    vec![]
                } else {
                    serde_json::to_vec(&fixture(file)).unwrap()
                };
                (*status, body)
            });
        Box::pin(async move { answer.ok_or_else(|| "refused".to_string()) })
    }
}

#[tokio::test]
async fn sign_in_flow_and_reports() {
    let e = expected();
    let stub = Arc::new(Stub {
        answers: vec![
            ("/System/Info/Public", 200, "system_info_public.json"),
            ("/Users/AuthenticateByName", 200, "authenticate_by_name.json"),
            ("/Sessions/Playing/Progress", 204, ""),
            ("/Sessions/Playing", 204, ""),
        ],
        seen: Mutex::default(),
    });
    let base = s(&e, "base");
    let client = JellyfinClient::new(stub.clone(), base, ServerKind::Jellyfin, client_info(&e));
    let info = client.system_info().await.unwrap();
    assert_eq!(info.kind, ServerKind::Jellyfin);
    let auth = client.authenticate("sample-user", "sample-password").await.unwrap();
    assert_eq!(auth.token, "synthetic-access-token-0000");
    {
        let seen = stub.seen.lock().unwrap();
        let (method, url, headers, body) = &seen[1];
        assert_eq!(*method, Method::Post);
        assert_eq!(url, &format!("{base}/Users/AuthenticateByName"));
        assert_eq!(body.as_ref().unwrap(), &e["authenticate"]["body"]);
        let header = &headers.iter().find(|(k, _)| k == "Authorization").unwrap().1;
        assert!(!header.contains("Token="), "no token before sign-in");
    }
    let client = client.signed_in(auth.token, auth.user_id);
    assert!(!format!("{client:?}").contains("synthetic-access-token"));
    let input: ReportInput = serde_json::from_value(e["reports"]["input"].clone()).unwrap();
    client.report_playing(&input).await.unwrap();
    client.report_progress(&input, true).await.unwrap();
    // Nothing answers Stopped: the error comes back for the caller to drop.
    assert!(client.report_stopped(&input).await.is_err());
    let seen = stub.seen.lock().unwrap();
    let (_, url, headers, body) = &seen[3];
    assert_eq!(url, &format!("{base}/Sessions/Playing/Progress"));
    assert_eq!(body.as_ref().unwrap(), &e["reports"]["progressPaused"]);
    assert!(headers
        .iter()
        .any(|(k, v)| k == "Authorization" && v.contains("Token=")));
}

#[tokio::test]
async fn wrong_password_and_not_a_server() {
    let e = expected();
    let stub = Arc::new(Stub {
        answers: vec![("/Users/AuthenticateByName", 401, ""), ("/System/Info/Public", 404, "")],
        seen: Mutex::default(),
    });
    let client = JellyfinClient::new(stub, s(&e, "base"), ServerKind::Jellyfin, client_info(&e));
    assert_eq!(
        client.authenticate("sample-user", "nope").await.unwrap_err(),
        JellyfinError::Unauthorized
    );
    assert_eq!(client.system_info().await.unwrap_err(), JellyfinError::NotAServer);
}
