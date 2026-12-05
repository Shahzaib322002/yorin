//! MyAnimeList's v2 REST API with J2K's requests (iOS `MyAnimeList.swift`, `MyAnimeList+Anime.swift`). Login is the
//! authorization code grant with PKCE "plain" (the only method MAL supports), redirected to the loopback.
//!
//! Units: `remote_id` = the MAL id (MAL has no list entry id), scores 0–10 as MAL's. Manga statuses are J2K's
//! (rereading = reading with `is_rereading`), anime ones [`WatchStatus`] (rewatching = watching with `is_rewatching`).

use serde_json::Value;
use url::form_urlencoded::{byte_serialize, Serializer};

use crate::{
    http::{check, HttpRequest},
    model::*,
    oauth::{Clients, Redirect},
    Ctx, ListItem, Result,
};

pub const OAUTH: &str = "https://myanimelist.net/v1/oauth2";
pub const API: &str = "https://api.myanimelist.net/v2";
const NAME: &str = "MyAnimeList";
const FIELDS: &str = "id,title,alternative_titles,synopsis,main_picture,status,media_type,start_date";
const LIST_FIELDS: &str = "{start_date,finish_date,updated_at}";
/// "Track your library" stops here.
const LIST_CAP: usize = 1000;

fn path(kind: Kind) -> &'static str {
    if kind == Kind::Manga {
        "manga"
    } else {
        "anime"
    }
}

fn fields(kind: Kind) -> String {
    let count = if kind == Kind::Manga {
        "num_chapters"
    } else {
        "num_episodes"
    };
    format!("{FIELDS},{count}")
}

fn enc(s: &str) -> String {
    byte_serialize(s.as_bytes()).collect()
}

fn scoped(kind: Kind) -> Result<()> {
    match kind {
        Kind::Manga | Kind::Anime => Ok(()),
        _ => Err(TrackError::Api("MyAnimeList only tracks manga and anime.".into())),
    }
}

/// The `redirect_uri` to send, if any. The built-in (iOS) client sends none, as J2K and iOS: MAL then uses the one
/// registered for the client (`tachiyomi://myanimelist-auth`), so a small difference can't fail the login. A custom
/// client names its loopback (or override).
fn redirect_uri(clients: &Clients) -> Option<String> {
    (!clients.built_in(TrackerId::MyAnimeList) || clients.redirects.iter().any(|(t, _)| *t == TrackerId::MyAnimeList))
        .then(|| clients.redirect(TrackerId::MyAnimeList))
}

/// The login page. The challenge is the verifier itself ("plain", the only method MAL supports).
pub fn authorize_url(clients: &Clients, verifier: &str, state: &str) -> Result<String> {
    let id = clients.id(TrackerId::MyAnimeList)?;
    let mut query = Serializer::new(String::new());
    query
        .append_pair("response_type", "code")
        .append_pair("client_id", id)
        .append_pair("code_challenge", verifier)
        .append_pair("code_challenge_method", "plain")
        .append_pair("state", state);
    if let Some(r) = redirect_uri(clients) {
        query.append_pair("redirect_uri", &r);
    }
    Ok(format!("{OAUTH}/authorize?{}", query.finish()))
}

async fn token(ctx: &Ctx<'_>, fields: &[(&str, &str)]) -> Result<Session> {
    let req = HttpRequest::new("POST", format!("{OAUTH}/token"))
        .header("Accept", "application/json")
        .form(fields);
    let v = check(NAME, ctx.http.send(req).await?)?.json();
    let access = v["access_token"]
        .as_str()
        .filter(|t| !t.is_empty())
        .ok_or_else(|| TrackError::Api("MyAnimeList didn't send a login token.".into()))?;
    Ok(Session {
        access_token: access.into(),
        refresh_token: v["refresh_token"].as_str().unwrap_or_default().into(),
        expires_at: v["expires_in"].as_i64().map(|s| now_ms() + s * 1000).unwrap_or(0),
        ..Default::default()
    })
}

/// Finishes the login: checks the state, exchanges the code (with the verifier and redirect), then reads the user.
pub async fn complete(ctx: &Ctx<'_>, redirect: &Redirect, verifier: &str, state: &str) -> Result<Session> {
    if let Some(e) = &redirect.error {
        return Err(TrackError::Api(format!("MyAnimeList refused the login: {e}")));
    }
    if redirect.state.as_deref() != Some(state) {
        return Err(TrackError::Api(
            "The MyAnimeList login didn't match this attempt. Try again.".into(),
        ));
    }
    let code = redirect
        .code
        .as_deref()
        .filter(|c| !c.is_empty())
        .ok_or_else(|| TrackError::Api("MyAnimeList did not return an authorization code.".into()))?;
    let client = ctx.clients.id(TrackerId::MyAnimeList)?;
    let redirect_uri = redirect_uri(ctx.clients);
    let mut fields = vec![
        ("client_id", client),
        ("code", code),
        ("code_verifier", verifier),
        ("grant_type", "authorization_code"),
    ];
    if let Some(r) = &redirect_uri {
        fields.push(("redirect_uri", r));
    }
    let mut session = token(ctx, &fields).await.map_err(|e| match e {
        TrackError::Unauthorized => {
            TrackError::Api("MyAnimeList refused the login code (HTTP 401). Try logging in again.".into())
        }
        e => e,
    })?;
    let me = get(ctx, Some(&session), &format!("{API}/users/@me")).await?;
    session.user_id = me["id"].as_i64().unwrap_or(0).to_string();
    session.username = me["name"].as_str().unwrap_or_default().into();
    Ok(session)
}

/// A new token from the refresh token; a refused one (401/400) means logging in again.
pub async fn refresh_session(ctx: &Ctx<'_>, session: &Session) -> Result<Session> {
    let expired = || TrackError::LoginExpired(NAME.into());
    if session.refresh_token.is_empty() {
        return Err(expired());
    }
    let client = ctx.clients.id(TrackerId::MyAnimeList)?;
    let mut fresh = token(
        ctx,
        &[
            ("client_id", client),
            ("refresh_token", &session.refresh_token),
            ("grant_type", "refresh_token"),
        ],
    )
    .await
    .map_err(|e| match e {
        TrackError::Unauthorized => expired(),
        TrackError::Api(m) if m.contains("HTTP 400") => expired(),
        e => e,
    })?;
    if fresh.refresh_token.is_empty() {
        fresh.refresh_token = session.refresh_token.clone();
    }
    fresh.user_id = session.user_id.clone();
    fresh.username = session.username.clone();
    fresh.extra = session.extra.clone();
    Ok(fresh)
}

/// The token when logged in, else the client id header (MAL's public reads).
fn authorize(ctx: &Ctx<'_>, req: HttpRequest, session: Option<&Session>) -> Result<HttpRequest> {
    let req = req.header("Accept", "application/json");
    Ok(match session {
        Some(s) => req.bearer(&s.access_token),
        None => req.header("X-MAL-CLIENT-ID", ctx.clients.id(TrackerId::MyAnimeList)?),
    })
}

async fn get(ctx: &Ctx<'_>, session: Option<&Session>, url: &str) -> Result<Value> {
    let req = authorize(ctx, HttpRequest::get(url), session)?;
    Ok(check(NAME, ctx.http.send(req).await?)?.json())
}

fn words(s: &str) -> String {
    s.split('_')
        .map(|w| {
            let mut c = w.chars();
            c.next()
                .map(|f| f.to_uppercase().collect::<String>() + c.as_str())
                .unwrap_or_default()
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// A MAL date (`2024`, `2024-05` or `2024-05-01`) in ms, 0 when unset.
fn date_ms(v: &Value) -> i64 {
    let Some(s) = v.as_str().filter(|s| !s.is_empty()) else {
        return 0;
    };
    let mut p = s.splitn(3, '-').chain(["01", "01"]);
    let (y, m, d) = (
        p.next().unwrap_or(""),
        p.next().unwrap_or("01"),
        p.next().unwrap_or("01"),
    );
    ms_from_iso(&format!("{y}-{m}-{d}"))
}

/// MAL's `alternative_titles` (English, Japanese, synonyms), for title matching.
fn alt_titles(n: &Value) -> Vec<String> {
    let a = &n["alternative_titles"];
    let mut out: Vec<String> = ["en", "ja"]
        .iter()
        .filter_map(|k| a[*k].as_str())
        .map(str::to_string)
        .collect();
    out.extend(
        a["synonyms"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str())
            .map(str::to_string),
    );
    out.retain(|t| !t.trim().is_empty());
    out
}

/// A manga/anime node → card. Novels show their format; `search` leaves them out.
pub fn hit(n: &Value, kind: Kind) -> SearchHit {
    let id = n["id"].as_i64().unwrap_or(0);
    let pic = &n["main_picture"];
    let count = if kind == Kind::Manga {
        "num_chapters"
    } else {
        "num_episodes"
    };
    SearchHit {
        tracker_id: TrackerId::MyAnimeList.id(),
        remote_id: id,
        title: n["title"].as_str().unwrap_or_default().into(),
        cover_url: pic["large"]
            .as_str()
            .or_else(|| pic["medium"].as_str())
            .map(str::to_string),
        summary: n["synopsis"].as_str().filter(|s| !s.is_empty()).map(str::to_string),
        format: n["media_type"].as_str().map(|f| {
            // Anime formats are acronyms (TV, OVA, ONA); manga ones words ("One Shot").
            if kind != Kind::Manga && f.len() <= 3 {
                f.to_uppercase()
            } else {
                words(f)
            }
        }),
        year: n["start_date"]
            .as_str()
            .and_then(|d| d.get(..4))
            .and_then(|y| y.parse().ok()),
        total: n[count].as_i64().unwrap_or(0),
        status: n["status"].as_str().map(words),
        url: format!("https://myanimelist.net/{}/{id}", path(kind)),
        ids: vec![("mal".into(), id.to_string())],
        english_title: None,
    }
}

fn status_value(kind: Kind, ls: &Value) -> i64 {
    let name = ls["status"].as_str().unwrap_or("");
    if kind == Kind::Manga {
        if ls["is_rereading"].as_bool() == Some(true) {
            return 7;
        }
        match name {
            "completed" => 2,
            "on_hold" => 3,
            "dropped" => 4,
            "plan_to_read" => 6,
            _ => 1,
        }
    } else {
        if ls["is_rewatching"].as_bool() == Some(true) {
            return WatchStatus::Rewatching.stored();
        }
        let s = match name {
            "completed" => WatchStatus::Completed,
            "on_hold" => WatchStatus::OnHold,
            "dropped" => WatchStatus::Dropped,
            "plan_to_watch" => WatchStatus::PlanToWatch,
            _ => WatchStatus::Watching,
        };
        s.stored()
    }
}

/// The API status name and the re-reading/re-watching flag for a stored status.
fn status_name(kind: Kind, stored: i64) -> (&'static str, bool) {
    if kind == Kind::Manga {
        return match stored {
            2 => ("completed", false),
            3 => ("on_hold", false),
            4 => ("dropped", false),
            6 => ("plan_to_read", false),
            7 => ("reading", true),
            _ => ("reading", false),
        };
    }
    match WatchStatus::from_stored(stored) {
        WatchStatus::Watching => ("watching", false),
        WatchStatus::Rewatching => ("watching", true),
        WatchStatus::Completed => ("completed", false),
        WatchStatus::OnHold => ("on_hold", false),
        WatchStatus::Dropped => ("dropped", false),
        WatchStatus::PlanToWatch => ("plan_to_watch", false),
    }
}

/// A node and its list status (`my_list_status` or `list_status`) → entry.
pub fn entry_from(n: &Value, ls: &Value, kind: Kind) -> TrackEntry {
    let h = hit(n, kind);
    let read = if kind == Kind::Manga {
        "num_chapters_read"
    } else {
        "num_episodes_watched"
    };
    TrackEntry {
        tracker_id: TrackerId::MyAnimeList.id(),
        remote_id: h.remote_id,
        library_id: None,
        title: h.title,
        progress: ls[read].as_f64().unwrap_or(0.0),
        total: h.total,
        status: status_value(kind, ls),
        score: ls["score"].as_f64().unwrap_or(0.0),
        remote_url: h.url,
        start_date: date_ms(&ls["start_date"]),
        finish_date: date_ms(&ls["finish_date"]),
        private: false,
        remote_updated_at: ls["updated_at"].as_str().map(ms_from_iso_datetime).unwrap_or(0),
    }
}

async fn detail(ctx: &Ctx<'_>, session: Option<&Session>, kind: Kind, id: i64) -> Result<Value> {
    let f = enc(&format!("{},my_list_status{LIST_FIELDS}", fields(kind)));
    get(ctx, session, &format!("{API}/{}/{id}?fields={f}", path(kind))).await
}

/// MAL search (queries trimmed to MAL's 64 characters); `id:123` looks one title up, as J2K. Novels are left out.
pub async fn search(ctx: &Ctx<'_>, session: Option<&Session>, kind: Kind, query: &str) -> Result<Vec<SearchHit>> {
    if scoped(kind).is_err() {
        return Ok(vec![]);
    }
    if let Some(id) = query.strip_prefix("id:").and_then(|i| i.trim().parse::<i64>().ok()) {
        return Ok(vec![hit(&detail(ctx, session, kind, id).await?, kind)]);
    }
    let q: String = query.chars().take(64).collect();
    let url = format!(
        "{API}/{}?q={}&nsfw=true&fields={}",
        path(kind),
        enc(&q),
        enc(&fields(kind))
    );
    let v = get(ctx, session, &url).await?;
    Ok(v["data"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|d| &d["node"])
        .filter(|n| !n["media_type"].as_str().unwrap_or("").contains("novel"))
        .map(|n| hit(n, kind))
        .collect())
}

/// The user's entry for the hit, or the title added as Plan to read / Plan to watch.
pub async fn bind(ctx: &Ctx<'_>, session: &Session, kind: Kind, hit_: &SearchHit) -> Result<TrackEntry> {
    scoped(kind)?;
    let n = detail(ctx, Some(session), kind, hit_.remote_id).await?;
    if n["my_list_status"].is_object() {
        return Ok(entry_from(&n, &n["my_list_status"], kind));
    }
    let found = hit(&n, kind);
    let entry = TrackEntry {
        tracker_id: TrackerId::MyAnimeList.id(),
        remote_id: hit_.remote_id,
        title: if hit_.title.is_empty() {
            found.title
        } else {
            hit_.title.clone()
        },
        total: if hit_.total > 0 { hit_.total } else { found.total },
        status: if kind == Kind::Manga {
            manga_status::planning(TrackerId::MyAnimeList)
        } else {
            WatchStatus::PlanToWatch.stored()
        },
        remote_url: found.url,
        ..Default::default()
    };
    push(ctx, session, kind, &entry, None).await
}

/// The list entry on MAL, None when the title isn't on the user's list.
pub async fn pull(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<Option<TrackEntry>> {
    scoped(kind)?;
    let n = detail(ctx, Some(session), kind, entry.remote_id).await?;
    Ok(n["my_list_status"]
        .is_object()
        .then(|| entry_from(&n, &n["my_list_status"], kind)))
}

/// Saves the entry (MAL adds it when missing). An empty date clears it on MAL.
pub async fn push(
    ctx: &Ctx<'_>,
    session: &Session,
    kind: Kind,
    entry: &TrackEntry,
    _previous: Option<&TrackEntry>,
) -> Result<TrackEntry> {
    scoped(kind)?;
    let (status, again) = status_name(kind, entry.status);
    let score = (entry.score.round() as i64).clamp(0, 10).to_string();
    let progress = (entry.progress.max(0.0).floor() as i64).to_string();
    let start = iso_date(entry.start_date).unwrap_or_default();
    let finish = iso_date(entry.finish_date).unwrap_or_default();
    let (method, flag, count) = if kind == Kind::Manga {
        ("PUT", "is_rereading", "num_chapters_read")
    } else {
        ("PATCH", "is_rewatching", "num_watched_episodes")
    };
    let url = format!("{API}/{}/{}/my_list_status", path(kind), entry.remote_id);
    let req = HttpRequest::new(method, url)
        .bearer(&session.access_token)
        .header("Accept", "application/json")
        .form(&[
            ("status", status),
            (flag, if again { "true" } else { "false" }),
            ("score", &score),
            (count, &progress),
            ("start_date", &start),
            ("finish_date", &finish),
        ]);
    let saved = check(NAME, ctx.http.send(req).await?)?.json();
    let mut out = entry.clone();
    out.tracker_id = TrackerId::MyAnimeList.id();
    if saved.is_object() {
        let read = if kind == Kind::Manga {
            "num_chapters_read"
        } else {
            "num_episodes_watched"
        };
        out.status = status_value(kind, &saved);
        out.progress = saved[read].as_f64().unwrap_or(out.progress);
        out.score = saved["score"].as_f64().unwrap_or(out.score);
    }
    out.remote_updated_at = saved["updated_at"]
        .as_str()
        .map(ms_from_iso_datetime)
        .filter(|t| *t > 0)
        .unwrap_or_else(now_ms);
    Ok(out)
}

pub async fn remove(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<()> {
    scoped(kind)?;
    let url = format!("{API}/{}/{}/my_list_status", path(kind), entry.remote_id);
    let resp = ctx
        .http
        .send(HttpRequest::new("DELETE", url).bearer(&session.access_token))
        .await?;
    if resp.status == 404 {
        return Ok(());
    }
    check(NAME, resp).map(|_| ())
}

/// The user's whole manga or anime list, 500 a page, up to 1000 titles.
pub async fn list(ctx: &Ctx<'_>, session: &Session, kind: Kind) -> Result<Vec<ListItem>> {
    if scoped(kind).is_err() {
        return Ok(vec![]);
    }
    let f = enc(&format!("list_status{LIST_FIELDS},{}", fields(kind)));
    let mut out = vec![];
    loop {
        let url = format!(
            "{API}/users/@me/{}list?fields={f}&limit=500&offset={}&nsfw=true",
            path(kind),
            out.len()
        );
        let v = get(ctx, Some(session), &url).await?;
        let page = v["data"].as_array().cloned().unwrap_or_default();
        for d in &page {
            if d["list_status"].is_object() {
                out.push(ListItem {
                    kind,
                    entry: entry_from(&d["node"], &d["list_status"], kind),
                    media: hit(&d["node"], kind),
                    alt_titles: alt_titles(&d["node"]),
                });
            }
        }
        if page.is_empty() || v["paging"]["next"].as_str().is_none() || out.len() >= LIST_CAP {
            break;
        }
    }
    out.truncate(LIST_CAP);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::MockHttp;

    fn clients() -> Clients {
        Clients {
            mal: Some("cid".into()),
            ..Clients::defaults()
        }
    }

    fn session() -> Session {
        Session {
            access_token: "tok".into(),
            refresh_token: "ref".into(),
            user_id: "7".into(),
            username: "maki".into(),
            ..Default::default()
        }
    }

    const ANIME: &str = r#"{"id":52991,"title":"Sousou no Frieren","main_picture":{"medium":"m.jpg","large":"l.jpg"},
      "alternative_titles":{"synonyms":[],"en":"Frieren","ja":"葬送のフリーレン"},"start_date":"2023-09-29","synopsis":"An elf.",
      "num_episodes":28,"status":"finished_airing","media_type":"tv",
      "my_list_status":{"status":"watching","score":9,"num_episodes_watched":12,"is_rewatching":false,
        "updated_at":"2024-05-01T10:20:30+00:00","start_date":"2024-01-02"}}"#;

    #[test]
    fn authorize_url_uses_plain_pkce_and_the_loopback() {
        let url = authorize_url(&clients(), "ver", "st").unwrap();
        assert!(url.starts_with("https://myanimelist.net/v1/oauth2/authorize?response_type=code&client_id=cid"));
        assert!(url.contains("code_challenge=ver&code_challenge_method=plain&state=st"));
        assert!(url.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A47811%2Fcallback%2Fmal"));
        // The built-in (iOS) client sends no redirect_uri: MAL uses the registered tachiyomi://myanimelist-auth.
        let builtin = authorize_url(&Clients::defaults(), "v", "s").unwrap();
        assert!(builtin.contains("client_id=28e86daacfeb9c1e58fe0003b06fa31a"));
        assert!(!builtin.contains("redirect_uri"));
        assert!(matches!(
            authorize_url(
                &Clients {
                    mal: None,
                    ..Clients::defaults()
                },
                "v",
                "s"
            ),
            Err(TrackError::NotConfigured(_))
        ));
    }

    #[tokio::test]
    async fn login_exchanges_the_code_and_reads_the_user() {
        let http = MockHttp::new()
            .on(
                "POST",
                "oauth2/token",
                200,
                r#"{"token_type":"Bearer","expires_in":2678400,"access_token":"acc","refresh_token":"ref"}"#,
            )
            .on("GET", "users/@me", 200, r#"{"id":1234,"name":"maki","location":""}"#);
        let clients = clients();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let r = crate::oauth::parse_redirect("/callback/mal?code=abc&state=st");
        let s = complete(&ctx, &r, "ver", "st").await.unwrap();
        assert_eq!((s.access_token.as_str(), s.refresh_token.as_str()), ("acc", "ref"));
        assert_eq!((s.user_id.as_str(), s.username.as_str()), ("1234", "maki"));
        assert!(s.expires_at > now_ms() + 2_000_000_000);
        let body = http.last("oauth2/token").unwrap().body_text();
        assert!(body.contains("client_id=cid&code=abc&code_verifier=ver&grant_type=authorization_code"));
        assert!(body.contains("redirect_uri=http%3A%2F%2F127.0.0.1"));
        assert_eq!(
            http.last("users/@me").unwrap().header_value("authorization"),
            Some("Bearer acc")
        );

        let wrong = crate::oauth::parse_redirect("/callback/mal?code=abc&state=other");
        assert!(matches!(
            complete(&ctx, &wrong, "ver", "st").await,
            Err(TrackError::Api(_))
        ));
    }

    #[tokio::test]
    async fn refresh_keeps_the_user_and_expires_on_400() {
        let http = MockHttp::new().once(
            "POST",
            "oauth2/token",
            200,
            r#"{"token_type":"Bearer","expires_in":3600,"access_token":"new","refresh_token":"ref2"}"#,
        );
        let clients = clients();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let s = refresh_session(&ctx, &session()).await.unwrap();
        assert_eq!(
            (s.access_token.as_str(), s.refresh_token.as_str(), s.username.as_str()),
            ("new", "ref2", "maki")
        );
        assert!(http
            .last("token")
            .unwrap()
            .body_text()
            .contains("grant_type=refresh_token"));

        let bad = MockHttp::new().on("POST", "oauth2/token", 400, r#"{"error":"invalid_grant"}"#);
        let ctx = Ctx {
            http: &bad,
            clients: &clients,
        };
        assert_eq!(
            refresh_session(&ctx, &session()).await,
            Err(TrackError::LoginExpired("MyAnimeList".into()))
        );
    }

    #[tokio::test]
    async fn search_parses_and_skips_novels() {
        let http = MockHttp::new().on("GET", "/v2/manga?q=", 200, r#"{"data":[
            {"node":{"id":2,"title":"Berserk","main_picture":{"large":"b.jpg"},"num_chapters":0,"status":"currently_publishing","media_type":"manga","start_date":"1989-08-25"}},
            {"node":{"id":3,"title":"Some Novel","media_type":"light_novel"}}],"paging":{}}"#);
        let clients = clients();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let hits = search(&ctx, None, Kind::Manga, "berserk").await.unwrap();
        assert_eq!(hits.len(), 1);
        let h = &hits[0];
        assert_eq!((h.remote_id, h.title.as_str(), h.year), (2, "Berserk", Some(1989)));
        assert_eq!(h.status.as_deref(), Some("Currently Publishing"));
        assert_eq!(h.url, "https://myanimelist.net/manga/2");
        let req = http.last("manga").unwrap();
        assert_eq!(req.header_value("x-mal-client-id"), Some("cid"));
        assert!(req.url.contains("nsfw=true"));
    }

    #[tokio::test]
    async fn pull_maps_anime_units() {
        let http = MockHttp::new().on("GET", "/v2/anime/52991?fields=", 200, ANIME);
        let clients = clients();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let probe = TrackEntry {
            remote_id: 52991,
            ..Default::default()
        };
        let e = pull(&ctx, &session(), Kind::Anime, &probe).await.unwrap().unwrap();
        assert_eq!((e.progress, e.total, e.status, e.score), (12.0, 28, 1, 9.0));
        assert_eq!(iso_date(e.start_date).as_deref(), Some("2024-01-02"));
        assert_eq!(e.finish_date, 0);
        assert_eq!(e.remote_updated_at, ms_from_iso_datetime("2024-05-01T10:20:30Z"));
        assert_eq!(e.remote_url, "https://myanimelist.net/anime/52991");

        let manga = r#"{"id":2,"title":"Berserk","num_chapters":380,"my_list_status":{"status":"reading","is_rereading":true,
          "num_volumes_read":0,"num_chapters_read":42,"score":10,"updated_at":"2024-02-03T00:00:00+00:00","start_date":"2020-05"}}"#;
        let http = MockHttp::new().on("GET", "/v2/manga/2", 200, manga);
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let m = pull(
            &ctx,
            &session(),
            Kind::Manga,
            &TrackEntry {
                remote_id: 2,
                ..Default::default()
            },
        )
        .await
        .unwrap()
        .unwrap();
        assert_eq!((m.status, m.progress, m.total, m.score), (7, 42.0, 380, 10.0));
        assert_eq!(iso_date(m.start_date).as_deref(), Some("2020-05-01"));

        let none = MockHttp::new().on("GET", "/v2/manga/2", 200, r#"{"id":2,"title":"Berserk"}"#);
        let ctx = Ctx {
            http: &none,
            clients: &clients,
        };
        assert_eq!(
            pull(
                &ctx,
                &session(),
                Kind::Manga,
                &TrackEntry {
                    remote_id: 2,
                    ..Default::default()
                }
            )
            .await,
            Ok(None)
        );
    }

    #[tokio::test]
    async fn push_sends_the_form_and_bind_adds_plan_to_watch() {
        let http = MockHttp::new().on(
            "PATCH",
            "/v2/anime/52991/my_list_status",
            200,
            r#"{"status":"watching","score":8,"num_episodes_watched":3,"is_rewatching":true,"updated_at":"2024-06-01T00:00:00+00:00"}"#,
        );
        let clients = clients();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let e = TrackEntry {
            tracker_id: 1,
            remote_id: 52991,
            progress: 3.0,
            status: WatchStatus::Rewatching.stored(),
            score: 8.0,
            start_date: ms_from_iso("2024-03-04"),
            ..Default::default()
        };
        let saved = push(&ctx, &session(), Kind::Anime, &e, None).await.unwrap();
        assert_eq!(saved.status, 6);
        assert_eq!(saved.remote_updated_at, ms_from_iso("2024-06-01"));
        let req = http.last("my_list_status").unwrap();
        assert_eq!(
            req.body_text(),
            "status=watching&is_rewatching=true&score=8&num_watched_episodes=3&start_date=2024-03-04&finish_date="
        );
        assert_eq!(req.header_value("authorization"), Some("Bearer tok"));

        let http = MockHttp::new()
            .on("GET", "/v2/manga/2?fields=", 200, r#"{"id":2,"title":"Berserk","num_chapters":380}"#)
            .on(
                "PUT",
                "/v2/manga/2/my_list_status",
                200,
                r#"{"status":"plan_to_read","score":0,"num_chapters_read":0,"is_rereading":false,"updated_at":"2024-06-01T00:00:00+00:00"}"#,
            );
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let hit = SearchHit {
            remote_id: 2,
            title: "Berserk".into(),
            ..Default::default()
        };
        let b = bind(&ctx, &session(), Kind::Manga, &hit).await.unwrap();
        assert_eq!((b.status, b.total), (6, 380));
        assert!(http
            .last("my_list_status")
            .unwrap()
            .body_text()
            .starts_with("status=plan_to_read&is_rereading=false"));
    }

    #[tokio::test]
    async fn list_pages_and_401_is_unauthorized() {
        let page = format!(
            r#"{{"data":[{{"node":{ANIME},"list_status":{{"status":"completed","score":10,"num_episodes_watched":28,"is_rewatching":false}}}}],"paging":{{}}}}"#
        );
        let http = MockHttp::new().on("GET", "users/@me/animelist", 200, &page);
        let clients = clients();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let items = list(&ctx, &session(), Kind::Anime).await.unwrap();
        assert_eq!(items.len(), 1);
        assert_eq!((items[0].entry.status, items[0].entry.progress), (2, 28.0));
        assert_eq!(items[0].media.format.as_deref(), Some("TV"));

        let bad = MockHttp::new().on("GET", "api.myanimelist.net", 401, r#"{"error":"invalid_token"}"#);
        let ctx = Ctx {
            http: &bad,
            clients: &clients,
        };
        assert_eq!(
            pull(&ctx, &session(), Kind::Anime, &TrackEntry::default()).await,
            Err(TrackError::Unauthorized)
        );
    }
}
