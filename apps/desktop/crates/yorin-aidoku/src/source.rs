//! An installed Aidoku source (iOS `AixSource`, `AixSource+Loading`, `AixSource+Pages` and `AixRuntime`).
//!
//! The WebAssembly runs on a worker thread of the source's own, like the serial queue on iOS: calls are
//! synchronous and block while a request is in flight. The instance is created on first use (running the
//! module's `start`) and thrown away after a panic or trap, so the next call starts clean.
//!
//! Aidoku identifies manga and chapters by keys rather than URLs. A manga's key is its `url` here; a chapter's page
//! list needs its manga's key too, so a chapter's `url` holds both, joined by a tab.

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    sync::{mpsc, Arc, Mutex},
};

use base64::Engine as _;
use serde::{Deserialize, Serialize};
use serde_json::Value as Json;
use tokio::sync::oneshot;
use wasmi::{Engine, ExternType, Module};

use crate::{
    defaults::{Defaults, Kind, SettingsStore, Value},
    error::AixError,
    filters::{self, Filter},
    host::{Instance, LogFn, Services},
    models::{Chapter, Listing, Manga, MangaPage, PageContent},
    package::{Package, SourceConfig, SourceInfo},
    settings::{Setting, SettingKind},
    Network,
};

/// The settings key Aidoku stores a multi-language source's enabled languages under.
pub const LANGUAGES_KEY: &str = "languages";
/// The settings key for the chosen site when a source offers several (`allowsBaseUrlSelect`).
pub const URL_KEY: &str = "url";
/// What a page needs beyond its image URL, kept in its `url`.
pub const PAGE_PREFIX: &str = "aidoku-page:";

const POPULAR_WORDS: [&str; 7] = ["popular", "hot", "top", "trending", "most", "rank", "views"];
const LATEST_WORDS: [&str; 5] = ["latest", "update", "recent", "new", "release"];

/// Everything a source needs from the app.
#[derive(Clone)]
pub struct SourceEnv {
    pub net: Arc<dyn Network>,
    pub runtime: tokio::runtime::Handle,
    /// The source's settings (`source_<id>` preferences in the app).
    pub store: Arc<dyn SettingsStore>,
    pub log: LogFn,
    pub rate_limits_enabled: bool,
}

/// The ID the app uses for an Aidoku source: from the package ID only, so it survives updates and never collides
/// with an extension's (iOS `AixSource.appID`).
pub fn app_id(source_id: &str) -> i64 {
    crate::generate_source_id(&format!("aidoku/{source_id}"), "all", 1)
}

/// A chapter's `url`: its manga's key and its own, joined by a tab.
pub fn chapter_url(manga_key: &str, chapter_key: &str) -> String {
    format!("{manga_key}\t{chapter_key}")
}

pub fn split_chapter_url(url: &str) -> (String, String) {
    match url.split_once('\t') {
        Some((m, c)) => (m.into(), c.into()),
        None => (String::new(), url.into()),
    }
}

/// Aidoku shows "Vol. 2 Ch. 10 - Title"; so does this name.
pub fn chapter_name(c: &Chapter, multi_language: bool) -> String {
    let format = |n: f32| {
        if n == n.round() {
            format!("{}", n as i64)
        } else {
            format!("{n}")
        }
    };
    let mut parts = vec![];
    if let Some(v) = c.volume_number {
        parts.push(format!("Vol. {}", format(v)));
    }
    if let Some(n) = c.chapter_number {
        parts.push(format!("Ch. {}", format(n)));
    }
    let mut name = parts.join(" ");
    if let Some(t) = c.title.as_deref().filter(|t| !t.is_empty()) {
        name = if name.is_empty() {
            t.into()
        } else {
            format!("{name} - {t}")
        };
    }
    if name.is_empty() {
        name = "Chapter".into();
    }
    if multi_language {
        if let Some(l) = c.language.as_deref().filter(|l| !l.is_empty()) {
            name = format!("{name} [{}]", l.to_uppercase());
        }
    }
    if c.locked {
        name = format!("(Locked) {name}");
    }
    name
}

/// A page of a chapter: `url` carries the page's context (or the image's path in a chapter archive), `image_url`
/// the image (a `data:` URL for an image the source drew).
#[derive(Debug, Clone, PartialEq)]
pub struct SourcePage {
    pub url: String,
    pub image_url: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
struct PageReference {
    #[serde(skip_serializing_if = "Option::is_none")]
    context: Option<BTreeMap<String, String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    zip_path: Option<String>,
}

impl PageReference {
    fn parse(url: &str) -> Option<Self> {
        serde_json::from_str(url.strip_prefix(PAGE_PREFIX)?).ok()
    }

    fn url(&self) -> String {
        if self.context.is_none() && self.zip_path.is_none() {
            return String::new();
        }
        format!("{PAGE_PREFIX}{}", serde_json::to_string(self).unwrap_or_default())
    }
}

type Job = Box<dyn FnOnce(&mut WorkerState) + Send>;

struct WorkerState {
    engine: Engine,
    wasm: Vec<u8>,
    module: Option<Module>,
    instance: Option<Instance>,
    services: Services,
}

impl WorkerState {
    fn ready(&mut self) -> Result<&mut Instance, AixError> {
        if self.instance.is_none() {
            if self.module.is_none() {
                self.module = Some(
                    Module::new(&self.engine, &self.wasm[..])
                        .map_err(|e| AixError::Unsupported(format!("the module doesn't load: {e}")))?,
                );
            }
            let mut created = Instance::new(
                &self.engine,
                self.module.as_ref().expect("module"),
                self.services.clone(),
            )?;
            created.call_void("start", &[])?;
            self.instance = Some(created);
        }
        Ok(self.instance.as_mut().expect("instance"))
    }
}

/// The names of a module's exported functions, without instantiating it.
pub fn exports(wasm: &[u8]) -> Result<HashSet<String>, AixError> {
    let module = Module::new(&Engine::default(), wasm)
        .map_err(|e| AixError::Unsupported(format!("the module doesn't load: {e}")))?;
    Ok(module
        .exports()
        .filter(|e| matches!(e.ty(), ExternType::Func(_)))
        .map(|e| e.name().to_string())
        .collect())
}

pub struct AixSource {
    pub id: i64,
    pub info: SourceInfo,
    pub config: SourceConfig,
    pub name: String,
    pub lang: String,
    pub base_url: String,
    pub supports_latest: bool,
    pub nsfw: bool,
    /// Built-in settings, `settings.json`'s, then `get_settings`'s.
    pub settings: Vec<Setting>,
    pub exports: HashSet<String>,
    static_listings: Vec<Listing>,
    static_filters: Vec<Filter>,
    defaults: Arc<Defaults>,
    services: Services,
    jobs: Mutex<mpsc::Sender<Job>>,
    /// Manga (with chapters) exactly as the source last returned them, for `get_page_list`.
    cache: Mutex<HashMap<String, Manga>>,
    /// The last chapter archive downloaded, so its pages don't download it once each.
    zip_cache: Mutex<Option<(String, Arc<Vec<u8>>)>>,
}

impl AixSource {
    /// Builds the source for an installed package. Nothing runs until the source is first used.
    pub fn new(package: &Package, extra_settings: Vec<Setting>, env: SourceEnv) -> Result<Arc<AixSource>, AixError> {
        let exports = exports(&package.wasm)?;
        let info = package.info.clone();
        let id = app_id(&info.id);
        let mut settings = builtin_settings(&info, &package.config);
        settings.extend(package.settings.iter().cloned());
        settings.extend(extra_settings);
        let mut seen = HashSet::new();
        settings.retain(|s| seen.insert(s.key.clone()));
        let defaults = Arc::new(Defaults::new(env.store.clone(), kinds(&settings), fallbacks(&settings)));
        let name = info.name.clone();
        let log = env.log.clone();
        let services = Services {
            net: env.net.clone(),
            runtime: env.runtime.clone(),
            defaults: defaults.clone(),
            log: Arc::new(move |m: &str| log(&format!("[{name}] {m}"))),
            site: info.base_url(),
            rate_limits_enabled: env.rate_limits_enabled,
            limiter: Arc::default(),
        };
        let (tx, rx) = mpsc::channel::<Job>();
        let wasm = package.wasm.clone();
        let worker_services = services.clone();
        std::thread::Builder::new()
            .name(format!("aidoku {}", info.id))
            .stack_size(8 * 1024 * 1024)
            .spawn(move || {
                // The instance holds non-thread-safe handles (documents, JavaScript contexts): it lives and dies here.
                let mut state = WorkerState {
                    engine: Engine::default(),
                    wasm,
                    module: None,
                    instance: None,
                    services: worker_services,
                };
                while let Ok(job) = rx.recv() {
                    job(&mut state);
                }
            })
            .map_err(|e| AixError::Aborted(e.to_string()))?;
        Ok(Arc::new(AixSource {
            id,
            lang: match info.languages.as_slice() {
                [one] => one.clone(),
                _ => "all".into(),
            },
            base_url: info.base_url().unwrap_or_default().trim_end_matches('/').to_string(),
            supports_latest: has_latest(&package.listings, &exports),
            nsfw: info.content_rating.unwrap_or(0) >= 2,
            name: info.name.clone(),
            info,
            config: package.config.clone(),
            settings,
            exports,
            static_listings: package.listings.clone(),
            static_filters: package.filters.clone(),
            defaults,
            services,
            jobs: Mutex::new(tx),
            cache: Mutex::default(),
            zip_cache: Mutex::default(),
        }))
    }

    /// Runs `body` against a ready instance, on the source's thread.
    pub async fn run<T: Send + 'static>(
        &self,
        body: impl FnOnce(&mut Instance) -> Result<T, AixError> + Send + 'static,
    ) -> Result<T, AixError> {
        let (tx, rx) = oneshot::channel();
        let job: Job = Box::new(move |state: &mut WorkerState| {
            let result = state.ready().and_then(body);
            if state.instance.as_ref().is_none_or(|i| i.aborted()) {
                state.instance = None;
            }
            let _ = tx.send(result);
        });
        self.jobs
            .lock()
            .map_err(|_| AixError::Aborted("the source stopped".into()))?
            .send(job)
            .map_err(|_| AixError::Aborted("the source stopped".into()))?;
        rx.await.map_err(|_| AixError::Aborted("the source stopped".into()))?
    }

    fn multi_language(&self) -> bool {
        self.info.languages.len() > 1
    }

    // MARK: listings

    /// The listings the source offers: `source.json`'s, then `get_listings`'s.
    pub async fn listings(&self) -> Result<Vec<Listing>, AixError> {
        if !self.exports.contains("get_listings") {
            return Ok(self.static_listings.clone());
        }
        let dynamic = self.run(|i| i.listings()).await?;
        let mut all = self.static_listings.clone();
        all.extend(
            dynamic
                .into_iter()
                .filter(|l| !self.static_listings.iter().any(|s| s.id == l.id)),
        );
        Ok(all)
    }

    pub async fn manga_list(&self, listing: Listing, page: i32) -> Result<MangaPage, AixError> {
        self.run(move |i| i.manga_list(&listing, page)).await
    }

    pub async fn popular(&self, page: i32) -> Result<MangaPage, AixError> {
        if self.exports.contains("get_manga_list") {
            if let Some(l) = popular_listing(&self.listings().await?) {
                return self.manga_list(l, page).await;
            }
        }
        self.search(page, "", &Json::Null).await
    }

    pub async fn latest(&self, page: i32) -> Result<MangaPage, AixError> {
        let listing = if self.exports.contains("get_manga_list") {
            latest_listing(&self.listings().await?)
        } else {
            None
        };
        match listing {
            Some(l) => self.manga_list(l, page).await,
            None => Err(AixError::Unsupported("Latest updates".into())),
        }
    }

    /// `filters.json`'s filters, then `get_filters`'s.
    pub async fn filter_definitions(&self) -> Vec<Filter> {
        let mut all = self.static_filters.clone();
        if self.exports.contains("get_filters") {
            all.extend(self.run(|i| i.dynamic_filters()).await.unwrap_or_default());
        }
        all
    }

    /// The filters as the app's filter sheet draws them.
    pub async fn filters_json(&self) -> Json {
        Json::Array(self.filter_definitions().await.iter().map(Filter::to_json).collect())
    }

    /// A search; `states` is the filter sheet's list with the user's states (or null).
    pub async fn search(&self, page: i32, query: &str, states: &Json) -> Result<MangaPage, AixError> {
        let values = if states.is_array() {
            filters::values(&self.filter_definitions().await, states)
        } else {
            vec![]
        };
        let query = query.trim().to_string();
        self.run(move |i| i.search_manga_list((!query.is_empty()).then_some(query.as_str()), page, &values))
            .await
    }

    // MARK: titles

    /// Details and/or chapters. The result's key is the title's; its chapters are kept for their page lists.
    pub async fn manga_update(&self, manga: Manga, details: bool, chapters: bool) -> Result<Manga, AixError> {
        let input_key = manga.key.clone();
        let mut out = self.run(move |i| i.manga_update(&manga, details, chapters)).await?;
        if out.key.is_empty() {
            out.key = input_key;
        }
        if let Ok(mut cache) = self.cache.lock() {
            let mut stored = out.clone();
            if stored.chapters.is_none() {
                stored.chapters = cache.get(&out.key).and_then(|m| m.chapters.clone());
            }
            cache.insert(out.key.clone(), stored);
        }
        Ok(out)
    }

    /// Chapter name and `url` as the app stores them.
    pub fn app_chapter(&self, manga_key: &str, c: &Chapter) -> (String, String) {
        (chapter_url(manga_key, &c.key), chapter_name(c, self.multi_language()))
    }

    /// The pages of a chapter (`url` as [`AixSource::app_chapter`] made it). Text pages are left out.
    pub async fn pages(&self, chapter_url: &str, name: &str, number: f64) -> Result<Vec<SourcePage>, AixError> {
        let (manga_key, chapter_key) = split_chapter_url(chapter_url);
        // The app only keeps the keys, so after a relaunch the chapter list is fetched once more: some sources need
        // a chapter's `url`.
        let known = self.cache.lock().ok().and_then(|c| c.get(&manga_key).cloned());
        if known.is_none() && !manga_key.is_empty() {
            let _ = self.manga_update(Manga::new(&manga_key, ""), false, true).await;
        }
        let mut manga = self
            .cache
            .lock()
            .ok()
            .and_then(|c| c.get(&manga_key).cloned())
            .unwrap_or_else(|| Manga::new(&manga_key, ""));
        let found = manga
            .chapters
            .take()
            .and_then(|cs| cs.into_iter().find(|c| c.key == chapter_key));
        let chapter = found.unwrap_or_else(|| Chapter {
            title: Some(name.into()),
            chapter_number: (number >= 0.0).then_some(number as f32),
            ..Chapter::new(&chapter_key)
        });
        self.run(move |i| {
            let pages = i.page_list(&manga, &chapter)?;
            Ok(pages
                .into_iter()
                .filter_map(|p| match p.content {
                    PageContent::Url(url, context) => Some(SourcePage {
                        url: PageReference {
                            context,
                            zip_path: None,
                        }
                        .url(),
                        image_url: url,
                    }),
                    PageContent::Image(rid) => i.take_image(rid).map(|data| SourcePage {
                        url: String::new(),
                        image_url: format!(
                            "data:image/png;base64,{}",
                            base64::engine::general_purpose::STANDARD.encode(data)
                        ),
                    }),
                    PageContent::Zip { url, path } => Some(SourcePage {
                        url: PageReference {
                            context: None,
                            zip_path: Some(path),
                        }
                        .url(),
                        image_url: url,
                    }),
                    PageContent::Text(_) => None,
                })
                .collect())
        })
        .await
    }

    // MARK: images

    /// The request an image is fetched with: the source's `get_image_request`, or a plain GET with the site as
    /// `Referer`-giving initiator.
    pub async fn image_request(
        &self,
        image_url: &str,
        context: Option<BTreeMap<String, String>>,
    ) -> Result<yorin_net::Request, AixError> {
        let mut req = if self.exports.contains("get_image_request") {
            let url = image_url.to_string();
            let site = self.services.site.clone();
            self.run(move |i| {
                let r = i.image_request(&url, context.as_ref())?;
                r.to_request(site)
                    .ok_or_else(|| AixError::InvalidResult("get_image_request returned no URL".into()))
            })
            .await?
        } else {
            let mut r = yorin_net::Request::get(image_url);
            r.site = self.services.site.clone();
            r
        };
        req.fetch = Some(yorin_net::FetchKind::Image);
        Ok(req)
    }

    /// A page's image (`url` and `image_url` as [`AixSource::pages`] made them).
    pub async fn fetch_image(&self, url: &str, image_url: &str) -> Result<Vec<u8>, AixError> {
        if let Some(data) = data_url(image_url) {
            return Ok(data);
        }
        let reference = PageReference::parse(url).unwrap_or_default();
        if let Some(path) = &reference.zip_path {
            return self.zip_image(image_url, path).await;
        }
        let req = self.image_request(image_url, reference.context.clone()).await?;
        let request_url = req.url.clone();
        let request_headers: BTreeMap<String, String> = req.headers.iter().cloned().collect();
        let resp = self.services.send_async(req).await?;
        if !self.exports.contains("process_page_image") {
            return Ok(resp.body.to_vec());
        }
        let headers: BTreeMap<String, String> = resp.headers.iter().cloned().collect();
        let status = resp.status;
        let data = resp.body.to_vec();
        let context = reference.context;
        self.run(move |i| {
            i.process_page_image(
                data,
                status,
                headers,
                Some(request_url),
                request_headers,
                context.as_ref(),
            )
        })
        .await
    }

    async fn zip_image(&self, image_url: &str, path: &str) -> Result<Vec<u8>, AixError> {
        let req = self.image_request(image_url, None).await?;
        let key = req.url.clone();
        let cached = self
            .zip_cache
            .lock()
            .ok()
            .and_then(|c| c.as_ref().filter(|(k, _)| *k == key).map(|(_, a)| a.clone()));
        let archive = match cached {
            Some(a) => a,
            None => {
                let a = Arc::new(self.services.send_async(req).await?.body.to_vec());
                if let Ok(mut c) = self.zip_cache.lock() {
                    *c = Some((key, a.clone()));
                }
                a
            }
        };
        let mut zip = zip::ZipArchive::new(std::io::Cursor::new(&archive[..]))
            .map_err(|e| AixError::Package(format!("The chapter archive is unreadable: {e}")))?;
        let mut entry = zip
            .by_name(path)
            .map_err(|_| AixError::Package(format!("{path} is missing from the chapter archive")))?;
        let mut out = Vec::new();
        std::io::Read::read_to_end(&mut entry, &mut out).map_err(|e| AixError::Package(e.to_string()))?;
        Ok(out)
    }

    // MARK: settings

    /// The settings screen: every setting with its current value.
    pub fn settings_view(&self) -> Vec<Json> {
        self.settings
            .iter()
            .map(|s| s.to_view(self.defaults.get(&s.key)))
            .collect()
    }

    /// Stores a value from the settings screen (`null` goes back to the default).
    pub fn set_setting(&self, key: &str, value: &Json) -> Result<(), AixError> {
        let setting = self
            .settings
            .iter()
            .find(|s| s.key == key)
            .ok_or_else(|| AixError::Unsupported(format!("no setting {key}")))?;
        if value.is_null() {
            self.defaults.set(key, None);
            return Ok(());
        }
        let parsed = Value::from_json(value, setting.value_kind())
            .ok_or_else(|| AixError::InvalidResult(format!("{value} is not a value for {key}")))?;
        self.defaults.set(key, Some(&parsed));
        Ok(())
    }
}

impl Services {
    /// Sends a request from async code (images), with the source's rate limit.
    pub async fn send_async(&self, req: yorin_net::Request) -> Result<yorin_net::Response, AixError> {
        let limiter = self.limiter.lock().ok().and_then(|l| l.clone());
        if let Some(l) = limiter {
            l.acquire().await;
        }
        self.net.send(req).await.map_err(AixError::Net)
    }
}

fn data_url(s: &str) -> Option<Vec<u8>> {
    let rest = s.strip_prefix("data:")?;
    let (_, payload) = rest.split_once(',')?;
    base64::engine::general_purpose::STANDARD.decode(payload).ok()
}

fn listing_matching(listings: &[Listing], words: &[&str]) -> Option<Listing> {
    listings
        .iter()
        .find(|l| {
            let text = format!("{} {}", l.id, l.name).to_lowercase();
            words.iter().any(|w| text.contains(w))
        })
        .cloned()
}

/// The listing behind "Popular": one named like it, else the first. `None` means a plain search.
pub fn popular_listing(listings: &[Listing]) -> Option<Listing> {
    listing_matching(listings, &POPULAR_WORDS).or_else(|| listings.first().cloned())
}

pub fn latest_listing(listings: &[Listing]) -> Option<Listing> {
    let popular = popular_listing(listings);
    let rest: Vec<Listing> = listings
        .iter()
        .filter(|l| Some(*l) != popular.as_ref())
        .cloned()
        .collect();
    listing_matching(&rest, &LATEST_WORDS)
}

/// Whether one of `source.json`'s listings reads like "Latest". Dynamic listings are only known once the source
/// runs, so they are not counted.
fn has_latest(listings: &[Listing], exports: &HashSet<String>) -> bool {
    exports.contains("get_manga_list") && latest_listing(listings).is_some()
}

/// Settings Aidoku adds itself: the languages of a multi-language source, and the site when the source lets the user
/// pick one.
fn builtin_settings(info: &SourceInfo, config: &SourceConfig) -> Vec<Setting> {
    let mut out = vec![];
    if info.languages.len() > 1 {
        let fallback = if info.languages.iter().any(|l| l == "en") {
            "en".to_string()
        } else {
            info.languages[0].clone()
        };
        let kind = if config.language_select_type.as_deref() == Some("multi") {
            SettingKind::MultiSelect {
                values: info.languages.clone(),
                titles: None,
                default: Some(vec![fallback]),
            }
        } else {
            SettingKind::Select {
                values: info.languages.clone(),
                titles: None,
                default: Some(fallback),
            }
        };
        out.push(Setting {
            key: LANGUAGES_KEY.into(),
            title: "Language".into(),
            kind,
        });
    }
    if config.allows_base_url_select == Some(true) {
        if let Some(urls) = info.urls.as_ref().filter(|u| u.len() > 1) {
            out.push(Setting {
                key: URL_KEY.into(),
                title: "Site".into(),
                kind: SettingKind::Select {
                    values: urls.clone(),
                    titles: None,
                    default: Some(urls[0].clone()),
                },
            });
        }
    }
    out
}

/// The type each setting is read back as. Sources always read the languages as a list, even when only one can be
/// picked.
fn kinds(settings: &[Setting]) -> HashMap<String, Kind> {
    let mut out = HashMap::new();
    for s in settings {
        if let Some(k) = s.value_kind() {
            out.entry(s.key.clone()).or_insert(k);
        }
    }
    if out.contains_key(LANGUAGES_KEY) {
        out.insert(LANGUAGES_KEY.into(), Kind::StringArray);
    }
    out
}

fn fallbacks(settings: &[Setting]) -> HashMap<String, Value> {
    let mut out = HashMap::new();
    for s in settings {
        if let Some(v) = s.default_value() {
            out.entry(s.key.clone()).or_insert(v);
        }
    }
    if let Some(Value::String(l)) = out.get(LANGUAGES_KEY).cloned() {
        out.insert(LANGUAGES_KEY.into(), Value::StringArray(vec![l]));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_chapters_like_aidoku() {
        let c = Chapter {
            volume_number: Some(2.0),
            chapter_number: Some(10.5),
            title: Some("Start".into()),
            language: Some("en".into()),
            ..Chapter::new("c")
        };
        assert_eq!(chapter_name(&c, false), "Vol. 2 Ch. 10.5 - Start");
        assert_eq!(chapter_name(&c, true), "Vol. 2 Ch. 10.5 - Start [EN]");
        assert_eq!(chapter_name(&Chapter::new("x"), false), "Chapter");
        assert_eq!(split_chapter_url(&chapter_url("m", "c")), ("m".into(), "c".into()));
    }

    #[test]
    fn picks_popular_and_latest_listings() {
        let l = |id: &str| Listing {
            id: id.into(),
            name: id.into(),
            kind: 0,
        };
        let listings = vec![l("Latest"), l("Popular")];
        assert_eq!(popular_listing(&listings).unwrap().id, "Popular");
        assert_eq!(latest_listing(&listings).unwrap().id, "Latest");
        assert!(latest_listing(&[l("Everything")]).is_none());
    }

    #[test]
    fn page_references_round_trip() {
        let r = PageReference {
            context: Some(BTreeMap::from([("a".into(), "b".into())])),
            zip_path: None,
        };
        assert_eq!(PageReference::parse(&r.url()), Some(r));
        assert_eq!(PageReference::default().url(), "");
    }
}
