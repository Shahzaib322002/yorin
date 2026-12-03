//! Catalog, meta, stream and subtitle responses (iOS `StremioModels.swift`). Parsers skip entries they can't use.

use std::collections::{BTreeMap, HashSet};

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::json::{self, Obj};

/// A catalog entry (`metas[]`): enough for a poster and to open the show page.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MetaPreview {
    pub id: String,
    #[serde(rename = "type")]
    pub kind: String,
    pub name: String,
    pub poster: Option<String>,
    pub background: Option<String>,
    pub logo: Option<String>,
    pub description: Option<String>,
    pub release_info: Option<String>,
    /// Out of 10; `None` when missing or zero.
    pub imdb_rating: Option<f64>,
    pub genres: Vec<String>,
}

impl MetaPreview {
    /// The first year in `release_info` ("2008–2013", "2010").
    pub fn year(&self) -> Option<i64> {
        json::year(self.release_info.as_deref())
    }

    pub fn reference(&self) -> Ref {
        Ref::new(&self.kind, &self.id)
    }
}

/// An episode (or a movie's video) in a meta's `videos`.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Video {
    pub id: String,
    pub title: Option<String>,
    pub season: Option<i64>,
    pub episode: Option<i64>,
    pub released_ms: Option<i64>,
    pub thumbnail: Option<String>,
    pub overview: Option<String>,
    pub rating: Option<f64>,
}

/// A meta link (`links[]`): IMDb, genres, cast, share.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct MetaLink {
    pub name: String,
    pub category: String,
    pub url: String,
}

/// A full `meta`.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Meta {
    pub id: String,
    #[serde(rename = "type")]
    pub kind: String,
    pub name: String,
    pub poster: Option<String>,
    pub background: Option<String>,
    pub logo: Option<String>,
    pub description: Option<String>,
    pub release_info: Option<String>,
    /// The `released` date as given (ISO 8601).
    pub released: Option<String>,
    pub runtime: Option<String>,
    pub imdb_rating: Option<f64>,
    pub genres: Vec<String>,
    pub cast: Vec<String>,
    pub directors: Vec<String>,
    pub writers: Vec<String>,
    pub country: Option<String>,
    pub awards: Option<String>,
    pub status: Option<String>,
    pub imdb_id: Option<String>,
    /// Cinemeta's `moviedb_id`.
    pub tmdb_id: Option<i64>,
    pub videos: Vec<Video>,
    pub links: Vec<MetaLink>,
    /// YouTube ids of trailers (`trailerStreams[].ytId`, else `trailers[].source`).
    pub trailers: Vec<String>,
    /// `behaviorHints.defaultVideoId`: a movie's one playable video.
    pub default_video_id: Option<String>,
}

impl Meta {
    pub fn year(&self) -> Option<i64> {
        json::year(self.release_info.as_deref())
    }

    pub fn is_movie(&self) -> bool {
        self.kind == "movie"
    }

    /// The video a movie plays: `default_video_id`, its only video, else the meta id.
    pub fn movie_video_id(&self) -> String {
        self.default_video_id.clone().unwrap_or_else(|| {
            if self.videos.len() == 1 {
                self.videos[0].id.clone()
            } else {
                self.id.clone()
            }
        })
    }

    pub fn trailer_urls(&self) -> Vec<String> {
        self.trailers.iter().map(|t| crate::streams::youtube_url(t)).collect()
    }
}

/// A subtitle track from a subtitles add-on or a stream.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Subtitle {
    pub id: Option<String>,
    pub url: String,
    pub lang: Option<String>,
}

/// A stream as an add-on returned it; `streams::map` decides what the app can do with it.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Stream {
    pub url: Option<String>,
    pub yt_id: Option<String>,
    pub external_url: Option<String>,
    pub info_hash: Option<String>,
    /// The file of the torrent to play (`fileIdx`).
    pub file_idx: Option<i64>,
    /// Torrent peer sources: `tracker:<url>`, `dht:<hash>`.
    pub sources: Vec<String>,
    pub name: Option<String>,
    pub title: Option<String>,
    pub description: Option<String>,
    /// `behaviorHints.proxyHeaders.request`.
    pub headers: BTreeMap<String, String>,
    pub not_web_ready: bool,
    pub binge_group: Option<String>,
    pub filename: Option<String>,
    pub video_size: Option<i64>,
    pub video_hash: Option<String>,
    pub subtitles: Vec<Subtitle>,
}

/// `type/id`: how Stremio entries (and episodes, with a video id) are stored in the library.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Ref {
    #[serde(rename = "type")]
    pub kind: String,
    pub id: String,
}

impl Ref {
    pub fn new(kind: &str, id: &str) -> Self {
        Self {
            kind: kind.into(),
            id: id.into(),
        }
    }

    pub fn url(&self) -> String {
        format!("{}/{}", self.kind, self.id)
    }

    /// Splits at the first `/`; ids may hold `:` and further `/`.
    pub fn parse(url: &str) -> Option<Ref> {
        let slash = url.find('/')?;
        if slash == 0 || slash + 1 >= url.len() {
            return None;
        }
        Some(Ref::new(&url[..slash], &url[slash + 1..]))
    }
}

fn positive(v: Option<f64>) -> Option<f64> {
    v.filter(|v| *v > 0.0)
}

/// `tt` followed by digits only.
pub fn is_imdb_id(id: &str) -> bool {
    id.len() > 2 && id.starts_with("tt") && id[2..].bytes().all(|b| b.is_ascii_digit())
}

/// Catalog `metas[]`, duplicates by id dropped.
pub fn parse_catalog(data: &[u8]) -> Vec<MetaPreview> {
    let root = json::object(data);
    let mut seen = HashSet::new();
    json::objects(root.as_ref(), "metas")
        .into_iter()
        .filter_map(parse_preview)
        .filter(|p| seen.insert(p.id.clone()))
        .collect()
}

pub fn parse_preview(obj: &Obj) -> Option<MetaPreview> {
    let id = json::text(obj, "id").or_else(|| json::text(obj, "imdb_id"))?;
    let name = json::text(obj, "name")?;
    let genres = json::list(obj, "genres");
    Some(MetaPreview {
        id,
        kind: json::text(obj, "type").unwrap_or_else(|| "movie".into()),
        name,
        poster: json::text(obj, "poster"),
        background: json::text(obj, "background"),
        logo: json::text(obj, "logo"),
        description: json::text(obj, "description"),
        release_info: json::text(obj, "releaseInfo").or_else(|| json::text(obj, "year")),
        imdb_rating: positive(json::number(obj, "imdbRating")),
        genres: if genres.is_empty() {
            json::list(obj, "genre")
        } else {
            genres
        },
    })
}

/// The `meta` object, or `None` when missing or without an id.
pub fn parse_meta(data: &[u8]) -> Option<Meta> {
    let root = json::object(data)?;
    let obj = json::child(&root, "meta")?;
    let id = json::text(obj, "id").or_else(|| json::text(obj, "imdb_id"))?;
    let links: Vec<MetaLink> = json::objects(Some(obj), "links")
        .into_iter()
        .filter_map(|l| {
            Some(MetaLink {
                name: json::text(l, "name")?,
                category: json::text(l, "category").unwrap_or_default(),
                url: json::text(l, "url")?,
            })
        })
        .collect();
    let linked = |category: &str| -> Vec<String> {
        links
            .iter()
            .filter(|l| l.category.eq_ignore_ascii_case(category))
            .map(|l| l.name.clone())
            .collect()
    };
    let list_or_links = |keys: &[&str], category: &str| -> Vec<String> {
        for key in keys {
            let v = json::list(obj, key);
            if !v.is_empty() {
                return v;
            }
        }
        linked(category)
    };
    let imdb = json::text(obj, "imdb_id").or_else(|| is_imdb_id(&id).then(|| id.clone()));
    Some(Meta {
        kind: json::text(obj, "type").unwrap_or_else(|| "movie".into()),
        name: json::text(obj, "name").unwrap_or_else(|| id.clone()),
        poster: json::text(obj, "poster"),
        background: json::text(obj, "background"),
        logo: json::text(obj, "logo"),
        description: json::text(obj, "description"),
        release_info: json::text(obj, "releaseInfo").or_else(|| json::text(obj, "year")),
        released: json::text(obj, "released"),
        runtime: json::text(obj, "runtime"),
        imdb_rating: positive(json::number(obj, "imdbRating")),
        genres: list_or_links(&["genres", "genre"], "genres"),
        cast: list_or_links(&["cast"], "cast"),
        directors: list_or_links(&["director"], "directors"),
        writers: list_or_links(&["writer"], "writers"),
        country: json::text(obj, "country"),
        awards: json::text(obj, "awards"),
        status: json::text(obj, "status"),
        imdb_id: imdb,
        tmdb_id: json::int(obj, "moviedb_id"),
        videos: json::objects(Some(obj), "videos")
            .into_iter()
            .filter_map(video)
            .collect(),
        trailers: trailer_ids(obj),
        default_video_id: json::child(obj, "behaviorHints").and_then(|h| json::text(h, "defaultVideoId")),
        links,
        id,
    })
}

fn trailer_ids(obj: &Obj) -> Vec<String> {
    let mut t: Vec<String> = json::objects(Some(obj), "trailerStreams")
        .into_iter()
        .filter_map(|o| json::text(o, "ytId"))
        .collect();
    if t.is_empty() {
        t = json::objects(Some(obj), "trailers")
            .into_iter()
            .filter_map(|o| json::text(o, "source"))
            .collect();
    }
    let mut seen = HashSet::new();
    t.retain(|x| seen.insert(x.clone()));
    t
}

fn video(obj: &Obj) -> Option<Video> {
    Some(Video {
        id: json::text(obj, "id")?,
        title: json::text(obj, "name").or_else(|| json::text(obj, "title")),
        season: json::int(obj, "season"),
        episode: json::int(obj, "episode").or_else(|| json::int(obj, "number")),
        released_ms: json::date_ms(
            json::text(obj, "released")
                .or_else(|| json::text(obj, "firstAired"))
                .as_deref(),
        ),
        thumbnail: json::text(obj, "thumbnail"),
        overview: json::text(obj, "overview").or_else(|| json::text(obj, "description")),
        rating: positive(json::number(obj, "rating")),
    })
}

/// `streams[]`; entries with none of url, ytId, externalUrl or infoHash are dropped.
pub fn parse_streams(data: &[u8]) -> Vec<Stream> {
    let root = json::object(data);
    json::objects(root.as_ref(), "streams")
        .into_iter()
        .filter_map(stream)
        .collect()
}

fn stream(obj: &Obj) -> Option<Stream> {
    let hints = json::child(obj, "behaviorHints");
    let hint_text = |k: &str| hints.and_then(|h| json::text(h, k));
    let headers: BTreeMap<String, String> = hints
        .and_then(|h| json::child(h, "proxyHeaders"))
        .and_then(|p| json::child(p, "request"))
        .map(|r| {
            r.iter()
                .filter_map(|(k, v)| v.as_str().map(|v| (k.clone(), v.to_string())))
                .collect()
        })
        .unwrap_or_default();
    let s = Stream {
        url: json::text(obj, "url"),
        yt_id: json::text(obj, "ytId"),
        external_url: json::text(obj, "externalUrl"),
        info_hash: json::text(obj, "infoHash"),
        file_idx: json::int(obj, "fileIdx"),
        sources: json::strings(obj, "sources").unwrap_or_default(),
        name: json::text(obj, "name"),
        title: json::text(obj, "title"),
        description: json::text(obj, "description"),
        headers,
        not_web_ready: hints.and_then(|h| json::boolean(h, "notWebReady")).unwrap_or(false),
        binge_group: hint_text("bingeGroup"),
        filename: hint_text("filename"),
        video_size: hints.and_then(|h| json::int(h, "videoSize")),
        video_hash: hint_text("videoHash"),
        subtitles: subtitle_list(obj.get("subtitles")),
    };
    (s.url.is_some() || s.yt_id.is_some() || s.external_url.is_some() || s.info_hash.is_some()).then_some(s)
}

/// `subtitles[]`, entries without a url and repeated urls dropped.
pub fn parse_subtitles(data: &[u8]) -> Vec<Subtitle> {
    subtitle_list(json::object(data).as_ref().and_then(|o| o.get("subtitles")))
}

fn subtitle_list(value: Option<&Value>) -> Vec<Subtitle> {
    let mut seen = HashSet::new();
    value
        .and_then(Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(Value::as_object)
                .filter_map(|o| {
                    let url = json::text(o, "url")?;
                    seen.insert(url.clone()).then(|| Subtitle {
                        id: json::text(o, "id"),
                        url,
                        lang: json::text(o, "lang"),
                    })
                })
                .collect()
        })
        .unwrap_or_default()
}
