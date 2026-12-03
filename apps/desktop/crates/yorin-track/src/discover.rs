//! Discovery helpers that aren't one tracker's: TMDB with the user's own key (plan §5, optional), and the
//! "Because you watched/read X" merge across AniList and Trakt recommendations.

use serde::{Deserialize, Serialize};
use serde_json::Value;
use specta::Type;

use crate::{
    http::{check, HttpRequest},
    model::{Kind, SearchHit},
    Ctx, Result,
};

const TMDB: &str = "https://api.themoviedb.org/3";
const TMDB_IMAGES: &str = "https://image.tmdb.org/t/p/w500";

fn tmdb_hit(v: &Value, kind: Kind) -> SearchHit {
    let id = v["id"].as_i64().unwrap_or(0);
    let date = v["release_date"]
        .as_str()
        .or_else(|| v["first_air_date"].as_str())
        .unwrap_or("");
    let path = if kind == Kind::Movie { "movie" } else { "tv" };
    SearchHit {
        tracker_id: 0,
        remote_id: id,
        title: v["title"]
            .as_str()
            .or_else(|| v["name"].as_str())
            .unwrap_or_default()
            .to_string(),
        cover_url: v["poster_path"].as_str().map(|p| format!("{TMDB_IMAGES}{p}")),
        summary: v["overview"].as_str().map(str::to_string),
        format: Some(if kind == Kind::Movie { "Movie" } else { "TV" }.into()),
        year: date.get(..4).and_then(|y| y.parse().ok()),
        total: 0,
        status: None,
        url: format!("https://www.themoviedb.org/{path}/{id}"),
        ids: vec![("tmdb".into(), id.to_string())],
        english_title: None,
    }
}

/// TMDB lists with the user's v3 key: `path` is e.g. `trending/movie/week`, `trending/tv/week`, `movie/upcoming`,
/// `movie/{id}/similar`.
pub async fn tmdb_list(ctx: &Ctx<'_>, key: &str, kind: Kind, path: &str) -> Result<Vec<SearchHit>> {
    let url = format!("{TMDB}/{path}?api_key={key}&language=en-US");
    let resp = check("TMDB", ctx.http.send(HttpRequest::get(url)).await?)?;
    Ok(resp.json()["results"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|v| v["adult"].as_bool() != Some(true))
        .map(|v| tmdb_hit(v, kind))
        .collect())
}

/// The IMDb id for a TMDB title (Cinemeta and the add-ons key titles by IMDb id).
pub async fn tmdb_imdb_id(ctx: &Ctx<'_>, key: &str, kind: Kind, tmdb_id: i64) -> Result<Option<String>> {
    let path = if kind == Kind::Movie { "movie" } else { "tv" };
    let url = format!("{TMDB}/{path}/{tmdb_id}/external_ids?api_key={key}");
    let resp = check("TMDB", ctx.http.send(HttpRequest::get(url)).await?)?;
    Ok(resp.json()["imdb_id"]
        .as_str()
        .filter(|s| !s.is_empty())
        .map(str::to_string))
}

/// A card with why it's there.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct Because {
    pub because: String,
    pub media: SearchHit,
}

/// "Because you watched X": recommendations per seed (most recent or best-scored first), merged round-robin so
/// every seed shows, duplicates and titles already in the library (`owned` titles, compared loosely) removed.
pub fn because(seeds: Vec<(String, Vec<SearchHit>)>, owned: &[String], limit: usize) -> Vec<Because> {
    let norm = |s: &str| {
        s.chars()
            .filter(|c| c.is_alphanumeric())
            .flat_map(char::to_lowercase)
            .collect::<String>()
    };
    let owned: Vec<String> = owned.iter().map(|s| norm(s)).collect();
    let mut seen: Vec<String> = vec![];
    let mut out = vec![];
    let longest = seeds.iter().map(|(_, r)| r.len()).max().unwrap_or(0);
    for i in 0..longest {
        for (seed, recs) in &seeds {
            let Some(hit) = recs.get(i) else { continue };
            let key = norm(&hit.title);
            // The English title counts too: a library series saved under it is still one you have.
            let english = hit.english_title.as_deref().map(norm).filter(|e| !e.is_empty());
            let owned_or_seed = |k: &String| owned.contains(k) || *k == norm(seed);
            if key.is_empty()
                || owned_or_seed(&key)
                || english.as_ref().is_some_and(owned_or_seed)
                || seen.contains(&key)
            {
                continue;
            }
            seen.push(key);
            out.push(Because {
                because: seed.clone(),
                media: hit.clone(),
            });
            if out.len() >= limit {
                return out;
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{http::MockHttp, oauth::Clients};

    fn h(t: &str) -> SearchHit {
        SearchHit {
            title: t.into(),
            ..Default::default()
        }
    }

    #[test]
    fn because_merges_round_robin_without_owned_or_duplicates() {
        let out = because(
            vec![
                (
                    "Dandadan".into(),
                    vec![h("Chainsaw Man"), h("Jujutsu Kaisen"), h("Mob Psycho 100")],
                ),
                ("Frieren".into(), vec![h("Mushishi"), h("Chainsaw Man!"), h("Dandadan")]),
            ],
            &["Jujutsu Kaisen".into()],
            10,
        );
        let titles: Vec<_> = out
            .iter()
            .map(|b| (b.because.as_str(), b.media.title.as_str()))
            .collect();
        assert_eq!(
            titles,
            vec![
                ("Dandadan", "Chainsaw Man"),
                ("Frieren", "Mushishi"),
                ("Dandadan", "Mob Psycho 100"),
                ("Frieren", "Dandadan"),
            ]
        );
    }

    #[test]
    fn because_drops_titles_owned_under_their_english_name() {
        let mut frieren = h("Sousou no Frieren");
        frieren.english_title = Some("Frieren: Beyond Journey's End".into());
        let out = because(
            vec![("Mushishi".into(), vec![frieren, h("Natsume Yuujinchou")])],
            &["Frieren - Beyond Journey's End".into()],
            10,
        );
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].media.title, "Natsume Yuujinchou");
    }

    #[tokio::test]
    async fn tmdb_lists_and_external_ids() {
        let http = MockHttp::new()
            .on("GET", "trending/movie/week", 200, r#"{"results":[{"id":10,"title":"Sintel","release_date":"2010-09-27","poster_path":"/p.jpg"},{"id":11,"title":"X","adult":true}]}"#)
            .on("GET", "external_ids", 200, r#"{"imdb_id":"tt1727587"}"#);
        let clients = Clients::defaults();
        let ctx = Ctx {
            http: &http,
            clients: &clients,
        };
        let list = tmdb_list(&ctx, "k", Kind::Movie, "trending/movie/week").await.unwrap();
        assert_eq!(list.len(), 1);
        assert_eq!(
            (list[0].year, list[0].cover_url.as_deref()),
            (Some(2010), Some("https://image.tmdb.org/t/p/w500/p.jpg"))
        );
        assert_eq!(
            tmdb_imdb_id(&ctx, "k", Kind::Movie, 10).await.unwrap().as_deref(),
            Some("tt1727587")
        );
    }
}
