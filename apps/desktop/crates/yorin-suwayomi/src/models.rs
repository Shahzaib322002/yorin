//! The answers, parsed with the shared rules (`docs/SUWAYOMI.md`): the Local source dropped and sources sorted;
//! manga `url` = the server's id as text, thumbnails absolute, genres joined, status names as Tachiyomi numbers;
//! chapters newest first; pages and extension icons absolute. Each parser takes the answer's `data` object.
//!
//! [`Manga`] and [`Chapter`] carry the fields of Tachiyomi's `SManga` / `SChapter`, the shapes the desktop's manga
//! side stores (`yorin_js::models`, `yorin_db::manga::NetworkManga`).

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::server::absolute;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct About {
    pub name: String,
    pub version: String,
    pub build_type: String,
}

/// A source installed on the server. `id` is the server's id (a `LongString`); `icon_url` stays a server path.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Source {
    pub id: String,
    pub name: String,
    pub lang: String,
    pub display_name: String,
    #[serde(default)]
    pub icon_url: Option<String>,
    #[serde(default)]
    pub is_nsfw: bool,
    #[serde(default)]
    pub supports_latest: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Manga {
    /// The server's manga id as text (`"412"`).
    pub url: String,
    pub title: String,
    pub thumbnail_url: Option<String>,
    pub author: Option<String>,
    pub artist: Option<String>,
    pub description: Option<String>,
    /// Genres joined with `", "` (empties dropped; none → `None`).
    pub genre: Option<String>,
    /// Tachiyomi's status number.
    pub status: i32,
    /// The title's page on the source's site, when the server knows it.
    pub real_url: Option<String>,
    pub initialized: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MangasPage {
    pub mangas: Vec<Manga>,
    pub has_next_page: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Chapter {
    /// The server's chapter id as text (`"9002"`).
    pub url: String,
    pub name: String,
    pub chapter_number: f64,
    pub scanlator: Option<String>,
    /// Epoch milliseconds (0 when unknown).
    pub date_upload: i64,
    /// The server's order: 1 = oldest.
    pub source_order: i64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Extension {
    pub pkg_name: String,
    pub name: String,
    pub lang: String,
    pub version_name: String,
    /// Absolute on the server's base.
    pub icon_url: Option<String>,
    pub is_installed: bool,
    pub has_update: bool,
    pub is_obsolete: bool,
    pub is_nsfw: bool,
}

fn text(v: &Value) -> Option<String> {
    match v {
        Value::String(s) => Some(s.clone()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn opt_text(v: &Value) -> Option<String> {
    text(v).filter(|s| !s.trim().is_empty())
}

fn int(v: &Value) -> i64 {
    match v {
        Value::Number(n) => n.as_i64().or_else(|| n.as_f64().map(|f| f as i64)).unwrap_or(0),
        Value::String(s) => s.trim().parse().unwrap_or(0),
        _ => 0,
    }
}

fn boolean(v: &Value) -> bool {
    v.as_bool().unwrap_or(false)
}

/// Suwayomi's `MangaStatus` names as Tachiyomi's `SManga` status numbers.
pub fn status_number(name: &str) -> i32 {
    match name {
        "ONGOING" => 1,
        "COMPLETED" => 2,
        "LICENSED" => 3,
        "PUBLISHING_FINISHED" => 4,
        "CANCELLED" => 5,
        "ON_HIATUS" => 6,
        _ => 0,
    }
}

pub fn about(data: &Value) -> Option<About> {
    let a = data.get("aboutServer")?;
    Some(About {
        name: text(&a["name"])?,
        version: text(&a["version"]).unwrap_or_default(),
        build_type: text(&a["buildType"]).unwrap_or_default(),
    })
}

/// The sources, the Local source (id `"0"`) dropped, sorted by lower-cased name, then lang.
pub fn sources(data: &Value) -> Vec<Source> {
    let mut out: Vec<Source> = data["sources"]["nodes"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|s| {
            let id = text(&s["id"])?;
            if id == "0" {
                return None;
            }
            let name = text(&s["name"]).unwrap_or_default();
            Some(Source {
                display_name: text(&s["displayName"]).unwrap_or_else(|| name.clone()),
                id,
                name,
                lang: text(&s["lang"]).unwrap_or_default(),
                icon_url: opt_text(&s["iconUrl"]),
                is_nsfw: boolean(&s["isNsfw"]),
                supports_latest: boolean(&s["supportsLatest"]),
            })
        })
        .collect();
    out.sort_by(|a, b| {
        a.name
            .to_lowercase()
            .cmp(&b.name.to_lowercase())
            .then_with(|| a.lang.cmp(&b.lang))
    });
    out
}

/// One manga object (`MangaType`).
pub fn manga(m: &Value, base: &str) -> Option<Manga> {
    let url = text(&m["id"])?;
    let genres: Vec<String> = m["genre"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|g| g.as_str().map(str::trim))
        .filter(|g| !g.is_empty())
        .map(String::from)
        .collect();
    Some(Manga {
        url,
        title: text(&m["title"]).unwrap_or_default(),
        thumbnail_url: opt_text(&m["thumbnailUrl"]).and_then(|t| absolute(base, &t)),
        author: opt_text(&m["author"]),
        artist: opt_text(&m["artist"]),
        description: opt_text(&m["description"]),
        genre: (!genres.is_empty()).then(|| genres.join(", ")),
        status: status_number(m["status"].as_str().unwrap_or_default()),
        real_url: opt_text(&m["realUrl"]),
        initialized: boolean(&m["initialized"]),
    })
}

/// `fetchSourceManga`: a page of popular, latest or search results.
pub fn browse(data: &Value, base: &str) -> MangasPage {
    let r = &data["fetchSourceManga"];
    MangasPage {
        mangas: r["mangas"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|m| manga(m, base))
            .collect(),
        has_next_page: boolean(&r["hasNextPage"]),
    }
}

/// `fetchManga`: one manga's details.
pub fn manga_details(data: &Value, base: &str) -> Option<Manga> {
    manga(&data["fetchManga"]["manga"], base)
}

/// `fetchChapters`, newest first (`sourceOrder` descending).
pub fn chapters(data: &Value) -> Vec<Chapter> {
    let mut out: Vec<Chapter> = data["fetchChapters"]["chapters"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|c| {
            Some(Chapter {
                url: text(&c["id"])?,
                name: text(&c["name"]).unwrap_or_default(),
                chapter_number: c["chapterNumber"].as_f64().unwrap_or(-1.0),
                scanlator: opt_text(&c["scanlator"]),
                date_upload: int(&c["uploadDate"]),
                source_order: int(&c["sourceOrder"]),
            })
        })
        .collect();
    out.sort_by_key(|c| std::cmp::Reverse(c.source_order));
    out
}

/// `fetchChapterPages`: the page images, absolute on the base.
pub fn pages(data: &Value, base: &str) -> Vec<String> {
    data["fetchChapterPages"]["pages"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|p| p.as_str().and_then(|p| absolute(base, p)))
        .collect()
}

fn extension(e: &Value, base: &str) -> Option<Extension> {
    Some(Extension {
        pkg_name: text(&e["pkgName"])?,
        name: text(&e["name"]).unwrap_or_default(),
        lang: text(&e["lang"]).unwrap_or_default(),
        version_name: text(&e["versionName"]).unwrap_or_default(),
        icon_url: opt_text(&e["iconUrl"]).and_then(|i| absolute(base, &i)),
        is_installed: boolean(&e["isInstalled"]),
        has_update: boolean(&e["hasUpdate"]),
        is_obsolete: boolean(&e["isObsolete"]),
        is_nsfw: boolean(&e["isNsfw"]),
    })
}

/// `extensions` (a query) or `fetchExtensions` (the refresh mutation), sorted by name (case-insensitive).
pub fn extensions(data: &Value, base: &str) -> Vec<Extension> {
    let list = data["extensions"]["nodes"]
        .as_array()
        .or_else(|| data["fetchExtensions"]["extensions"].as_array());
    let mut out: Vec<Extension> = list.into_iter().flatten().filter_map(|e| extension(e, base)).collect();
    out.sort_by(|a, b| {
        a.name
            .to_lowercase()
            .cmp(&b.name.to_lowercase())
            .then_with(|| a.lang.cmp(&b.lang))
    });
    out
}
