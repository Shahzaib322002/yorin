//! Simkl for Movies & TV (iOS `SimklClient.swift`, `SimklRequests.swift`): an OAuth 2.0 device login (a code shown
//! here, entered on simkl.com), then the API with `client_id`, `app-name` and `app-version` on every call. Simkl keeps a real list
//! status (watching, plantowatch, hold, dropped, completed); progress moves as history adds and, for an Undo,
//! removals.
//!
//! Units: `remote_id` = Simkl id; TV progress is a season code ([`tv_code`]) with total = the final code once nothing
//! is left to air (else 0); a movie is 1 of 1 once watched. Scores are Simkl's 1–10 ratings, 0 for none.

use serde_json::{json, Value};

use crate::{
    http::{check, send_checked, HttpRequest},
    model::*,
    rules::{self, tv_code},
    Ctx, ListItem, Result,
};

pub const API: &str = "https://api.simkl.com";
const NAME: &str = "Simkl";
const APP_NAME: &str = "yorin";

fn supported(kind: Kind) -> Result<()> {
    match kind {
        Kind::Tv | Kind::Movie => Ok(()),
        _ => Err(TrackError::Api("Simkl only tracks movies and shows here.".into())),
    }
}

fn plural(kind: Kind) -> &'static str {
    if kind == Kind::Movie {
        "movies"
    } else {
        "shows"
    }
}

pub fn web_url(kind: Kind, id: i64) -> String {
    format!(
        "https://simkl.com/{}/{id}",
        if kind == Kind::Movie { "movies" } else { "tv" }
    )
}

/// Adds `client_id`, `app-name`, `app-version`, the API key header and (except for the login and search calls) the
/// bearer token.
fn request(ctx: &Ctx<'_>, method: &str, path: &str, token: Option<&str>) -> Result<HttpRequest> {
    let id = ctx.clients.id(TrackerId::Simkl)?;
    let query = url::form_urlencoded::Serializer::new(String::new())
        .append_pair("client_id", id)
        .append_pair("app-name", APP_NAME)
        .append_pair("app-version", env!("CARGO_PKG_VERSION"))
        .finish();
    let sep = if path.contains('?') { '&' } else { '?' };
    let mut req = HttpRequest::new(method, format!("{API}{path}{sep}{query}"))
        .header("simkl-api-key", id)
        .header("Accept", "application/json");
    let public = path.starts_with("/oauth") || path.starts_with("/search/");
    if let Some(t) = token.filter(|t| !t.is_empty() && !public) {
        req = req.bearer(t);
    }
    Ok(req)
}

async fn get(ctx: &Ctx<'_>, token: Option<&str>, path: &str) -> Result<Value> {
    let req = request(ctx, "GET", path, token)?;
    Ok(send_checked(ctx.http, NAME, req).await?.json())
}

async fn post(ctx: &Ctx<'_>, token: &str, path: &str, body: &Value) -> Result<Value> {
    let req = request(ctx, "POST", path, Some(token))?.json(body);
    Ok(send_checked(ctx.http, NAME, req).await?.json())
}

// MARK: Device login

/// `POST /oauth2/device` (OAuth 2.0 device flow, RFC 8628): the code to show, the page that takes it (with the code
/// prefilled when Simkl sends `verification_uri_complete`), the device code to poll with, how often and for how long.
#[derive(Debug, Clone, PartialEq)]
pub struct DeviceCode {
    pub device_code: String,
    pub user_code: String,
    pub verification_url: String,
    pub interval_secs: i64,
    pub expires_in_secs: i64,
}

/// One poll of `POST /oauth2/token`.
#[derive(Debug, Clone, PartialEq)]
pub enum DevicePoll {
    /// The user hasn't entered the code yet.
    Pending,
    /// Polling too fast: wait 5 seconds longer between polls from now on.
    SlowDown,
    Done(Session),
}

const DEVICE_GRANT: &str = "urn:ietf:params:oauth:grant-type:device_code";

pub async fn device_start(ctx: &Ctx<'_>) -> Result<DeviceCode> {
    let id = ctx.clients.id(TrackerId::Simkl)?;
    let req = request(ctx, "POST", "/oauth2/device", None)?.json(&json!({ "client_id": id }));
    let v = send_checked(ctx.http, NAME, req).await?.json();
    let (Some(device), Some(code)) = (v["device_code"].as_str(), v["user_code"].as_str()) else {
        return Err(TrackError::Api("Simkl didn't return a code.".into()));
    };
    Ok(DeviceCode {
        device_code: device.into(),
        user_code: code.into(),
        verification_url: ["verification_uri_complete", "verification_uri", "verification_url"]
            .iter()
            .find_map(|k| v[*k].as_str().filter(|s| !s.is_empty()))
            .unwrap_or("https://simkl.com/pin")
            .into(),
        interval_secs: v["interval"].as_i64().unwrap_or(5),
        expires_in_secs: v["expires_in"].as_i64().unwrap_or(900),
    })
}

/// The `/oauth2/token` answer → session. Simkl's tokens have so far not expired; `refresh_token` and `expires_in` are
/// kept when it sends them.
fn token_session(v: &Value, now: i64) -> Result<Session> {
    let token = v["access_token"]
        .as_str()
        .filter(|t| !t.is_empty())
        .ok_or_else(|| TrackError::Api("Simkl didn't return a token.".into()))?;
    Ok(Session {
        access_token: token.into(),
        refresh_token: v["refresh_token"].as_str().unwrap_or_default().into(),
        expires_at: v["expires_in"]
            .as_i64()
            .filter(|s| *s > 0)
            .map(|s| now + s * 1000)
            .unwrap_or(0),
        ..Default::default()
    })
}

/// One poll: pending or slow down while the code waits, the session (with the user's name) once approved, an error
/// when the code expired or the user declined and the login has to start again.
pub async fn device_poll(ctx: &Ctx<'_>, device_code: &str) -> Result<DevicePoll> {
    let id = ctx.clients.id(TrackerId::Simkl)?;
    let req = request(ctx, "POST", "/oauth2/token", None)?.json(&json!({
        "client_id": id,
        "grant_type": DEVICE_GRANT,
        "device_code": device_code,
    }));
    let resp = ctx.http.send(req).await?;
    // RFC 8628 answers the waiting states with HTTP 400 and an `error` code.
    match resp.json()["error"].as_str() {
        Some("authorization_pending") => return Ok(DevicePoll::Pending),
        Some("slow_down") => return Ok(DevicePoll::SlowDown),
        Some("expired_token") => return Err(TrackError::Api("The Simkl code expired. Start the login again.".into())),
        Some("access_denied") => return Err(TrackError::Api("The Simkl login was declined.".into())),
        _ => {}
    }
    let v = check(NAME, resp)?.json();
    let mut session = token_session(&v, now_ms())?;
    if let Ok(s) = get(ctx, Some(&session.access_token), "/users/settings").await {
        session.username = s["user"]["name"].as_str().unwrap_or_default().into();
        session.user_id = s["account"]["id"].as_i64().map(|i| i.to_string()).unwrap_or_default();
    }
    Ok(DevicePoll::Done(session))
}

/// Tokens from the old PIN login never expire. A device-flow token with a refresh token is refreshed the standard way;
/// anything else that is refused means logging in again.
pub async fn refresh_session(ctx: &Ctx<'_>, session: &Session) -> Result<Session> {
    if session.refresh_token.is_empty() {
        return Err(TrackError::LoginExpired(NAME.into()));
    }
    let id = ctx.clients.id(TrackerId::Simkl)?;
    let req = request(ctx, "POST", "/oauth2/token", None)?.json(&json!({
        "client_id": id,
        "grant_type": "refresh_token",
        "refresh_token": session.refresh_token,
    }));
    let v = match send_checked(ctx.http, NAME, req).await {
        Ok(r) => r.json(),
        Err(TrackError::Network(m)) => return Err(TrackError::Network(m)),
        Err(_) => return Err(TrackError::LoginExpired(NAME.into())),
    };
    let mut fresh = token_session(&v, now_ms()).map_err(|_| TrackError::LoginExpired(NAME.into()))?;
    if fresh.refresh_token.is_empty() {
        fresh.refresh_token = session.refresh_token.clone();
    }
    fresh.username = session.username.clone();
    fresh.user_id = session.user_id.clone();
    fresh.extra = session.extra.clone();
    Ok(fresh)
}

// MARK: Parsing

fn id_text(v: &Value) -> Option<String> {
    match v {
        Value::String(s) if !s.is_empty() => Some(s.clone()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

/// A search row or list item → card, None without a Simkl id.
pub fn hit(kind: Kind, body: &Value) -> Option<SearchHit> {
    let ids = &body["ids"];
    let simkl = ids["simkl_id"].as_i64().or_else(|| ids["simkl"].as_i64())?;
    let mut out = vec![("simkl".to_string(), simkl.to_string())];
    for key in ["imdb", "tmdb", "tvdb", "slug"] {
        if let Some(v) = id_text(&ids[key]) {
            out.push((key.into(), v));
        }
    }
    Some(SearchHit {
        tracker_id: TrackerId::Simkl.id(),
        remote_id: simkl,
        title: body["title"].as_str().unwrap_or_default().into(),
        cover_url: body["poster"]
            .as_str()
            .filter(|p| !p.is_empty())
            .map(|p| format!("https://simkl.in/posters/{p}_m.jpg")),
        summary: body["overview"].as_str().filter(|s| !s.is_empty()).map(str::to_string),
        format: Some(if kind == Kind::Movie { "Movie" } else { "TV" }.into()),
        year: body["year"].as_i64(),
        total: if kind == Kind::Movie {
            1
        } else {
            body["ep_count"].as_i64().unwrap_or(0)
        },
        status: None,
        url: web_url(kind, simkl),
        ids: out,
        english_title: None,
    })
}

/// Simkl's list names; movies have no Watching / On hold.
fn list_name(status: WatchStatus, kind: Kind) -> &'static str {
    match status {
        WatchStatus::Watching | WatchStatus::Rewatching if kind == Kind::Movie => "plantowatch",
        WatchStatus::Watching | WatchStatus::Rewatching => "watching",
        WatchStatus::Completed => "completed",
        WatchStatus::OnHold if kind == Kind::Movie => "plantowatch",
        WatchStatus::OnHold => "hold",
        WatchStatus::Dropped => "dropped",
        WatchStatus::PlanToWatch => "plantowatch",
    }
}

fn status_of(list: Option<&str>) -> Option<WatchStatus> {
    match list? {
        "watching" => Some(WatchStatus::Watching),
        "completed" => Some(WatchStatus::Completed),
        "hold" => Some(WatchStatus::OnHold),
        "dropped" => Some(WatchStatus::Dropped),
        "plantowatch" => Some(WatchStatus::PlanToWatch),
        _ => None,
    }
}

fn flag(v: &Value) -> Option<bool> {
    match v {
        Value::Bool(b) => Some(*b),
        Value::String(s) if s == "true" => Some(true),
        Value::String(s) if s == "false" => Some(false),
        _ => None,
    }
}

/// `/sync/watched` for one item: its list, aired / watched season codes and what is still to air.
#[derive(Debug, Default)]
struct Watched {
    simkl: i64,
    list: Option<String>,
    aired: Vec<i64>,
    watched: Vec<i64>,
    to_be_aired: i64,
    last_watched_at: i64,
}

fn parse_watched(v: &Value) -> Option<Watched> {
    let row = v.as_array()?.first()?;
    if row["result"].as_str() == Some("not_found") {
        return None;
    }
    let simkl = row["simkl"].as_i64().or_else(|| row["ids"]["simkl"].as_i64())?;
    let mut w = Watched {
        simkl,
        list: row["list"].as_str().map(str::to_string),
        to_be_aired: row["episodes_to_be_aired"].as_i64().unwrap_or(0),
        last_watched_at: row["last_watched_at"].as_str().map(ms_from_iso_datetime).unwrap_or(0),
        ..Default::default()
    };
    for season in row["seasons"].as_array().into_iter().flatten() {
        let number = season["number"].as_i64().unwrap_or(1);
        if number < 1 {
            continue;
        }
        for ep in season["episodes"].as_array().into_iter().flatten() {
            let Some(e) = ep["number"].as_i64() else { continue };
            let code = tv_code::encode(number, e);
            if flag(&ep["aired"]) != Some(false) && !w.aired.contains(&code) {
                w.aired.push(code);
            }
            if flag(&ep["watched"]) == Some(true) {
                w.watched.push(code);
            }
        }
    }
    w.aired.sort_unstable();
    Some(w)
}

/// History add/remove: `{shows: [{ids, seasons: [{number, episodes: [{number}]}], watched_at?}]}` or the movie.
fn history_body(kind: Kind, id: i64, codes: &[i64], watched_at: Option<i64>) -> Value {
    let mut entry = json!({ "ids": { "simkl": id } });
    if let Some(at) = watched_at {
        entry["watched_at"] = json!(crate::trakt::iso_time(at));
    }
    if kind != Kind::Movie && !codes.is_empty() {
        let seasons: Vec<Value> = rules::by_season(codes)
            .into_iter()
            .map(|(s, eps)| {
                let eps: Vec<Value> = eps.into_iter().map(|n| json!({ "number": n })).collect();
                json!({ "number": s, "episodes": eps })
            })
            .collect();
        entry["seasons"] = json!(seasons);
    }
    json!({ plural(kind): [entry] })
}

fn personal_score(score: f64) -> Option<i64> {
    (score > 0.0).then(|| (score.round() as i64).clamp(1, 10))
}

/// "S01E05" → 1005.
fn code_of_label(s: &str) -> Option<i64> {
    let (season, episode) = s.strip_prefix('S')?.split_once('E')?;
    Some(tv_code::encode(season.parse().ok()?, episode.parse().ok()?))
}

async fn watched(ctx: &Ctx<'_>, token: &str, kind: Kind, id: i64) -> Result<Option<Watched>> {
    let path = if kind == Kind::Movie {
        "/sync/watched"
    } else {
        "/sync/watched?extended=episodes"
    };
    Ok(parse_watched(
        &post(ctx, token, path, &json!([{ "ids": { "simkl": id } }])).await?,
    ))
}

// MARK: Shared surface

pub async fn search(ctx: &Ctx<'_>, session: Option<&Session>, kind: Kind, query: &str) -> Result<Vec<SearchHit>> {
    supported(kind)?;
    let q: String = url::form_urlencoded::byte_serialize(query.as_bytes()).collect();
    let kind_path = if kind == Kind::Movie { "movie" } else { "tv" };
    let v = get(
        ctx,
        session.map(|s| s.access_token.as_str()),
        &format!("/search/{kind_path}?q={q}&extended=full"),
    )
    .await?;
    Ok(v.as_array()
        .into_iter()
        .flatten()
        .filter_map(|r| hit(kind, r))
        .collect())
}

/// The Simkl title for an IMDb id (auto-matching), None when Simkl doesn't know it.
pub async fn lookup_imdb(ctx: &Ctx<'_>, kind: Kind, imdb: &str) -> Result<Option<SearchHit>> {
    supported(kind)?;
    let id: String = url::form_urlencoded::byte_serialize(imdb.trim().as_bytes()).collect();
    let v = get(ctx, None, &format!("/search/id?imdb={id}")).await?;
    let wanted: &[&str] = if kind == Kind::Movie {
        &["movie"]
    } else {
        &["tv", "show"]
    };
    Ok(v.as_array()
        .into_iter()
        .flatten()
        .filter(|r| r["type"].as_str().is_none_or(|t| wanted.contains(&t)))
        .find_map(|r| hit(kind, r)))
}

/// The user's entry, None when the title isn't in their library. Simkl gives no rating or dates here: those come
/// from `entry`.
pub async fn pull(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<Option<TrackEntry>> {
    supported(kind)?;
    let Some(w) = watched(ctx, &session.access_token, kind, entry.remote_id).await? else {
        return Ok(None);
    };
    let fallback = (!w.watched.is_empty()).then_some(WatchStatus::Watching);
    let Some(status) = status_of(w.list.as_deref()).or(fallback) else {
        return Ok(None);
    };
    let (progress, total) = if kind == Kind::Movie {
        (i64::from(status == WatchStatus::Completed || w.last_watched_at > 0), 1)
    } else {
        let last = w.watched.iter().copied().max().unwrap_or(0);
        let total = if w.to_be_aired == 0 {
            w.aired.last().copied().unwrap_or(0)
        } else {
            0
        };
        (last, total)
    };
    Ok(Some(TrackEntry {
        tracker_id: TrackerId::Simkl.id(),
        remote_id: w.simkl,
        library_id: None,
        progress: progress as f64,
        total,
        status: status.stored(),
        remote_url: web_url(kind, w.simkl),
        remote_updated_at: w.last_watched_at,
        ..entry.clone()
    }))
}

/// The user's entry for the hit, or the title added to Plan to watch.
pub async fn bind(ctx: &Ctx<'_>, session: &Session, kind: Kind, hit: &SearchHit) -> Result<TrackEntry> {
    supported(kind)?;
    let probe = TrackEntry {
        tracker_id: TrackerId::Simkl.id(),
        remote_id: hit.remote_id,
        title: hit.title.clone(),
        total: if kind == Kind::Movie { 1 } else { 0 },
        remote_url: web_url(kind, hit.remote_id),
        ..Default::default()
    };
    if let Some(found) = pull(ctx, session, kind, &probe).await? {
        return Ok(found);
    }
    let body = json!({ plural(kind): [{ "to": "plantowatch", "ids": { "simkl": hit.remote_id } }] });
    post(ctx, &session.access_token, "/sync/add-to-list", &body).await?;
    Ok(TrackEntry {
        status: WatchStatus::PlanToWatch.stored(),
        remote_updated_at: now_ms(),
        ..probe
    })
}

/// Sends the history (TV: the episodes between `previous` and `entry`, an Undo removing what it takes back and a
/// Rewatching entry never removing; a movie: its watch, or its removal when unmarked), then moves the title to the
/// entry's list when Simkl doesn't already have it there, then the rating when it changed from `previous`.
pub async fn push(
    ctx: &Ctx<'_>,
    session: &Session,
    kind: Kind,
    entry: &TrackEntry,
    previous: Option<&TrackEntry>,
) -> Result<TrackEntry> {
    supported(kind)?;
    let token = session.access_token.as_str();
    let id = entry.remote_id;
    let status = WatchStatus::from_stored(entry.status);
    let list = list_name(status, kind);
    let now = now_ms();

    let server_list: Option<String> = if kind == Kind::Movie {
        let watched_now = entry.progress >= 1.0;
        let was = previous.map(|p| p.progress >= 1.0);
        if watched_now && was != Some(true) {
            post(ctx, token, "/sync/history", &history_body(kind, id, &[], Some(now))).await?;
            Some("completed".into())
        } else if !watched_now && was == Some(true) {
            // A movie's history is the item itself: removing it takes it off the list too.
            post(ctx, token, "/sync/history/remove", &history_body(kind, id, &[], None)).await?;
            None
        } else {
            previous.map(|p| list_name(WatchStatus::from_stored(p.status), kind).to_string())
        }
    } else {
        let remote = watched(ctx, token, kind, id)
            .await?
            .ok_or_else(|| TrackError::Api("Simkl doesn't know this title any more.".into()))?;
        let before = previous
            .filter(|_| status != WatchStatus::Rewatching)
            .map(|p| p.progress as i64);
        let target = entry.progress as i64;
        let (add, remove) = rules::history_diff(&remote.aired, &remote.watched, before, target);
        let mut server = remote.list;
        if !add.is_empty() {
            post(ctx, token, "/sync/history", &history_body(kind, id, &add, Some(now))).await?;
            let finished = entry.total > 0 && target >= entry.total;
            server = Some(if finished { "completed" } else { "watching" }.into());
        }
        if !remove.is_empty() {
            post(
                ctx,
                token,
                "/sync/history/remove",
                &history_body(kind, id, &remove, None),
            )
            .await?;
        }
        server
    };
    if server_list.as_deref() != Some(list) {
        let body = json!({ plural(kind): [{ "to": list, "ids": { "simkl": id } }] });
        post(ctx, token, "/sync/add-to-list", &body).await?;
    }

    let rating = personal_score(entry.score);
    let before = previous.and_then(|p| personal_score(p.score));
    if rating != before {
        if let Some(r) = rating {
            let body = json!({ plural(kind): [{ "rating": r, "ids": { "simkl": id } }] });
            post(ctx, token, "/sync/ratings", &body).await?;
        } else {
            let body = json!({ plural(kind): [{ "ids": { "simkl": id } }] });
            post(ctx, token, "/sync/ratings/remove", &body).await?;
        }
    }
    Ok(TrackEntry {
        remote_updated_at: now,
        ..entry.clone()
    })
}

/// Removes the title's whole history, which takes it off the user's lists (iOS `SimklClient.remove`).
pub async fn remove(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<()> {
    supported(kind)?;
    post(
        ctx,
        &session.access_token,
        "/sync/history/remove",
        &history_body(kind, entry.remote_id, &[], None),
    )
    .await?;
    Ok(())
}

/// Every list (`/sync/all-items/shows|movies`), with the status, last episode, rating and watch time.
pub async fn list(ctx: &Ctx<'_>, session: &Session, kind: Kind) -> Result<Vec<ListItem>> {
    supported(kind)?;
    let v = get(
        ctx,
        Some(&session.access_token),
        &format!("/sync/all-items/{}", plural(kind)),
    )
    .await?;
    let mut out = vec![];
    for row in v[plural(kind)].as_array().into_iter().flatten() {
        let body = if kind == Kind::Movie {
            &row["movie"]
        } else {
            &row["show"]
        };
        let Some(media) = hit(kind, body) else { continue };
        let status = status_of(row["status"].as_str()).unwrap_or(WatchStatus::Watching);
        let (progress, total) = if kind == Kind::Movie {
            (i64::from(status == WatchStatus::Completed), 1)
        } else {
            let last = row["last_watched"].as_str().and_then(code_of_label).unwrap_or(0);
            let ended = row["not_aired_episodes_count"].as_i64() == Some(0);
            (
                last,
                if status == WatchStatus::Completed && ended {
                    last
                } else {
                    0
                },
            )
        };
        out.push(ListItem {
            kind,
            entry: TrackEntry {
                tracker_id: TrackerId::Simkl.id(),
                remote_id: media.remote_id,
                title: media.title.clone(),
                progress: progress as f64,
                total,
                status: status.stored(),
                score: row["user_rating"].as_f64().unwrap_or(0.0),
                remote_url: media.url.clone(),
                remote_updated_at: row["last_watched_at"].as_str().map(ms_from_iso_datetime).unwrap_or(0),
                ..Default::default()
            },
            media,
            alt_titles: vec![],
        });
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{http::MockHttp, oauth::Clients};

    fn session() -> Session {
        Session {
            access_token: "tok".into(),
            ..Default::default()
        }
    }

    fn body(http: &MockHttp, path: &str) -> Option<Value> {
        http.sent()
            .into_iter()
            .rev()
            .find(|r| r.method == "POST" && r.url.split('?').next().unwrap().ends_with(path))
            .map(|r| serde_json::from_str(&r.body_text()).unwrap())
    }

    fn ctx<'a>(http: &'a MockHttp, clients: &'a Clients) -> Ctx<'a> {
        Ctx { http, clients }
    }

    #[tokio::test]
    async fn device_start_uses_oauth2_and_prefilled_link() {
        let http = MockHttp::new().on(
            "POST",
            "/oauth2/device",
            200,
            r#"{"device_code":"dev","user_code":"ZGAP-KDGG","verification_uri":"https://simkl.com/pin","verification_uri_complete":"https://simkl.com/pin?user_code=ZGAP-KDGG","expires_in":900,"interval":5}"#,
        );
        let clients = Clients::defaults();
        let code = device_start(&ctx(&http, &clients)).await.unwrap();
        assert_eq!(
            code,
            DeviceCode {
                device_code: "dev".into(),
                user_code: "ZGAP-KDGG".into(),
                verification_url: "https://simkl.com/pin?user_code=ZGAP-KDGG".into(),
                interval_secs: 5,
                expires_in_secs: 900,
            }
        );
        let req = http.last("/oauth2/device").unwrap();
        assert!(req.url.contains("client_id=") && req.url.contains("app-name=yorin"));
        assert_eq!(req.header_value("authorization"), None);
        let id = clients.id(TrackerId::Simkl).unwrap();
        assert_eq!(body(&http, "/oauth2/device").unwrap(), json!({ "client_id": id }));

        // Without the complete link, the plain page.
        let http = MockHttp::new().on(
            "POST",
            "/oauth2/device",
            200,
            r#"{"device_code":"dev","user_code":"AB","verification_uri":"https://simkl.com/pin"}"#,
        );
        let code = device_start(&ctx(&http, &clients)).await.unwrap();
        assert_eq!(
            (code.verification_url.as_str(), code.interval_secs, code.expires_in_secs),
            ("https://simkl.com/pin", 5, 900)
        );

        // The old client error surfaces.
        let http = MockHttp::new().on(
            "POST",
            "/oauth2/device",
            400,
            r#"{"error":"unauthorized_client","message":"nope"}"#,
        );
        assert!(matches!(
            device_start(&ctx(&http, &clients)).await,
            Err(TrackError::Api(_))
        ));
    }

    #[tokio::test]
    async fn device_poll_waits_slows_and_finishes() {
        let clients = Clients::defaults();
        let http = MockHttp::new().on(
            "POST",
            "/oauth2/token",
            400,
            r#"{"error":"authorization_pending","error_description":"The user has not yet approved this device"}"#,
        );
        assert_eq!(
            device_poll(&ctx(&http, &clients), "dev").await.unwrap(),
            DevicePoll::Pending
        );
        let req = http.last("/oauth2/token").unwrap();
        assert_eq!(req.header_value("authorization"), None);
        let id = clients.id(TrackerId::Simkl).unwrap();
        assert_eq!(
            body(&http, "/oauth2/token").unwrap(),
            json!({
                "client_id": id,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                "device_code": "dev",
            })
        );

        let http = MockHttp::new().on("POST", "/oauth2/token", 400, r#"{"error":"slow_down"}"#);
        assert_eq!(
            device_poll(&ctx(&http, &clients), "dev").await.unwrap(),
            DevicePoll::SlowDown
        );

        for error in ["expired_token", "access_denied"] {
            let http = MockHttp::new().on("POST", "/oauth2/token", 400, &format!(r#"{{"error":"{error}"}}"#));
            assert!(matches!(
                device_poll(&ctx(&http, &clients), "dev").await,
                Err(TrackError::Api(_))
            ));
        }

        let http = MockHttp::new()
            .on(
                "POST",
                "/oauth2/token",
                200,
                r#"{"access_token":"tk","token_type":"bearer","scope":"public"}"#,
            )
            .on(
                "GET",
                "/users/settings",
                200,
                r#"{"user":{"name":"maki"},"account":{"id":77}}"#,
            );
        let DevicePoll::Done(s) = device_poll(&ctx(&http, &clients), "dev").await.unwrap() else {
            panic!("not done")
        };
        assert_eq!(
            (s.access_token.as_str(), s.username.as_str(), s.user_id.as_str()),
            ("tk", "maki", "77")
        );
        assert_eq!((s.refresh_token.as_str(), s.expires_at), ("", 0));
        assert_eq!(
            http.last("/users/settings").unwrap().header_value("authorization"),
            Some("Bearer tk")
        );

        // A refresh token and expiry are kept; the session then refreshes.
        let http = MockHttp::new().on(
            "POST",
            "/oauth2/token",
            200,
            r#"{"access_token":"tk","token_type":"Bearer","refresh_token":"rt","expires_in":3600}"#,
        );
        let DevicePoll::Done(s) = device_poll(&ctx(&http, &clients), "dev").await.unwrap() else {
            panic!("not done")
        };
        assert_eq!(s.refresh_token, "rt");
        assert!(s.expires_at > now_ms());
        let http = MockHttp::new().on(
            "POST",
            "/oauth2/token",
            200,
            r#"{"access_token":"tk2","expires_in":3600}"#,
        );
        let fresh = refresh_session(&ctx(&http, &clients), &s).await.unwrap();
        assert_eq!(
            (fresh.access_token.as_str(), fresh.refresh_token.as_str()),
            ("tk2", "rt")
        );
        assert_eq!(body(&http, "/oauth2/token").unwrap()["grant_type"], "refresh_token");

        // A PIN-era session (no refresh token) can't refresh.
        assert_eq!(
            refresh_session(&ctx(&http, &clients), &session()).await,
            Err(TrackError::LoginExpired("Simkl".into()))
        );
    }

    #[tokio::test]
    async fn search_parses_ids_and_maps_401() {
        let http = MockHttp::new()
            .on("GET", "/search/tv?q=bear", 200, r#"[{"title":"The Bear","year":2022,"poster":"12/abc","ids":{"simkl_id":1500,"slug":"the-bear","imdb":"tt14452776","tmdb":"136315"}}]"#)
            .on("GET", "/search/id?imdb=tt1", 200, r#"[{"type":"movie","title":"M","ids":{"simkl":9,"imdb":"tt1"}}]"#)
            .on("POST", "/sync/watched", 401, "");
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let h = &search(&ctx, Some(&session()), Kind::Tv, "bear").await.unwrap()[0];
        assert_eq!((h.remote_id, h.year), (1500, Some(2022)));
        assert_eq!(h.id_for("imdb"), Some("tt14452776"));
        assert_eq!(h.id_for("tmdb"), Some("136315"));
        assert_eq!(h.id_for("slug"), Some("the-bear"));
        assert_eq!(h.cover_url.as_deref(), Some("https://simkl.in/posters/12/abc_m.jpg"));
        assert_eq!(h.url, "https://simkl.com/tv/1500");
        assert_eq!(http.last("/search/").unwrap().header_value("authorization"), None);
        assert_eq!(
            lookup_imdb(&ctx, Kind::Movie, "tt1").await.unwrap().unwrap().remote_id,
            9
        );
        assert_eq!(lookup_imdb(&ctx, Kind::Tv, "tt1").await.unwrap(), None);
        let probe = TrackEntry {
            remote_id: 1,
            ..Default::default()
        };
        assert_eq!(
            pull(&ctx, &session(), Kind::Tv, &probe).await,
            Err(TrackError::Unauthorized)
        );
    }

    const WATCHED: &str = r#"[{"result":"found","list":"watching","simkl":1500,"last_watched_at":"2024-05-01T10:20:30Z","episodes_to_be_aired":0,
        "seasons":[{"number":1,"episodes":[{"number":1,"aired":true,"watched":true},{"number":2,"aired":true,"watched":true},
        {"number":3,"aired":true,"watched":true},{"number":4,"aired":true,"watched":false}]}]}]"#;

    #[tokio::test]
    async fn pull_reads_list_progress_and_total() {
        let http = MockHttp::new().on("POST", "/sync/watched", 200, WATCHED);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let probe = TrackEntry {
            remote_id: 1500,
            score: 7.0,
            ..Default::default()
        };
        let e = pull(&ctx, &session(), Kind::Tv, &probe).await.unwrap().unwrap();
        assert_eq!((e.status, e.progress, e.total, e.score), (1, 1003.0, 1004, 7.0));
        assert_eq!(e.remote_updated_at, ms_from_iso_datetime("2024-05-01T10:20:30Z"));
        assert!(http.last("/sync/watched").unwrap().url.contains("extended=episodes"));
        assert_eq!(
            http.last("/sync/watched").unwrap().header_value("authorization"),
            Some("Bearer tok")
        );
    }

    #[tokio::test]
    async fn undo_removes_episodes_and_keeps_the_list() {
        let http = MockHttp::new()
            .on("POST", "/sync/watched", 200, WATCHED)
            .on("POST", "/sync/", 201, "{}");
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let previous = TrackEntry {
            remote_id: 1500,
            progress: 1003.0,
            status: 1,
            ..Default::default()
        };
        let entry = TrackEntry {
            progress: 1001.0,
            ..previous.clone()
        };
        push(&ctx, &session(), Kind::Tv, &entry, Some(&previous)).await.unwrap();
        assert_eq!(
            body(&http, "/sync/history/remove").unwrap(),
            json!({ "shows": [{ "ids": { "simkl": 1500 }, "seasons": [{ "number": 1, "episodes": [{ "number": 2 }, { "number": 3 }] }] }] })
        );
        assert!(body(&http, "/sync/history").is_none());
        assert!(body(&http, "/sync/add-to-list").is_none(), "still watching");
        assert!(body(&http, "/sync/ratings").is_none());
    }

    #[tokio::test]
    async fn watched_movie_adds_history_and_rates() {
        let http = MockHttp::new().on("POST", "/sync/", 201, "{}");
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let entry = TrackEntry {
            remote_id: 9,
            progress: 1.0,
            total: 1,
            status: 2,
            score: 9.0,
            ..Default::default()
        };
        push(&ctx, &session(), Kind::Movie, &entry, None).await.unwrap();
        let b = body(&http, "/sync/history").unwrap();
        assert_eq!(b["movies"][0]["ids"]["simkl"], 9);
        assert!(b["movies"][0]["watched_at"].is_string());
        assert!(
            body(&http, "/sync/add-to-list").is_none(),
            "history put it in completed"
        );
        assert_eq!(body(&http, "/sync/ratings").unwrap()["movies"][0]["rating"], 9);
    }

    #[test]
    fn list_names_and_labels() {
        assert_eq!(list_name(WatchStatus::OnHold, Kind::Movie), "plantowatch");
        assert_eq!(list_name(WatchStatus::Rewatching, Kind::Tv), "watching");
        assert_eq!(code_of_label("S02E05"), Some(2005));
    }
}
