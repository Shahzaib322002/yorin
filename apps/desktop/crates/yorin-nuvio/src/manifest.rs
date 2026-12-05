//! Repository manifests (`manifest.json`): the repository's name and version and its providers
//! (`docs/NUVIO_PLUGINS.md`, "Repositories"). Read as the Nuvio app reads them, a little more leniently.

use serde::Serialize;
use serde_json::Value;

use crate::MediaType;

/// Largest manifest and provider file the app downloads.
pub const MAX_MANIFEST_BYTES: usize = 1024 * 1024;
pub const MAX_PROVIDER_BYTES: usize = 4 * 1024 * 1024;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Manifest {
    pub name: String,
    pub version: Option<String>,
    pub description: Option<String>,
    pub author: Option<String>,
    /// `skystream` for the Yorin form of a SkyStream repository (`docs/CLOUDSTREAM_SKYSTREAM.md`); None for Nuvio.
    pub format: Option<String>,
    pub providers: Vec<ProviderEntry>,
}

/// One provider (`scrapers[]`) in a manifest.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ProviderEntry {
    pub id: String,
    pub name: String,
    pub description: Option<String>,
    pub version: Option<String>,
    pub author: Option<String>,
    /// `movie` and/or `tv` (`series` reads as `tv`); empty in the manifest means both.
    pub supported_types: Vec<MediaType>,
    /// `supportedTypes` says `series`: such a provider gets `"series"` instead of `"tv"` for episodes.
    pub wants_series: bool,
    /// The JavaScript file, relative to the manifest's folder (or an absolute http(s) URL); `<id>.js` when missing.
    pub filename: String,
    /// `false` keeps the provider off: the user can't turn it on (as in Nuvio).
    pub enabled: bool,
    /// The provider has settings (`onSettings()`); Yorin doesn't show them yet, so it runs with its defaults.
    pub has_settings: bool,
    pub logo: Option<String>,
    /// Languages of the content (ISO 639-1 codes as given).
    pub content_language: Vec<String>,
    /// Containers it returns (`formats`, else `supportedFormats`), informational.
    pub formats: Vec<String>,
    /// Marked by the repository as returning few results, informational.
    pub limited: bool,
    /// Platforms it only works on (`android`, `ios`, `desktop`); empty means all.
    pub supported_platforms: Vec<String>,
    /// Platforms the repository says it doesn't work on.
    pub disabled_platforms: Vec<String>,
    /// A SkyStream plugin (`filename` is its `.sky` file): the `manifest` it gets. None for Nuvio providers.
    pub skystream: Option<Value>,
}

impl ProviderEntry {
    pub fn supports(&self, kind: MediaType) -> bool {
        self.supported_types.is_empty() || self.supported_types.contains(&kind)
    }

    /// Whether the repository marks it as not working on `platform` (Yorin desktop checks `desktop`), through
    /// `disabledPlatforms` or a `supportedPlatforms` list without it.
    pub fn disabled_on(&self, platform: &str) -> bool {
        self.disabled_platforms.iter().any(|p| p.eq_ignore_ascii_case(platform))
            || (!self.supported_platforms.is_empty()
                && !self
                    .supported_platforms
                    .iter()
                    .any(|p| p.eq_ignore_ascii_case(platform)))
    }
}

#[derive(Debug, Clone, thiserror::Error, PartialEq, Eq)]
pub enum ManifestError {
    #[error("That is not a plugin repository manifest: {0}")]
    Invalid(String),
    #[error("Plugin repositories must be http or https links")]
    Scheme,
    #[error(
        "This is a CloudStream repository. CloudStream extensions are Android code made for the CloudStream app, and Yorin can't run them. Yorin runs Nuvio and SkyStream plugins."
    )]
    CloudStream,
    #[error("This repository has no plugins for movies or TV shows")]
    NoMediaPlugins,
    /// The repository could not be downloaded.
    #[error("{0}")]
    Fetch(String),
}

fn text(v: &Value, key: &str) -> Option<String> {
    match v.get(key)? {
        Value::String(s) if !s.trim().is_empty() => Some(s.trim().to_string()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn strings(v: &Value, key: &str) -> Vec<String> {
    match v.get(key) {
        Some(Value::Array(list)) => list
            .iter()
            .filter_map(|x| x.as_str())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .collect(),
        Some(Value::String(s)) if !s.trim().is_empty() => vec![s.trim().to_string()],
        _ => vec![],
    }
}

fn is_safe_id(id: &str) -> bool {
    !id.is_empty() && id.len() <= 100 && id.chars().all(|c| c.is_ascii_alphanumeric() || "-_.".contains(c))
}

impl Manifest {
    /// Parses a manifest. Providers without a usable id are left out; a repeated id keeps the first.
    pub fn parse(body: &str) -> Result<Manifest, ManifestError> {
        let v: Value = serde_json::from_str(body).map_err(|e| ManifestError::Invalid(e.to_string()))?;
        // The object form is the format; a bare array of providers (an old template) is read too.
        let list = match &v {
            Value::Array(list) => list,
            Value::Object(_) => v
                .get("scrapers")
                .and_then(Value::as_array)
                .ok_or_else(|| ManifestError::Invalid("no \"scrapers\" list".into()))?,
            _ => return Err(ManifestError::Invalid("not a JSON object".into())),
        };
        let mut providers: Vec<ProviderEntry> = vec![];
        for p in list {
            let Some(id) = text(p, "id").filter(|id| is_safe_id(id)) else {
                continue;
            };
            if providers.iter().any(|x| x.id == id) {
                continue;
            }
            let types = strings(p, "supportedTypes");
            let mut supported_types = vec![];
            for t in types.iter().filter_map(|t| MediaType::parse(t)) {
                if !supported_types.contains(&t) {
                    supported_types.push(t);
                }
            }
            let formats = strings(p, "formats");
            providers.push(ProviderEntry {
                name: text(p, "name").unwrap_or_else(|| id.clone()),
                filename: text(p, "filename").unwrap_or_else(|| format!("{id}.js")),
                id,
                description: text(p, "description"),
                version: text(p, "version"),
                author: text(p, "author"),
                supported_types,
                wants_series: types.iter().any(|t| t.eq_ignore_ascii_case("series")),
                enabled: p.get("enabled").and_then(Value::as_bool).unwrap_or(true),
                has_settings: p.get("hasSettings").and_then(Value::as_bool).unwrap_or(false),
                logo: text(p, "logo").filter(|l| l.starts_with("https://") || l.starts_with("http://")),
                content_language: strings(p, "contentLanguage"),
                formats: if formats.is_empty() {
                    strings(p, "supportedFormats")
                } else {
                    formats
                },
                limited: p.get("limited").and_then(Value::as_bool).unwrap_or(false),
                supported_platforms: strings(p, "supportedPlatforms"),
                disabled_platforms: strings(p, "disabledPlatforms"),
                skystream: p.get("skystream").filter(|v| v.is_object()).cloned(),
            });
        }
        Ok(Manifest {
            name: text(&v, "name").unwrap_or_else(|| "Plugin repository".into()),
            version: text(&v, "version"),
            description: text(&v, "description"),
            author: text(&v, "author"),
            format: text(&v, "format"),
            providers,
        })
    }
}

/// The manifest URL for what the user pasted, as Nuvio reads it: `https://` added when no scheme is given, the
/// `#fragment` dropped, `/manifest.json` appended unless the link already names a `.json` file (the query is kept).
/// GitHub `blob` page links become their raw file.
pub fn manifest_url(link: &str) -> Result<String, ManifestError> {
    let link = link.trim();
    let with_scheme = if link.contains("://") {
        link.to_string()
    } else {
        format!("https://{link}")
    };
    let mut url = url::Url::parse(&with_scheme).map_err(|_| ManifestError::Invalid("not a link".into()))?;
    if url.scheme() != "https" && url.scheme() != "http" {
        return Err(ManifestError::Scheme);
    }
    if url.host_str() == Some("github.com") {
        let parts: Vec<String> = url
            .path_segments()
            .map(|s| s.map(str::to_string).collect())
            .unwrap_or_default();
        // github.com/<owner>/<repo>/blob/<ref>/<path…> → raw.githubusercontent.com/<owner>/<repo>/<ref>/<path…>
        if parts.len() >= 5 && parts[2] == "blob" {
            let path = [&parts[..2], &parts[3..]].concat().join("/");
            url = url::Url::parse(&format!("https://raw.githubusercontent.com/{path}"))
                .map_err(|_| ManifestError::Invalid("not a link".into()))?;
        }
    }
    url.set_fragment(None);
    let path = url.path().to_string();
    if !path.to_ascii_lowercase().ends_with(".json") {
        url.set_path(&format!("{}/manifest.json", path.trim_end_matches('/')));
    }
    Ok(url.to_string())
}

/// A provider file's URL, as Nuvio builds it: an absolute http(s) `filename` stays; otherwise it goes under the
/// manifest's folder (the manifest URL without its query and without `/manifest.json`), leading slashes dropped.
pub fn provider_url(manifest_url: &str, filename: &str) -> Option<String> {
    let filename = filename.trim();
    let lower = filename.to_ascii_lowercase();
    let joined = if lower.starts_with("https://") || lower.starts_with("http://") {
        filename.to_string()
    } else {
        if filename.contains("://") || filename.split('/').any(|part| part == "..") {
            return None;
        }
        let base = manifest_url.split('?').next().unwrap_or(manifest_url);
        let base = match base.strip_suffix("/manifest.json") {
            Some(folder) => folder,
            // Another `.json` name: its folder.
            None => base.rsplit_once('/').map(|(folder, _)| folder).unwrap_or(base),
        };
        format!("{base}/{}", filename.trim_start_matches('/'))
    };
    let parsed = url::Url::parse(&joined).ok()?;
    matches!(parsed.scheme(), "https" | "http").then(|| parsed.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn links_become_manifest_urls() {
        assert_eq!(
            manifest_url("https://repo.example.test/plugins/").unwrap(),
            "https://repo.example.test/plugins/manifest.json"
        );
        assert_eq!(
            manifest_url("https://repo.example.test/plugins").unwrap(),
            "https://repo.example.test/plugins/manifest.json"
        );
        assert_eq!(
            manifest_url("https://repo.example.test/x/manifest.json#top").unwrap(),
            "https://repo.example.test/x/manifest.json"
        );
        assert_eq!(
            manifest_url("repo.example.test/p?ref=main").unwrap(),
            "https://repo.example.test/p/manifest.json?ref=main"
        );
        assert_eq!(
            manifest_url("https://github.com/someone/plugins/blob/main/manifest.json").unwrap(),
            "https://raw.githubusercontent.com/someone/plugins/main/manifest.json"
        );
        assert_eq!(
            manifest_url("ftp://repo.example.test/m.json"),
            Err(ManifestError::Scheme)
        );
    }

    #[test]
    fn provider_files_resolve_against_the_manifest() {
        let m = "https://repo.example.test/plugins/manifest.json";
        assert_eq!(
            provider_url(m, "providers/a.js").as_deref(),
            Some("https://repo.example.test/plugins/providers/a.js")
        );
        assert_eq!(
            provider_url(m, "/providers/a.js").as_deref(),
            Some("https://repo.example.test/plugins/providers/a.js")
        );
        assert_eq!(
            provider_url("https://repo.example.test/p/manifest.json?token=1", "a.js").as_deref(),
            Some("https://repo.example.test/p/a.js")
        );
        assert_eq!(
            provider_url(m, "https://cdn.example.test/b.js").as_deref(),
            Some("https://cdn.example.test/b.js")
        );
        assert_eq!(provider_url(m, "file:///etc/passwd"), None);
        assert_eq!(provider_url(m, "../../secret.js"), None);
    }

    #[test]
    fn manifests_parse_leniently() {
        let m = Manifest::parse(
            r#"{"name":"Repo","version":"1.0.0","scrapers":[
                {"id":"a","name":"A","version":"1.0.0","filename":"providers/a.js","supportedTypes":["movie","series"],
                 "enabled":true,"supportedFormats":["mkv"],"disabledPlatforms":["ios"]},
                {"id":"b","name":"B","version":"1.0.0","supportedPlatforms":["android"]},
                {"id":"a","name":"Again","version":"2","filename":"x.js"},
                {"id":"bad id!","name":"X","version":"1","filename":"x.js"},
                {"id":"c","name":"C","version":"1","filename":"c.js","enabled":false}
            ]}"#,
        )
        .unwrap();
        assert_eq!(m.providers.len(), 3);
        let a = &m.providers[0];
        assert!(a.wants_series && a.supports(MediaType::Tv) && a.supports(MediaType::Movie));
        assert_eq!(a.formats, vec!["mkv".to_string()]);
        assert!(a.disabled_on("ios") && !a.disabled_on("desktop"));
        let b = &m.providers[1];
        assert_eq!(b.filename, "b.js");
        assert!(b.disabled_on("desktop"));
        assert!(!m.providers[2].enabled);
        assert_eq!(Manifest::parse("[]").unwrap().providers.len(), 0);
        assert!(Manifest::parse(r#"{"name":"x"}"#).is_err());
    }
}
