//! The title page's extras beyond the add-on meta: cast with photos and roles, directors and writers, season posters
//! and the title logo. Cinemeta gives three cast names and no photos, so the page asked for more:
//! - TMDB (with the user's own key, Settings › Discover): credits, crew, season posters, logos.
//! - TVmaze (no key, TV shows by IMDb id): cast with photos and characters, season posters.
//! - AniList (anime): characters with images and roles, the staff for directors.
//!
//! Every fetch is best effort: a failure leaves the page with what the add-on had.

use std::time::Duration;

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use specta::Type;

use super::{commands::CastMember, MediaState, Secrets};

const TMDB: &str = "https://api.themoviedb.org/3";
const TMDB_IMG: &str = "https://image.tmdb.org/t/p/";
const TVMAZE: &str = "https://api.tvmaze.com";

/// One season's own art and name, for the season cards. `number` 0 is Specials.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SeasonArt {
    pub number: i32,
    /// Nil when it is only the generic "Season 2".
    pub name: Option<String>,
    pub poster_url: Option<String>,
}

/// What the page gets on top of the meta.
#[derive(Debug, Clone, Default)]
pub struct Extras {
    pub cast: Vec<CastMember>,
    pub directors: Vec<String>,
    pub writers: Vec<String>,
    pub logo_url: Option<String>,
    pub seasons: Vec<SeasonArt>,
}

fn text(v: &Value, key: &str) -> Option<String> {
    v.get(key)
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string)
}

/// "Season 3" and "Specials" say nothing the card doesn't: only real names are kept.
fn season_name(name: Option<String>, number: i32) -> Option<String> {
    let n = name?;
    let lower = n.to_lowercase();
    let generic = lower == format!("season {number}") || lower == "specials" || lower == format!("series {number}");
    (!generic).then_some(n)
}

fn dedupe(list: Vec<String>) -> Vec<String> {
    let mut out: Vec<String> = vec![];
    for s in list {
        if !out.iter().any(|x| x.eq_ignore_ascii_case(&s)) {
            out.push(s);
        }
    }
    out
}

/// TMDB's `/{movie|tv}/{id}?append_to_response=credits,images`.
pub fn parse_tmdb(root: &Value) -> Extras {
    let img = |path: Option<String>, size: &str| path.map(|p| format!("{TMDB_IMG}{size}{p}"));
    let cast = root["credits"]["cast"]
        .as_array()
        .into_iter()
        .flatten()
        .take(30)
        .filter_map(|c| {
            Some(CastMember {
                name: text(c, "name")?,
                role: text(c, "character"),
                photo_url: img(text(c, "profile_path"), "w185"),
            })
        })
        .collect();
    let crew: Vec<&Value> = root["credits"]["crew"].as_array().into_iter().flatten().collect();
    let jobs = |wanted: &[&str]| -> Vec<String> {
        dedupe(
            crew.iter()
                .filter(|c| text(c, "job").is_some_and(|j| wanted.contains(&j.as_str())))
                .filter_map(|c| text(c, "name"))
                .collect(),
        )
    };
    let mut writers = jobs(&["Screenplay", "Writer", "Story", "Novel"]);
    // A show's creators are its writers here (TV credits rarely list a "Writer" for the whole show).
    let creators: Vec<String> = root["created_by"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|c| text(c, "name"))
        .collect();
    if !creators.is_empty() {
        writers = dedupe([creators, writers].concat());
    }
    let logos: Vec<&Value> = root["images"]["logos"].as_array().into_iter().flatten().collect();
    let logo = logos
        .iter()
        .find(|l| text(l, "iso_639_1").as_deref() == Some("en"))
        .or_else(|| logos.iter().find(|l| l["iso_639_1"].is_null()))
        .or_else(|| logos.first())
        .and_then(|l| text(l, "file_path"));
    let seasons = root["seasons"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|s| {
            let number = s["season_number"].as_i64()? as i32;
            Some(SeasonArt {
                number,
                name: season_name(text(s, "name"), number),
                poster_url: img(text(s, "poster_path"), "w342"),
            })
        })
        .collect();
    Extras {
        cast,
        directors: jobs(&["Director"]),
        writers: writers.into_iter().take(6).collect(),
        logo_url: img(logo, "w500"),
        seasons,
    }
}

/// TVmaze's `/shows/{id}?embed[]=cast&embed[]=seasons`.
pub fn parse_tvmaze(root: &Value) -> Extras {
    let e = &root["_embedded"];
    let cast = e["cast"]
        .as_array()
        .into_iter()
        .flatten()
        .take(30)
        .filter_map(|c| {
            let person = &c["person"];
            Some(CastMember {
                name: text(person, "name")?,
                role: text(&c["character"], "name"),
                photo_url: text(&person["image"], "medium"),
            })
        })
        .collect();
    let seasons = e["seasons"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|s| {
            let number = s["number"].as_i64()? as i32;
            Some(SeasonArt {
                number,
                name: season_name(text(s, "name"), number),
                poster_url: text(&s["image"], "medium"),
            })
        })
        .collect();
    Extras {
        cast,
        seasons,
        ..Default::default()
    }
}

/// AniList's `characters` and `staff` edges.
pub fn parse_anilist(media: &Value) -> Extras {
    let role = |r: Option<String>| {
        r.map(|r| match r.as_str() {
            "MAIN" => "Main".to_string(),
            "SUPPORTING" => "Supporting".to_string(),
            "BACKGROUND" => "Background".to_string(),
            _ => r,
        })
    };
    let cast = media["characters"]["edges"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|c| {
            Some(CastMember {
                name: text(&c["node"]["name"], "full")?,
                role: role(text(c, "role")),
                photo_url: text(&c["node"]["image"], "medium").or_else(|| text(&c["node"]["image"], "large")),
            })
        })
        .collect();
    let staff: Vec<(String, String)> = media["staff"]["edges"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|s| Some((text(s, "role")?, text(&s["node"]["name"], "full")?)))
        .collect();
    let with = |words: &[&str]| -> Vec<String> {
        dedupe(
            staff
                .iter()
                .filter(|(r, _)| words.iter().any(|w| r.to_lowercase().starts_with(w)))
                .map(|(_, n)| n.clone())
                .collect(),
        )
    };
    Extras {
        cast,
        directors: with(&["director"]),
        writers: with(&["original creator", "original story", "series composition", "script"])
            .into_iter()
            .take(6)
            .collect(),
        ..Default::default()
    }
}

async fn get_json(state: &MediaState, url: String) -> Option<Value> {
    let mut request = yorin_net::Request::get(url).header("Accept", "application/json");
    request.timeout = Some(Duration::from_secs(10));
    let r = state.net.send(request).await.ok()?;
    if !(200..300).contains(&r.status) {
        return None;
    }
    serde_json::from_slice(&r.body).ok()
}

fn tmdb_key() -> Option<String> {
    super::Keychain
        .get(crate::tracking::discover::TMDB_ACCOUNT)
        .filter(|k| !k.trim().is_empty())
}

async fn tmdb(state: &MediaState, key: &str, is_tv: bool, imdb: Option<&str>, tmdb_id: Option<i64>) -> Option<Extras> {
    let path = if is_tv { "tv" } else { "movie" };
    let id = match tmdb_id {
        Some(id) => id,
        None => {
            let found = get_json(
                state,
                format!("{TMDB}/find/{}?api_key={key}&external_source=imdb_id", imdb?),
            )
            .await?;
            found[if is_tv { "tv_results" } else { "movie_results" }][0]["id"].as_i64()?
        }
    };
    let root = get_json(
        state,
        format!("{TMDB}/{path}/{id}?api_key={key}&append_to_response=credits,images&include_image_language=en,null"),
    )
    .await?;
    Some(parse_tmdb(&root))
}

async fn tvmaze(state: &MediaState, imdb: &str) -> Option<Extras> {
    let show = get_json(state, format!("{TVMAZE}/lookup/shows?imdb={imdb}")).await?;
    let id = show["id"].as_i64()?;
    let root = get_json(state, format!("{TVMAZE}/shows/{id}?embed[]=cast&embed[]=seasons")).await?;
    Some(parse_tvmaze(&root))
}

/// Movies and TV from the add-ons: TMDB when there is a key, then TVmaze for shows (cast and seasons TMDB didn't give).
pub async fn stremio_extras(state: &MediaState, is_tv: bool, imdb: Option<&str>, tmdb_id: Option<i64>) -> Extras {
    let mut out = match tmdb_key() {
        Some(key) => tmdb(state, &key, is_tv, imdb, tmdb_id).await.unwrap_or_default(),
        None => Extras::default(),
    };
    if is_tv && (out.cast.is_empty() || out.seasons.is_empty()) {
        if let Some(imdb) = imdb {
            if let Some(maze) = tvmaze(state, imdb).await {
                if out.cast.is_empty() {
                    out.cast = maze.cast;
                }
                if out.seasons.is_empty() {
                    out.seasons = maze.seasons;
                }
            }
        }
    }
    out
}

/// An anime's characters and staff from AniList.
pub async fn anilist_extras(state: &MediaState, anilist_id: i64) -> Extras {
    let q = "query ($id: Int) { Media(id: $id, type: ANIME) { \
             characters(sort: [ROLE, RELEVANCE, ID], perPage: 18) { edges { role node { name { full } image { medium large } } } } \
             staff(sort: [RELEVANCE, ID], perPage: 12) { edges { role node { name { full } } } } } }";
    match super::anilist::query(state, q, json!({ "id": anilist_id })).await {
        Ok(data) => parse_anilist(&data["Media"]),
        Err(_) => Extras::default(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tmdb_cast_crew_logo_and_seasons() {
        let root = json!({
            "created_by": [{ "name": "Vince Gilligan" }],
            "credits": {
                "cast": [
                    { "name": "Bryan Cranston", "character": "Walter White", "profile_path": "/b.jpg" },
                    { "name": "Aaron Paul", "character": "", "profile_path": null }
                ],
                "crew": [
                    { "name": "Ann Director", "job": "Director" },
                    { "name": "Ann Director", "job": "Director" },
                    { "name": "Will Writer", "job": "Screenplay" },
                    { "name": "Ed Editor", "job": "Editor" }
                ]
            },
            "images": { "logos": [
                { "iso_639_1": "de", "file_path": "/de.png" },
                { "iso_639_1": "en", "file_path": "/en.png" }
            ] },
            "seasons": [
                { "season_number": 0, "name": "Specials", "poster_path": "/s0.jpg" },
                { "season_number": 1, "name": "Season 1", "poster_path": "/s1.jpg" },
                { "season_number": 2, "name": "The Return", "poster_path": null }
            ]
        });
        let e = parse_tmdb(&root);
        assert_eq!(e.cast.len(), 2);
        assert_eq!(e.cast[0].role.as_deref(), Some("Walter White"));
        assert_eq!(
            e.cast[0].photo_url.as_deref(),
            Some("https://image.tmdb.org/t/p/w185/b.jpg")
        );
        assert_eq!(e.cast[1].role, None);
        assert_eq!(e.directors, vec!["Ann Director"]);
        assert_eq!(e.writers, vec!["Vince Gilligan", "Will Writer"]);
        assert_eq!(e.logo_url.as_deref(), Some("https://image.tmdb.org/t/p/w500/en.png"));
        assert_eq!(e.seasons.len(), 3);
        assert_eq!(e.seasons[0].name, None);
        assert_eq!(e.seasons[1].name, None);
        assert_eq!(e.seasons[2].name.as_deref(), Some("The Return"));
        assert_eq!(e.seasons[2].poster_url, None);
    }

    #[test]
    fn tvmaze_cast_and_seasons() {
        let root = json!({ "_embedded": {
            "cast": [{ "person": { "name": "Bryan Cranston", "image": { "medium": "https://m/b.jpg" } },
                       "character": { "name": "Walter White" } }],
            "seasons": [{ "number": 1, "name": "", "image": { "medium": "https://m/s1.jpg" } }]
        } });
        let e = parse_tvmaze(&root);
        assert_eq!(e.cast[0].name, "Bryan Cranston");
        assert_eq!(e.cast[0].role.as_deref(), Some("Walter White"));
        assert_eq!(e.cast[0].photo_url.as_deref(), Some("https://m/b.jpg"));
        assert_eq!(e.seasons[0].number, 1);
        assert_eq!(e.seasons[0].poster_url.as_deref(), Some("https://m/s1.jpg"));
    }

    #[test]
    fn anilist_characters_and_staff() {
        let media = json!({
            "characters": { "edges": [
                { "role": "MAIN", "node": { "name": { "full": "Frieren" }, "image": { "medium": "https://a/f.jpg" } } }
            ] },
            "staff": { "edges": [
                { "role": "Director", "node": { "name": { "full": "Keiichirou Saitou" } } },
                { "role": "Original Creator (Story)", "node": { "name": { "full": "Kanehito Yamada" } } },
                { "role": "Music", "node": { "name": { "full": "Evan Call" } } }
            ] }
        });
        let e = parse_anilist(&media);
        assert_eq!(e.cast[0].role.as_deref(), Some("Main"));
        assert_eq!(e.directors, vec!["Keiichirou Saitou"]);
        assert_eq!(e.writers, vec!["Kanehito Yamada"]);
    }
}
