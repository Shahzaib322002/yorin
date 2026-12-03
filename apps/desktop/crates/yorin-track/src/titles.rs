//! English titles for library series (`docs/english-titles.md`): the shared rules (normalising, the strict search
//! match, the refresh policy) and the lookups (AniList by id and by search, batched with GraphQL aliases; MAL's
//! `alternative_titles.en`). iOS `TitleAlias.swift` has the same rules.

use std::collections::HashMap;

use serde_json::{json, Value};

use crate::{
    anilist::ENDPOINT,
    http::{check, HttpRequest},
    mal::API as MAL_API,
    model::{Kind, TrackError, TrackerId},
    Ctx, Result,
};

/// A row this old is fetched again (7 days, in ms).
pub const LIFETIME_MS: i64 = 7 * 24 * 3600 * 1000;
/// `Media(id:)` lookups per AniList request.
pub const IDS_PER_REQUEST: usize = 25;
/// Searches per AniList request.
pub const SEARCHES_PER_REQUEST: usize = 10;
/// The most series one pass looks up.
pub const PASS_LIMIT: usize = 500;
/// Gap between AniList requests, ms.
pub const ANILIST_GAP_MS: u64 = 2_500;
/// Gap between MAL requests, ms.
pub const MAL_GAP_MS: u64 = 1_000;

pub use yorin_core::titles::normalise;

fn cleaned(s: Option<&str>) -> Option<String> {
    s.map(str::trim).filter(|s| !s.is_empty()).map(str::to_string)
}

/// An AniList entry the matching rule looks at.
#[derive(Debug, Clone, PartialEq)]
pub struct Candidate {
    pub id: i64,
    pub kind: Kind,
    /// romaji, native, English and synonyms.
    pub names: Vec<String>,
    pub english: Option<String>,
}

impl Candidate {
    /// From AniList's `{ id type title { english romaji native } synonyms }`.
    pub fn from_anilist(m: &Value) -> Option<Self> {
        let id = m["id"].as_i64()?;
        let kind = match m["type"].as_str() {
            Some("MANGA") => Kind::Manga,
            Some("ANIME") => Kind::Anime,
            _ => return None,
        };
        let t = &m["title"];
        let mut names: Vec<String> = ["romaji", "native", "english"]
            .iter()
            .filter_map(|k| t[*k].as_str().map(str::to_string))
            .collect();
        if let Some(s) = m["synonyms"].as_array() {
            names.extend(s.iter().filter_map(|v| v.as_str().map(str::to_string)));
        }
        Some(Self {
            id,
            kind,
            names,
            english: cleaned(t["english"].as_str()),
        })
    }
}

/// The strict rule: candidates of the same kind whose romaji, native, English or synonym equals `title` after
/// normalising. One match (or several agreeing on the English title) gives `(id, english)`; otherwise `None`.
pub fn match_english(title: &str, kind: Kind, candidates: &[Candidate]) -> Option<(i64, Option<String>)> {
    let key = normalise(title);
    if key.is_empty() {
        return None;
    }
    let mut seen = Vec::new();
    let matches: Vec<&Candidate> = candidates
        .iter()
        .filter(|c| {
            c.kind == kind && !seen.contains(&c.id) && {
                seen.push(c.id);
                c.names.iter().any(|n| normalise(n) == key)
            }
        })
        .collect();
    let first = matches.first()?;
    let english_keys: std::collections::HashSet<String> = matches
        .iter()
        .map(|c| c.english.as_deref().map(normalise).unwrap_or_default())
        .collect();
    (english_keys.len() == 1).then(|| (first.id, first.english.clone()))
}

/// Where a series' English title should come from now.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Wanted {
    AniList(i64),
    Mal(i64),
    Search,
}

impl Wanted {
    pub fn of(anilist: Option<i64>, mal: Option<i64>) -> Self {
        match (anilist.filter(|i| *i > 0), mal.filter(|i| *i > 0)) {
            (Some(a), _) => Wanted::AniList(a),
            (None, Some(m)) => Wanted::Mal(m),
            _ => Wanted::Search,
        }
    }
}

/// What the cache has for a series: `source` ('anilist' | 'mal' | 'search' | 'none'), the id and when.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Cached<'a> {
    pub source: &'a str,
    pub remote_id: Option<i64>,
    pub fetched_at: i64,
}

/// Whether a series needs a lookup: no row, a row a week old, or a row from another source or id than wanted.
pub fn is_due(row: Option<&Cached<'_>>, wanted: Wanted, now: i64) -> bool {
    let Some(row) = row else {
        return true;
    };
    if now - row.fetched_at >= LIFETIME_MS || row.fetched_at > now {
        return true;
    }
    match wanted {
        Wanted::AniList(id) => !(row.source == "anilist" && row.remote_id == Some(id)),
        Wanted::Mal(id) => !(row.source == "mal" && row.remote_id == Some(id)),
        // A row from a link that's gone stays until it ages out.
        Wanted::Search => false,
    }
}

fn media_type(kind: Kind) -> &'static str {
    if kind == Kind::Manga {
        "MANGA"
    } else {
        "ANIME"
    }
}

const FIELDS: &str = "id type title { english romaji native } synonyms";

/// Sends a batched GraphQL document and returns `data`. AniList answers a batch where one alias is not found with
/// HTTP 404 and that alias null, so the other aliases are still read.
async fn graphql(ctx: &Ctx<'_>, query: &str, variables: Value) -> Result<Value> {
    let req = HttpRequest::new("POST", ENDPOINT)
        .header("Accept", "application/json")
        .json(&json!({ "query": query, "variables": variables }));
    let resp = ctx.http.send(req).await?;
    if resp.status == 429 {
        return Err(TrackError::RateLimited("AniList".into()));
    }
    if resp.status >= 500 {
        return Err(TrackError::Network(format!("AniList: HTTP {}", resp.status)));
    }
    let body = resp.json();
    match body.get("data") {
        Some(d) if d.is_object() => Ok(d.clone()),
        _ => Err(TrackError::Api(format!("AniList: HTTP {}", resp.status))),
    }
}

/// AniList entries by id (up to [`IDS_PER_REQUEST`]); ids AniList doesn't have are left out.
pub async fn anilist_by_ids(ctx: &Ctx<'_>, kind: Kind, ids: &[i64]) -> Result<HashMap<i64, Candidate>> {
    if ids.is_empty() {
        return Ok(HashMap::new());
    }
    let body: Vec<String> = ids
        .iter()
        .enumerate()
        .map(|(i, id)| format!("a{i}: Media(id: {id}, type: {}) {{ {FIELDS} }}", media_type(kind)))
        .collect();
    let data = graphql(ctx, &format!("query {{ {} }}", body.join(" ")), json!({})).await?;
    Ok((0..ids.len())
        .filter_map(|i| Candidate::from_anilist(&data[format!("a{i}")]))
        .map(|c| (c.id, c))
        .collect())
}

/// AniList's first 10 results for each title (up to [`SEARCHES_PER_REQUEST`]), in order.
pub async fn anilist_search(ctx: &Ctx<'_>, kind: Kind, titles: &[String]) -> Result<Vec<Vec<Candidate>>> {
    if titles.is_empty() {
        return Ok(vec![]);
    }
    let format = if kind == Kind::Manga {
        ", format_not_in: [NOVEL]"
    } else {
        ""
    };
    let params: Vec<String> = (0..titles.len()).map(|i| format!("$s{i}: String")).collect();
    let body: Vec<String> = (0..titles.len())
        .map(|i| {
            format!(
                "s{i}: Page(perPage: 10) {{ media(search: $s{i}, type: {}{format}) {{ {FIELDS} }} }}",
                media_type(kind)
            )
        })
        .collect();
    let vars: serde_json::Map<String, Value> = titles
        .iter()
        .enumerate()
        .map(|(i, t)| (format!("s{i}"), Value::String(t.clone())))
        .collect();
    let query = format!("query ({}) {{ {} }}", params.join(", "), body.join(" "));
    let data = graphql(ctx, &query, Value::Object(vars)).await?;
    Ok((0..titles.len())
        .map(|i| {
            data[format!("s{i}")]["media"]
                .as_array()
                .map(|a| a.iter().filter_map(Candidate::from_anilist).collect())
                .unwrap_or_default()
        })
        .collect())
}

/// MAL's English title for a linked entry, with the app's client id (no login): `Ok(None)` when MAL has no such
/// entry, `Ok(Some(None))` when it has no English title.
pub async fn mal_english(ctx: &Ctx<'_>, kind: Kind, id: i64) -> Result<Option<Option<String>>> {
    let path = if kind == Kind::Manga { "manga" } else { "anime" };
    let req = HttpRequest::get(format!("{MAL_API}/{path}/{id}?fields=alternative_titles"))
        .header("Accept", "application/json")
        .header("X-MAL-CLIENT-ID", ctx.clients.id(TrackerId::MyAnimeList)?);
    let resp = ctx.http.send(req).await?;
    if resp.status == 404 {
        return Ok(None);
    }
    let body = check("MyAnimeList", resp)?.json();
    Ok(Some(cleaned(body["alternative_titles"]["en"].as_str())))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{http::MockHttp, oauth::Clients};

    fn c(id: i64, kind: Kind, names: &[&str], english: Option<&str>) -> Candidate {
        let mut names: Vec<String> = names.iter().map(|s| s.to_string()).collect();
        names.extend(english.map(str::to_string));
        Candidate {
            id,
            kind,
            names,
            english: english.map(str::to_string),
        }
    }

    #[test]
    fn matches_only_exact_names_of_the_same_kind() {
        let t = "Shingeki no Kyojin";
        let aot = c(16498, Kind::Anime, &[t], Some("Attack on Titan"));
        let en = |r: Option<(i64, Option<String>)>| r.and_then(|r| r.1);
        assert_eq!(
            en(match_english(t, Kind::Anime, std::slice::from_ref(&aot))).as_deref(),
            Some("Attack on Titan")
        );
        let sequel = c(
            20958,
            Kind::Anime,
            &["Shingeki no Kyojin Season 2"],
            Some("Attack on Titan Season 2"),
        );
        assert_eq!(
            en(match_english(t, Kind::Anime, &[aot.clone(), sequel])).as_deref(),
            Some("Attack on Titan")
        );
        let remake = c(2, Kind::Anime, &["shingeki no kyojin"], Some("AoT: Remake"));
        assert_eq!(
            match_english(
                t,
                Kind::Anime,
                &[c(1, Kind::Anime, &[t], Some("Attack on Titan")), remake]
            ),
            None
        );
        let lost = c(
            3,
            Kind::Anime,
            &["Shingeki no Kyojin: Lost Girls"],
            Some("Attack on Titan: Lost Girls"),
        );
        assert_eq!(match_english(t, Kind::Anime, &[lost]), None);
        assert_eq!(
            match_english(t, Kind::Anime, &[c(4, Kind::Manga, &[t], Some("Attack on Titan"))]),
            None
        );
        let native = c(5, Kind::Anime, &["進撃の巨人"], Some("Attack on Titan"));
        assert_eq!(
            en(match_english("進撃の巨人", Kind::Anime, &[native])).as_deref(),
            Some("Attack on Titan")
        );
    }

    #[test]
    fn agreeing_matches_and_missing_english() {
        let one = c(1, Kind::Anime, &["Frieren"], Some("Frieren: Beyond Journey's End"));
        let two = c(2, Kind::Anime, &["Frieren"], Some("frieren beyond journey's end"));
        assert_eq!(match_english("Frieren", Kind::Anime, &[one, two]).map(|r| r.0), Some(1));
        let none = c(9, Kind::Anime, &["Frieren"], None);
        assert_eq!(match_english("Frieren", Kind::Anime, &[none]), Some((9, None)));
    }

    #[test]
    fn refresh_policy() {
        let day = 24 * 3600 * 1000;
        let now = 10 * day;
        let row = |source, id, d: i64| Cached {
            source,
            remote_id: id,
            fetched_at: d * day,
        };
        assert!(is_due(None, Wanted::Search, now));
        assert!(!is_due(Some(&row("anilist", Some(5), 5)), Wanted::AniList(5), now));
        assert!(is_due(Some(&row("anilist", Some(5), 3)), Wanted::AniList(5), now));
        assert!(is_due(Some(&row("none", None, 9)), Wanted::AniList(7), now));
        assert!(is_due(Some(&row("anilist", Some(5), 9)), Wanted::AniList(6), now));
        assert!(!is_due(Some(&row("search", Some(5), 9)), Wanted::Search, now));
        assert!(!is_due(Some(&row("none", None, 9)), Wanted::Search, now));
        assert!(is_due(Some(&row("search", Some(5), 9)), Wanted::Mal(5), now));
        assert_eq!(Wanted::of(Some(0), Some(3)), Wanted::Mal(3));
        assert_eq!(Wanted::of(Some(2), Some(3)), Wanted::AniList(2));
        assert_eq!(Wanted::of(None, None), Wanted::Search);
    }

    fn clients() -> Clients {
        Clients {
            mal: Some("cid".into()),
            ..Clients::defaults()
        }
    }

    #[tokio::test]
    async fn batches_ids_and_reads_partial_answers() {
        let http = MockHttp::new().on_body(
            "POST",
            "graphql.anilist.co",
            "a1: Media(id: 999",
            404,
            r#"{"data":{"a0":{"id":30002,"type":"MANGA","title":{"english":"Berserk","romaji":"Berserk","native":"ベルセルク"},"synonyms":[]},"a1":null},"errors":[{"message":"Not Found."}]}"#,
        );
        let clients = clients();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let found = anilist_by_ids(&ctx, Kind::Manga, &[30002, 999]).await.unwrap();
        assert_eq!(found.len(), 1);
        assert_eq!(found[&30002].english.as_deref(), Some("Berserk"));
        let body = http.sent()[0].body_text();
        assert!(body.contains("a0: Media(id: 30002, type: MANGA)"));
    }

    #[tokio::test]
    async fn searches_with_aliases_and_stops_on_429() {
        let http = MockHttp::new().once(
            "POST",
            "graphql.anilist.co",
            200,
            r#"{"data":{"s0":{"media":[{"id":1,"type":"ANIME","title":{"english":"Attack on Titan","romaji":"Shingeki no Kyojin","native":null},"synonyms":["AoT"]}]},"s1":{"media":[]}}}"#,
        ).on("POST", "graphql.anilist.co", 429, "{}");
        let clients = clients();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let titles = vec!["Shingeki no Kyojin".to_string(), "Nothing".to_string()];
        let found = anilist_search(&ctx, Kind::Anime, &titles).await.unwrap();
        assert_eq!(found.len(), 2);
        assert_eq!(
            match_english(&titles[0], Kind::Anime, &found[0]),
            Some((1, Some("Attack on Titan".into())))
        );
        assert!(found[1].is_empty());
        let body = http.sent()[0].body_text();
        assert!(body.contains("$s1: String") && !body.contains("NOVEL"));
        assert!(matches!(
            anilist_search(&ctx, Kind::Anime, &titles).await,
            Err(TrackError::RateLimited(_))
        ));
    }

    #[tokio::test]
    async fn reads_mal_english() {
        let http = MockHttp::new()
            .on(
                "GET",
                "/manga/2?",
                200,
                r#"{"id":2,"alternative_titles":{"en":"Berserk","ja":"ベルセルク"}}"#,
            )
            .on("GET", "/manga/3?", 200, r#"{"id":3,"alternative_titles":{"en":""}}"#)
            .on("GET", "/manga/4?", 404, r#"{"error":"not_found"}"#);
        let clients = clients();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        assert_eq!(
            mal_english(&ctx, Kind::Manga, 2).await.unwrap(),
            Some(Some("Berserk".into()))
        );
        assert_eq!(mal_english(&ctx, Kind::Manga, 3).await.unwrap(), Some(None));
        assert_eq!(mal_english(&ctx, Kind::Manga, 4).await.unwrap(), None);
        let req = http.last("/manga/2?").unwrap();
        assert!(req.headers.iter().any(|(k, v)| k == "X-MAL-CLIENT-ID" && v == "cid"));
    }
}
