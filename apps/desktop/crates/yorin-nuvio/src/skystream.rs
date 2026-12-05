//! SkyStream-format plugins (`docs/CLOUDSTREAM_SKYSTREAM.md`): repositories (`repo.json` with plugin lists of
//! `.sky` files) read into the **Yorin form**, a Nuvio manifest whose providers are `.sky` files, so storage,
//! switches and runs are the Nuvio path. A `.sky` is a ZIP with `plugin.js`, which runs behind the adapter
//! (`skystream.js`) as a Nuvio provider. CloudStream repositories, which share the `repo.json` shape, are recognised
//! and refused: their `.cs3` extensions are Android code Yorin can't run.

use std::{future::Future, io::Read};

use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};

use crate::manifest::{self, Manifest, ManifestError};

/// The adapter every SkyStream provider runs behind (iOS and Android carry byte-for-byte copies).
pub const ADAPTER: &str = include_str!("skystream.js");
/// Largest `.sky` file the app downloads, and largest `plugin.js` in it.
pub const MAX_SKY_BYTES: usize = 4 * 1024 * 1024;
/// Plugin lists read from one repository.
pub const MAX_LISTS: usize = 10;

/// What a repository link points at, once read.
#[derive(Debug, Clone, PartialEq)]
pub enum Source {
    /// A Nuvio `manifest.json`.
    Nuvio,
    /// A `repo.json` (SkyStream or CloudStream): its name, description and plugin list URLs (resolved).
    Repository {
        name: Option<String>,
        description: Option<String>,
        lists: Vec<String>,
    },
    /// A plugin list (`plugins.json`) on its own.
    List(Vec<Value>),
}

fn text(v: &Value, key: &str) -> Option<String> {
    match v.get(key)? {
        Value::String(s) if !s.trim().is_empty() => Some(s.trim().to_string()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn is_http(url: &str) -> bool {
    url::Url::parse(url).is_ok_and(|u| matches!(u.scheme(), "http" | "https"))
}

/// A `cloudstreamrepo://` link.
pub fn is_cloudstream_link(link: &str) -> bool {
    link.trim().to_ascii_lowercase().starts_with("cloudstreamrepo:")
}

fn url_path_ends_with(url: &str, suffix: &str) -> bool {
    let path = url.split(['?', '#']).next().unwrap_or(url);
    path.to_ascii_lowercase().ends_with(suffix)
}

fn is_cloudstream_entry(e: &Value) -> bool {
    e.get("internalName").is_some()
        || e.get("apiVersion").is_some()
        || text(e, "url").is_some_and(|u| url_path_ends_with(&u, ".cs3"))
}

fn looks_like_plugin_entry(e: &Value) -> bool {
    e.get("packageName").is_some()
        || is_cloudstream_entry(e)
        || text(e, "url").is_some_and(|u| url_path_ends_with(&u, ".sky"))
}

/// Reads what the repository URL answered: a SkyStream/CloudStream repository, a plugin list, or (anything else) a
/// Nuvio manifest.
pub fn classify(url: &str, body: &str) -> Source {
    let Ok(v) = serde_json::from_str::<Value>(body) else {
        return Source::Nuvio;
    };
    match &v {
        Value::Object(o) => match o.get("pluginLists").and_then(Value::as_array) {
            Some(lists) => {
                let base = url::Url::parse(url).ok();
                let lists = lists
                    .iter()
                    .filter_map(Value::as_str)
                    .filter_map(|l| match &base {
                        Some(b) => b.join(l.trim()).ok().map(|u| u.to_string()),
                        None => Some(l.trim().to_string()),
                    })
                    .filter(|l| is_http(l))
                    .take(MAX_LISTS)
                    .collect();
                Source::Repository {
                    name: text(&v, "name"),
                    description: text(&v, "description"),
                    lists,
                }
            }
            None => Source::Nuvio,
        },
        Value::Array(list) if list.iter().any(looks_like_plugin_entry) => Source::List(list.clone()),
        _ => Source::Nuvio,
    }
}

/// `movie` / `tv` from SkyStream categories; `None` when the categories name neither (anime, live TV…).
fn types_of(categories: &[String]) -> Option<Vec<&'static str>> {
    if categories.is_empty() {
        return Some(vec!["movie", "tv"]);
    }
    let mut movie = false;
    let mut tv = false;
    for c in categories {
        let key: String = c
            .chars()
            .filter(|ch| !matches!(ch, ' ' | '-' | '_'))
            .collect::<String>()
            .to_ascii_lowercase();
        match key.as_str() {
            "movie" | "movies" | "film" => movie = true,
            "tvseries" | "tv" | "series" | "tvshow" | "tvshows" | "show" | "asiandrama" | "drama" | "kdrama"
            | "cartoon" | "documentary" => tv = true,
            _ => {}
        }
    }
    let mut out = vec![];
    if movie {
        out.push("movie");
    }
    if tv {
        out.push("tv");
    }
    (!out.is_empty()).then_some(out)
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

fn safe_id(raw: &str) -> String {
    raw.chars()
        .filter(|c| c.is_ascii_alphanumeric() || "-_.".contains(*c))
        .take(100)
        .collect()
}

/// The Yorin form of a SkyStream repository (`docs/CLOUDSTREAM_SKYSTREAM.md`, "Adding a repository"): the manifest
/// text Yorin stores. `entries` are the plugin lists' entries in order.
pub fn yorin_form(
    repo_url: &str,
    name: Option<String>,
    description: Option<String>,
    entries: &[Value],
) -> Result<String, ManifestError> {
    let mut scrapers: Vec<Value> = vec![];
    let mut ids: Vec<String> = vec![];
    let mut cloudstream = 0;
    let mut other_media = 0;
    for e in entries {
        if !e.is_object() {
            continue;
        }
        if is_cloudstream_entry(e) {
            cloudstream += 1;
            continue;
        }
        let (Some(package), Some(url)) = (text(e, "packageName"), text(e, "url")) else {
            continue;
        };
        if !is_http(&url) {
            continue;
        }
        let Some(types) = types_of(&strings(e, "categories")) else {
            other_media += 1;
            continue;
        };
        let mut base = e.as_object().cloned().unwrap_or_default();
        base.remove("url");
        let plugin_name = text(e, "name").unwrap_or_else(|| package.clone());
        let mut add = |id: String, name: String, injected: Map<String, Value>| {
            if id.is_empty() || ids.contains(&id) {
                return;
            }
            ids.push(id.clone());
            let mut s = json!({
                "id": id,
                "name": name,
                "supportedTypes": types,
                "filename": url,
                "contentLanguage": strings(e, "languages"),
                "skystream": Value::Object(injected),
            });
            let o = s.as_object_mut().expect("object");
            if let Some(d) = text(e, "description") {
                o.insert("description".into(), d.into());
            }
            if let Some(v) = text(e, "version") {
                o.insert("version".into(), v.into());
            }
            let authors = strings(e, "authors");
            if !authors.is_empty() {
                o.insert("author".into(), authors.join(", ").into());
            }
            if let Some(icon) = text(e, "iconUrl").filter(|u| is_http(u)) {
                o.insert("logo".into(), icon.into());
            }
            scrapers.push(s);
        };
        let subs: Vec<&Value> = e
            .get("providers")
            .and_then(Value::as_array)
            .map(|l| l.iter().filter(|p| text(p, "id").is_some()).collect())
            .unwrap_or_default();
        if subs.is_empty() {
            add(safe_id(&package), plugin_name, base);
            continue;
        }
        for sub in subs {
            let sub_id = text(sub, "id").unwrap_or_default();
            let mut injected = base.clone();
            match text(sub, "baseUrl") {
                Some(url) => {
                    injected.insert("baseUrl".into(), url.into());
                }
                None => {
                    injected.insert("providerId".into(), sub_id.clone().into());
                }
            }
            let id = safe_id(&format!("{package}.{}", safe_id(&sub_id)));
            add(id, text(sub, "name").unwrap_or_else(|| sub_id.clone()), injected);
        }
    }
    if scrapers.is_empty() {
        return Err(if cloudstream > 0 {
            ManifestError::CloudStream
        } else if other_media > 0 {
            ManifestError::NoMediaPlugins
        } else {
            ManifestError::Invalid("the repository lists no plugins".into())
        });
    }
    let host = url::Url::parse(repo_url)
        .ok()
        .and_then(|u| u.host_str().map(str::to_string))
        .unwrap_or_else(|| "SkyStream repository".into());
    let mut form = json!({
        "name": name.unwrap_or(host),
        "format": "skystream",
        "scrapers": scrapers,
    });
    if let Some(d) = description {
        form["description"] = d.into();
    }
    Ok(serde_json::to_string(&form).expect("json"))
}

/// A repository read from a link: its URL, the manifest text to store (the Yorin form for SkyStream), and the
/// parsed manifest.
#[derive(Debug, Clone)]
pub struct Repository {
    pub url: String,
    pub text: String,
    pub manifest: Manifest,
}

/// Reads the repository behind `link`, Nuvio or SkyStream, with `fetch` (the app's guarded client, at most
/// [`manifest::MAX_MANIFEST_BYTES`] per file). A CloudStream repository is [`ManifestError::CloudStream`].
pub async fn load_repository<F, Fut>(link: &str, fetch: F) -> Result<Repository, ManifestError>
where
    F: Fn(String) -> Fut,
    Fut: Future<Output = Result<String, String>>,
{
    if is_cloudstream_link(link) {
        return Err(ManifestError::CloudStream);
    }
    let url = manifest::manifest_url(link)?;
    let body = fetch(url.clone()).await.map_err(ManifestError::Fetch)?;
    read_repository(url, body, fetch).await
}

/// [`load_repository`] for a URL already fetched (Update).
pub async fn read_repository<F, Fut>(url: String, body: String, fetch: F) -> Result<Repository, ManifestError>
where
    F: Fn(String) -> Fut,
    Fut: Future<Output = Result<String, String>>,
{
    let (name, description, entries) = match classify(&url, &body) {
        Source::Nuvio => {
            let manifest = Manifest::parse(&body)?;
            return Ok(Repository {
                url,
                text: body,
                manifest,
            });
        }
        Source::List(entries) => (None, None, entries),
        Source::Repository {
            name,
            description,
            lists,
        } => {
            let mut entries = vec![];
            let mut first_error = None;
            let mut any = false;
            for list in lists {
                match fetch(list.clone()).await {
                    Ok(text) => match serde_json::from_str::<Value>(&text) {
                        Ok(Value::Array(items)) => {
                            any = true;
                            entries.extend(items);
                        }
                        _ => {
                            first_error.get_or_insert_with(|| format!("{list} is not a plugin list"));
                        }
                    },
                    Err(e) => {
                        first_error.get_or_insert(e);
                    }
                }
            }
            if !any {
                return Err(match first_error {
                    Some(e) => ManifestError::Fetch(e),
                    None => ManifestError::Invalid("the repository lists no plugins".into()),
                });
            }
            (name, description, entries)
        }
    };
    let text = yorin_form(&url, name, description, &entries)?;
    let manifest = Manifest::parse(&text)?;
    Ok(Repository { url, text, manifest })
}

/// `plugin.js` from a `.sky` file (a ZIP), as UTF-8 text.
pub fn plugin_js(sky: &[u8]) -> Result<String, String> {
    let mut archive = zip::ZipArchive::new(std::io::Cursor::new(sky))
        .map_err(|_| "The .sky file is not a ZIP archive".to_string())?;
    let mut file = archive
        .by_name("plugin.js")
        .map_err(|_| "The .sky file has no plugin.js".to_string())?;
    if file.size() > MAX_SKY_BYTES as u64 {
        return Err("plugin.js is larger than 4 MB".into());
    }
    let mut bytes = vec![];
    file.by_ref()
        .take(MAX_SKY_BYTES as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(|e| format!("The .sky file could not be read: {e}"))?;
    if bytes.len() > MAX_SKY_BYTES {
        return Err("plugin.js is larger than 4 MB".into());
    }
    String::from_utf8(bytes).map_err(|_| "plugin.js is not UTF-8 text".to_string())
}

/// The provider code a SkyStream plugin runs as (`docs/CLOUDSTREAM_SKYSTREAM.md`, "Running"): the adapter, the
/// plugin in a function that has its `manifest`, and the Nuvio export.
pub fn compose(manifest: &Value, plugin_js: &str) -> String {
    let mut out = String::with_capacity(ADAPTER.len() + plugin_js.len() + 512);
    out.push_str(ADAPTER);
    out.push_str("\n;(function (manifest) {\n");
    out.push_str(plugin_js);
    out.push_str(
        "\n;module.exports = __yorinSky.provider(manifest, function () { return { search: typeof search === 'function' ? search : undefined, load: typeof load === 'function' ? load : undefined, loadStreams: typeof loadStreams === 'function' ? loadStreams : undefined }; });\n",
    );
    out.push_str("})(");
    out.push_str(&serde_json::to_string(manifest).expect("json"));
    out.push_str(");\n");
    out
}

/// The title a SkyStream provider searches for (the run global `YORIN_TITLE`).
#[derive(Debug, Clone, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TitleHint {
    pub title: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub original_title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub year: Option<i32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tmdb_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub imdb_id: Option<String>,
}

/// Repositories one bundle link adds at most.
pub const MAX_BUNDLE_REPOS: usize = 50;

/// What a link leads to: one repository, or a bundle of repository links (`{"repos": [<repo.json URLs>]}`, such as a
/// `mega_repo.json`), each added on its own.
#[derive(Debug, Clone)]
pub enum LinkTarget {
    Repository(Repository),
    Bundle {
        url: String,
        name: Option<String>,
        repos: Vec<String>,
    },
}

/// The repository links of a bundle (`repos`, resolved against its URL, http(s) only); `None` for anything else.
pub fn bundle_repos(url: &str, body: &str) -> Option<(Option<String>, Vec<String>)> {
    let v: Value = serde_json::from_str(body).ok()?;
    let list = v.get("repos")?.as_array()?;
    let base = url::Url::parse(url).ok();
    let mut repos: Vec<String> = vec![];
    for l in list {
        let link = match l {
            Value::String(s) => s.trim().to_string(),
            Value::Object(_) => match text(l, "url") {
                Some(u) => u,
                None => continue,
            },
            _ => continue,
        };
        let resolved = match &base {
            Some(b) => b.join(&link).map(|u| u.to_string()).unwrap_or(link),
            None => link,
        };
        if is_http(&resolved) && !repos.contains(&resolved) {
            repos.push(resolved);
        }
    }
    repos.truncate(MAX_BUNDLE_REPOS);
    Some((text(&v, "name"), repos))
}

/// A GitHub repository page (`github.com/<owner>/<repo>`, optionally `/tree/<ref>`): its name and the files to try,
/// `repo.json`, `manifest.json` then `mega_repo.json` at the top of the default branch (or that ref).
pub fn github_repo_candidates(link: &str) -> Option<(String, Vec<String>)> {
    let link = link.trim();
    let with_scheme = if link.contains("://") {
        link.to_string()
    } else {
        format!("https://{link}")
    };
    let url = url::Url::parse(&with_scheme).ok()?;
    if !matches!(url.host_str(), Some("github.com" | "www.github.com")) {
        return None;
    }
    let parts: Vec<&str> = url.path_segments()?.filter(|s| !s.is_empty()).collect();
    let reference = match parts.as_slice() {
        [_, _] => "HEAD".to_string(),
        [_, _, "tree", rest @ ..] if !rest.is_empty() => rest.join("/"),
        _ => return None,
    };
    let (owner, repo) = (parts[0], parts[1].trim_end_matches(".git"));
    let files = ["repo.json", "manifest.json", "mega_repo.json"]
        .iter()
        .map(|f| format!("https://raw.githubusercontent.com/{owner}/{repo}/{reference}/{f}"))
        .collect();
    Some((format!("github.com/{owner}/{repo}"), files))
}

/// Reads what `link` leads to: a GitHub repository page (its `repo.json`, `manifest.json` or `mega_repo.json`), a
/// bundle of repositories, or one Nuvio or SkyStream repository ([`load_repository`]).
pub async fn resolve_link<F, Fut>(link: &str, fetch: F) -> Result<LinkTarget, ManifestError>
where
    F: Fn(String) -> Fut,
    Fut: Future<Output = Result<String, String>>,
{
    if is_cloudstream_link(link) {
        return Err(ManifestError::CloudStream);
    }
    if let Some((name, candidates)) = github_repo_candidates(link) {
        let mut last = None;
        for url in candidates {
            let Ok(body) = fetch(url.clone()).await else {
                continue;
            };
            match read_target(url, body, &fetch).await {
                Ok(target) => return Ok(target),
                Err(e) => last = Some(e),
            }
        }
        return Err(last.unwrap_or_else(|| {
            ManifestError::Fetch(format!(
                "{name} has no repo.json, manifest.json or mega_repo.json on its default branch. Paste the link to the repository file instead"
            ))
        }));
    }
    let url = manifest::manifest_url(link)?;
    let body = fetch(url.clone()).await.map_err(ManifestError::Fetch)?;
    read_target(url, body, &fetch).await
}

async fn read_target<F, Fut>(url: String, body: String, fetch: F) -> Result<LinkTarget, ManifestError>
where
    F: Fn(String) -> Fut,
    Fut: Future<Output = Result<String, String>>,
{
    if let Some((name, repos)) = bundle_repos(&url, &body) {
        if repos.is_empty() {
            return Err(ManifestError::Invalid("the bundle lists no repositories".into()));
        }
        return Ok(LinkTarget::Bundle { url, name, repos });
    }
    read_repository(url, body, fetch).await.map(LinkTarget::Repository)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn repositories_and_lists_are_told_apart() {
        let repo = classify(
            "https://r.example.test/x/repo.json",
            r#"{"name":"R","pluginLists":["https://r.example.test/p.json","dist/q.json","ftp://no"]}"#,
        );
        assert_eq!(
            repo,
            Source::Repository {
                name: Some("R".into()),
                description: None,
                lists: vec![
                    "https://r.example.test/p.json".into(),
                    "https://r.example.test/x/dist/q.json".into()
                ],
            }
        );
        assert!(matches!(
            classify("https://r.example.test/p.json", r#"[{"packageName":"a.b.c"}]"#),
            Source::List(_)
        ));
        assert_eq!(
            classify("https://r.example.test/m.json", r#"{"scrapers":[]}"#),
            Source::Nuvio
        );
        assert_eq!(
            classify("https://r.example.test/m.json", r#"[{"id":"a"}]"#),
            Source::Nuvio
        );
        assert!(is_cloudstream_link("cloudstreamrepo://r.example.test/repo.json"));
    }

    #[test]
    fn categories_map_to_types() {
        let t = |c: &[&str]| types_of(&c.iter().map(|s| s.to_string()).collect::<Vec<_>>());
        assert_eq!(t(&[]), Some(vec!["movie", "tv"]));
        assert_eq!(t(&["Movie", "TV Series"]), Some(vec!["movie", "tv"]));
        assert_eq!(t(&["Asian-Drama"]), Some(vec!["tv"]));
        assert_eq!(t(&["Anime", "Live"]), None);
    }

    #[test]
    fn composed_code_wraps_the_plugin() {
        let code = compose(
            &json!({"name": "P", "baseUrl": "https://p.example.test"}),
            "function search() {}",
        );
        assert!(code.starts_with(ADAPTER));
        assert!(
            code.contains("\n;(function (manifest) {\nfunction search() {}\n;module.exports = __yorinSky.provider(")
        );
        assert!(code.contains("})({") && code.contains("\"name\":\"P\"") && code.ends_with("});\n"));
    }

    #[test]
    fn bundles_and_github_pages() {
        let body = r#"{"name":"U","repos":["https://a.example.test/repo.json","b/repo.json","ftp://no",{"url":"https://c.example.test/r.json"}]}"#;
        let (name, repos) = bundle_repos("https://x.example.test/dir/mega_repo.json", body).unwrap();
        assert_eq!(name.as_deref(), Some("U"));
        assert_eq!(
            repos,
            [
                "https://a.example.test/repo.json",
                "https://x.example.test/dir/b/repo.json",
                "https://c.example.test/r.json"
            ]
        );
        assert!(bundle_repos("https://x.example.test/m.json", r#"{"scrapers":[]}"#).is_none());

        let (label, files) = github_repo_candidates("https://github.com/owner/Repo").unwrap();
        assert_eq!(label, "github.com/owner/Repo");
        assert_eq!(
            files,
            [
                "https://raw.githubusercontent.com/owner/Repo/HEAD/repo.json",
                "https://raw.githubusercontent.com/owner/Repo/HEAD/manifest.json",
                "https://raw.githubusercontent.com/owner/Repo/HEAD/mega_repo.json"
            ]
        );
        assert_eq!(
            github_repo_candidates("github.com/o/r/tree/dev").unwrap().1[0],
            "https://raw.githubusercontent.com/o/r/dev/repo.json"
        );
        assert!(github_repo_candidates("https://github.com/o/r/blob/main/x.json").is_none());
        assert!(github_repo_candidates("https://example.test/o/r").is_none());
    }

    #[test]
    fn a_github_page_finds_its_repository_file() {
        let fetch = |url: String| async move {
            match url.as_str() {
                "https://raw.githubusercontent.com/o/r/HEAD/repo.json" => Err("404".to_string()),
                "https://raw.githubusercontent.com/o/r/HEAD/manifest.json" => {
                    Ok(r#"{"name":"N","version":"1","scrapers":[{"id":"a","name":"A"}]}"#.to_string())
                }
                _ => Err("404".to_string()),
            }
        };
        let target = futures_lite_block_on(resolve_link("https://github.com/o/r", fetch)).unwrap();
        match target {
            LinkTarget::Repository(r) => assert_eq!(r.url, "https://raw.githubusercontent.com/o/r/HEAD/manifest.json"),
            other => panic!("{other:?}"),
        }
        let none = futures_lite_block_on(resolve_link("https://github.com/o/none", |_| async {
            Err::<String, _>("404".to_string())
        }));
        assert!(none
            .unwrap_err()
            .to_string()
            .contains("github.com/o/none has no repo.json"));
        let bundle = futures_lite_block_on(resolve_link("https://x.example.test/mega_repo.json", |_| async {
            Ok::<_, String>(r#"{"repos":["https://a.example.test/repo.json"]}"#.to_string())
        }))
        .unwrap();
        assert!(matches!(bundle, LinkTarget::Bundle { repos, .. } if repos.len() == 1));
    }

    fn futures_lite_block_on<T>(f: impl std::future::Future<Output = T>) -> T {
        tokio::runtime::Builder::new_current_thread()
            .build()
            .unwrap()
            .block_on(f)
    }
}
