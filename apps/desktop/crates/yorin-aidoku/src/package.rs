//! `.aix` packages and Aidoku source lists (iOS `AixPackage` and `AixSourceList`).

use std::io::Read;

use serde::{Deserialize, Serialize};

use crate::{error::AixError, filters::Filter, models::Listing, settings::Setting};

/// The `info` part of a package's `source.json`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct SourceInfo {
    /// Unique ID, such as `en.example`.
    pub id: String,
    pub name: String,
    #[serde(default)]
    pub alt_names: Option<Vec<String>>,
    pub version: i64,
    #[serde(default)]
    pub url: Option<String>,
    #[serde(default)]
    pub urls: Option<Vec<String>>,
    /// 0 no NSFW content, 1 some, 2 mostly.
    #[serde(default)]
    pub content_rating: Option<i64>,
    #[serde(default)]
    pub languages: Vec<String>,
    #[serde(default)]
    pub min_app_version: Option<String>,
    #[serde(default)]
    pub max_app_version: Option<String>,
}

impl SourceInfo {
    /// The site, for "Open in browser" and the `Referer` of covers.
    pub fn base_url(&self) -> Option<String> {
        self.url.clone().or_else(|| self.urls.as_ref()?.first().cloned())
    }
}

/// The `config` part of `source.json`.
#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct SourceConfig {
    /// "single" (the default) or "multi": whether several languages can be enabled at once.
    pub language_select_type: Option<String>,
    pub supports_artist_search: Option<bool>,
    pub supports_author_search: Option<bool>,
    pub supports_tag_search: Option<bool>,
    /// Offer the `info.urls` as a "url" setting.
    pub allows_base_url_select: Option<bool>,
    pub breaking_change_version: Option<i64>,
    pub hides_filters_while_searching: Option<bool>,
    pub maximum_parallel_requests: Option<i64>,
}

/// An unpacked `.aix` file: a ZIP with `Payload/source.json`, `Payload/main.wasm`, and optionally
/// `Payload/filters.json`, `Payload/settings.json` and `Payload/icon.png`.
pub struct Package {
    pub info: SourceInfo,
    pub config: SourceConfig,
    pub listings: Vec<Listing>,
    pub filters: Vec<Filter>,
    pub settings: Vec<Setting>,
    pub wasm: Vec<u8>,
    pub icon: Option<Vec<u8>>,
}

#[derive(Deserialize)]
struct SourceJson {
    info: SourceInfo,
    listings: Option<Vec<Listing>>,
    config: Option<SourceConfig>,
}

/// Package files are small; anything bigger than this is refused rather than unpacked.
const MAX_FILE: u64 = 64 * 1024 * 1024;

impl Package {
    pub fn parse(data: &[u8]) -> Result<Package, AixError> {
        let mut archive = zip::ZipArchive::new(std::io::Cursor::new(data))
            .map_err(|e| AixError::Package(format!("The package is not a ZIP file: {e}")))?;
        let mut file = |name: &str| -> Result<Option<Vec<u8>>, AixError> {
            let Ok(entry) = archive.by_name(&format!("Payload/{name}")) else {
                return Ok(None);
            };
            if entry.size() > MAX_FILE {
                return Err(AixError::Package(format!("The package's {name} is too large")));
            }
            let mut out = Vec::new();
            entry
                .take(MAX_FILE)
                .read_to_end(&mut out)
                .map_err(|e| AixError::Package(format!("The package's {name} is unreadable: {e}")))?;
            Ok(Some(out))
        };
        let missing = |name: &str| AixError::Package(format!("The package has no {name}."));
        let invalid = |name: &str, e: String| AixError::Package(format!("The package's {name} is invalid: {e}"));
        let source_json = file("source.json")?.ok_or_else(|| missing("source.json"))?;
        let wasm = file("main.wasm")?.ok_or_else(|| missing("main.wasm"))?;
        let source: SourceJson =
            serde_json::from_slice(&source_json).map_err(|e| invalid("source.json", e.to_string()))?;
        let filters = match file("filters.json")? {
            Some(d) => Filter::parse_json(&d).map_err(|e| invalid("filters.json", e))?,
            None => vec![],
        };
        let settings = match file("settings.json")? {
            Some(d) => Setting::parse_json(&d).map_err(|e| invalid("settings.json", e))?,
            None => vec![],
        };
        Ok(Package {
            info: source.info,
            config: source.config.unwrap_or_default(),
            listings: source.listings.unwrap_or_default(),
            filters,
            settings,
            wasm,
            icon: file("icon.png")?,
        })
    }
}

/// One source of an Aidoku source list (`index.min.json`): paths are relative to the list's URL.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct ListEntry {
    pub id: String,
    pub name: String,
    pub version: i64,
    #[serde(default, rename = "iconURL")]
    pub icon_url: Option<String>,
    #[serde(rename = "downloadURL")]
    pub download_url: String,
    #[serde(default)]
    pub languages: Vec<String>,
    /// 0 no NSFW content, 1 some, 2 mostly.
    #[serde(default)]
    pub content_rating: Option<i64>,
    #[serde(default, rename = "baseURL")]
    pub base_url: Option<String>,
    #[serde(default)]
    pub alt_names: Option<Vec<String>>,
}

impl ListEntry {
    /// The language the source is filed under: its only language, or "all".
    pub fn lang(&self) -> String {
        match self.languages.as_slice() {
            [one] => one.clone(),
            _ => "all".into(),
        }
    }

    pub fn is_nsfw(&self) -> bool {
        self.content_rating.unwrap_or(0) >= 2
    }

    pub fn package_url(&self, list: &str) -> Option<String> {
        resolve(list, &self.download_url)
    }

    pub fn icon_url(&self, list: &str) -> Option<String> {
        resolve(list, self.icon_url.as_deref()?)
    }
}

fn resolve(base: &str, path: &str) -> Option<String> {
    url::Url::parse(base).ok()?.join(path).ok().map(String::from)
}

/// An Aidoku source list, as built by `aidoku build`: `{"name": …, "sources": [{"id", "name", "version", "iconURL",
/// "downloadURL", "languages", "contentRating", "baseURL", …}]}`.
#[derive(Debug, Clone, PartialEq)]
pub struct SourceList {
    pub name: Option<String>,
    pub sources: Vec<ListEntry>,
}

impl SourceList {
    /// Whether `data` looks like an Aidoku list (an object with sources) rather than an extension index.
    pub fn is_aidoku_list(data: &[u8]) -> bool {
        serde_json::from_slice::<serde_json::Value>(data)
            .ok()
            .is_some_and(|v| v.get("sources").is_some_and(|s| s.is_array()))
    }

    pub fn parse(data: &[u8]) -> Result<SourceList, AixError> {
        #[derive(Deserialize)]
        struct Body {
            name: Option<String>,
            sources: Vec<serde_json::Value>,
        }
        if let Ok(body) = serde_json::from_slice::<Body>(data) {
            // Entries this host can't read (an old format, a missing field) are skipped, not fatal.
            let sources = body
                .sources
                .into_iter()
                .filter_map(|v| serde_json::from_value::<ListEntry>(v).ok())
                .collect();
            return Ok(SourceList {
                name: body.name,
                sources,
            });
        }
        let legacy = serde_json::from_slice::<Vec<serde_json::Value>>(data)
            .ok()
            .and_then(|a| a.into_iter().next())
            .is_some_and(|f| f.get("id").is_some() && f.get("file").is_some() && f.get("pkg").is_none());
        Err(AixError::Package(if legacy {
            "This is a source list for old versions of Aidoku, which this app cannot run.".into()
        } else {
            "This is not an Aidoku source list.".into()
        }))
    }
}
