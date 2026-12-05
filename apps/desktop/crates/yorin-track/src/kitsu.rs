//! Kitsu's JSON:API with J2K's requests (iOS `Kitsu.swift`, `Kitsu+Anime.swift`). Login is the password grant with
//! J2K's public client; searches go through Kitsu's Algolia index. Uses kitsu.io, as J2K: kitsu.app puts a Cloudflare
//! check in front of the token endpoint.
//!
//! Units: `remote_id` = `library_id` = the library entry id (as J2K, so Android backups restore); the media id lives in
//! `remote_url`. Scores are stored 0–10 in halves (Kitsu's `ratingTwenty` / 2). Manga statuses are J2K's Kitsu ones,
//! anime ones [`WatchStatus`] (rewatching = current with `reconsuming`); both share the values 1–5.

use serde_json::{json, Value};

use crate::{
    http::{check, error_detail, HttpRequest, HttpResponse},
    model::*,
    Ctx, ListItem, Result,
};

/// J2K's public Kitsu client (committed in J2K and the iOS app; not a secret).
pub const CLIENT_ID: &str = "dd031b32d2f56c990b1425efe6c42ad847e7fe3ab46bf1299f05ecd856bdb7dd";
pub const CLIENT_SECRET: &str = "54d7307928f63414defd96399fc31ba847961ceaecef3a5fd93144e960c0e151";
pub const BASE: &str = "https://kitsu.io/api/edge/";
const TOKEN_URL: &str = "https://kitsu.io/api/oauth/token";
const ALGOLIA_KEYS: &str = "https://kitsu.io/api/edge/algolia-keys/media/";
const ALGOLIA: &str = "https://AWQO5J657S-dsn.algolia.net/1/indexes/production_media/query/";
const ALGOLIA_APP: &str = "AWQO5J657S";
const JSON_API: &str = "application/vnd.api+json";
const NAME: &str = "Kitsu";
const LIST_CAP: usize = 1000;

fn media(kind: Kind) -> &'static str {
    if kind == Kind::Manga {
        "manga"
    } else {
        "anime"
    }
}

fn count_field(kind: Kind) -> &'static str {
    if kind == Kind::Manga {
        "chapterCount"
    } else {
        "episodeCount"
    }
}

fn scoped(kind: Kind) -> Result<()> {
    match kind {
        Kind::Manga | Kind::Anime => Ok(()),
        _ => Err(TrackError::Api("Kitsu only tracks manga and anime.".into())),
    }
}

/// Percent-encodes all but RFC 3986's unreserved characters (iOS's Algolia query encoding).
fn pct(s: &str) -> String {
    s.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => (b as char).to_string(),
            _ => format!("%{b:02X}"),
        })
        .collect()
}

/// An id Kitsu sends as a string or a number.
fn id_str(v: &Value) -> Option<String> {
    match v {
        Value::String(s) => Some(s.clone()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn id_i64(v: &Value) -> Option<i64> {
    id_str(v).and_then(|s| s.parse().ok())
}

/// Kitsu's message: `error_description`, the first error's detail, or a Cloudflare check.
fn failure(resp: &HttpResponse) -> String {
    let v = resp.json();
    if let Some(d) = v["errors"][0]["detail"]
        .as_str()
        .or_else(|| v["errors"][0]["title"].as_str())
    {
        return format!("Kitsu returned HTTP {}: {d}", resp.status);
    }
    if let Some(d) = error_detail(&v) {
        return d;
    }
    if resp.text().contains("Just a moment") {
        return format!(
            "Kitsu returned a Cloudflare check (HTTP {}). Try again later.",
            resp.status
        );
    }
    format!("Kitsu returned HTTP {}.", resp.status)
}

/// 401 → `Unauthorized`, 429 → `RateLimited`, 5xx → `Network`, other failures Kitsu's message.
fn judged(resp: HttpResponse) -> Result<HttpResponse> {
    if resp.ok() || matches!(resp.status, 401 | 429 | 500..=599) {
        return check(NAME, resp);
    }
    Err(TrackError::Api(failure(&resp)))
}

fn authed(req: HttpRequest, session: &Session) -> HttpRequest {
    req.bearer(&session.access_token).header("Accept", JSON_API)
}

async fn get(ctx: &Ctx<'_>, session: &Session, url: &str) -> Result<Value> {
    Ok(judged(ctx.http.send(authed(HttpRequest::get(url), session)).await?)?.json())
}

async fn send_json(ctx: &Ctx<'_>, session: &Session, method: &str, url: &str, body: &Value) -> Result<HttpResponse> {
    let mut req = HttpRequest::new(method, url).header("Content-Type", JSON_API);
    req.body = Some(body.to_string().into_bytes());
    ctx.http.send(authed(req, session)).await
}

async fn token(ctx: &Ctx<'_>, fields: &[(&str, &str)], step: &str) -> Result<Session> {
    let req = HttpRequest::new("POST", TOKEN_URL)
        .header("Accept", "application/json")
        .form(fields);
    let resp = ctx.http.send(req).await?;
    if !resp.ok() && !matches!(resp.status, 429 | 500..=599) {
        return Err(TrackError::Api(format!("{step} failed. {}", failure(&resp))));
    }
    let v = check(NAME, resp)?.json();
    let access = v["access_token"]
        .as_str()
        .filter(|t| !t.is_empty())
        .ok_or_else(|| TrackError::Api("Kitsu didn't send a login token.".into()))?;
    let created = v["created_at"].as_i64().unwrap_or_else(|| now_ms() / 1000);
    let lifetime = v["expires_in"].as_i64().unwrap_or(0);
    Ok(Session {
        access_token: access.into(),
        refresh_token: v["refresh_token"].as_str().unwrap_or_default().into(),
        // An hour early, as J2K, so a request doesn't race the expiry.
        expires_at: if lifetime > 0 {
            (created + lifetime - 3600) * 1000
        } else {
            0
        },
        ..Default::default()
    })
}

/// The password grant with J2K's public client, then the user's id and name.
pub async fn login(ctx: &Ctx<'_>, username: &str, password: &str) -> Result<Session> {
    let username = username.trim();
    if username.is_empty() || password.is_empty() {
        return Err(TrackError::Api("Enter your Kitsu username and password.".into()));
    }
    let mut session = token(
        ctx,
        &[
            ("username", username),
            ("password", password),
            ("grant_type", "password"),
            ("client_id", CLIENT_ID),
            ("client_secret", CLIENT_SECRET),
        ],
        "Logging in to Kitsu",
    )
    .await?;
    let me = get(ctx, &session, &format!("{BASE}users?filter%5Bself%5D=true")).await?;
    let user = &me["data"][0];
    session.user_id = id_str(&user["id"]).ok_or_else(|| TrackError::Api("Kitsu didn't return your user.".into()))?;
    session.username = user["attributes"]["name"]
        .as_str()
        .filter(|n| !n.is_empty())
        .unwrap_or(username)
        .into();
    Ok(session)
}

/// A new token from the refresh token; a refused one means logging in again.
pub async fn refresh_session(ctx: &Ctx<'_>, session: &Session) -> Result<Session> {
    let expired = || TrackError::LoginExpired(NAME.into());
    if session.refresh_token.is_empty() {
        return Err(expired());
    }
    let mut fresh = token(
        ctx,
        &[
            ("grant_type", "refresh_token"),
            ("refresh_token", &session.refresh_token),
            ("client_id", CLIENT_ID),
            ("client_secret", CLIENT_SECRET),
        ],
        "Refreshing the Kitsu login",
    )
    .await
    .map_err(|e| match e {
        TrackError::Api(_) | TrackError::Unauthorized => expired(),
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

fn format_label(subtype: &str, kind: Kind) -> String {
    // Anime subtypes are acronyms (TV, OVA, ONA); manga ones words ("Manhwa", "Oneshot").
    if kind != Kind::Manga && subtype.len() <= 3 {
        return subtype.to_uppercase();
    }
    let mut c = subtype.chars();
    c.next()
        .map(|f| f.to_uppercase().collect::<String>() + c.as_str())
        .unwrap_or_default()
}

/// Media attributes (an Algolia hit or an included `manga`/`anime`) → card.
pub fn hit(id: i64, a: &Value, kind: Kind) -> SearchHit {
    let finished = a["endDate"].is_string() || a["status"].as_str() == Some("finished");
    SearchHit {
        tracker_id: TrackerId::Kitsu.id(),
        remote_id: id,
        title: a["canonicalTitle"].as_str().unwrap_or_default().into(),
        cover_url: a["posterImage"]["original"]
            .as_str()
            .or_else(|| a["posterImage"]["large"].as_str())
            .map(str::to_string),
        summary: a["synopsis"].as_str().filter(|s| !s.is_empty()).map(str::to_string),
        format: a["subtype"].as_str().map(|s| format_label(s, kind)),
        year: a["startDate"]
            .as_str()
            .and_then(|d| d.get(..4))
            .and_then(|y| y.parse().ok()),
        total: a[count_field(kind)].as_i64().unwrap_or(0),
        status: Some(
            match (finished, kind) {
                (true, _) => "Finished",
                (false, Kind::Manga) => "Publishing",
                _ => "Airing",
            }
            .into(),
        ),
        url: format!("https://kitsu.io/{}/{id}", media(kind)),
        ids: vec![("kitsu".into(), id.to_string())],
        english_title: None,
    }
}

fn status_value(kind: Kind, a: &Value) -> i64 {
    let name = a["status"].as_str().unwrap_or("");
    if kind == Kind::Anime && name == "current" && a["reconsuming"].as_bool() == Some(true) {
        return WatchStatus::Rewatching.stored();
    }
    // J2K's Kitsu manga values are the WatchStatus ones (current 1 … planned 5).
    let s = match name {
        "completed" => WatchStatus::Completed,
        "on_hold" => WatchStatus::OnHold,
        "dropped" => WatchStatus::Dropped,
        "planned" => WatchStatus::PlanToWatch,
        _ => WatchStatus::Watching,
    };
    s.stored()
}

fn status_name(stored: i64) -> &'static str {
    match WatchStatus::from_stored(stored) {
        WatchStatus::Completed => "completed",
        WatchStatus::OnHold => "on_hold",
        WatchStatus::Dropped => "dropped",
        WatchStatus::PlanToWatch => "planned",
        WatchStatus::Watching | WatchStatus::Rewatching => "current",
    }
}

/// The ms of a Kitsu timestamp (`2024-01-02T00:00:00.000Z`), 0 when unset.
fn ts(v: &Value) -> i64 {
    v.as_str().map(ms_from_iso_datetime).unwrap_or(0)
}

/// `2024-01-02T00:00:00.000Z`, or null to clear.
fn ts_value(ms: i64) -> Value {
    iso_date(ms).map_or(Value::Null, |d| json!(format!("{d}T00:00:00.000Z")))
}

/// Library entries with their included media → (entry, card).
pub fn entries(root: &Value, kind: Kind) -> Vec<(TrackEntry, SearchHit)> {
    let included = root["included"].as_array().cloned().unwrap_or_default();
    let data = match &root["data"] {
        Value::Array(a) => a.clone(),
        one @ Value::Object(_) => vec![one.clone()],
        _ => vec![],
    };
    data.iter()
        .filter_map(|e| {
            let lib = id_i64(&e["id"])?;
            let a = &e["attributes"];
            let rel = &e["relationships"];
            let media_ref = id_str(&rel[media(kind)]["data"]["id"]).or_else(|| id_str(&rel["media"]["data"]["id"]));
            let m = included
                .iter()
                .find(|m| media_ref.is_some() && id_str(&m["id"]) == media_ref)
                .or_else(|| (included.len() == 1).then(|| &included[0]));
            let h = m
                .and_then(|m| Some(hit(id_i64(&m["id"])?, &m["attributes"], kind)))
                .unwrap_or_default();
            let rating = id_str(&a["ratingTwenty"])
                .and_then(|r| r.parse::<f64>().ok())
                .unwrap_or(0.0);
            let entry = TrackEntry {
                tracker_id: TrackerId::Kitsu.id(),
                remote_id: lib,
                library_id: Some(lib),
                title: h.title.clone(),
                progress: a["progress"].as_f64().unwrap_or(0.0),
                total: h.total,
                status: status_value(kind, a),
                score: rating / 2.0,
                remote_url: if h.remote_id > 0 { h.url.clone() } else { String::new() },
                start_date: ts(&a["startedAt"]),
                finish_date: ts(&a["finishedAt"]),
                private: a["private"].as_bool().unwrap_or(false),
                remote_updated_at: ts(&a["updatedAt"]),
            };
            Some((entry, h))
        })
        .collect()
}

/// The media id in a Kitsu address (`https://kitsu.io/manga/123`).
fn media_id(url: &str) -> Option<i64> {
    url.trim_end_matches('/').rsplit('/').next()?.parse().ok()
}

fn user(session: &Session) -> Result<&str> {
    Some(session.user_id.as_str())
        .filter(|u| !u.is_empty())
        .ok_or(TrackError::NotLoggedIn)
}

/// Kitsu's Algolia index for one kind (a search key from Kitsu first). Novels are left out.
pub async fn search(ctx: &Ctx<'_>, session: Option<&Session>, kind: Kind, query: &str) -> Result<Vec<SearchHit>> {
    if scoped(kind).is_err() {
        return Ok(vec![]);
    }
    let mut req = HttpRequest::get(ALGOLIA_KEYS).header("Accept", JSON_API);
    if let Some(s) = session {
        req = req.bearer(&s.access_token);
    }
    let keys = judged(ctx.http.send(req).await?)?.json();
    let key = keys["media"]["key"]
        .as_str()
        .ok_or_else(|| TrackError::Api("Kitsu didn't return a search key.".into()))?;
    let attributes = format!(
        r#"["synopsis","canonicalTitle","{}","posterImage","startDate","subtype","endDate", "id"]"#,
        count_field(kind)
    );
    let params = format!(
        "query={}&facetFilters={}&attributesToRetrieve={}",
        pct(query),
        pct(&format!(r#"["kind:{}"]"#, media(kind))),
        pct(&attributes)
    );
    let req = HttpRequest::new("POST", ALGOLIA)
        .header("X-Algolia-Application-Id", ALGOLIA_APP)
        .header("X-Algolia-API-Key", key)
        .json(&json!({ "params": params }));
    let v = check(NAME, ctx.http.send(req).await?)?.json();
    Ok(v["hits"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|h| h["subtype"].as_str() != Some("novel"))
        .filter_map(|h| Some(hit(id_i64(&h["id"])?, h, kind)))
        .filter(|h| !h.title.is_empty())
        .collect())
}

async fn find(ctx: &Ctx<'_>, session: &Session, kind: Kind, media_id: i64) -> Result<Option<TrackEntry>> {
    let m = media(kind);
    let url = format!(
        "{BASE}library-entries?filter%5B{m}_id%5D={media_id}&filter%5Buser_id%5D={}&include={m}",
        user(session)?
    );
    Ok(entries(&get(ctx, session, &url).await?, kind)
        .into_iter()
        .next()
        .map(|(e, _)| e))
}

/// Adds the title; returns the new library entry id.
async fn add(ctx: &Ctx<'_>, session: &Session, kind: Kind, media_id: i64, entry: &TrackEntry) -> Result<i64> {
    let body = json!({ "data": {
        "type": "libraryEntries",
        "attributes": {
            "status": status_name(entry.status),
            "progress": entry.progress.max(0.0).floor() as i64,
            "reconsuming": kind == Kind::Anime && entry.status == WatchStatus::Rewatching.stored(),
            "private": entry.private,
        },
        "relationships": {
            "user": { "data": { "id": user(session)?, "type": "users" } },
            "media": { "data": { "id": media_id.to_string(), "type": media(kind) } },
        },
    }});
    let resp = send_json(ctx, session, "POST", &format!("{BASE}library-entries"), &body).await?;
    id_i64(&judged(resp)?.json()["data"]["id"])
        .ok_or_else(|| TrackError::Api("Kitsu didn't return the new list entry.".into()))
}

/// The user's entry for the hit, or the title added as Want to read / Plan to watch.
pub async fn bind(ctx: &Ctx<'_>, session: &Session, kind: Kind, hit: &SearchHit) -> Result<TrackEntry> {
    scoped(kind)?;
    if let Some(mut found) = find(ctx, session, kind, hit.remote_id).await? {
        if found.remote_url.is_empty() {
            found.remote_url = hit.url.clone();
        }
        if found.total == 0 {
            found.total = hit.total;
        }
        return Ok(found);
    }
    let mut entry = TrackEntry {
        tracker_id: TrackerId::Kitsu.id(),
        title: hit.title.clone(),
        total: hit.total,
        status: if kind == Kind::Manga {
            manga_status::planning(TrackerId::Kitsu)
        } else {
            WatchStatus::PlanToWatch.stored()
        },
        remote_url: hit.url.clone(),
        ..Default::default()
    };
    let lib = add(ctx, session, kind, hit.remote_id, &entry).await?;
    entry.remote_id = lib;
    entry.library_id = Some(lib);
    Ok(entry)
}

/// The entry by its library id, None when it's gone.
pub async fn pull(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<Option<TrackEntry>> {
    scoped(kind)?;
    let lib = entry.library_id.unwrap_or(entry.remote_id);
    let m = media(kind);
    let v = get(
        ctx,
        session,
        &format!("{BASE}library-entries?filter%5Bid%5D={lib}&include={m}"),
    )
    .await?;
    Ok(entries(&v, kind).into_iter().next().map(|(mut e, _)| {
        if e.remote_url.is_empty() {
            e.remote_url = entry.remote_url.clone();
        }
        e
    }))
}

/// Saves the entry: progress capped at the total, score in twentieths, `null` clearing an unset score or date. An entry
/// that's gone from Kitsu (404) is added again from the media id in `remote_url`.
pub async fn push(
    ctx: &Ctx<'_>,
    session: &Session,
    kind: Kind,
    entry: &TrackEntry,
    _previous: Option<&TrackEntry>,
) -> Result<TrackEntry> {
    scoped(kind)?;
    let mut entry = entry.clone();
    entry.tracker_id = TrackerId::Kitsu.id();
    let readd = |e: &TrackEntry| {
        media_id(&e.remote_url).ok_or_else(|| TrackError::Api("This Kitsu entry is gone. Search for it again.".into()))
    };
    let mut lib = entry.library_id.unwrap_or(entry.remote_id);
    if lib <= 0 {
        lib = add(ctx, session, kind, readd(&entry)?, &entry).await?;
    }
    for attempt in 0..2 {
        let progress = entry.progress.max(0.0).floor() as i64;
        let progress = if entry.total > 0 {
            progress.min(entry.total)
        } else {
            progress
        };
        let mut attributes = json!({
            "status": status_name(entry.status),
            "progress": progress,
            "ratingTwenty": if entry.score > 0.0 { json!(((entry.score * 2.0).round() as i64).clamp(2, 20).to_string()) } else { Value::Null },
            "startedAt": ts_value(entry.start_date),
            "finishedAt": ts_value(entry.finish_date),
            "private": entry.private,
        });
        if kind == Kind::Anime {
            attributes["reconsuming"] = json!(entry.status == WatchStatus::Rewatching.stored());
        }
        let body = json!({ "data": { "type": "libraryEntries", "id": lib.to_string(), "attributes": attributes } });
        let resp = send_json(ctx, session, "PATCH", &format!("{BASE}library-entries/{lib}"), &body).await?;
        if resp.status == 404 && attempt == 0 {
            lib = add(ctx, session, kind, readd(&entry)?, &entry).await?;
            continue;
        }
        let saved = judged(resp)?.json();
        entry.remote_id = lib;
        entry.library_id = Some(lib);
        entry.remote_updated_at = Some(ts(&saved["data"]["attributes"]["updatedAt"]))
            .filter(|t| *t > 0)
            .unwrap_or_else(now_ms);
        break;
    }
    Ok(entry)
}

pub async fn remove(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<()> {
    scoped(kind)?;
    let lib = entry.library_id.unwrap_or(entry.remote_id);
    let body = json!({ "data": { "type": "libraryEntries", "id": lib.to_string() } });
    let resp = send_json(ctx, session, "DELETE", &format!("{BASE}library-entries/{lib}"), &body).await?;
    if resp.status == 404 {
        return Ok(());
    }
    judged(resp).map(|_| ())
}

/// The user's whole manga or anime library, 500 a page, up to 1000 titles.
pub async fn list(ctx: &Ctx<'_>, session: &Session, kind: Kind) -> Result<Vec<ListItem>> {
    if scoped(kind).is_err() {
        return Ok(vec![]);
    }
    let (m, uid) = (media(kind), user(session)?);
    let mut out = vec![];
    loop {
        let url = format!(
            "{BASE}library-entries?filter%5Buser_id%5D={uid}&filter%5Bkind%5D={m}&include={m}&page%5Blimit%5D=500&page%5Boffset%5D={}",
            out.len()
        );
        let v = get(ctx, session, &url).await?;
        let page = entries(&v, kind);
        let done = page.is_empty() || v["links"]["next"].as_str().is_none();
        out.extend(page.into_iter().map(|(entry, media)| ListItem {
            kind,
            entry,
            media,
            alt_titles: vec![],
        }));
        if done || out.len() >= LIST_CAP {
            break;
        }
    }
    out.truncate(LIST_CAP);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{http::MockHttp, oauth::Clients};

    fn session() -> Session {
        Session {
            access_token: "tok".into(),
            refresh_token: "ref".into(),
            user_id: "99".into(),
            username: "maki".into(),
            ..Default::default()
        }
    }

    const ENTRY: &str = r#"{"data":[{"id":"5550","type":"libraryEntries","attributes":{"status":"current","progress":12,
      "reconsuming":true,"private":false,"ratingTwenty":17,"startedAt":"2024-01-02T00:00:00.000Z","finishedAt":null,
      "updatedAt":"2024-05-01T10:20:30.000Z"},
      "relationships":{"anime":{"data":{"type":"anime","id":"46474"}}}}],
      "included":[{"id":"46474","type":"anime","attributes":{"canonicalTitle":"Sousou no Frieren","episodeCount":28,
      "posterImage":{"original":"p.jpg"},"subtype":"TV","startDate":"2023-09-29","endDate":"2024-03-22","status":"finished"}}]}"#;

    #[tokio::test]
    async fn login_uses_the_password_grant_and_reads_the_user() {
        let http = MockHttp::new()
            .on(
                "POST",
                "oauth/token",
                200,
                r#"{"access_token":"acc","token_type":"Bearer","expires_in":2592000,"refresh_token":"ref","scope":"public","created_at":1700000000}"#,
            )
            .on(
                "GET",
                "users?filter%5Bself%5D=true",
                200,
                r#"{"data":[{"id":"99","type":"users","attributes":{"name":"Maki"}}]}"#,
            );
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let s = login(&ctx, " maki@example.org ", "pw&1").await.unwrap();
        assert_eq!((s.user_id.as_str(), s.username.as_str()), ("99", "Maki"));
        assert_eq!(s.expires_at, (1_700_000_000 + 2_592_000 - 3600) * 1000);
        let body = http.last("oauth/token").unwrap().body_text();
        assert!(body.starts_with("username=maki%40example.org&password=pw%261&grant_type=password&client_id=dd031b32"));
        assert_eq!(
            http.last("users").unwrap().header_value("authorization"),
            Some("Bearer acc")
        );

        let bad = MockHttp::new().on(
            "POST",
            "oauth/token",
            400,
            r#"{"error":"invalid_grant","error_description":"The provided authorization grant is invalid."}"#,
        );
        let ctx = Ctx {
            http: &bad,
            clients: &clients,
        };
        assert_eq!(
            login(&ctx, "maki", "x").await,
            Err(TrackError::Api(
                "Logging in to Kitsu failed. The provided authorization grant is invalid.".into()
            ))
        );
        assert_eq!(
            refresh_session(&ctx, &session()).await,
            Err(TrackError::LoginExpired("Kitsu".into()))
        );
    }

    #[tokio::test]
    async fn search_goes_through_algolia() {
        let http = MockHttp::new()
            .on("GET", "algolia-keys/media", 200, r#"{"media":{"key":"algkey","index":"production_media"}}"#)
            .on("POST", "algolia.net", 200, r#"{"hits":[
              {"id":42,"canonicalTitle":"Berserk","chapterCount":380,"posterImage":{"original":"b.jpg"},"subtype":"manga","startDate":"1989-08-25","endDate":null,"synopsis":"Guts."},
              {"id":43,"canonicalTitle":"Berserk Novel","subtype":"novel"}]}"#);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let hits = search(&ctx, None, Kind::Manga, "berserk guts").await.unwrap();
        assert_eq!(hits.len(), 1);
        let h = &hits[0];
        assert_eq!((h.remote_id, h.total, h.year), (42, 380, Some(1989)));
        assert_eq!(
            (h.format.as_deref(), h.status.as_deref()),
            (Some("Manga"), Some("Publishing"))
        );
        assert_eq!(h.url, "https://kitsu.io/manga/42");
        let req = http.last("algolia.net").unwrap();
        assert_eq!(req.header_value("x-algolia-api-key"), Some("algkey"));
        let params = serde_json::from_str::<Value>(&req.body_text()).unwrap()["params"].clone();
        assert!(params
            .as_str()
            .unwrap()
            .starts_with("query=berserk%20guts&facetFilters=%5B%22kind%3Amanga%22%5D"));
    }

    #[tokio::test]
    async fn pull_maps_units_by_library_id() {
        let http = MockHttp::new().on("GET", "library-entries?filter%5Bid%5D=5550&include=anime", 200, ENTRY);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let probe = TrackEntry {
            remote_id: 5550,
            library_id: Some(5550),
            ..Default::default()
        };
        let e = pull(&ctx, &session(), Kind::Anime, &probe).await.unwrap().unwrap();
        assert_eq!((e.remote_id, e.library_id), (5550, Some(5550)));
        assert_eq!((e.progress, e.total, e.status, e.score), (12.0, 28, 6, 8.5));
        assert_eq!(e.remote_url, "https://kitsu.io/anime/46474");
        assert_eq!(iso_date(e.start_date).as_deref(), Some("2024-01-02"));
        assert_eq!(e.finish_date, 0);
        assert_eq!(e.remote_updated_at, ms_from_iso_datetime("2024-05-01T10:20:30Z"));
    }

    #[tokio::test]
    async fn push_patches_and_bind_adds_planned() {
        let http = MockHttp::new().on(
            "PATCH",
            "library-entries/5550",
            200,
            r#"{"data":{"id":"5550","type":"libraryEntries","attributes":{"updatedAt":"2024-06-01T00:00:00.000Z"}}}"#,
        );
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let e = TrackEntry {
            tracker_id: 3,
            remote_id: 5550,
            library_id: Some(5550),
            progress: 30.0,
            total: 28,
            status: 2,
            score: 8.5,
            finish_date: ms_from_iso("2024-03-22"),
            remote_url: "https://kitsu.io/anime/46474".into(),
            ..Default::default()
        };
        let saved = push(&ctx, &session(), Kind::Anime, &e, None).await.unwrap();
        assert_eq!(saved.remote_updated_at, ms_from_iso("2024-06-01"));
        let req = http.last("library-entries/5550").unwrap();
        assert_eq!(req.header_value("content-type"), Some(JSON_API));
        let body: Value = serde_json::from_str(&req.body_text()).unwrap();
        let a = &body["data"]["attributes"];
        assert_eq!(
            (a["status"].as_str(), a["progress"].as_i64()),
            (Some("completed"), Some(28))
        );
        assert_eq!(a["ratingTwenty"], "17");
        assert_eq!(a["finishedAt"], "2024-03-22T00:00:00.000Z");
        assert!(a["startedAt"].is_null());
        assert_eq!(a["reconsuming"], false);

        let http = MockHttp::new()
            .on(
                "GET",
                "filter%5Bmanga_id%5D=42&filter%5Buser_id%5D=99",
                200,
                r#"{"data":[],"meta":{"count":0}}"#,
            )
            .on(
                "POST",
                "library-entries",
                201,
                r#"{"data":{"id":"7777","type":"libraryEntries"}}"#,
            );
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let hit = SearchHit {
            remote_id: 42,
            title: "Berserk".into(),
            total: 380,
            url: "https://kitsu.io/manga/42".into(),
            ..Default::default()
        };
        let b = bind(&ctx, &session(), Kind::Manga, &hit).await.unwrap();
        assert_eq!((b.remote_id, b.library_id, b.status), (7777, Some(7777), 5));
        let body: Value = serde_json::from_str(&http.last("library-entries").unwrap().body_text()).unwrap();
        assert_eq!(body["data"]["attributes"]["status"], "planned");
        assert_eq!(
            body["data"]["relationships"]["media"]["data"],
            json!({"id": "42", "type": "manga"})
        );
        assert_eq!(body["data"]["relationships"]["user"]["data"]["id"], "99");
    }

    #[tokio::test]
    async fn list_reads_the_library_and_401_is_unauthorized() {
        let http = MockHttp::new().on("GET", "filter%5Bkind%5D=anime", 200, ENTRY);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let items = list(&ctx, &session(), Kind::Anime).await.unwrap();
        assert_eq!(items.len(), 1);
        assert_eq!((items[0].media.remote_id, items[0].entry.remote_id), (46474, 5550));
        assert_eq!(items[0].media.status.as_deref(), Some("Finished"));

        let bad = MockHttp::new().on("GET", "kitsu.io", 401, r#"{"errors":[{"title":"Invalid token"}]}"#);
        let ctx = Ctx {
            http: &bad,
            clients: &clients,
        };
        assert_eq!(
            pull(&ctx, &session(), Kind::Manga, &TrackEntry::default()).await,
            Err(TrackError::Unauthorized)
        );
    }

    #[test]
    fn media_id_from_the_address() {
        assert_eq!(media_id("https://kitsu.io/anime/46474"), Some(46474));
        assert_eq!(media_id(""), None);
    }
}
