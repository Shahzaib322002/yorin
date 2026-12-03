//! Media repositories (`MediaRepoIndex.swift`): our `media.json` (an array of `kind: "media"` entries, sha256
//! enforced, updates when `versionCode` grows) and Zangetsu provider repos (`{sources: […]}`: `file`/`logo` resolve
//! against the manifest URL, semver versions, trust on first use unless a `sha256` is listed).

use serde::{Deserialize, Serialize};
use serde_json::Value;
use url::Url;

use crate::{media_source_id, MediaError, MEDIA_API};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum RepoFormat {
    Shiori,
    Zangetsu,
}

impl RepoFormat {
    pub fn as_str(self) -> &'static str {
        match self {
            RepoFormat::Shiori => "shiori",
            RepoFormat::Zangetsu => "zangetsu",
        }
    }
}

/// One source a repository offers.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RepoEntry {
    pub repository: String,
    pub format: RepoFormat,
    /// `__SOURCE_ID`, stable across versions.
    pub script_id: String,
    pub name: String,
    pub lang: String,
    pub types: Vec<String>,
    pub pkg: Option<String>,
    pub version: String,
    pub version_code: Option<i64>,
    pub script_url: String,
    pub sha256: Option<String>,
    pub icon_url: Option<String>,
    pub nsfw: bool,
    pub media_api: i64,
    pub base_url: Option<String>,
    pub has_settings: bool,
}

impl RepoEntry {
    pub fn id(&self) -> i64 {
        media_source_id(&self.repository, &self.script_id)
    }

    pub fn is_verified(&self) -> bool {
        self.format == RepoFormat::Shiori
    }

    pub fn is_supported(&self) -> bool {
        self.media_api <= MEDIA_API
    }

    /// Whether this entry is a newer version than `installed` of the same source.
    pub fn is_newer_than(&self, installed: &RepoEntry) -> bool {
        if let (Some(code), Some(current), RepoFormat::Shiori) =
            (self.version_code, installed.version_code, self.format)
        {
            return code > current;
        }
        SemVer::parse(&self.version) > SemVer::parse(&installed.version)
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct RepoIndex {
    pub repository: String,
    pub format: RepoFormat,
    pub name: String,
    pub entries: Vec<RepoEntry>,
}

fn text(v: &Value, key: &str) -> Option<String> {
    match v.get(key)? {
        Value::String(s) if !s.is_empty() => Some(s.clone()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn resolve(base: &Url, path: &str) -> Option<String> {
    base.join(path).ok().map(|u| u.to_string())
}

fn types(v: Option<&Value>) -> Vec<String> {
    match v {
        Some(Value::String(s)) if !s.is_empty() => vec![s.clone()],
        Some(Value::Array(a)) => {
            let list: Vec<String> = a.iter().filter_map(|x| x.as_str().map(str::to_string)).collect();
            if list.is_empty() {
                vec!["anime".into()]
            } else {
                list
            }
        }
        _ => vec!["anime".into()],
    }
}

/// Reads either repository format.
pub fn parse(data: &[u8], repository: &str) -> Result<RepoIndex, MediaError> {
    let json: Value =
        serde_json::from_slice(data).map_err(|_| MediaError::Repository("The repository index is not JSON.".into()))?;
    let base = Url::parse(repository).map_err(|_| MediaError::Repository(format!("Invalid URL {repository}")))?;
    if let Some(array) = json.as_array() {
        let media: Vec<&Value> = array
            .iter()
            .filter(|e| e.get("kind").and_then(Value::as_str) == Some("media"))
            .collect();
        if !array.is_empty() && media.is_empty() {
            return Err(MediaError::Repository(
                "This is a manga extension index, not a media repository.".into(),
            ));
        }
        let entries = media
            .into_iter()
            .map(|e| shiori_entry(e, repository, &base))
            .collect::<Result<Vec<_>, _>>()?;
        return Ok(RepoIndex {
            repository: repository.to_string(),
            format: RepoFormat::Shiori,
            name: display_name(repository),
            entries,
        });
    }
    if let Some(sources) = json.get("sources").and_then(Value::as_array) {
        return Ok(RepoIndex {
            repository: repository.to_string(),
            format: RepoFormat::Zangetsu,
            name: text(&json, "name").unwrap_or_else(|| display_name(repository)),
            entries: sources
                .iter()
                .filter_map(|e| zangetsu_entry(e, repository, &base))
                .collect(),
        });
    }
    Err(MediaError::Repository(
        "Not a media repository: expected a media.json array or {\"sources\": […]}.".into(),
    ))
}

fn shiori_entry(json: &Value, repository: &str, base: &Url) -> Result<RepoEntry, MediaError> {
    let (Some(file), Some(sha), Some(id)) = (text(json, "file"), text(json, "sha256"), text(json, "id")) else {
        let name = text(json, "name").unwrap_or_else(|| "?".into());
        return Err(MediaError::Repository(format!(
            "The entry {name} lacks id, file or sha256."
        )));
    };
    let script_url =
        resolve(base, &file).ok_or_else(|| MediaError::Repository(format!("Invalid script path {file}")))?;
    Ok(RepoEntry {
        repository: repository.to_string(),
        format: RepoFormat::Shiori,
        name: text(json, "name").unwrap_or_else(|| id.clone()),
        script_id: id,
        lang: text(json, "lang").unwrap_or_default(),
        types: types(json.get("type")),
        pkg: text(json, "pkg"),
        version: text(json, "versionName")
            .or_else(|| text(json, "versionCode"))
            .unwrap_or_default(),
        version_code: Some(json.get("versionCode").and_then(Value::as_i64).unwrap_or(0)),
        script_url,
        sha256: Some(sha.to_ascii_lowercase()),
        icon_url: text(json, "icon").and_then(|i| resolve(base, &i)),
        nsfw: json.get("nsfw").and_then(Value::as_bool).unwrap_or(false),
        media_api: json.get("mediaApi").and_then(Value::as_i64).unwrap_or(1),
        base_url: text(json, "baseUrl"),
        has_settings: json.get("hasSettings").and_then(Value::as_bool).unwrap_or(false),
    })
}

fn zangetsu_entry(json: &Value, repository: &str, base: &Url) -> Option<RepoEntry> {
    let file = ["file", "url", "script", "path"].iter().find_map(|k| text(json, k))?;
    let script_url = resolve(base, &file)?;
    let stem = Url::parse(&script_url)
        .ok()
        .and_then(|u| u.path_segments().and_then(|mut s| s.next_back().map(str::to_string)))
        .map(|last| last.rsplit_once('.').map(|(s, _)| s.to_string()).unwrap_or(last))
        .unwrap_or_default();
    Some(RepoEntry {
        repository: repository.to_string(),
        format: RepoFormat::Zangetsu,
        script_id: text(json, "id").unwrap_or_else(|| stem.clone()),
        name: text(json, "name").unwrap_or(stem),
        lang: text(json, "lang").unwrap_or_default(),
        types: types(json.get("type").or_else(|| json.get("types"))),
        pkg: None,
        version: text(json, "version").unwrap_or_else(|| "0".into()),
        version_code: None,
        script_url,
        sha256: text(json, "sha256").map(|s| s.to_ascii_lowercase()),
        icon_url: text(json, "logo")
            .or_else(|| text(json, "icon"))
            .and_then(|i| resolve(base, &i)),
        nsfw: json.get("nsfw").and_then(Value::as_bool).unwrap_or(false),
        media_api: json.get("mediaApi").and_then(Value::as_i64).unwrap_or(1),
        base_url: text(json, "baseUrl"),
        has_settings: json.get("hasSettings").and_then(Value::as_bool).unwrap_or(false),
    })
}

/// `owner/repo` for GitHub raw URLs, else the host.
pub fn display_name(url: &str) -> String {
    let Ok(u) = Url::parse(url) else {
        return url.to_string();
    };
    let host = u.host_str().unwrap_or(url).to_string();
    let parts: Vec<&str> = u
        .path_segments()
        .map(|s| s.filter(|p| !p.is_empty()).collect())
        .unwrap_or_default();
    if host == "raw.githubusercontent.com" && parts.len() >= 2 {
        return format!("{}/{}", parts[0], parts[1]);
    }
    host
}

/// A lenient semantic version: dot-separated numbers (missing ones are 0), then an optional pre-release, which
/// sorts before the release (`1.2.0-beta < 1.2.0`). A leading `v` and build metadata are ignored.
#[derive(Debug, Clone)]
pub struct SemVer {
    pub numbers: Vec<u64>,
    pub prerelease: Option<String>,
}

impl SemVer {
    pub fn parse(text: &str) -> SemVer {
        let mut core = text.trim();
        if core.starts_with(['v', 'V']) {
            core = &core[1..];
        }
        let core = core.split('+').next().unwrap_or("");
        let (nums, pre) = match core.split_once('-') {
            Some((n, p)) => (n, Some(p.to_string())),
            None => (core, None),
        };
        let numbers = if nums.is_empty() {
            vec![]
        } else {
            nums.split('.')
                .map(|p| {
                    p.chars()
                        .take_while(char::is_ascii_digit)
                        .collect::<String>()
                        .parse()
                        .unwrap_or(0)
                })
                .collect()
        };
        SemVer {
            numbers,
            prerelease: pre,
        }
    }
}

impl PartialEq for SemVer {
    fn eq(&self, other: &Self) -> bool {
        self.cmp(other) == std::cmp::Ordering::Equal
    }
}

impl Eq for SemVer {}

impl PartialOrd for SemVer {
    fn partial_cmp(&self, other: &Self) -> Option<std::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for SemVer {
    fn cmp(&self, other: &Self) -> std::cmp::Ordering {
        use std::cmp::Ordering;
        let count = self.numbers.len().max(other.numbers.len()).max(3);
        for i in 0..count {
            let a = self.numbers.get(i).copied().unwrap_or(0);
            let b = other.numbers.get(i).copied().unwrap_or(0);
            if a != b {
                return a.cmp(&b);
            }
        }
        match (&self.prerelease, &other.prerelease) {
            (Some(a), Some(b)) => numeric_cmp(a, b),
            (Some(_), None) => Ordering::Less,
            (None, Some(_)) => Ordering::Greater,
            (None, None) => Ordering::Equal,
        }
    }
}

/// Foundation's `.numeric` compare: digit runs compare as numbers.
fn numeric_cmp(a: &str, b: &str) -> std::cmp::Ordering {
    let (mut x, mut y) = (a.chars().peekable(), b.chars().peekable());
    loop {
        match (x.peek().copied(), y.peek().copied()) {
            (None, None) => return std::cmp::Ordering::Equal,
            (None, Some(_)) => return std::cmp::Ordering::Less,
            (Some(_), None) => return std::cmp::Ordering::Greater,
            (Some(c), Some(d)) if c.is_ascii_digit() && d.is_ascii_digit() => {
                let take = |it: &mut std::iter::Peekable<std::str::Chars>| {
                    let mut n = String::new();
                    while let Some(ch) = it.peek().copied().filter(char::is_ascii_digit) {
                        n.push(ch);
                        it.next();
                    }
                    n.parse::<u128>().unwrap_or(0)
                };
                let (m, n) = (take(&mut x), take(&mut y));
                if m != n {
                    return m.cmp(&n);
                }
            }
            (Some(c), Some(d)) => {
                if c != d {
                    return c.cmp(&d);
                }
                x.next();
                y.next();
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const REPO: &str = "https://raw.githubusercontent.com/example/extensions/repo/media.json";

    #[test]
    fn reads_our_media_json() {
        let data = std::fs::read(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/media/media.json")).unwrap();
        let index = parse(&data, REPO).unwrap();
        assert_eq!(index.format, RepoFormat::Shiori);
        assert_eq!(index.name, "example/extensions");
        let entry = index.entries.iter().find(|e| e.script_id == "testmedia").unwrap();
        assert_eq!(
            entry.script_url,
            "https://raw.githubusercontent.com/example/extensions/repo/en.testmedia.js"
        );
        assert_eq!(
            entry.icon_url.as_deref(),
            Some("https://raw.githubusercontent.com/example/extensions/repo/icon/en.testmedia.png")
        );
        assert!(entry.is_verified() && entry.is_supported() && entry.has_settings);
        assert_eq!(entry.id(), media_source_id(REPO, "testmedia"));
    }

    #[test]
    fn refuses_a_manga_index_and_junk() {
        let manga = br#"[{"name":"X","pkg":"en.x","kind":"manga"}]"#;
        assert!(matches!(parse(manga, REPO), Err(MediaError::Repository(m)) if m.contains("manga")));
        assert!(parse(b"<html>", REPO).is_err());
        assert!(parse(br#"{"x":1}"#, REPO).is_err());
        let missing = br#"[{"name":"X","kind":"media","id":"x"}]"#;
        assert!(parse(missing, REPO).is_err());
    }

    #[test]
    fn reads_a_zangetsu_manifest() {
        let data = br#"{"name":"Example providers","sources":[
            {"id":"testmedia","name":"TestMedia","version":"1.2.2","file":"providers/testmedia.js","logo":"logos/h.png"},
            {"name":"No script"},
            {"url":"https://cdn.example/x/othermedia.js","version":"1.0.9","sha256":"ABC"}]}"#;
        let index = parse(data, "https://example.com/zangetsu/manifest.json").unwrap();
        assert_eq!(index.format, RepoFormat::Zangetsu);
        assert_eq!(index.name, "Example providers");
        assert_eq!(index.entries.len(), 2);
        assert_eq!(
            index.entries[0].script_url,
            "https://example.com/zangetsu/providers/testmedia.js"
        );
        assert_eq!(
            index.entries[0].icon_url.as_deref(),
            Some("https://example.com/zangetsu/logos/h.png")
        );
        assert!(!index.entries[0].is_verified());
        assert_eq!(index.entries[1].script_id, "othermedia");
        assert_eq!(index.entries[1].sha256.as_deref(), Some("abc"));
    }

    #[test]
    fn semver_orders_like_ios() {
        let v = SemVer::parse;
        assert!(v("1.2.0-beta") < v("1.2.0"));
        assert!(v("v1.10") > v("1.9.9"));
        assert_eq!(v("1.2"), v("1.2.0"));
        assert!(v("1.0.0-beta.2") < v("1.0.0-beta.10"));
        assert!(v("2") > v("1.99"));
    }
}
