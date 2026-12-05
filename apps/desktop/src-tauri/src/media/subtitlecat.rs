//! SubtitleCat (subtitlecat.com) as a subtitle search next to OpenSubtitles (`docs/MEDIA_PLAN.md`). The site has
//! no API; two plain HTML pages are read:
//!
//! * search: `https://www.subtitlecat.com/index.php?search=<query>` — a `table.sub-table` with one row per release
//!   (`<a href="subs/<n>/<name>.html">`, "(translated from English)", size, downloads, language count);
//! * a release: `div.sub-single` per language, a flag `img[alt=<code>]`, the language name, and either a
//!   `a.green-link` download (`/subs/<n>/<name>-<code>.srt`) or a "Translate" button (machine translation on demand;
//!   we never trigger it, so those languages are left out).
//!
//! Respecting the site: one request at a time from the user's own action, a plain user agent naming Yorin, and
//! answers cached for 30 minutes.

use std::{
    collections::HashMap,
    sync::{Mutex, OnceLock},
    time::{Duration, Instant},
};

use serde::Serialize;
use specta::Type;
use yorin_html::Document;

pub const BASE: &str = "https://www.subtitlecat.com/";
const TTL: Duration = Duration::from_secs(30 * 60);

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SubtitleCatRelease {
    /// The release page (absolute).
    pub url: String,
    pub title: String,
    /// "English": the language the release was translated from (its original).
    pub original: Option<String>,
    pub size: Option<String>,
    pub downloads: Option<u32>,
    pub languages: Option<u32>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Type)]
#[serde(rename_all = "camelCase")]
pub struct SubtitleCatFile {
    /// The site's code ("en", "pt-BR", "zh-CN").
    pub lang: String,
    /// The site's name for it ("English").
    pub name: String,
    /// The .srt (absolute).
    pub url: String,
}

/// The search query: the title, plus `S01E02` for an episode.
pub fn query(title: &str, episode: Option<(u32, u32)>) -> String {
    let t = title.trim();
    match episode {
        Some((s, e)) => format!("{t} S{s:02}E{e:02}"),
        None => t.to_string(),
    }
}

pub fn search_url(query: &str) -> String {
    let q: String = url::form_urlencoded::byte_serialize(query.as_bytes()).collect();
    format!("{BASE}index.php?search={q}")
}

fn number(text: &str) -> Option<u32> {
    let digits: String = text
        .chars()
        .take_while(|c| c.is_ascii_digit() || *c == ',')
        .filter(|c| *c != ',')
        .collect();
    digits.parse().ok()
}

/// The release rows of a search page.
pub fn parse_search(html: &str) -> Vec<SubtitleCatRelease> {
    let doc = Document::parse(html, BASE);
    let root = doc.root();
    let Ok(rows) = doc.select(root, "table.sub-table tbody tr") else {
        return vec![];
    };
    let mut out = vec![];
    for row in rows {
        let Ok(Some(link)) = doc.select_first(row, "td a[href]") else {
            continue;
        };
        let href = doc.attr(link, "href");
        if !href.contains("subs/") {
            continue;
        }
        let url = doc.attr(link, "abs:href");
        let title = doc.text(link).trim().to_string();
        if url.is_empty() || title.is_empty() {
            continue;
        }
        let cell = doc.select_first(row, "td").ok().flatten();
        let original = cell.and_then(|c| {
            let t = doc.text(c);
            let start = t.find("(translated from ")? + "(translated from ".len();
            let end = t[start..].find(')')? + start;
            Some(t[start..end].trim().to_string())
        });
        let metrics: Vec<String> = doc
            .select(row, "span.sub-table__metric-value")
            .unwrap_or_default()
            .into_iter()
            .map(|n| doc.text(n).trim().to_string())
            .collect();
        out.push(SubtitleCatRelease {
            url,
            title,
            original,
            size: metrics.first().cloned().filter(|s| !s.is_empty()),
            downloads: metrics.get(1).and_then(|s| number(s)),
            languages: metrics.get(2).and_then(|s| number(s)),
        });
    }
    out
}

/// The languages a release page offers as files (machine translations on demand are left out).
pub fn parse_release(html: &str, page_url: &str) -> Vec<SubtitleCatFile> {
    let doc = Document::parse(html, page_url);
    let root = doc.root();
    let Ok(items) = doc.select(root, "div.sub-single") else {
        return vec![];
    };
    let mut out: Vec<SubtitleCatFile> = vec![];
    for item in items {
        let Ok(Some(link)) = doc.select_first(item, "a.green-link[href]") else {
            continue;
        };
        let url = doc.attr(link, "abs:href");
        if !url.to_ascii_lowercase().ends_with(".srt") {
            continue;
        }
        let lang = doc
            .select_first(item, "img.flag")
            .ok()
            .flatten()
            .map(|i| doc.attr(i, "alt").trim().to_string())
            .filter(|s| !s.is_empty())
            .or_else(|| {
                // `…-<code>.srt`
                let stem = url.rsplit_once('.')?.0;
                Some(stem.rsplit_once('-')?.1.to_string())
            })
            .unwrap_or_default();
        let name = doc
            .select(item, "span")
            .unwrap_or_default()
            .into_iter()
            .map(|s| doc.own_text(s).trim().to_string())
            .find(|t| !t.is_empty())
            .unwrap_or_else(|| lang.clone());
        if out.iter().any(|f| f.url == url) {
            continue;
        }
        out.push(SubtitleCatFile { lang, name, url });
    }
    out
}

type Cache = Mutex<HashMap<String, (Instant, String)>>;

fn cache() -> &'static Cache {
    static CACHE: OnceLock<Cache> = OnceLock::new();
    CACHE.get_or_init(Default::default)
}

/// One request at a time to the site.
fn gate() -> &'static tokio::sync::Mutex<()> {
    static GATE: OnceLock<tokio::sync::Mutex<()>> = OnceLock::new();
    GATE.get_or_init(Default::default)
}

pub fn user_agent() -> String {
    format!("Yorin/{} (+https://yorin.app)", env!("CARGO_PKG_VERSION"))
}

/// A page's HTML, from the cache when fetched in the last 30 minutes.
pub async fn page(net: &yorin_net::Net, url: &str) -> Result<String, String> {
    if let Some((at, body)) = cache().lock().unwrap_or_else(|e| e.into_inner()).get(url) {
        if at.elapsed() < TTL {
            return Ok(body.clone());
        }
    }
    let _one = gate().lock().await;
    let mut request = yorin_net::Request::get(url.to_string());
    request.headers.push(("User-Agent".into(), user_agent()));
    request.timeout = Some(Duration::from_secs(15));
    let r = net.send(request).await.map_err(|e| e.to_string())?;
    if !(200..300).contains(&r.status) {
        return Err(format!("SubtitleCat answered HTTP {}", r.status));
    }
    let body = String::from_utf8_lossy(&r.body).into_owned();
    let mut c = cache().lock().unwrap_or_else(|e| e.into_inner());
    c.retain(|_, (at, _)| at.elapsed() < TTL);
    c.insert(url.to_string(), (Instant::now(), body.clone()));
    Ok(body)
}

/// A subtitle file from the site (only its own `https://www.subtitlecat.com/subs/` URLs).
pub async fn file(net: &yorin_net::Net, url: &str) -> Result<Vec<u8>, String> {
    if !url.starts_with(&format!("{BASE}subs/")) {
        return Err("Not a SubtitleCat subtitle".into());
    }
    let _one = gate().lock().await;
    let mut request = yorin_net::Request::get(url.to_string());
    request.headers.push(("User-Agent".into(), user_agent()));
    request.timeout = Some(Duration::from_secs(20));
    let r = net.send(request).await.map_err(|e| e.to_string())?;
    if !(200..300).contains(&r.status) {
        return Err(format!("SubtitleCat answered HTTP {}", r.status));
    }
    Ok(r.body.to_vec())
}

#[cfg(test)]
mod tests {
    use super::*;

    const SEARCH: &str = r#"<html><body><table class="table sub-table"><thead><tr><th colspan="2"><h2 class="sec-title">2 subtitles found</h2></th></tr></thead><tbody>
	<tr>
		<td><a href="subs/1655/Sintel.2010.1080p.BrRip.html">Sintel.2010.1080p.BrRip</a> (translated from English)</td>
		<td class="sub-table__stars"><span title="Rated good by users">👍</span></td>
		<td class="sub-table__metric"><span class="sub-table__metric-label">Size</span><span class="sub-table__metric-value">132 KB</span></td>
		<td class="sub-table__metric"><span class="sub-table__metric-label">Downloads</span><span class="sub-table__metric-value">1,022<span class="sub-table__metric-unit"> downloads</span></span></td>
		<td class="sub-table__metric"><span class="sub-table__metric-label">Languages</span><span class="sub-table__metric-value">22<span class="sub-table__metric-unit"> languages</span></span></td>
	</tr>
	<tr>
		<td><a href="subs/806/Sintel%20%282010%29.html">Sintel (2010)</a></td>
		<td class="sub-table__stars">&nbsp;</td>
	</tr>
	<tr><td><a href="/about.html">About</a></td></tr>
</tbody></table></body></html>"#;

    const RELEASE: &str = r#"<div class="row">
      <div class="col-md-6"><div class="sub-single">
          <span><img src="/assets/flags/za.png" alt="af" class="flag"></span>
          <span>Afrikaans</span>
<span><button id="af" onclick="translate_from_server_folder('af', 'x-orig.srt', '/subs/1655/')" class="yellow-link">Translate</button></span>
      </div></div>
      <div class="col-md-6"><div class="sub-single">
          <span><img src="/assets/flags/ae.png" alt="ar" class="flag"></span>
          <span>Arabic</span>
<span><a id="download_ar" onclick="log_download(1);" href="/subs/1658/Sintel.2010-ar.srt" class="green-link">Download</a> <span id="voting_ar" style="display:none;"><a href="javascript:vote('ar',1,+1)">👍</a></span></span>
      </div></div>
      <div class="col-md-6"><div class="sub-single">
          <span><img src="/assets/flags/gb.png" alt="en" class="flag"></span>
          <span>English</span>
<span><a id="download_en" href="/subs/1655/Sintel.2010-en.srt" class="green-link">Download</a></span>
      </div></div>
      <div class="col-md-6"><div class="sub-single">
          <span><img src="/assets/flags/br.png" alt="pt-BR" class="flag"></span>
          <span>Portuguese (Brazil)</span>
<span><a id="download_pt-BR" href="/subs/1700/Sintel.2010-pt-BR.srt" class="green-link">Download</a></span>
      </div></div>
    </div>"#;

    #[test]
    fn builds_the_query_and_url() {
        assert_eq!(query(" Breaking Bad ", Some((1, 2))), "Breaking Bad S01E02");
        assert_eq!(query("Sintel", None), "Sintel");
        assert_eq!(
            search_url("Breaking Bad S01E02"),
            "https://www.subtitlecat.com/index.php?search=Breaking+Bad+S01E02"
        );
    }

    #[test]
    fn reads_the_search_rows() {
        let r = parse_search(SEARCH);
        assert_eq!(r.len(), 2);
        assert_eq!(
            r[0].url,
            "https://www.subtitlecat.com/subs/1655/Sintel.2010.1080p.BrRip.html"
        );
        assert_eq!(r[0].title, "Sintel.2010.1080p.BrRip");
        assert_eq!(r[0].original.as_deref(), Some("English"));
        assert_eq!(r[0].size.as_deref(), Some("132 KB"));
        assert_eq!(r[0].downloads, Some(1022));
        assert_eq!(r[0].languages, Some(22));
        assert_eq!(r[1].title, "Sintel (2010)");
        assert_eq!(r[1].original, None);
        assert_eq!(r[1].languages, None);
        assert!(parse_search("<html>nothing</html>").is_empty());
    }

    #[test]
    fn reads_the_languages_with_files_only() {
        let page = "https://www.subtitlecat.com/subs/1655/Sintel.2010.html";
        let files = parse_release(RELEASE, page);
        let langs: Vec<&str> = files.iter().map(|f| f.lang.as_str()).collect();
        assert_eq!(langs, vec!["ar", "en", "pt-BR"]);
        assert_eq!(files[1].name, "English");
        assert_eq!(files[1].url, "https://www.subtitlecat.com/subs/1655/Sintel.2010-en.srt");
        assert_eq!(files[2].name, "Portuguese (Brazil)");
    }
}
