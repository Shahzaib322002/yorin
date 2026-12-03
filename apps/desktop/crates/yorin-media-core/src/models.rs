//! Stream, subtitle and skip models (iOS `MediaModels.swift`).

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

/// How a stream is packaged. `Unknown` streams are still tried; only MKV needs a dedicated engine.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum StreamContainer {
    Hls,
    Mp4,
    Mkv,
    Unknown,
}

impl StreamContainer {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Hls => "hls",
            Self::Mp4 => "mp4",
            Self::Mkv => "mkv",
            Self::Unknown => "unknown",
        }
    }

    /// `hls` / `mp4` / `mkv`; anything else is `Unknown`.
    pub fn parse(raw: &str) -> Self {
        match raw.to_ascii_lowercase().as_str() {
            "hls" => Self::Hls,
            "mp4" => Self::Mp4,
            "mkv" => Self::Mkv,
            _ => Self::Unknown,
        }
    }

    /// Guesses the container from the URL path (query and fragment ignored): the last path segment's extension
    /// first, then any `.m3u8` anywhere in the path.
    pub fn sniff(url: &str) -> Self {
        let path = url_path(url).to_lowercase();
        let last = path.rsplit('/').next().unwrap_or("");
        if let Some(dot) = last.rfind('.') {
            match &last[dot + 1..] {
                "m3u8" | "m3u" => return Self::Hls,
                "mp4" | "m4v" | "mov" => return Self::Mp4,
                "mkv" => return Self::Mkv,
                _ => {}
            }
        }
        if path.contains(".m3u8") {
            Self::Hls
        } else {
            Self::Unknown
        }
    }
}

/// The path part of a URL string without query, fragment, scheme or host. Empty when there is no path.
pub(crate) fn url_path(url: &str) -> &str {
    let rest = match url.find(['?', '#']) {
        Some(cut) => &url[..cut],
        None => url,
    };
    let Some(scheme) = rest.find("://") else {
        return rest;
    };
    let rest = &rest[scheme + 3..];
    match rest.find('/') {
        Some(slash) => &rest[slash..],
        None => "",
    }
}

/// Which audio a stream carries, as the source labels it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum StreamKind {
    Sub,
    Dub,
    Raw,
    #[default]
    Unknown,
}

impl StreamKind {
    pub fn parse(raw: Option<&str>) -> Self {
        match raw.unwrap_or("").to_ascii_lowercase().as_str() {
            "sub" => Self::Sub,
            "dub" => Self::Dub,
            "raw" => Self::Raw,
            _ => Self::Unknown,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::Sub => "sub",
            Self::Dub => "dub",
            Self::Raw => "raw",
            Self::Unknown => "unknown",
        }
    }
}

/// A subtitle track offered alongside a stream (or found by an add-on).
#[derive(Debug, Clone, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SubtitleRef {
    pub url: String,
    pub label: String,
    /// Language code as the provider gave it (ISO 639-1/639-2) or a site's label, when known.
    pub lang: Option<String>,
    /// `vtt`, `srt` or `ass` when the source said; `None` means sniff it.
    pub format: Option<String>,
    pub is_default: Option<bool>,
}

impl SubtitleRef {
    pub fn new(url: impl Into<String>, label: impl Into<String>, lang: Option<String>) -> Self {
        Self {
            url: url.into(),
            label: label.into(),
            lang,
            format: None,
            is_default: None,
        }
    }
}

/// The kinds of skippable interval AniSkip (and sources) report.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum SkipType {
    #[serde(rename = "op")]
    Op,
    #[serde(rename = "ed")]
    Ed,
    #[serde(rename = "mixed-op")]
    MixedOp,
    #[serde(rename = "mixed-ed")]
    MixedEd,
    #[serde(rename = "recap")]
    Recap,
}

impl SkipType {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Op => "op",
            Self::Ed => "ed",
            Self::MixedOp => "mixed-op",
            Self::MixedEd => "mixed-ed",
            Self::Recap => "recap",
        }
    }

    /// The raw value (`op`, `mixed-ed`…), exactly; use [`crate::skip::classify`] for provider strings.
    pub fn from_raw(raw: &str) -> Option<Self> {
        Some(match raw {
            "op" => Self::Op,
            "ed" => Self::Ed,
            "mixed-op" => Self::MixedOp,
            "mixed-ed" => Self::MixedEd,
            "recap" => Self::Recap,
            _ => return None,
        })
    }
}

/// One skippable interval, in milliseconds.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SkipSegment {
    #[serde(rename = "type")]
    pub kind: SkipType,
    pub start_ms: i64,
    pub end_ms: i64,
}

impl SkipSegment {
    pub fn new(kind: SkipType, start_ms: i64, end_ms: i64) -> Self {
        Self { kind, start_ms, end_ms }
    }
}

/// One playable stream (a media source's `getVideoSources` entry, or a Stremio stream).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaStream {
    pub url: String,
    pub quality: Option<String>,
    pub label: Option<String>,
    pub container: StreamContainer,
    pub headers: BTreeMap<String, String>,
    pub kind: StreamKind,
    pub audio_lang: Option<String>,
    pub subtitles: Vec<SubtitleRef>,
    pub skips: Vec<SkipSegment>,
}

impl MediaStream {
    /// A stream whose container is guessed from the URL.
    pub fn new(url: impl Into<String>) -> Self {
        let url = url.into();
        Self {
            container: StreamContainer::sniff(&url),
            url,
            quality: None,
            label: None,
            headers: BTreeMap::new(),
            kind: StreamKind::Unknown,
            audio_lang: None,
            subtitles: vec![],
            skips: vec![],
        }
    }
}
