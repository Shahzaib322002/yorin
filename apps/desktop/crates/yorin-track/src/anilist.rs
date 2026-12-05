//! AniList over GraphQL, with J2K's queries (iOS `AniList.swift`, `AniList+Anime.swift`). Login is the implicit
//! grant: the token arrives in the redirect's fragment, which the loopback page turns into a query.
//!
//! Units: `remote_id` = media id, `library_id` = list entry id; manga scores stay POINT_100 (J2K), anime scores are
//! stored 0–10 (iOS `MediaTrackRules.storedUnits`).

use serde_json::{json, Value};

use crate::{
    http::{error_detail, HttpRequest},
    model::*,
    oauth::{Clients, Redirect},
    Ctx, ListItem, Result,
};

pub const ENDPOINT: &str = "https://graphql.anilist.co/";
const NAME: &str = "AniList";

pub fn authorize_url(clients: &Clients) -> Result<String> {
    let id = clients.id(TrackerId::AniList)?;
    Ok(format!(
        "https://anilist.co/api/v2/oauth/authorize?client_id={id}&response_type=token"
    ))
}

const MEDIA: &str = "id idMal title { userPreferred romaji english } coverImage { large extraLarge color } \
bannerImage format status chapters episodes description(asHtml: false) startDate { year month day } \
siteUrl averageScore genres nextAiringEpisode { airingAt episode }";

fn media_type(kind: Kind) -> &'static str {
    if kind == Kind::Manga {
        "MANGA"
    } else {
        "ANIME"
    }
}

/// Runs a GraphQL document. Public queries go without a token.
pub async fn run(ctx: &Ctx<'_>, token: Option<&str>, query: &str, variables: Value) -> Result<Value> {
    let mut req = HttpRequest::new("POST", ENDPOINT)
        .header("Accept", "application/json")
        .json(&json!({ "query": query, "variables": variables }));
    if let Some(t) = token.filter(|t| !t.is_empty()) {
        req = req.bearer(t);
    }
    let resp = ctx.http.send(req).await?;
    let body = resp.json();
    let messages: Vec<String> = body
        .get("errors")
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .filter_map(|e| e.get("message").and_then(Value::as_str).map(str::to_string))
                .collect()
        })
        .unwrap_or_default();
    let invalid = messages
        .iter()
        .any(|m| m.to_lowercase().contains("invalid token") || m.eq_ignore_ascii_case("unauthorized"));
    if resp.status == 401 || invalid {
        return Err(TrackError::Unauthorized);
    }
    if resp.status == 429 {
        return Err(TrackError::RateLimited(NAME.into()));
    }
    if resp.status >= 500 {
        return Err(TrackError::Network(format!("AniList: HTTP {}", resp.status)));
    }
    if !resp.ok() || body.get("data").is_none_or(Value::is_null) {
        let msg = messages
            .first()
            .cloned()
            .or_else(|| error_detail(&body))
            .unwrap_or_else(|| format!("HTTP {}", resp.status));
        return Err(TrackError::Api(format!("AniList: {msg}")));
    }
    Ok(body["data"].clone())
}

/// Finishes the login: the token from the redirect (or pasted), then the viewer's id and score format.
pub async fn complete(ctx: &Ctx<'_>, redirect: &Redirect) -> Result<Session> {
    if let Some(e) = &redirect.error {
        return Err(TrackError::Api(format!("AniList: {e}")));
    }
    let token = redirect
        .access_token
        .clone()
        .ok_or_else(|| TrackError::Api("AniList didn't send a login token.".into()))?;
    let data = run(
        ctx,
        Some(&token),
        "query { Viewer { id name mediaListOptions { scoreFormat } } }",
        json!({}),
    )
    .await?;
    let viewer = &data["Viewer"];
    let mut extra = serde_json::Map::new();
    extra.insert("scoreFormat".into(), viewer["mediaListOptions"]["scoreFormat"].clone());
    Ok(Session {
        access_token: token,
        refresh_token: String::new(),
        expires_at: redirect.expires_in.map(|s| now_ms() + s * 1000).unwrap_or(0),
        user_id: viewer["id"].as_i64().unwrap_or(0).to_string(),
        username: viewer["name"].as_str().unwrap_or_default().to_string(),
        extra,
    })
}

/// The romaji, English and native titles and the synonyms (the list query's `names` alias).
fn alt_titles(m: &Value) -> Vec<String> {
    let n = &m["names"];
    let mut out: Vec<String> = ["romaji", "english", "native"]
        .iter()
        .filter_map(|k| n[*k].as_str())
        .map(str::to_string)
        .collect();
    out.extend(
        m["synonyms"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str())
            .map(str::to_string),
    );
    out.retain(|t| !t.trim().is_empty());
    out
}

/// A media object → card.
pub fn hit(m: &Value, kind: Kind) -> SearchHit {
    let title = m["title"]["userPreferred"]
        .as_str()
        .or_else(|| m["title"]["english"].as_str())
        .or_else(|| m["title"]["romaji"].as_str())
        .unwrap_or_default()
        .to_string();
    let english_title = SearchHit::english_subtitle(&title, m["title"]["english"].as_str());
    let id = m["id"].as_i64().unwrap_or(0);
    let mut ids = vec![("anilist".to_string(), id.to_string())];
    if let Some(mal) = m["idMal"].as_i64() {
        ids.push(("mal".into(), mal.to_string()));
    }
    let total = if kind == Kind::Manga {
        m["chapters"].as_i64()
    } else {
        m["episodes"].as_i64()
    };
    SearchHit {
        tracker_id: TrackerId::AniList.id(),
        remote_id: id,
        title,
        cover_url: m["coverImage"]["extraLarge"]
            .as_str()
            .or_else(|| m["coverImage"]["large"].as_str())
            .map(str::to_string),
        summary: m["description"].as_str().map(strip_html),
        format: m["format"].as_str().map(format_label),
        year: m["startDate"]["year"].as_i64(),
        total: total.unwrap_or(0),
        status: m["status"].as_str().map(status_label),
        url: m["siteUrl"]
            .as_str()
            .map(str::to_string)
            .unwrap_or_else(|| format!("https://anilist.co/{}/{id}", media_type(kind).to_lowercase())),
        ids,
        english_title,
    }
}

fn format_label(f: &str) -> String {
    match f {
        "TV" => "TV".into(),
        "TV_SHORT" => "TV Short".into(),
        "ONE_SHOT" => "One-shot".into(),
        "OVA" | "ONA" => f.into(),
        other => {
            let lower = other.replace('_', " ").to_lowercase();
            let mut c = lower.chars();
            c.next()
                .map(|f| f.to_uppercase().collect::<String>() + c.as_str())
                .unwrap_or_default()
        }
    }
}

fn status_label(s: &str) -> String {
    match s {
        "RELEASING" => "Releasing",
        "FINISHED" => "Finished",
        "NOT_YET_RELEASED" => "Not yet released",
        "CANCELLED" => "Cancelled",
        "HIATUS" => "Hiatus",
        _ => "",
    }
    .into()
}

pub fn strip_html(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut in_tag = false;
    for c in s.chars() {
        match c {
            '<' => in_tag = true,
            '>' => in_tag = false,
            _ if !in_tag => out.push(c),
            _ => {}
        }
    }
    out.replace("&quot;", "\"")
        .replace("&amp;", "&")
        .replace("&#039;", "'")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .trim()
        .to_string()
}

fn fuzzy(ms: i64) -> Value {
    match iso_date(ms) {
        Some(d) => {
            let p: Vec<i64> = d.split('-').map(|x| x.parse().unwrap_or(0)).collect();
            json!({ "year": p[0], "month": p[1], "day": p[2] })
        }
        None => json!({ "year": null, "month": null, "day": null }),
    }
}

fn from_fuzzy(v: &Value) -> i64 {
    match (v["year"].as_i64(), v["month"].as_i64(), v["day"].as_i64()) {
        (Some(y), m, d) => ms_from_iso(&format!("{y:04}-{:02}-{:02}", m.unwrap_or(1), d.unwrap_or(1))),
        _ => 0,
    }
}

fn status_value(kind: Kind, s: &str) -> i64 {
    // Manga statuses use the same 1–6 for AniList (J2K), so one mapping serves both.
    let _ = kind;
    WatchStatus::from_anilist(s).map(WatchStatus::stored).unwrap_or(1)
}

fn status_name(status: i64) -> &'static str {
    WatchStatus::from_stored(status).anilist()
}

fn score_from_raw(kind: Kind, raw: f64) -> f64 {
    if kind == Kind::Manga {
        raw
    } else {
        raw / 10.0
    }
}

fn score_to_raw(kind: Kind, stored: f64) -> i64 {
    if kind == Kind::Manga {
        stored.round() as i64
    } else {
        (stored * 10.0).round() as i64
    }
}

/// A list entry (with its `media`) → entry.
pub fn entry_from(list: &Value, kind: Kind) -> TrackEntry {
    let media = &list["media"];
    let h = hit(media, kind);
    TrackEntry {
        tracker_id: TrackerId::AniList.id(),
        remote_id: h.remote_id,
        library_id: list["id"].as_i64(),
        title: h.title,
        progress: list["progress"].as_f64().unwrap_or(0.0),
        total: h.total,
        status: status_value(kind, list["status"].as_str().unwrap_or("CURRENT")),
        score: score_from_raw(kind, list["scoreRaw"].as_f64().unwrap_or(0.0)),
        remote_url: h.url,
        start_date: from_fuzzy(&list["startedAt"]),
        finish_date: from_fuzzy(&list["completedAt"]),
        private: list["private"].as_bool().unwrap_or(false),
        remote_updated_at: list["updatedAt"].as_i64().map(|s| s * 1000).unwrap_or(0),
    }
}

const LIST_FIELDS: &str = "id status scoreRaw: score(format: POINT_100) progress private updatedAt \
startedAt { year month day } completedAt { year month day }";

pub async fn search(ctx: &Ctx<'_>, session: Option<&Session>, kind: Kind, query: &str) -> Result<Vec<SearchHit>> {
    let q = format!(
        "query Search($query: String, $type: MediaType) {{ Page (perPage: 50) {{ media(search: $query, type: $type, format_not_in: [NOVEL]) {{ {MEDIA} }} }} }}"
    );
    let data = run(
        ctx,
        session.map(|s| s.access_token.as_str()),
        &q,
        json!({ "query": query, "type": media_type(kind) }),
    )
    .await?;
    Ok(data["Page"]["media"]
        .as_array()
        .map(|a| a.iter().map(|m| hit(m, kind)).collect())
        .unwrap_or_default())
}

async fn find(ctx: &Ctx<'_>, session: &Session, kind: Kind, media_id: i64) -> Result<Option<TrackEntry>> {
    let q = format!(
        "query ($id: Int!, $media_id: Int!, $type: MediaType) {{ Page {{ mediaList(userId: $id, type: $type, mediaId: $media_id) {{ {LIST_FIELDS} media {{ {MEDIA} }} }} }} }}"
    );
    let user: i64 = session.user_id.parse().unwrap_or(0);
    let data = run(
        ctx,
        Some(&session.access_token),
        &q,
        json!({ "id": user, "media_id": media_id, "type": media_type(kind) }),
    )
    .await?;
    Ok(data["Page"]["mediaList"]
        .as_array()
        .and_then(|a| a.first())
        .map(|l| entry_from(l, kind)))
}

/// The user's entry for the hit, or a new Planning entry (J2K `bind`: an existing entry is kept as it is).
pub async fn bind(ctx: &Ctx<'_>, session: &Session, kind: Kind, hit: &SearchHit) -> Result<TrackEntry> {
    if let Some(existing) = find(ctx, session, kind, hit.remote_id).await? {
        return Ok(existing);
    }
    let q = "mutation Add($mediaId: Int, $progress: Int, $status: MediaListStatus) { SaveMediaListEntry (mediaId: $mediaId, progress: $progress, status: $status) { id status } }";
    let data = run(
        ctx,
        Some(&session.access_token),
        q,
        json!({ "mediaId": hit.remote_id, "progress": 0, "status": "PLANNING" }),
    )
    .await?;
    Ok(TrackEntry {
        tracker_id: TrackerId::AniList.id(),
        remote_id: hit.remote_id,
        library_id: data["SaveMediaListEntry"]["id"].as_i64(),
        title: hit.title.clone(),
        total: hit.total,
        status: WatchStatus::PlanToWatch.stored(),
        remote_url: hit.url.clone(),
        ..Default::default()
    })
}

pub async fn pull(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<Option<TrackEntry>> {
    find(ctx, session, kind, entry.remote_id).await
}

pub async fn push(
    ctx: &Ctx<'_>,
    session: &Session,
    kind: Kind,
    entry: &TrackEntry,
    _previous: Option<&TrackEntry>,
) -> Result<TrackEntry> {
    let mut entry = entry.clone();
    if entry.library_id.is_none() {
        // Bound elsewhere (a backup) without the list id: find it, or add the title.
        match find(ctx, session, kind, entry.remote_id).await? {
            Some(found) => entry.library_id = found.library_id,
            None => {
                let hit = SearchHit {
                    remote_id: entry.remote_id,
                    title: entry.title.clone(),
                    total: entry.total,
                    url: entry.remote_url.clone(),
                    ..Default::default()
                };
                entry.library_id = bind(ctx, session, kind, &hit).await?.library_id;
            }
        }
    }
    let q = "mutation Update($listId: Int, $progress: Int, $status: MediaListStatus, $score: Int, $private: Boolean, $startedAt: FuzzyDateInput, $completedAt: FuzzyDateInput) { SaveMediaListEntry (id: $listId, progress: $progress, status: $status, scoreRaw: $score, private: $private, startedAt: $startedAt, completedAt: $completedAt) { id status progress } }";
    run(
        ctx,
        Some(&session.access_token),
        q,
        json!({
            "listId": entry.library_id,
            "progress": entry.progress.floor() as i64,
            "status": status_name(entry.status),
            "score": score_to_raw(kind, entry.score),
            "private": entry.private,
            "startedAt": fuzzy(entry.start_date),
            "completedAt": fuzzy(entry.finish_date),
        }),
    )
    .await?;
    entry.remote_updated_at = now_ms();
    Ok(entry)
}

pub async fn remove(ctx: &Ctx<'_>, session: &Session, kind: Kind, entry: &TrackEntry) -> Result<()> {
    let list_id = match entry.library_id {
        Some(id) => Some(id),
        None => find(ctx, session, kind, entry.remote_id)
            .await?
            .and_then(|e| e.library_id),
    };
    let Some(list_id) = list_id else {
        return Ok(());
    };
    run(
        ctx,
        Some(&session.access_token),
        "mutation Delete($listId: Int) { DeleteMediaListEntry (id: $listId) { deleted } }",
        json!({ "listId": list_id }),
    )
    .await?;
    Ok(())
}

pub async fn list(ctx: &Ctx<'_>, session: &Session, kind: Kind) -> Result<Vec<ListItem>> {
    let q = format!(
        "query ($id: Int!, $type: MediaType) {{ MediaListCollection(userId: $id, type: $type) {{ lists {{ entries {{ {LIST_FIELDS} media {{ {MEDIA} names: title {{ romaji english native }} synonyms }} }} }} }} }}"
    );
    let user: i64 = session.user_id.parse().unwrap_or(0);
    let data = run(
        ctx,
        Some(&session.access_token),
        &q,
        json!({ "id": user, "type": media_type(kind) }),
    )
    .await?;
    let mut out = vec![];
    for l in data["MediaListCollection"]["lists"].as_array().into_iter().flatten() {
        for e in l["entries"].as_array().into_iter().flatten() {
            let fmt = e["media"]["format"].as_str().unwrap_or_default();
            // Anime lists hold movies too: they're still anime here (AniList scope).
            let _ = fmt;
            out.push(ListItem {
                kind,
                entry: entry_from(e, kind),
                media: hit(&e["media"], kind),
                alt_titles: alt_titles(&e["media"]),
            });
        }
    }
    Ok(out)
}

// MARK: Discovery (public queries; the token, when given, only personalises nothing here)

/// A Discover row: `sort` is AniList's (`TRENDING_DESC`, `POPULARITY_DESC`, `SCORE_DESC`, `START_DATE`), with an
/// optional season (`WINTER`…`FALL`) + year, status (`NOT_YET_RELEASED`) or genre.
#[derive(Debug, Clone, Default)]
pub struct Browse<'a> {
    pub sort: &'a str,
    pub season: Option<(&'a str, i64)>,
    pub status: Option<&'a str>,
    pub genre: Option<&'a str>,
    pub per_page: i64,
    /// 1-based; 0 is the first page.
    pub page: i64,
}

pub async fn browse(ctx: &Ctx<'_>, kind: Kind, b: &Browse<'_>) -> Result<Vec<SearchHit>> {
    let q = format!(
        "query ($type: MediaType, $sort: [MediaSort], $season: MediaSeason, $year: Int, $status: MediaStatus, $genre: String, $page: Int, $perPage: Int) {{ Page (page: $page, perPage: $perPage) {{ media(type: $type, sort: $sort, season: $season, seasonYear: $year, status: $status, genre: $genre, isAdult: false, format_not_in: [NOVEL]) {{ {MEDIA} }} }} }}"
    );
    let mut vars = json!({
        "type": media_type(kind),
        "sort": [b.sort],
        "perPage": if b.per_page > 0 { b.per_page } else { 24 },
        "page": b.page.max(1),
    });
    if let Some((season, year)) = b.season {
        vars["season"] = json!(season);
        vars["year"] = json!(year);
    }
    if let Some(s) = b.status {
        vars["status"] = json!(s);
    }
    if let Some(g) = b.genre {
        vars["genre"] = json!(g);
    }
    let data = run(ctx, None, &q, vars).await?;
    Ok(data["Page"]["media"]
        .as_array()
        .map(|a| a.iter().map(|m| hit(m, kind)).collect())
        .unwrap_or_default())
}

/// One airing slot of the schedule.
#[derive(Debug, Clone, PartialEq, serde::Serialize, serde::Deserialize, specta::Type)]
#[serde(rename_all = "camelCase")]
pub struct Airing {
    /// Seconds since the epoch.
    #[specta(type = f64)]
    pub airing_at: i64,
    #[specta(type = f64)]
    pub episode: i64,
    pub media: SearchHit,
}

/// Episodes airing between two times (seconds), soonest first. Adult titles are left out.
pub async fn schedule(ctx: &Ctx<'_>, from: i64, to: i64) -> Result<Vec<Airing>> {
    let q = format!(
        "query ($from: Int, $to: Int, $page: Int) {{ Page (page: $page, perPage: 50) {{ pageInfo {{ hasNextPage }} airingSchedules(airingAt_greater: $from, airingAt_lesser: $to, sort: TIME) {{ airingAt episode media {{ isAdult {MEDIA} }} }} }} }}"
    );
    let mut out = vec![];
    for page in 1..=4 {
        let data = run(ctx, None, &q, json!({ "from": from, "to": to, "page": page })).await?;
        for a in data["Page"]["airingSchedules"].as_array().into_iter().flatten() {
            if a["media"]["isAdult"].as_bool() == Some(true) {
                continue;
            }
            out.push(Airing {
                airing_at: a["airingAt"].as_i64().unwrap_or(0),
                episode: a["episode"].as_i64().unwrap_or(0),
                media: hit(&a["media"], Kind::Anime),
            });
        }
        if data["Page"]["pageInfo"]["hasNextPage"].as_bool() != Some(true) {
            break;
        }
    }
    Ok(out)
}

/// The next episode of a title to air, as `(seconds since the epoch, episode)`; `None` once nothing more is
/// scheduled (finished, or between seasons). Moves an airing reminder on after an episode aired.
pub async fn next_airing(ctx: &Ctx<'_>, media_id: i64) -> Result<Option<(i64, i64)>> {
    let q = "query ($id: Int) { Media(id: $id, type: ANIME) { nextAiringEpisode { airingAt episode } } }";
    let data = run(ctx, None, q, json!({ "id": media_id })).await?;
    let next = &data["Media"]["nextAiringEpisode"];
    Ok(next["airingAt"]
        .as_i64()
        .zip(next["episode"].as_i64())
        .filter(|(at, _)| *at > 0))
}

/// AniList's recommendations for a title, best rated first.
pub async fn recommendations(ctx: &Ctx<'_>, kind: Kind, media_id: i64) -> Result<Vec<SearchHit>> {
    let q = format!(
        "query ($id: Int) {{ Media(id: $id) {{ recommendations(perPage: 16, sort: RATING_DESC) {{ nodes {{ mediaRecommendation {{ {MEDIA} }} }} }} }} }}"
    );
    let data = run(ctx, None, &q, json!({ "id": media_id })).await?;
    Ok(data["Media"]["recommendations"]["nodes"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|n| !n["mediaRecommendation"].is_null())
        .map(|n| hit(&n["mediaRecommendation"], kind))
        .collect())
}

/// The AniList title for a MyAnimeList id (anime ↔ AniList matching).
pub async fn by_mal_id(ctx: &Ctx<'_>, kind: Kind, mal_id: i64) -> Result<Option<SearchHit>> {
    let q = format!("query ($mal: Int, $type: MediaType) {{ Media(idMal: $mal, type: $type) {{ {MEDIA} }} }}");
    match run(ctx, None, &q, json!({ "mal": mal_id, "type": media_type(kind) })).await {
        Ok(data) => Ok((!data["Media"].is_null()).then(|| hit(&data["Media"], kind))),
        Err(TrackError::Api(_)) => Ok(None),
        Err(e) => Err(e),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::MockHttp;

    fn session() -> Session {
        Session {
            access_token: "tok".into(),
            user_id: "42".into(),
            ..Default::default()
        }
    }

    const ENTRY: &str = r#"{"data":{"Page":{"mediaList":[{"id":900,"status":"CURRENT","scoreRaw":80,"progress":5,"private":false,"updatedAt":1700000000,
      "startedAt":{"year":2024,"month":1,"day":2},"completedAt":{"year":null,"month":null,"day":null},
      "media":{"id":154587,"idMal":52991,"title":{"userPreferred":"Sousou no Frieren"},"coverImage":{"large":"c.jpg"},"format":"TV","status":"FINISHED","episodes":28,"chapters":null,"siteUrl":"https://anilist.co/anime/154587","startDate":{"year":2023}}}]}}}"#;

    #[tokio::test]
    async fn login_reads_the_viewer() {
        let http = MockHttp::new().on_body(
            "POST",
            "graphql.anilist.co",
            "Viewer",
            200,
            r#"{"data":{"Viewer":{"id":42,"name":"maki","mediaListOptions":{"scoreFormat":"POINT_10"}}}}"#,
        );
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let redirect = crate::oauth::parse_redirect("/callback/anilist?access_token=tok&expires_in=100");
        let s = complete(&ctx, &redirect).await.unwrap();
        assert_eq!((s.user_id.as_str(), s.username.as_str()), ("42", "maki"));
        assert_eq!(s.extra["scoreFormat"], "POINT_10");
        assert_eq!(
            http.last("anilist").unwrap().header_value("authorization"),
            Some("Bearer tok")
        );
    }

    #[tokio::test]
    async fn pull_maps_anime_units() {
        let http = MockHttp::new().on_body("POST", "graphql", "mediaList", 200, ENTRY);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let probe = TrackEntry {
            remote_id: 154587,
            ..Default::default()
        };
        let e = pull(&ctx, &session(), Kind::Anime, &probe).await.unwrap().unwrap();
        assert_eq!((e.progress, e.total, e.status, e.score), (5.0, 28, 1, 8.0));
        assert_eq!(e.library_id, Some(900));
        assert_eq!(iso_date(e.start_date).as_deref(), Some("2024-01-02"));
        assert_eq!(e.remote_updated_at, 1_700_000_000_000);
        let m = pull(&ctx, &session(), Kind::Manga, &probe).await.unwrap().unwrap();
        assert_eq!(m.score, 80.0, "manga keeps POINT_100");
    }

    #[tokio::test]
    async fn push_sends_status_score_and_dates() {
        let http = MockHttp::new().on_body(
            "POST",
            "graphql",
            "SaveMediaListEntry",
            200,
            r#"{"data":{"SaveMediaListEntry":{"id":900,"status":"COMPLETED","progress":28}}}"#,
        );
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let e = TrackEntry {
            tracker_id: 2,
            remote_id: 1,
            library_id: Some(900),
            progress: 28.0,
            status: 2,
            score: 9.0,
            finish_date: ms_from_iso("2024-03-04"),
            ..Default::default()
        };
        push(&ctx, &session(), Kind::Anime, &e, None).await.unwrap();
        let body: Value = serde_json::from_str(&http.last("graphql").unwrap().body_text()).unwrap();
        let v = &body["variables"];
        assert_eq!(v["status"], "COMPLETED");
        assert_eq!(v["score"], 90);
        assert_eq!(v["progress"], 28);
        assert_eq!(v["completedAt"]["month"], 3);
        assert!(v["startedAt"]["year"].is_null());
    }

    #[tokio::test]
    async fn bind_adds_planning_when_missing_and_maps_errors() {
        let http = MockHttp::new()
            .on_body(
                "POST",
                "graphql",
                "mediaList",
                200,
                r#"{"data":{"Page":{"mediaList":[]}}}"#,
            )
            .on_body(
                "POST",
                "graphql",
                "mutation Add",
                200,
                r#"{"data":{"SaveMediaListEntry":{"id":77,"status":"PLANNING"}}}"#,
            );
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let hit = SearchHit {
            remote_id: 5,
            title: "X".into(),
            total: 12,
            ..Default::default()
        };
        let e = bind(&ctx, &session(), Kind::Anime, &hit).await.unwrap();
        assert_eq!((e.library_id, e.status, e.total), (Some(77), 5, 12));

        let bad = MockHttp::new().on(
            "POST",
            "graphql",
            400,
            r#"{"errors":[{"message":"Invalid token"}],"data":null}"#,
        );
        let ctx = Ctx {
            http: &bad,
            clients: &clients,
        };
        assert_eq!(
            search(&ctx, Some(&session()), Kind::Anime, "x").await,
            Err(TrackError::Unauthorized)
        );
    }

    #[tokio::test]
    async fn schedule_skips_adult_titles() {
        let http = MockHttp::new().on_body(
            "POST",
            "graphql",
            "airingSchedules",
            200,
            r#"{"data":{"Page":{"pageInfo":{"hasNextPage":false},"airingSchedules":[
            {"airingAt":100,"episode":3,"media":{"id":1,"isAdult":false,"title":{"userPreferred":"A"},"format":"TV"}},
            {"airingAt":200,"episode":1,"media":{"id":2,"isAdult":true,"title":{"userPreferred":"B"}}}]}}}"#,
        );
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let s = schedule(&ctx, 0, 1000).await.unwrap();
        assert_eq!(s.len(), 1);
        assert_eq!((s[0].episode, s[0].media.title.as_str()), (3, "A"));
    }

    #[test]
    fn hit_keeps_a_different_english_title() {
        let m = json!({ "id": 1, "title": { "userPreferred": "Sousou no Frieren", "romaji": "Sousou no Frieren",
            "english": "Frieren: Beyond Journey's End" } });
        let h = hit(&m, Kind::Anime);
        assert_eq!(h.title, "Sousou no Frieren");
        assert_eq!(h.english_title.as_deref(), Some("Frieren: Beyond Journey's End"));
        // The same apart from case and spaces, or none: nothing to switch to.
        let same = json!({ "id": 2, "title": { "userPreferred": "Dandadan", "english": " DANDADAN " } });
        assert_eq!(hit(&same, Kind::Manga).english_title, None);
        let none = json!({ "id": 3, "title": { "userPreferred": "Mushishi", "english": null } });
        assert_eq!(hit(&none, Kind::Manga).english_title, None);
        // A hit cached before the field existed still loads.
        let old: SearchHit = serde_json::from_str(
            r#"{"trackerId":2,"remoteId":1,"title":"A","coverUrl":null,"summary":null,"format":null,"year":null,
            "total":0,"status":null,"url":"","ids":[]}"#,
        )
        .unwrap();
        assert_eq!(old.english_title, None);
    }

    #[tokio::test]
    async fn next_airing_reads_the_next_episode() {
        let clients = Clients::defaults();
        let http = MockHttp::new().on_body(
            "POST",
            "graphql",
            "nextAiringEpisode",
            200,
            r#"{"data":{"Media":{"nextAiringEpisode":{"airingAt":1767225600,"episode":8}}}}"#,
        );
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        assert_eq!(next_airing(&ctx, 5).await.unwrap(), Some((1_767_225_600, 8)));
        let done = MockHttp::new().on(
            "POST",
            "graphql",
            200,
            r#"{"data":{"Media":{"nextAiringEpisode":null}}}"#,
        );
        let ctx = Ctx {
            http: &done,
            clients: &clients,
        };
        assert_eq!(next_airing(&ctx, 5).await.unwrap(), None);
    }

    #[test]
    fn html_is_stripped() {
        assert_eq!(strip_html("A <i>B</i><br>&quot;C&quot;"), "A B\"C\"");
    }
}
