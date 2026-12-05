//! Trakt for Movies & TV (iOS `TraktClient.swift`, `TraktRequests.swift`): a PKCE S256 login on `auth.trakt.tv` (no
//! client secret), then the API with `trakt-api-version: 2` and `trakt-api-key`. Trakt keeps no list status: it is
//! derived from history, the watchlist and whether the show ended ([`rules::trakt_status`]); whether a derived status
//! may replace a local On hold / Dropped / Rewatching is the caller's call ([`rules::keeps_local_status`]).
//!
//! Units: `remote_id` = Trakt id; TV progress is a season code ([`tv_code`]) with total = the final code once the
//! show ended (else 0); a movie is 1 of 1 once watched. Scores are Trakt's 1–10 ratings, 0 for none.

use std::collections::{HashMap, HashSet};

use serde_json::{json, Value};

use crate::{
    http::{check, send_checked, HttpRequest},
    model::*,
    oauth::{Clients, Redirect},
    rules::{self, tv_code},
    Ctx, ListItem, Result,
};

pub const API: &str = "https://api.trakt.tv";
pub const AUTH: &str = "https://auth.trakt.tv";
const NAME: &str = "Trakt";

fn supported(kind: Kind) -> Result<()> {
    match kind {
        Kind::Tv | Kind::Movie => Ok(()),
        _ => Err(TrackError::Api("Trakt only tracks movies and shows.".into())),
    }
}

fn plural(kind: Kind) -> &'static str {
    if kind == Kind::Movie {
        "movies"
    } else {
        "shows"
    }
}

fn singular(kind: Kind) -> &'static str {
    if kind == Kind::Movie {
        "movie"
    } else {
        "show"
    }
}

pub fn web_url(kind: Kind, slug: &str) -> String {
    format!("https://trakt.tv/{}/{slug}", plural(kind))
}

/// Cinemeta's poster for an IMDb id (iOS `TVRecommendation.poster(forIMDb:)`).
pub fn poster(imdb: &str) -> String {
    format!("https://images.metahub.space/poster/medium/{imdb}/img")
}

/// A request with the API headers and, when given, the bearer token.
fn request(ctx: &Ctx<'_>, method: &str, url: String, token: Option<&str>) -> Result<HttpRequest> {
    let id = ctx.clients.id(TrackerId::Trakt)?;
    let mut req = HttpRequest::new(method, url)
        .header("trakt-api-version", "2")
        .header("trakt-api-key", id)
        .header("Accept", "application/json");
    if let Some(t) = token.filter(|t| !t.is_empty()) {
        req = req.bearer(t);
    }
    Ok(req)
}

async fn get(ctx: &Ctx<'_>, token: Option<&str>, path: &str) -> Result<Value> {
    let req = request(ctx, "GET", format!("{API}{path}"), token)?;
    Ok(send_checked(ctx.http, NAME, req).await?.json())
}

async fn post(ctx: &Ctx<'_>, token: &str, path: &str, body: &Value) -> Result<Value> {
    let req = request(ctx, "POST", format!("{API}{path}"), Some(token))?.json(body);
    Ok(send_checked(ctx.http, NAME, req).await?.json())
}

/// A best-effort write: only a refused login (or rate limit) is an error. Trakt answers a full free watchlist with
/// HTTP 420; Plan to watch then stays local.
async fn post_lenient(ctx: &Ctx<'_>, token: &str, path: &str, body: &Value) -> Result<()> {
    let req = request(ctx, "POST", format!("{API}{path}"), Some(token))?.json(body);
    match ctx.http.send(req).await.and_then(|r| check(NAME, r)) {
        Err(e @ (TrackError::Unauthorized | TrackError::RateLimited(_))) => Err(e),
        _ => Ok(()),
    }
}

// MARK: Login

/// The authorize page for a PKCE login back to `redirect` (`clients.redirect(Trakt)`: the app's URL scheme or the
/// loopback; or the out-of-band page).
pub fn authorize_url(clients: &Clients, challenge: &str, state: &str, redirect: &str) -> Result<String> {
    let id = clients.id(TrackerId::Trakt)?;
    let query = url::form_urlencoded::Serializer::new(String::new())
        .append_pair("response_type", "code")
        .append_pair("client_id", id)
        .append_pair("redirect_uri", redirect)
        .append_pair("state", state)
        .append_pair("code_challenge", challenge)
        .append_pair("code_challenge_method", "S256")
        .finish();
    Ok(format!("{AUTH}/oauth/authorize?{query}"))
}

/// Finishes the login: checks the state (a pasted bare code has none), exchanges the code with the verifier and the
/// redirect the login used, then reads the user's name and slug from `/users/settings`. The redirect is kept in the
/// session (`extra.redirect`): Trakt wants the same one on every refresh.
pub async fn complete(
    ctx: &Ctx<'_>,
    redirect: &Redirect,
    verifier: &str,
    state: &str,
    redirect_uri: &str,
) -> Result<Session> {
    if let Some(e) = &redirect.error {
        return Err(TrackError::Api(format!("Trakt: {e}")));
    }
    if redirect.state.as_deref().is_some_and(|s| s != state) {
        return Err(TrackError::Api(
            "The Trakt login didn't match this window. Try again.".into(),
        ));
    }
    let code = redirect
        .code
        .as_deref()
        .map(str::trim)
        .filter(|c| !c.is_empty())
        .ok_or_else(|| TrackError::Api("Trakt didn't return a login code.".into()))?;
    let body = json!({
        "code": code,
        "client_id": ctx.clients.id(TrackerId::Trakt)?,
        "redirect_uri": redirect_uri,
        "grant_type": "authorization_code",
        "code_verifier": verifier,
    });
    let mut session = token_call(ctx, &body, false).await?;
    session
        .extra
        .insert("redirect".into(), Value::String(redirect_uri.into()));
    let settings = get(ctx, Some(&session.access_token), "/users/settings").await?;
    let user = &settings["user"];
    session.username = user["username"]
        .as_str()
        .or_else(|| user["name"].as_str())
        .unwrap_or_default()
        .to_string();
    session.user_id = user["ids"]["slug"].as_str().unwrap_or(&session.username).to_string();
    Ok(session)
}

/// A new session from the single-use refresh token; a refused one is `LoginExpired`.
pub async fn refresh_session(ctx: &Ctx<'_>, session: &Session) -> Result<Session> {
    if session.refresh_token.is_empty() {
        return Err(TrackError::LoginExpired(NAME.into()));
    }
    let body = json!({
        "refresh_token": session.refresh_token,
        "client_id": ctx.clients.id(TrackerId::Trakt)?,
        "redirect_uri": session.extra.get("redirect").and_then(Value::as_str)
            .map(str::to_string)
            .unwrap_or_else(|| ctx.clients.redirect(TrackerId::Trakt)),
        "grant_type": "refresh_token",
    });
    let fresh = token_call(ctx, &body, true).await?;
    Ok(Session {
        user_id: session.user_id.clone(),
        username: session.username.clone(),
        extra: session.extra.clone(),
        ..fresh
    })
}

async fn token_call(ctx: &Ctx<'_>, body: &Value, refreshing: bool) -> Result<Session> {
    let req = request(ctx, "POST", format!("{AUTH}/oauth/token"), None)?.json(body);
    let resp = ctx.http.send(req).await?;
    match resp.status {
        200..=299 => {}
        429 => return Err(TrackError::RateLimited(NAME.into())),
        500..=599 => return Err(TrackError::Network(format!("Trakt: HTTP {}", resp.status))),
        _ if refreshing => return Err(TrackError::LoginExpired(NAME.into())),
        s => {
            return Err(TrackError::Api(format!(
                "Trakt refused the login code (HTTP {s}). Try again."
            )))
        }
    }
    let v = resp.json();
    let access = v["access_token"]
        .as_str()
        .ok_or_else(|| TrackError::Api("Trakt didn't return a login token.".into()))?;
    let created = v["created_at"].as_i64().map(|s| s * 1000).unwrap_or_else(now_ms);
    Ok(Session {
        access_token: access.into(),
        refresh_token: v["refresh_token"].as_str().unwrap_or_default().into(),
        expires_at: created + v["expires_in"].as_i64().unwrap_or(86_400) * 1000,
        ..Default::default()
    })
}

// MARK: Parsing

/// A show or movie object → card, None without a Trakt id. The cover is Cinemeta's poster by IMDb id.
pub fn hit(kind: Kind, body: &Value) -> Option<SearchHit> {
    let ids = &body["ids"];
    let trakt = ids["trakt"].as_i64()?;
    let mut out = vec![("trakt".to_string(), trakt.to_string())];
    let imdb = ids["imdb"].as_str().filter(|s| !s.is_empty());
    if let Some(imdb) = imdb {
        out.push(("imdb".into(), imdb.into()));
    }
    for key in ["tmdb", "tvdb"] {
        if let Some(n) = ids[key].as_i64() {
            out.push((key.into(), n.to_string()));
        }
    }
    let slug = ids["slug"].as_str().filter(|s| !s.is_empty());
    if let Some(slug) = slug {
        out.push(("slug".into(), slug.into()));
    }
    Some(SearchHit {
        tracker_id: TrackerId::Trakt.id(),
        remote_id: trakt,
        title: body["title"].as_str().unwrap_or_default().into(),
        cover_url: imdb.map(poster),
        summary: body["overview"].as_str().filter(|s| !s.is_empty()).map(str::to_string),
        format: Some(if kind == Kind::Movie { "Movie" } else { "TV" }.into()),
        year: body["year"].as_i64(),
        total: if kind == Kind::Movie {
            1
        } else {
            body["aired_episodes"].as_i64().unwrap_or(0)
        },
        status: body["status"].as_str().map(status_label),
        url: web_url(kind, &slug.map(str::to_string).unwrap_or_else(|| trakt.to_string())),
        ids: out,
        english_title: None,
    })
}

fn status_label(s: &str) -> String {
    match s {
        "ended" => "Finished".into(),
        "canceled" => "Cancelled".into(),
        "returning series" => "Releasing".into(),
        "in production" | "planned" | "upcoming" | "pilot" | "post production" | "rumored" => "Not yet released".into(),
        "released" => "Released".into(),
        other => {
            let mut c = other.chars();
            c.next()
                .map(|f| f.to_uppercase().collect::<String>() + c.as_str())
                .unwrap_or_default()
        }
    }
}

/// Rows that are bare items (popular, related, recommendations) or wrap one (`{watchers, show}`, search,
/// watchlist).
fn hits(kind: Kind, rows: &Value) -> Vec<SearchHit> {
    rows.as_array()
        .into_iter()
        .flatten()
        .filter_map(|row| {
            let body = &row[singular(kind)];
            hit(kind, if body.is_object() { body } else { row })
        })
        .collect()
}

/// `/shows/{id}/progress/watched`: aired and watched episodes as season codes (specials left out).
#[derive(Debug, Default)]
struct Progress {
    aired: Vec<i64>,
    watched: Vec<i64>,
    last_watched_at: i64,
}

fn parse_progress(v: &Value) -> Progress {
    let mut p = Progress {
        last_watched_at: v["last_watched_at"].as_str().map(ms_from_iso_datetime).unwrap_or(0),
        ..Default::default()
    };
    for season in v["seasons"].as_array().into_iter().flatten() {
        let Some(number) = season["number"].as_i64().filter(|n| *n >= 1) else {
            continue;
        };
        for ep in season["episodes"].as_array().into_iter().flatten() {
            let Some(e) = ep["number"].as_i64() else { continue };
            let code = tv_code::encode(number, e);
            p.aired.push(code);
            if ep["completed"].as_bool() == Some(true) {
                p.watched.push(code);
            }
        }
    }
    p.aired.sort_unstable();
    p
}

/// A movie's plays as (history id, watched at), newest first.
fn parse_plays(v: &Value) -> Vec<(i64, i64)> {
    let mut plays: Vec<(i64, i64)> = v
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|r| {
            Some((
                r["id"].as_i64()?,
                r["watched_at"].as_str().map(ms_from_iso_datetime).unwrap_or(0),
            ))
        })
        .collect();
    plays.sort_by_key(|p| std::cmp::Reverse(p.1));
    plays
}

/// `2024-05-01T10:20:30.000Z` for a ms timestamp.
pub(crate) fn iso_time(ms: i64) -> String {
    let day = iso_date(ms).unwrap_or_else(|| "1970-01-01".into());
    let rest = ms.rem_euclid(86_400_000);
    let (h, m, s, frac) = (rest / 3_600_000, rest / 60_000 % 60, rest / 1000 % 60, rest % 1000);
    format!("{day}T{h:02}:{m:02}:{s:02}.{frac:03}Z")
}

/// `{shows: [{ids, seasons: [{number, episodes: [{number, watched_at?}]}]}]}` or `{movies: [{ids, watched_at?}]}`.
fn items_body(kind: Kind, id: i64, codes: &[i64], watched_at: Option<i64>) -> Value {
    let mut entry = json!({ "ids": { "trakt": id } });
    let at = watched_at.map(iso_time);
    if kind == Kind::Movie {
        if let Some(at) = &at {
            entry["watched_at"] = json!(at);
        }
    } else if !codes.is_empty() {
        let seasons: Vec<Value> = rules::by_season(codes)
            .into_iter()
            .map(|(season, eps)| {
                let eps: Vec<Value> = eps
                    .into_iter()
                    .map(|n| match &at {
                        Some(at) => json!({ "number": n, "watched_at": at }),
                        None => json!({ "number": n }),
                    })
                    .collect();
                json!({ "number": season, "episodes": eps })
            })
            .collect();
        entry["seasons"] = json!(seasons);
    }
    json!({ plural(kind): [entry] })
}

/// A stored 0–10 score as a 1–10 rating, None for none (iOS `TVTracking.personalScore`).
fn personal_score(score: f64) -> Option<i64> {
    (score > 0.0).then(|| (score.round() as i64).clamp(1, 10))
}

// MARK: Reading the user's state

/// The watchlist's Trakt ids; empty when it can't be read (only a lost login fails).
async fn watchlist(ctx: &Ctx<'_>, token: &str, kind: Kind) -> Result<HashSet<i64>> {
    match get(ctx, Some(token), &format!("/sync/watchlist/{}", plural(kind))).await {
        Ok(v) => Ok(hits(kind, &v).into_iter().map(|h| h.remote_id).collect()),
        Err(TrackError::Unauthorized) => Err(TrackError::Unauthorized),
        Err(_) => Ok(HashSet::new()),
    }
}

/// Trakt id → rating; None when the ratings can't be read, so the local score is kept.
async fn ratings(ctx: &Ctx<'_>, token: &str, kind: Kind) -> Result<Option<HashMap<i64, i64>>> {
    match get(ctx, Some(token), &format!("/sync/ratings/{}", plural(kind))).await {
        Ok(v) => Ok(Some(
            v.as_array()
                .into_iter()
                .flatten()
                .filter_map(|r| Some((r[singular(kind)]["ids"]["trakt"].as_i64()?, r["rating"].as_i64()?)))
                .collect(),
        )),
        Err(TrackError::Unauthorized) => Err(TrackError::Unauthorized),
        Err(_) => Ok(None),
    }
}

async fn show_progress(ctx: &Ctx<'_>, token: &str, id: i64) -> Result<Progress> {
    let path = format!("/shows/{id}/progress/watched?hidden=false&specials=false&count_specials=false&extended=full");
    Ok(parse_progress(&get(ctx, Some(token), &path).await?))
}

async fn movie_plays(ctx: &Ctx<'_>, token: &str, id: i64) -> Result<Vec<(i64, i64)>> {
    Ok(parse_plays(
        &get(ctx, Some(token), &format!("/sync/history/movies/{id}?limit=10")).await?,
    ))
}

/// Whether the show finished airing ("ended" or "canceled"); false when unknown.
async fn ended(ctx: &Ctx<'_>, token: &str, id: i64) -> bool {
    get(ctx, Some(token), &format!("/shows/{id}?extended=full"))
        .await
        .ok()
        .and_then(|v| v["status"].as_str().map(str::to_lowercase))
        .is_some_and(|s| s == "ended" || s == "canceled")
}

// MARK: Shared surface

pub async fn search(ctx: &Ctx<'_>, session: Option<&Session>, kind: Kind, query: &str) -> Result<Vec<SearchHit>> {
    supported(kind)?;
    let q: String = url::form_urlencoded::byte_serialize(query.as_bytes()).collect();
    let path = format!("/search/{}?query={q}&limit=20&extended=full", singular(kind));
    let v = get(ctx, session.map(|s| s.access_token.as_str()), &path).await?;
    Ok(hits(kind, &v))
}

/// The user's state on Trakt, or None when the title isn't tracked there (no plays, not on the watchlist). Fields
/// Trakt doesn't keep (dates, and the score when ratings can't be read) come from `entry`.
pub async fn pull(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<Option<TrackEntry>> {
    supported(kind)?;
    let token = session.access_token.as_str();
    let id = entry.remote_id;
    let on_watchlist = watchlist(ctx, token, kind).await?.contains(&id);
    let rating = ratings(ctx, token, kind).await?;
    let (status, progress, total, updated) = if kind == Kind::Movie {
        let plays = movie_plays(ctx, token, id).await?;
        let status = rules::trakt_status(kind, plays.len() as i64, 1, true, on_watchlist);
        (
            status,
            i64::from(!plays.is_empty()),
            1,
            plays.first().map(|p| p.1).unwrap_or(0),
        )
    } else {
        let p = show_progress(ctx, token, id).await?;
        let ended = ended(ctx, token, id).await;
        let status = rules::trakt_status(kind, p.watched.len() as i64, p.aired.len() as i64, ended, on_watchlist);
        let total = if ended { p.aired.last().copied().unwrap_or(0) } else { 0 };
        (
            status,
            p.watched.iter().copied().max().unwrap_or(0),
            total,
            p.last_watched_at,
        )
    };
    let Some(status) = status else {
        return Ok(None);
    };
    Ok(Some(TrackEntry {
        tracker_id: TrackerId::Trakt.id(),
        remote_id: id,
        library_id: None,
        progress: progress as f64,
        total,
        status: status.stored(),
        score: rating
            .map(|r| r.get(&id).copied().unwrap_or(0) as f64)
            .unwrap_or(entry.score),
        remote_url: if entry.remote_url.is_empty() {
            web_url(kind, &id.to_string())
        } else {
            entry.remote_url.clone()
        },
        remote_updated_at: updated,
        ..entry.clone()
    }))
}

/// The user's entry for the hit, or the title added to the watchlist as Plan to watch (best effort: a full free
/// watchlist keeps it local).
pub async fn bind(ctx: &Ctx<'_>, session: &Session, kind: Kind, hit: &SearchHit) -> Result<TrackEntry> {
    supported(kind)?;
    let probe = TrackEntry {
        tracker_id: TrackerId::Trakt.id(),
        remote_id: hit.remote_id,
        title: hit.title.clone(),
        total: if kind == Kind::Movie { 1 } else { 0 },
        remote_url: hit.url.clone(),
        ..Default::default()
    };
    if let Some(found) = pull(ctx, session, kind, &probe).await? {
        return Ok(found);
    }
    post_lenient(
        ctx,
        &session.access_token,
        "/sync/watchlist",
        &items_body(kind, hit.remote_id, &[], None),
    )
    .await?;
    Ok(TrackEntry {
        status: WatchStatus::PlanToWatch.stored(),
        remote_updated_at: now_ms(),
        ..probe
    })
}

/// Sends the rating, the watchlist (Plan to watch with nothing watched), then the history: for TV the episodes
/// between `previous` and `entry` (forward adds every aired, unwatched episode up to the target; backward removes
/// what the Undo takes back; a Rewatching entry never removes), for a movie a play when it became watched or the
/// newest play when it was unmarked.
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

    let wanted = personal_score(entry.score);
    let current = ratings(ctx, token, kind).await?.and_then(|r| r.get(&id).copied());
    if current != wanted {
        if let Some(rating) = wanted {
            let body = json!({ plural(kind): [{ "rating": rating, "ids": { "trakt": id } }] });
            post(ctx, token, "/sync/ratings", &body).await?;
        } else {
            post(ctx, token, "/sync/ratings/remove", &items_body(kind, id, &[], None)).await?;
        }
    }

    let plan = WatchStatus::from_stored(entry.status) == WatchStatus::PlanToWatch && entry.progress < 1.0;
    if watchlist(ctx, token, kind).await?.contains(&id) != plan {
        let path = if plan {
            "/sync/watchlist"
        } else {
            "/sync/watchlist/remove"
        };
        post_lenient(ctx, token, path, &items_body(kind, id, &[], None)).await?;
    }

    let now = now_ms();
    if kind == Kind::Movie {
        let watched = entry.progress >= 1.0;
        let was = previous.map(|p| p.progress >= 1.0);
        if watched && was != Some(true) {
            if movie_plays(ctx, token, id).await?.is_empty() {
                post(ctx, token, "/sync/history", &items_body(kind, id, &[], Some(now))).await?;
            }
        } else if !watched && was == Some(true) {
            if let Some((play, _)) = movie_plays(ctx, token, id).await?.first() {
                post(ctx, token, "/sync/history/remove", &json!({ "ids": [play] })).await?;
            }
        }
    } else {
        let p = show_progress(ctx, token, id).await?;
        let rewatching = WatchStatus::from_stored(entry.status) == WatchStatus::Rewatching;
        let before = previous.filter(|_| !rewatching).map(|p| p.progress as i64);
        let (add, remove) = rules::history_diff(&p.aired, &p.watched, before, entry.progress as i64);
        if !add.is_empty() {
            post(ctx, token, "/sync/history", &items_body(kind, id, &add, Some(now))).await?;
        }
        if !remove.is_empty() {
            post(ctx, token, "/sync/history/remove", &items_body(kind, id, &remove, None)).await?;
        }
    }
    Ok(TrackEntry {
        remote_updated_at: now,
        ..entry.clone()
    })
}

/// Removes every play of the title, then (best effort) its watchlist entry and rating (iOS `TraktClient.remove`).
pub async fn remove(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<()> {
    supported(kind)?;
    let token = session.access_token.as_str();
    let body = items_body(kind, entry.remote_id, &[], None);
    post(ctx, token, "/sync/history/remove", &body).await?;
    post_lenient(ctx, token, "/sync/watchlist/remove", &body).await?;
    post_lenient(ctx, token, "/sync/ratings/remove", &body).await?;
    Ok(())
}

/// Watched shows (or movies) with their derived status, then the watchlist titles not watched yet as Plan to watch.
pub async fn list(ctx: &Ctx<'_>, session: &Session, kind: Kind) -> Result<Vec<ListItem>> {
    supported(kind)?;
    let token = session.access_token.as_str();
    let scores = ratings(ctx, token, kind).await?.unwrap_or_default();
    let item = |media: SearchHit, status: WatchStatus, progress: i64, total: i64, updated: i64| ListItem {
        kind,
        entry: TrackEntry {
            tracker_id: TrackerId::Trakt.id(),
            remote_id: media.remote_id,
            title: media.title.clone(),
            progress: progress as f64,
            total,
            status: status.stored(),
            score: scores.get(&media.remote_id).copied().unwrap_or(0) as f64,
            remote_url: media.url.clone(),
            remote_updated_at: updated,
            ..Default::default()
        },
        media,
        alt_titles: vec![],
    };
    let mut out = vec![];
    let watched = get(
        ctx,
        Some(token),
        &format!("/sync/watched/{}?extended=full", plural(kind)),
    )
    .await?;
    for row in watched.as_array().into_iter().flatten() {
        let Some(media) = hit(kind, &row[singular(kind)]) else {
            continue;
        };
        let updated = row["last_watched_at"].as_str().map(ms_from_iso_datetime).unwrap_or(0);
        if kind == Kind::Movie {
            out.push(item(media, WatchStatus::Completed, 1, 1, updated));
            continue;
        }
        let codes: Vec<i64> = row["seasons"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|s| s["number"].as_i64().unwrap_or(0) >= 1)
            .flat_map(|s| {
                let season = s["number"].as_i64().unwrap_or(1);
                s["episodes"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(move |e| e["number"].as_i64().map(|n| tv_code::encode(season, n)))
            })
            .collect();
        let ended = row["show"]["status"]
            .as_str()
            .is_some_and(|s| s == "ended" || s == "canceled");
        let aired = row["show"]["aired_episodes"].as_i64().unwrap_or(i64::MAX);
        let status =
            rules::trakt_status(kind, codes.len().max(1) as i64, aired, ended, false).unwrap_or(WatchStatus::Watching);
        let last = codes.iter().copied().max().unwrap_or(0);
        let total = if status == WatchStatus::Completed { last } else { 0 };
        out.push(item(media, status, last, total, updated));
    }
    let seen: HashSet<i64> = out.iter().map(|i| i.entry.remote_id).collect();
    let planned = get(
        ctx,
        Some(token),
        &format!("/sync/watchlist/{}?extended=full", plural(kind)),
    )
    .await?;
    for row in planned.as_array().into_iter().flatten() {
        if let Some(media) = hit(kind, &row[singular(kind)]).filter(|m| !seen.contains(&m.remote_id)) {
            let listed = row["listed_at"].as_str().map(ms_from_iso_datetime).unwrap_or(0);
            let total = if kind == Kind::Movie { 1 } else { 0 };
            out.push(item(media, WatchStatus::PlanToWatch, 0, total, listed));
        }
    }
    Ok(out)
}

// MARK: Discovery

/// A Discover row: `list` is "trending", "popular", "anticipated" or "recommendations" (the user's, needs a session;
/// collected and watchlisted titles left out).
pub async fn discover(ctx: &Ctx<'_>, session: Option<&Session>, kind: Kind, list: &str) -> Result<Vec<SearchHit>> {
    supported(kind)?;
    let token = session.map(|s| s.access_token.as_str()).filter(|t| !t.is_empty());
    let path = match list {
        "trending" | "popular" | "anticipated" => format!("/{}/{list}?limit=20&extended=full", plural(kind)),
        "recommendations" => {
            if token.is_none() {
                return Err(TrackError::NotLoggedIn);
            }
            format!(
                "/recommendations/{}?limit=20&ignore_collected=true&ignore_watchlisted=true&extended=full",
                plural(kind)
            )
        }
        other => return Err(TrackError::Api(format!("Trakt has no \"{other}\" list."))),
    };
    Ok(hits(kind, &get(ctx, token, &path).await?))
}

/// Titles related to a show or movie (by Trakt id or slug). No login needed.
pub async fn related(ctx: &Ctx<'_>, kind: Kind, trakt_id_or_slug: &str) -> Result<Vec<SearchHit>> {
    supported(kind)?;
    let id: String = url::form_urlencoded::byte_serialize(trakt_id_or_slug.as_bytes()).collect();
    let path = format!("/{}/{id}/related?limit=20&extended=full", plural(kind));
    Ok(hits(kind, &get(ctx, None, &path).await?))
}

/// The Trakt title for an IMDb id (auto-matching), None when Trakt doesn't know it.
pub async fn lookup_imdb(ctx: &Ctx<'_>, kind: Kind, imdb: &str) -> Result<Option<SearchHit>> {
    supported(kind)?;
    let id: String = url::form_urlencoded::byte_serialize(imdb.trim().as_bytes()).collect();
    let path = format!("/search/imdb/{id}?type={}&extended=full", singular(kind));
    let v = get(ctx, None, &path).await?;
    Ok(v.as_array()
        .into_iter()
        .flatten()
        .filter(|r| r["type"].as_str().is_none_or(|t| t == singular(kind)))
        .find_map(|r| hit(kind, &r[singular(kind)])))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{http::MockHttp, oauth::parse_redirect};

    fn session() -> Session {
        Session {
            access_token: "tok".into(),
            ..Default::default()
        }
    }

    fn body(http: &MockHttp, method: &str, url_suffix: &str) -> Option<Value> {
        http.sent()
            .into_iter()
            .rev()
            .find(|r| r.method == method && r.url.ends_with(url_suffix))
            .map(|r| serde_json::from_str(&r.body_text()).unwrap())
    }

    #[tokio::test]
    async fn pkce_login_exchanges_the_code_and_reads_the_user() {
        let clients = Clients::defaults();
        let redirect = clients.redirect(TrackerId::Trakt);
        let url = authorize_url(&clients, "chal", "st8", &redirect).unwrap();
        assert!(url.starts_with("https://auth.trakt.tv/oauth/authorize?response_type=code&client_id="));
        assert!(url.contains("code_challenge=chal&code_challenge_method=S256"));
        assert!(url.contains("state=st8"));
        assert!(url.contains("redirect_uri=tachiyomi%3A%2F%2Ftrakt-auth"));
        let oob = authorize_url(&clients, "chal", "st8", crate::oauth::TRAKT_OOB_REDIRECT).unwrap();
        assert!(oob.contains("redirect_uri=urn%3Aietf%3Awg%3Aoauth%3A2.0%3Aoob"));

        let http = MockHttp::new()
            .on(
                "POST",
                "auth.trakt.tv/oauth/token",
                200,
                r#"{"access_token":"at","refresh_token":"rt","expires_in":7776000,"created_at":1700000000}"#,
            )
            .on(
                "GET",
                "/users/settings",
                200,
                r#"{"user":{"username":"maki","ids":{"slug":"maki-slug"}}}"#,
            );
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let wrong = parse_redirect("tachiyomi://trakt-auth?code=c0de&state=other");
        assert!(matches!(
            complete(&ctx, &wrong, "ver", "st8", &redirect).await,
            Err(TrackError::Api(_))
        ));

        let s = complete(
            &ctx,
            &parse_redirect("tachiyomi://trakt-auth?code=c0de&state=st8"),
            "ver",
            "st8",
            &redirect,
        )
        .await
        .unwrap();
        assert_eq!(s.extra["redirect"], "tachiyomi://trakt-auth");
        assert_eq!((s.access_token.as_str(), s.refresh_token.as_str()), ("at", "rt"));
        assert_eq!(s.expires_at, 1_700_000_000_000 + 7_776_000_000);
        assert_eq!((s.username.as_str(), s.user_id.as_str()), ("maki", "maki-slug"));
        let b = body(&http, "POST", "/oauth/token").unwrap();
        assert_eq!(b["code"], "c0de");
        assert_eq!(b["code_verifier"], "ver");
        assert_eq!(b["grant_type"], "authorization_code");
        assert_eq!(b["redirect_uri"], "tachiyomi://trakt-auth");
        let settings = http.last("/users/settings").unwrap();
        assert_eq!(settings.header_value("authorization"), Some("Bearer at"));
        assert_eq!(settings.header_value("trakt-api-version"), Some("2"));

        // A pasted bare code carries no state.
        let oob = crate::oauth::TRAKT_OOB_REDIRECT;
        let s = complete(&ctx, &parse_redirect("c0de"), "ver", "st8", oob)
            .await
            .unwrap();
        assert_eq!(body(&http, "POST", "/oauth/token").unwrap()["redirect_uri"], oob);
        // Refreshing uses the redirect the login used.
        refresh_session(
            &ctx,
            &Session {
                refresh_token: "rt".into(),
                ..s
            },
        )
        .await
        .unwrap();
        assert_eq!(body(&http, "POST", "/oauth/token").unwrap()["redirect_uri"], oob);
    }

    #[tokio::test]
    async fn search_parses_ids_and_poster() {
        let http = MockHttp::new().on("GET", "/search/show?query=the+bear", 200, r#"[{"type":"show","score":9,"show":{"title":"The Bear","year":2022,"status":"returning series","overview":"Chef.","ids":{"trakt":190000,"slug":"the-bear","imdb":"tt14452776","tmdb":136315,"tvdb":null}}}]"#);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let hits = search(&ctx, None, Kind::Tv, "the bear").await.unwrap();
        let h = &hits[0];
        assert_eq!(
            (h.remote_id, h.title.as_str(), h.year),
            (190000, "The Bear", Some(2022))
        );
        assert_eq!(h.id_for("imdb"), Some("tt14452776"));
        assert_eq!(h.id_for("tmdb"), Some("136315"));
        assert_eq!(h.id_for("trakt"), Some("190000"));
        assert_eq!(h.id_for("slug"), Some("the-bear"));
        assert_eq!(h.id_for("tvdb"), None);
        assert_eq!(h.url, "https://trakt.tv/shows/the-bear");
        assert_eq!(h.status.as_deref(), Some("Releasing"));
        assert_eq!(
            h.cover_url.as_deref(),
            Some("https://images.metahub.space/poster/medium/tt14452776/img")
        );
        assert!(matches!(
            search(&ctx, None, Kind::Anime, "x").await,
            Err(TrackError::Api(_))
        ));
    }

    const PROGRESS: &str = r#"{"last_watched_at":"2024-05-01T10:20:30.000Z","seasons":[
        {"number":0,"episodes":[{"number":1,"completed":true}]},
        {"number":1,"episodes":[{"number":1,"completed":true},{"number":2,"completed":true},{"number":3,"completed":true},{"number":4,"completed":false}]}]}"#;

    fn show_mock(status: &str) -> MockHttp {
        MockHttp::new()
            .on("GET", "/sync/watchlist/shows", 200, r#"[{"show":{"ids":{"trakt":1}}}]"#)
            .on(
                "GET",
                "/sync/ratings/shows",
                200,
                r#"[{"rating":8,"show":{"ids":{"trakt":1}}}]"#,
            )
            .on("GET", "/shows/1/progress/watched", 200, PROGRESS)
            .on("GET", "/shows/1?extended", 200, &format!(r#"{{"status":"{status}"}}"#))
    }

    #[tokio::test]
    async fn pull_derives_the_status() {
        let clients = Clients::defaults();
        let probe = TrackEntry {
            remote_id: 1,
            title: "Show".into(),
            start_date: 5,
            ..Default::default()
        };
        let http = show_mock("returning series");
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let e = pull(&ctx, &session(), Kind::Tv, &probe).await.unwrap().unwrap();
        assert_eq!((e.status, e.progress, e.total, e.score), (1, 1003.0, 0, 8.0));
        assert_eq!((e.title.as_str(), e.start_date), ("Show", 5));
        assert_eq!(e.remote_updated_at, ms_from_iso_datetime("2024-05-01T10:20:30Z"));

        let done = PROGRESS.replace(r#"{"number":4,"completed":false}"#, r#"{"number":4,"completed":true}"#);
        let http = MockHttp::new()
            .on("GET", "/shows/1/progress/watched", 200, &done)
            .on("GET", "/sync/watchlist/shows", 200, "[]")
            .on("GET", "/sync/ratings/shows", 500, "")
            .on("GET", "/shows/1?extended", 200, r#"{"status":"ended"}"#);
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let e = pull(
            &ctx,
            &session(),
            Kind::Tv,
            &TrackEntry {
                score: 6.0,
                ..probe.clone()
            },
        )
        .await
        .unwrap()
        .unwrap();
        assert_eq!((e.status, e.progress, e.total), (2, 1004.0, 1004));
        assert_eq!(e.score, 6.0, "unreadable ratings keep the local score");

        let movie = MockHttp::new()
            .on(
                "GET",
                "/sync/watchlist/movies",
                200,
                r#"[{"movie":{"ids":{"trakt":9}}}]"#,
            )
            .on("GET", "/sync/ratings/movies", 200, "[]")
            .on("GET", "/sync/history/movies/9", 200, "[]");
        let ctx = Ctx {
            http: &movie,
            clients: &clients,
        };
        let probe = TrackEntry {
            remote_id: 9,
            ..Default::default()
        };
        let e = pull(&ctx, &session(), Kind::Movie, &probe).await.unwrap().unwrap();
        assert_eq!((e.status, e.progress, e.total), (5, 0.0, 1));
    }

    #[tokio::test]
    async fn undo_removes_only_what_it_takes_back() {
        let http = MockHttp::new()
            .on("GET", "/sync/ratings/shows", 200, "[]")
            .on("GET", "/sync/watchlist/shows", 200, "[]")
            .on("GET", "/shows/1/progress/watched", 200, PROGRESS)
            .on("POST", "/sync/history/remove", 200, "{}");
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let previous = TrackEntry {
            remote_id: 1,
            progress: 1003.0,
            status: 1,
            ..Default::default()
        };
        let entry = TrackEntry {
            progress: 1001.0,
            ..previous.clone()
        };
        let out = push(&ctx, &session(), Kind::Tv, &entry, Some(&previous)).await.unwrap();
        assert!(out.remote_updated_at > 0);
        let b = body(&http, "POST", "/sync/history/remove").unwrap();
        assert_eq!(
            b,
            json!({ "shows": [{ "ids": { "trakt": 1 }, "seasons": [{ "number": 1, "episodes": [{ "number": 2 }, { "number": 3 }] }] }] })
        );
        assert!(body(&http, "POST", "/sync/history").is_none(), "nothing added");
        assert!(body(&http, "POST", "/sync/ratings").is_none());
        assert!(body(&http, "POST", "/sync/watchlist").is_none());

        // Forward to S1E4 adds E4 with a watch time, and rates.
        let http = MockHttp::new()
            .on("GET", "/sync/ratings/shows", 200, "[]")
            .on("GET", "/sync/watchlist/shows", 200, "[]")
            .on("GET", "/shows/1/progress/watched", 200, PROGRESS)
            .on("POST", "/sync/", 201, "{}");
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let entry = TrackEntry {
            progress: 1004.0,
            score: 7.6,
            ..previous.clone()
        };
        push(&ctx, &session(), Kind::Tv, &entry, Some(&previous)).await.unwrap();
        let b = body(&http, "POST", "/sync/history").unwrap();
        assert_eq!(b["shows"][0]["seasons"][0]["episodes"][0]["number"], 4);
        assert!(b["shows"][0]["seasons"][0]["episodes"][0]["watched_at"].is_string());
        assert_eq!(body(&http, "POST", "/sync/ratings").unwrap()["shows"][0]["rating"], 8);
    }

    #[tokio::test]
    async fn watched_movie_adds_a_play() {
        let http = MockHttp::new()
            .on("GET", "/sync/ratings/movies", 200, "[]")
            .on(
                "GET",
                "/sync/watchlist/movies",
                200,
                r#"[{"movie":{"ids":{"trakt":9}}}]"#,
            )
            .on("GET", "/sync/history/movies/9", 200, "[]")
            .on("POST", "/sync/", 201, "{}");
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
            ..Default::default()
        };
        push(&ctx, &session(), Kind::Movie, &entry, None).await.unwrap();
        let b = body(&http, "POST", "/sync/history").unwrap();
        assert_eq!(b["movies"][0]["ids"]["trakt"], 9);
        assert!(b["movies"][0]["watched_at"].as_str().unwrap().ends_with('Z'));
        assert_eq!(
            body(&http, "POST", "/sync/watchlist/remove").unwrap(),
            json!({ "movies": [{ "ids": { "trakt": 9 } }] }),
            "watched leaves the watchlist"
        );
    }

    #[tokio::test]
    async fn discover_unwraps_rows_and_maps_401() {
        let http = MockHttp::new()
            .on(
                "GET",
                "/shows/trending",
                200,
                r#"[{"watchers":5,"show":{"title":"A","ids":{"trakt":1,"imdb":"tt1"}}}]"#,
            )
            .on("GET", "/movies/popular", 200, r#"[{"title":"B","ids":{"trakt":2}}]"#)
            .on(
                "GET",
                "/search/imdb/tt3",
                200,
                r#"[{"type":"movie","movie":{"title":"C","ids":{"trakt":3,"imdb":"tt3"}}}]"#,
            )
            .on("GET", "/search/movie", 401, "");
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        assert_eq!(discover(&ctx, None, Kind::Tv, "trending").await.unwrap()[0].title, "A");
        assert_eq!(
            discover(&ctx, None, Kind::Movie, "popular").await.unwrap()[0].remote_id,
            2
        );
        assert_eq!(
            discover(&ctx, None, Kind::Tv, "recommendations").await,
            Err(TrackError::NotLoggedIn)
        );
        assert_eq!(
            lookup_imdb(&ctx, Kind::Movie, "tt3").await.unwrap().unwrap().remote_id,
            3
        );
        assert_eq!(
            search(&ctx, Some(&session()), Kind::Movie, "x").await,
            Err(TrackError::Unauthorized)
        );
    }

    #[test]
    fn iso_time_round_trips() {
        let ms = ms_from_iso_datetime("2024-05-01T10:20:30Z") + 45;
        assert_eq!(iso_time(ms), "2024-05-01T10:20:30.045Z");
    }
}
