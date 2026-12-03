//! The JSON shapes that cross the script boundary (`eu.kanade.tachiyomi.source.model` as the SDK encodes them),
//! and the typed calls the app makes. Field names are the SDK's (snake_case for SManga/SChapter).

use serde::{Deserialize, Serialize};
use serde_json::json;

use crate::{Extension, JsError};

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct SManga {
    #[serde(default)]
    pub url: String,
    #[serde(default)]
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub artist: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub author: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub description: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub genre: Option<String>,
    #[serde(default)]
    pub status: i32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub thumbnail_url: Option<String>,
    #[serde(default)]
    pub update_strategy: i32,
    #[serde(default)]
    pub initialized: bool,
}

impl SManga {
    pub fn new(url: &str, title: &str) -> Self {
        Self {
            url: url.into(),
            title: title.into(),
            ..Default::default()
        }
    }

    /// `SManga.merging` from MangaCore/Models.swift: non-empty fields of `other` win.
    pub fn merging(&self, other: &SManga) -> SManga {
        let mut m = self.clone();
        if !other.url.is_empty() {
            m.url = other.url.clone();
        }
        if !other.title.is_empty() {
            m.title = other.title.clone();
        }
        for (dst, src) in [
            (&mut m.author, &other.author),
            (&mut m.artist, &other.artist),
            (&mut m.description, &other.description),
            (&mut m.genre, &other.genre),
            (&mut m.thumbnail_url, &other.thumbnail_url),
        ] {
            if src.is_some() {
                *dst = src.clone();
            }
        }
        m.status = other.status;
        m.update_strategy = other.update_strategy;
        m.initialized = self.initialized || other.initialized;
        m
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct SChapter {
    #[serde(default)]
    pub url: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub date_upload: f64,
    #[serde(default = "minus_one")]
    pub chapter_number: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scanlator: Option<String>,
}

fn minus_one() -> f64 {
    -1.0
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Page {
    #[serde(default)]
    pub index: i32,
    #[serde(default)]
    pub url: String,
    #[serde(default)]
    pub image_url: Option<String>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MangasPage {
    #[serde(default)]
    pub mangas: Vec<SManga>,
    #[serde(default)]
    pub has_next_page: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct MangaUpdate {
    #[serde(default)]
    pub manga: SManga,
    #[serde(default)]
    pub chapters: Vec<SChapter>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct ImageRequest {
    pub url: String,
    #[serde(default)]
    pub headers: std::collections::HashMap<String, String>,
}

#[derive(Debug, Clone, Copy, Default, Serialize, Deserialize, PartialEq)]
pub struct ImageTile {
    pub sx: f64,
    pub sy: f64,
    pub sw: f64,
    pub sh: f64,
    pub dx: f64,
    pub dy: f64,
    #[serde(default)]
    pub dw: Option<f64>,
    #[serde(default)]
    pub dh: Option<f64>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct ImageTransform {
    pub width: f64,
    pub height: f64,
    pub tiles: Vec<ImageTile>,
}

/// The calls the app makes, typed (the iOS `JSSource`).
impl Extension {
    pub async fn popular(&self, source: usize, page: u32) -> Result<MangasPage, JsError> {
        self.call(source, "getPopularManga", &json!([page])).await
    }

    pub async fn latest(&self, source: usize, page: u32) -> Result<MangasPage, JsError> {
        self.call(source, "getLatestUpdates", &json!([page])).await
    }

    pub async fn search(
        &self,
        source: usize,
        page: u32,
        query: &str,
        filters: &serde_json::Value,
    ) -> Result<MangasPage, JsError> {
        let filters = if filters.is_null() { json!([]) } else { filters.clone() };
        self.call(source, "getSearchManga", &json!([page, query, filters]))
            .await
    }

    pub async fn filters(&self, source: usize) -> Result<serde_json::Value, JsError> {
        self.call(source, "getFilterList", &json!([])).await
    }

    pub async fn manga_update(
        &self,
        source: usize,
        manga: &SManga,
        chapters: &[SChapter],
        details: bool,
        fetch_chapters: bool,
    ) -> Result<MangaUpdate, JsError> {
        self.call(
            source,
            "getMangaUpdate",
            &json!([manga, chapters, details, fetch_chapters]),
        )
        .await
    }

    pub async fn page_list(&self, source: usize, chapter: &SChapter) -> Result<Vec<Page>, JsError> {
        self.call(source, "getPageList", &json!([chapter])).await
    }

    pub async fn image_url(&self, source: usize, page: &Page) -> Result<String, JsError> {
        self.call(
            source,
            "getImageUrl",
            &json!([{ "index": page.index, "url": page.url }]),
        )
        .await
    }

    pub async fn image_request(&self, source: usize, page: &Page) -> Result<ImageRequest, JsError> {
        self.call(source, "getImageRequest", &json!([page])).await
    }

    pub async fn image_transform(
        &self,
        source: usize,
        page: &Page,
        width: u32,
        height: u32,
    ) -> Result<Option<ImageTransform>, JsError> {
        self.call(source, "getImageTransform", &json!([page, width, height]))
            .await
    }
}
