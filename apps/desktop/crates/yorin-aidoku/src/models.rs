//! The values that cross the WebAssembly boundary, laid out as the aidoku-rs bindings (MIT) declare them (iOS
//! `AixModels.swift`). Field order is the wire order: postcard has no field names.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::postcard::{Failure, Reader, Writer};

type R<T> = Result<T, Failure>;

/// `aidoku::Manga`.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Manga {
    pub key: String,
    pub title: String,
    pub cover: Option<String>,
    pub artists: Option<Vec<String>>,
    pub authors: Option<Vec<String>>,
    pub description: Option<String>,
    pub url: Option<String>,
    pub tags: Option<Vec<String>>,
    /// 0 unknown, 1 ongoing, 2 completed, 3 cancelled, 4 hiatus.
    pub status: u64,
    /// 0 unknown, 1 safe, 2 suggestive, 3 NSFW.
    pub content_rating: u64,
    pub viewer: u64,
    /// 0 always, 1 never.
    pub update_strategy: u64,
    pub next_update_time: Option<i64>,
    pub chapters: Option<Vec<Chapter>>,
}

impl Manga {
    pub fn new(key: &str, title: &str) -> Self {
        Self {
            key: key.into(),
            title: title.into(),
            ..Default::default()
        }
    }

    pub fn encode(&self, w: &mut Writer) {
        w.string(&self.key);
        w.string(&self.title);
        w.opt_string(self.cover.as_ref());
        w.opt_strings(self.artists.as_ref());
        w.opt_strings(self.authors.as_ref());
        w.opt_string(self.description.as_ref());
        w.opt_string(self.url.as_ref());
        w.opt_strings(self.tags.as_ref());
        w.varint(self.status);
        w.varint(self.content_rating);
        w.varint(self.viewer);
        w.varint(self.update_strategy);
        w.optional(self.next_update_time.as_ref(), |w, v| w.int(*v));
        w.optional(self.chapters.as_ref(), |w, cs| {
            w.varint(cs.len() as u64);
            for c in cs {
                c.encode(w);
            }
        });
    }

    pub fn decode(r: &mut Reader) -> R<Self> {
        Ok(Self {
            key: r.string()?,
            title: r.string()?,
            cover: r.opt_string()?,
            artists: r.opt_strings()?,
            authors: r.opt_strings()?,
            description: r.opt_string()?,
            url: r.opt_string()?,
            tags: r.opt_strings()?,
            status: r.varint()?,
            content_rating: r.varint()?,
            viewer: r.varint()?,
            update_strategy: r.varint()?,
            next_update_time: r.optional(|r| r.int())?,
            chapters: r.optional(|r| r.array(Chapter::decode))?,
        })
    }
}

/// `aidoku::Chapter`.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Chapter {
    pub key: String,
    pub title: Option<String>,
    pub chapter_number: Option<f32>,
    pub volume_number: Option<f32>,
    /// Seconds since 1970.
    pub date_uploaded: Option<i64>,
    pub scanlators: Option<Vec<String>>,
    pub url: Option<String>,
    pub language: Option<String>,
    pub thumbnail: Option<String>,
    pub locked: bool,
}

impl Chapter {
    pub fn new(key: &str) -> Self {
        Self {
            key: key.into(),
            ..Default::default()
        }
    }

    pub fn encode(&self, w: &mut Writer) {
        w.string(&self.key);
        w.opt_string(self.title.as_ref());
        w.optional(self.chapter_number.as_ref(), |w, v| w.f32(*v));
        w.optional(self.volume_number.as_ref(), |w, v| w.f32(*v));
        w.optional(self.date_uploaded.as_ref(), |w, v| w.int(*v));
        w.opt_strings(self.scanlators.as_ref());
        w.opt_string(self.url.as_ref());
        w.opt_string(self.language.as_ref());
        w.opt_string(self.thumbnail.as_ref());
        w.bool(self.locked);
    }

    pub fn decode(r: &mut Reader) -> R<Self> {
        Ok(Self {
            key: r.string()?,
            title: r.opt_string()?,
            chapter_number: r.optional(|r| r.f32())?,
            volume_number: r.optional(|r| r.f32())?,
            date_uploaded: r.optional(|r| r.int())?,
            scanlators: r.opt_strings()?,
            url: r.opt_string()?,
            language: r.opt_string()?,
            thumbnail: r.opt_string()?,
            locked: r.bool()?,
        })
    }
}

/// `aidoku::MangaPageResult`.
#[derive(Debug, Clone, Default)]
pub struct MangaPage {
    pub entries: Vec<Manga>,
    pub has_next_page: bool,
}

impl MangaPage {
    pub fn decode(r: &mut Reader) -> R<Self> {
        Ok(Self {
            entries: r.array(Manga::decode)?,
            has_next_page: r.bool()?,
        })
    }
}

/// `aidoku::PageContent`.
#[derive(Debug, Clone, PartialEq)]
pub enum PageContent {
    Url(String, Option<BTreeMap<String, String>>),
    Text(String),
    /// A descriptor of an image the source drew.
    Image(i32),
    Zip {
        url: String,
        path: String,
    },
}

/// `aidoku::Page`.
#[derive(Debug, Clone, PartialEq)]
pub struct Page {
    pub content: PageContent,
    pub thumbnail: Option<String>,
    pub description: Option<String>,
}

impl Page {
    pub fn decode(r: &mut Reader) -> R<Self> {
        let content = match r.varint()? {
            0 => PageContent::Url(r.string()?, r.optional(|r| r.map())?),
            1 => PageContent::Text(r.string()?),
            2 => PageContent::Image(r.i32()?),
            3 => PageContent::Zip {
                url: r.string()?,
                path: r.string()?,
            },
            other => return Err(Failure(format!("Unknown page content {other}"))),
        };
        let thumbnail = r.opt_string()?;
        let _has_description = r.bool()?;
        let description = r.opt_string()?;
        Ok(Self {
            content,
            thumbnail,
            description,
        })
    }
}

/// `aidoku::Listing`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Listing {
    pub id: String,
    pub name: String,
    /// 0 grid, 1 list.
    pub kind: i64,
}

impl Listing {
    pub fn decode(r: &mut Reader) -> R<Self> {
        Ok(Self {
            id: r.string()?,
            name: r.string()?,
            kind: r.varint()? as i64,
        })
    }

    pub fn encode(&self, w: &mut Writer) {
        w.string(&self.id);
        w.string(&self.name);
        w.varint(self.kind as u64);
    }
}

impl<'de> Deserialize<'de> for Listing {
    fn deserialize<D: serde::Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        #[derive(Deserialize)]
        struct Raw {
            id: Option<String>,
            name: Option<String>,
            kind: Option<i64>,
        }
        let raw = Raw::deserialize(d)?;
        // Either may be left out; each defaults to the other.
        let label = raw
            .id
            .clone()
            .or(raw.name.clone())
            .ok_or_else(|| serde::de::Error::custom("No id or name"))?;
        Ok(Listing {
            id: raw.id.unwrap_or_else(|| label.clone()),
            name: raw.name.unwrap_or(label),
            kind: raw.kind.unwrap_or(0),
        })
    }
}

/// `aidoku::FilterValue`: one filter's state, sent with a search.
#[derive(Debug, Clone, PartialEq)]
pub enum FilterValue {
    Text {
        id: String,
        value: String,
    },
    Sort {
        id: String,
        index: i32,
        ascending: bool,
    },
    /// `value` is 1 for included, 0 for excluded.
    Check {
        id: String,
        value: i32,
    },
    Select {
        id: String,
        value: String,
    },
    MultiSelect {
        id: String,
        included: Vec<String>,
        excluded: Vec<String>,
    },
    Range {
        id: String,
        from: Option<f32>,
        to: Option<f32>,
    },
}

impl FilterValue {
    pub fn encode(&self, w: &mut Writer) {
        match self {
            FilterValue::Text { id, value } => {
                w.varint(0);
                w.string(id);
                w.string(value);
            }
            FilterValue::Sort { id, index, ascending } => {
                w.varint(1);
                w.string(id);
                w.int(*index as i64);
                w.bool(*ascending);
            }
            FilterValue::Check { id, value } => {
                w.varint(2);
                w.string(id);
                w.int(*value as i64);
            }
            FilterValue::Select { id, value } => {
                w.varint(3);
                w.string(id);
                w.string(value);
            }
            FilterValue::MultiSelect { id, included, excluded } => {
                w.varint(4);
                w.string(id);
                w.strings(included);
                w.strings(excluded);
            }
            FilterValue::Range { id, from, to } => {
                w.varint(5);
                w.string(id);
                w.optional(from.as_ref(), |w, v| w.f32(*v));
                w.optional(to.as_ref(), |w, v| w.f32(*v));
            }
        }
    }
}

/// `aidoku::ImageResponse`: what `process_page_image` receives.
pub struct ImageResponse {
    pub code: u16,
    pub headers: BTreeMap<String, String>,
    pub request_url: Option<String>,
    pub request_headers: BTreeMap<String, String>,
    pub image: i32,
}

impl ImageResponse {
    pub fn encode(&self, w: &mut Writer) {
        w.varint(self.code as u64);
        w.map(&self.headers);
        w.opt_string(self.request_url.as_ref());
        w.map(&self.request_headers);
        w.int(self.image as i64);
    }
}
