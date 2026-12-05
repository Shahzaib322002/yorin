//! MangaUpdates' v1 API with J2K's requests (iOS `MangaUpdates.swift`). Manga only. Login is a username and password
//! exchanged for a session token (no refresh: a 401 means logging in again); search needs no login.
//!
//! Units: `remote_id` = the series id, the status is the list id (J2K's 0–4: reading, wish, complete, unfinished, on
//! hold), the score is the user's 0–10 rating (tenths), kept apart from the list entry on MangaUpdates.

use serde_json::{json, Value};

use crate::{
    anilist::strip_html,
    http::{check, HttpRequest, HttpResponse},
    model::*,
    Ctx, ListItem, Result,
};

pub const API: &str = "https://api.mangaupdates.com/v1";
const NAME: &str = "MangaUpdates";
const LIST_CAP: usize = 1000;
const PER_PAGE: usize = 100;
/// The five default lists (custom lists are left out).
const LISTS: [i64; 5] = [0, 1, 2, 3, 4];

fn scoped(kind: Kind) -> Result<()> {
    if kind == Kind::Manga {
        Ok(())
    } else {
        Err(TrackError::Api("MangaUpdates only tracks manga.".into()))
    }
}

/// MangaUpdates' `reason`, or the status.
fn reason(resp: &HttpResponse) -> String {
    resp.json()["reason"]
        .as_str()
        .filter(|r| !r.is_empty())
        .map(str::to_string)
        .unwrap_or_else(|| format!("MangaUpdates returned HTTP {}.", resp.status))
}

/// 401 → `Unauthorized`, 429 → `RateLimited`, 5xx → `Network`, other failures MangaUpdates' reason.
fn judged(resp: HttpResponse) -> Result<HttpResponse> {
    if resp.ok() || matches!(resp.status, 401 | 429 | 500..=599) {
        return check(NAME, resp);
    }
    Err(TrackError::Api(format!("MangaUpdates: {}", reason(&resp))))
}

fn authed(req: HttpRequest, session: &Session) -> HttpRequest {
    req.bearer(&session.access_token).header("Accept", "application/json")
}

async fn send(
    ctx: &Ctx<'_>,
    session: &Session,
    method: &str,
    path: &str,
    body: Option<&Value>,
) -> Result<HttpResponse> {
    let mut req = HttpRequest::new(method, format!("{API}{path}"));
    if let Some(b) = body {
        req = req.json(b);
    }
    ctx.http.send(authed(req, session)).await
}

/// The few entities MangaUpdates puts in titles and descriptions.
fn decoded(s: &str) -> String {
    [
        ("&quot;", "\""),
        ("&#039;", "'"),
        ("&#39;", "'"),
        ("&apos;", "'"),
        ("&lt;", "<"),
        ("&gt;", ">"),
        ("&nbsp;", " "),
        ("&amp;", "&"),
    ]
    .iter()
    .fold(s.to_string(), |t, (e, c)| t.replace(e, c))
}

/// Logs in with a username and password; the session token is the credential.
pub async fn login(ctx: &Ctx<'_>, username: &str, password: &str) -> Result<Session> {
    let username = username.trim();
    if username.is_empty() || password.is_empty() {
        return Err(TrackError::Api("Enter your MangaUpdates username and password.".into()));
    }
    let req = HttpRequest::new("PUT", format!("{API}/account/login"))
        .header("Accept", "application/json")
        .json(&json!({ "username": username, "password": password }));
    let resp = ctx.http.send(req).await?;
    if !resp.ok() && !matches!(resp.status, 429 | 500..=599) {
        return Err(TrackError::Api(format!("MangaUpdates login failed. {}", reason(&resp))));
    }
    let v = check(NAME, resp)?.json();
    let context = &v["context"];
    let token = context["session_token"]
        .as_str()
        .filter(|t| !t.is_empty())
        .ok_or_else(|| TrackError::Api("MangaUpdates didn't return a session.".into()))?;
    Ok(Session {
        access_token: token.into(),
        user_id: context["uid"].as_i64().unwrap_or(0).to_string(),
        username: username.into(),
        ..Default::default()
    })
}

/// No refresh token: the caller asks for a new login.
pub async fn refresh_session(_ctx: &Ctx<'_>, _session: &Session) -> Result<Session> {
    Err(TrackError::LoginExpired(NAME.into()))
}

/// A search record → card.
pub fn hit(r: &Value) -> SearchHit {
    let id = r["series_id"].as_i64().unwrap_or(0);
    SearchHit {
        tracker_id: TrackerId::MangaUpdates.id(),
        remote_id: id,
        title: decoded(r["title"].as_str().unwrap_or_default()),
        cover_url: r["image"]["url"]["original"].as_str().map(str::to_string),
        summary: r["description"]
            .as_str()
            .map(|d| decoded(&strip_html(d)))
            .filter(|d| !d.is_empty()),
        format: r["type"].as_str().map(str::to_string),
        year: r["year"].as_str().and_then(|y| y.get(..4)).and_then(|y| y.parse().ok()),
        total: 0,
        status: None,
        url: r["url"]
            .as_str()
            .map(str::to_string)
            .unwrap_or_else(|| format!("https://www.mangaupdates.com/series.html?id={id}")),
        ids: vec![],
        english_title: None,
    }
}

/// Series search, drama CDs and novels left out.
pub async fn search(ctx: &Ctx<'_>, session: Option<&Session>, kind: Kind, query: &str) -> Result<Vec<SearchHit>> {
    if scoped(kind).is_err() {
        return Ok(vec![]);
    }
    let body = json!({ "search": query, "filter_types": ["drama cd", "novel"] });
    let mut req = HttpRequest::new("POST", format!("{API}/series/search"))
        .header("Accept", "application/json")
        .json(&body);
    if let Some(s) = session {
        req = req.bearer(&s.access_token);
    }
    let v = judged(ctx.http.send(req).await?)?.json();
    Ok(v["results"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|r| hit(&r["record"]))
        .filter(|h| h.remote_id > 0)
        .collect())
}

/// A list item (`series`, `list_id`, `status.chapter`) onto `base`.
fn apply(item: &Value, base: &TrackEntry) -> Option<TrackEntry> {
    let list = item["list_id"].as_i64()?;
    let mut e = base.clone();
    e.tracker_id = TrackerId::MangaUpdates.id();
    e.status = if LISTS.contains(&list) {
        list
    } else {
        manga_status::reading(TrackerId::MangaUpdates)
    };
    e.progress = item["status"]["chapter"].as_f64().unwrap_or(0.0);
    if let Some(id) = item["series"]["id"].as_i64() {
        e.remote_id = id;
    }
    if let Some(t) = item["series"]["title"].as_str().filter(|t| !t.is_empty()) {
        e.title = decoded(t);
    }
    if let Some(u) = item["series"]["url"].as_str().filter(|u| !u.is_empty()) {
        e.remote_url = u.into();
    }
    e.remote_updated_at = 0;
    Some(e)
}

/// The user's list entry and rating for a series, None when it isn't on a list (404, or `{}`).
async fn find(ctx: &Ctx<'_>, session: &Session, base: &TrackEntry) -> Result<Option<TrackEntry>> {
    let id = base.remote_id;
    let resp = send(ctx, session, "GET", &format!("/lists/series/{id}"), None).await?;
    if resp.status == 404 {
        return Ok(None);
    }
    let Some(mut e) = apply(&judged(resp)?.json(), base) else {
        return Ok(None);
    };
    // As J2K, a failed rating lookup (404 when unrated) is no rating.
    let rating = send(ctx, session, "GET", &format!("/series/{id}/rating"), None).await?;
    e.score = match rating.status {
        401 => return Err(TrackError::Unauthorized),
        _ if rating.ok() => rating.json()["rating"].as_f64().unwrap_or(0.0),
        _ => 0.0,
    };
    Ok(Some(e))
}

fn list_body(entry: &TrackEntry) -> Value {
    json!([{
        "series": { "id": entry.remote_id },
        "list_id": entry.status,
        "status": { "chapter": entry.progress.max(0.0).floor() as i64 },
    }])
}

/// The user's entry for the series, or the series added to the wish list (plan to read).
pub async fn bind(ctx: &Ctx<'_>, session: &Session, kind: Kind, hit: &SearchHit) -> Result<TrackEntry> {
    scoped(kind)?;
    let base = TrackEntry {
        tracker_id: TrackerId::MangaUpdates.id(),
        remote_id: hit.remote_id,
        title: hit.title.clone(),
        total: hit.total,
        status: manga_status::planning(TrackerId::MangaUpdates),
        remote_url: hit.url.clone(),
        ..Default::default()
    };
    if let Some(found) = find(ctx, session, &base).await? {
        return Ok(found);
    }
    judged(send(ctx, session, "POST", "/lists/series", Some(&list_body(&base))).await?)?;
    Ok(base)
}

pub async fn pull(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<Option<TrackEntry>> {
    scoped(kind)?;
    find(ctx, session, entry).await
}

/// Saves the list entry (added when MangaUpdates says it isn't on a list), then the rating: a score sets it, no score
/// deletes it.
pub async fn push(
    ctx: &Ctx<'_>,
    session: &Session,
    kind: Kind,
    entry: &TrackEntry,
    _previous: Option<&TrackEntry>,
) -> Result<TrackEntry> {
    scoped(kind)?;
    let body = list_body(entry);
    let updated = judged(send(ctx, session, "POST", "/lists/series/update", Some(&body)).await?);
    match updated {
        Ok(_) => {}
        Err(TrackError::Api(_)) => {
            judged(send(ctx, session, "POST", "/lists/series", Some(&body)).await?)?;
        }
        Err(e) => return Err(e),
    }
    let path = format!("/series/{}/rating", entry.remote_id);
    let rating = if entry.score > 0.0 {
        let score = (entry.score.clamp(1.0, 10.0) * 10.0).round() / 10.0;
        send(ctx, session, "PUT", &path, Some(&json!({ "rating": score }))).await?
    } else {
        send(ctx, session, "DELETE", &path, None).await?
    };
    if rating.status != 404 {
        judged(rating)?;
    }
    let mut out = entry.clone();
    out.tracker_id = TrackerId::MangaUpdates.id();
    out.remote_updated_at = now_ms();
    Ok(out)
}

pub async fn remove(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<()> {
    scoped(kind)?;
    let body = json!([entry.remote_id]);
    judged(send(ctx, session, "POST", "/lists/series/delete", Some(&body)).await?).map(|_| ())
}

/// The five default lists, 100 a page, up to 1000 titles in all.
pub async fn list(ctx: &Ctx<'_>, session: &Session, kind: Kind) -> Result<Vec<ListItem>> {
    if scoped(kind).is_err() {
        return Ok(vec![]);
    }
    let mut out = vec![];
    'lists: for list in LISTS {
        for page in 1.. {
            let body = json!({ "page": page, "perpage": PER_PAGE });
            let v = judged(send(ctx, session, "POST", &format!("/lists/{list}/search"), Some(&body)).await?)?.json();
            let results = v["results"].as_array().cloned().unwrap_or_default();
            for r in &results {
                let record = &r["record"];
                let base = TrackEntry {
                    score: r["metadata"]["user_rating"].as_f64().unwrap_or(0.0),
                    ..Default::default()
                };
                let mut item = record.clone();
                item["list_id"] = json!(record["list_id"].as_i64().unwrap_or(list));
                let Some(entry) = apply(&item, &base) else { continue };
                let media = SearchHit {
                    tracker_id: entry.tracker_id,
                    remote_id: entry.remote_id,
                    title: entry.title.clone(),
                    url: if entry.remote_url.is_empty() {
                        format!("https://www.mangaupdates.com/series.html?id={}", entry.remote_id)
                    } else {
                        entry.remote_url.clone()
                    },
                    ..Default::default()
                };
                out.push(ListItem {
                    kind,
                    entry,
                    media,
                    alt_titles: vec![],
                });
                if out.len() >= LIST_CAP {
                    break 'lists;
                }
            }
            let total = v["total_hits"].as_u64().unwrap_or(0) as usize;
            if results.len() < PER_PAGE || page * PER_PAGE >= total {
                break;
            }
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{http::MockHttp, oauth::Clients};

    fn session() -> Session {
        Session {
            access_token: "sess".into(),
            user_id: "123".into(),
            username: "maki".into(),
            ..Default::default()
        }
    }

    #[tokio::test]
    async fn login_puts_the_credentials_and_keeps_the_token() {
        let http = MockHttp::new().on(
            "PUT",
            "account/login",
            200,
            r#"{"status":"success","reason":"Successfully logged in.","context":{"session_token":"sess","uid":123}}"#,
        );
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let s = login(&ctx, "maki", "pw").await.unwrap();
        assert_eq!(
            (s.access_token.as_str(), s.user_id.as_str(), s.username.as_str()),
            ("sess", "123", "maki")
        );
        let body: Value = serde_json::from_str(&http.last("login").unwrap().body_text()).unwrap();
        assert_eq!(body, json!({ "username": "maki", "password": "pw" }));

        let bad = MockHttp::new().on(
            "PUT",
            "account/login",
            401,
            r#"{"status":"exception","reason":"Invalid credentials","context":null}"#,
        );
        let ctx = Ctx {
            http: &bad,
            clients: &clients,
        };
        assert_eq!(
            login(&ctx, "maki", "x").await,
            Err(TrackError::Api("MangaUpdates login failed. Invalid credentials".into()))
        );
    }

    #[tokio::test]
    async fn search_parses_records() {
        let http = MockHttp::new().on("POST", "series/search", 200, r#"{"total_hits":1,"page":1,"per_page":25,"results":[
            {"record":{"series_id":55099564912,"title":"Kaguya-sama wa Kokurasetai &amp; More","url":"https://www.mangaupdates.com/series/pb8uwds/kaguya",
             "description":"Love is <b>war</b>.","image":{"url":{"original":"k.jpg","thumb":"t.jpg"}},"type":"Manga","year":"2015"},"hit_title":"Kaguya"}]}"#);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let hits = search(&ctx, None, Kind::Manga, "kaguya").await.unwrap();
        let h = &hits[0];
        assert_eq!(
            (h.remote_id, h.title.as_str()),
            (55_099_564_912, "Kaguya-sama wa Kokurasetai & More")
        );
        assert_eq!((h.summary.as_deref(), h.year), (Some("Love is war."), Some(2015)));
        let body: Value = serde_json::from_str(&http.last("search").unwrap().body_text()).unwrap();
        assert_eq!(body["filter_types"], json!(["drama cd", "novel"]));
        assert!(search(&ctx, None, Kind::Anime, "x").await.unwrap().is_empty());
    }

    #[tokio::test]
    async fn pull_reads_the_list_item_and_rating() {
        let http = MockHttp::new()
            .on("GET", "/lists/series/42", 200, r#"{"series":{"id":42,"url":"https://www.mangaupdates.com/series/x","title":"Berserk"},
                "list_id":4,"list_type":null,"list_icon":null,"status":{"volume":3,"chapter":17},"priority":0,"time_added":{"timestamp":1700000000}}"#)
            .on("GET", "/series/42/rating", 200, r#"{"rating":8.5}"#);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let probe = TrackEntry {
            remote_id: 42,
            ..Default::default()
        };
        let e = pull(&ctx, &session(), Kind::Manga, &probe).await.unwrap().unwrap();
        assert_eq!(
            (e.status, e.progress, e.score, e.title.as_str()),
            (4, 17.0, 8.5, "Berserk")
        );
        assert_eq!(e.remote_updated_at, 0);
        assert_eq!(
            http.last("rating").unwrap().header_value("authorization"),
            Some("Bearer sess")
        );

        let none = MockHttp::new().on(
            "GET",
            "/lists/series/42",
            404,
            r#"{"status":"exception","reason":"Not found"}"#,
        );
        let ctx = Ctx {
            http: &none,
            clients: &clients,
        };
        assert_eq!(pull(&ctx, &session(), Kind::Manga, &probe).await, Ok(None));
    }

    #[tokio::test]
    async fn push_updates_the_list_then_the_rating() {
        let http = MockHttp::new()
            .on(
                "POST",
                "lists/series/update",
                200,
                r#"{"status":"success","reason":"Series updated"}"#,
            )
            .on("PUT", "/series/42/rating", 200, r#"{"status":"success"}"#);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let e = TrackEntry {
            tracker_id: 7,
            remote_id: 42,
            progress: 17.9,
            status: 2,
            score: 7.25,
            ..Default::default()
        };
        push(&ctx, &session(), Kind::Manga, &e, None).await.unwrap();
        let body: Value = serde_json::from_str(&http.last("lists/series/update").unwrap().body_text()).unwrap();
        assert_eq!(
            body,
            json!([{ "series": { "id": 42 }, "list_id": 2, "status": { "chapter": 17 } }])
        );
        let rating: Value = serde_json::from_str(&http.last("rating").unwrap().body_text()).unwrap();
        assert_eq!(rating["rating"], 7.3);

        // Not on a list yet: the update is refused, so it's added; no score deletes the rating (404 = none).
        let http = MockHttp::new()
            .on(
                "POST",
                "lists/series/update",
                400,
                r#"{"status":"exception","reason":"Series not on list"}"#,
            )
            .on("POST", "lists/series", 200, r#"{"status":"success"}"#)
            .on("DELETE", "/series/42/rating", 404, "{}");
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let fresh = TrackEntry { score: 0.0, ..e };
        push(&ctx, &session(), Kind::Manga, &fresh, None).await.unwrap();
        assert!(http
            .sent()
            .iter()
            .any(|r| r.url.ends_with("/lists/series") && r.method == "POST"));
    }

    #[tokio::test]
    async fn list_reads_every_list_and_401_is_unauthorized() {
        let http = MockHttp::new()
            .on("POST", "/lists/0/search", 200, r#"{"total_hits":1,"page":1,"per_page":100,"results":[
              {"record":{"series":{"id":42,"url":"https://www.mangaupdates.com/series/x","title":"Berserk"},"list_id":0,"status":{"volume":1,"chapter":5}},
               "metadata":{"user_rating":9}}]}"#)
            .on("POST", "/search", 200, r#"{"total_hits":0,"page":1,"per_page":100,"results":[]}"#);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let items = list(&ctx, &session(), Kind::Manga).await.unwrap();
        assert_eq!(items.len(), 1);
        let e = &items[0].entry;
        assert_eq!((e.remote_id, e.status, e.progress, e.score), (42, 0, 5.0, 9.0));
        assert_eq!(http.sent().len(), 5);

        let bad = MockHttp::new().on(
            "GET",
            "mangaupdates.com",
            401,
            r#"{"status":"exception","reason":"Unauthorized"}"#,
        );
        let ctx = Ctx {
            http: &bad,
            clients: &clients,
        };
        assert_eq!(
            pull(&ctx, &session(), Kind::Manga, &TrackEntry::default()).await,
            Err(TrackError::Unauthorized)
        );
    }
}
