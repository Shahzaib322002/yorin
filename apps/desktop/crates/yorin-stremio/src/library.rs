//! How Stremio titles become library entries (iOS `StremioLibrary.swift`): one synthetic source for every add-on
//! title, url `type/id`, kind tv or movie, episodes `type/videoId`. Specials (season 0) are left out.

use serde::Serialize;

use crate::{
    json,
    models::{is_imdb_id, Meta, Ref},
    routes::encode,
};

/// The key the source id is made from.
pub const SOURCE_KEY: &str = "stremio/all/1";
/// `md5("stremio/all/1")` taken as a Tachiyomi source id (first 8 bytes, big endian, sign bit cleared); the same
/// value as `yorin_backup::STREMIO_SOURCE_ID`.
pub const SOURCE_ID: i64 = 8_425_771_932_667_600_381;

/// Computes [`SOURCE_ID`] (checked in tests).
pub fn source_id() -> i64 {
    use md5::{Digest, Md5};
    let d = Md5::digest(SOURCE_KEY.as_bytes());
    let mut b = [0u8; 8];
    b.copy_from_slice(&d[..8]);
    (u64::from_be_bytes(b) & i64::MAX as u64) as i64
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Tv,
    Movie,
}

/// A library episode built from a meta. `url` is `type/videoId`.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Episode {
    pub url: String,
    pub number: f64,
    /// `None` for a movie.
    pub season: Option<i64>,
    pub title: Option<String>,
    pub thumbnail: Option<String>,
    pub overview: Option<String>,
    pub released_ms: Option<i64>,
    pub rating: Option<f64>,
}

impl Episode {
    /// The video to ask stream and subtitle add-ons for.
    pub fn reference(&self) -> Option<Ref> {
        Ref::parse(&self.url)
    }
}

pub fn entry_url(kind: &str, id: &str) -> String {
    Ref::new(kind, id).url()
}

pub fn meta_entry_url(meta: &Meta) -> String {
    entry_url(&meta.kind, &meta.id)
}

/// `movie` → movie; `series` (and anything else) → tv.
pub fn kind_for_type(kind: &str) -> Kind {
    if kind == "movie" {
        Kind::Movie
    } else {
        Kind::Tv
    }
}

/// Series: every non-special video in (season, episode, release) order. Movies: one episode
/// `movie/<defaultVideoId or id>`, number 1, no season.
pub fn episodes(meta: &Meta) -> Vec<Episode> {
    if meta.is_movie() || meta.videos.is_empty() {
        let vid = meta.movie_video_id();
        let video = meta.videos.iter().find(|v| v.id == vid);
        return vec![Episode {
            url: Ref::new(&meta.kind, &vid).url(),
            number: 1.0,
            season: None,
            title: Some(meta.name.clone()),
            thumbnail: video
                .and_then(|v| v.thumbnail.clone())
                .or_else(|| meta.background.clone()),
            overview: meta.description.clone(),
            released_ms: video
                .and_then(|v| v.released_ms)
                .or_else(|| json::date_ms(meta.released.as_deref())),
            rating: None,
        }];
    }
    let mut sorted: Vec<_> = meta.videos.iter().filter(|v| v.season.unwrap_or(1) > 0).collect();
    sorted.sort_by_key(|v| {
        (
            v.season.unwrap_or(1),
            v.episode.unwrap_or(i64::MAX),
            v.released_ms.unwrap_or(0),
        )
    });
    sorted
        .into_iter()
        .enumerate()
        .map(|(i, v)| Episode {
            url: Ref::new(&meta.kind, &v.id).url(),
            number: v.episode.unwrap_or(i as i64 + 1) as f64,
            season: Some(v.season.unwrap_or(1)),
            title: v.title.clone(),
            thumbnail: v.thumbnail.clone(),
            overview: v.overview.clone(),
            released_ms: v.released_ms,
            rating: v.rating,
        })
        .collect()
}

/// The IMDb id in an entry or episode url (`series/tt0944947:1:2` → tt0944947); `None` else.
pub fn imdb_id_from_url(url: &str) -> Option<String> {
    let r = Ref::parse(url)?;
    let head = r.id.split(':').next().unwrap_or(&r.id);
    is_imdb_id(head).then(|| head.to_string())
}

/// Share and "Open on web": the IMDb page when there is an IMDb id, else Stremio Web's page.
pub fn web_url(entry_url: &str, imdb_id: Option<&str>) -> String {
    if let Some(imdb) = imdb_id.map(str::to_string).or_else(|| imdb_id_from_url(entry_url)) {
        return format!("https://www.imdb.com/title/{imdb}/");
    }
    let r = Ref::parse(entry_url);
    format!(
        "https://web.stremio.com/#/detail/{}/{}",
        r.as_ref().map(|r| r.kind.as_str()).unwrap_or(""),
        encode(r.as_ref().map(|r| r.id.as_str()).unwrap_or(""))
    )
}

/// The external ids an entry gets: `imdb`, `tmdb` (Cinemeta's moviedb_id) and `stremio:<type>` → id.
pub fn external_ids(meta: &Meta) -> Vec<(String, String)> {
    let mut ids = vec![];
    if let Some(imdb) = &meta.imdb_id {
        ids.push(("imdb".into(), imdb.clone()));
    }
    if let Some(tmdb) = meta.tmdb_id {
        ids.push(("tmdb".into(), tmdb.to_string()));
    }
    ids.push((format!("stremio:{}", meta.kind), meta.id.clone()));
    ids
}
