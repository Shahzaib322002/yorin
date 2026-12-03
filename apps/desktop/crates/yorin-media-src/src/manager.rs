//! Installed media sources and their repositories (`MediaSourceManager.swift`).
//!
//! Each installed source lives in `<dir>/<source id>/source.js` with `source.json` (the repo entry and the
//! script's SHA-256). Scripts are re-hashed at every launch; a changed or unloadable file lands in
//! [`Manager::broken`]. Our repos' scripts must match their `sha256`; Zangetsu scripts are trusted on first use
//! (a different script under the same version is refused).

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, RwLock},
    time::{SystemTime, UNIX_EPOCH},
};

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

use crate::{
    repo::{self, RepoEntry, RepoFormat, RepoIndex, SemVer},
    setting_values, sha256_hex, HostEnv, MediaError, MediaSource, SettingDef, SettingsStore, MEDIA_API,
};

/// A row of `media_source_repo`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RepoRecord {
    pub url: String,
    pub name: String,
    /// `shiori` or `zangetsu`.
    pub kind: String,
}

/// Where repos and one-time flags are kept (the database in the app).
pub trait RepoStore: Send + Sync + 'static {
    fn repos(&self) -> Vec<RepoRecord>;
    fn save_repo(&self, repo: &RepoRecord);
    fn remove_repo(&self, url: &str);
    fn flag(&self, key: &str) -> bool;
    fn set_flag(&self, key: &str);
}

/// In-memory repo store (tests).
#[derive(Default)]
pub struct MemoryRepoStore {
    repos: RwLock<Vec<RepoRecord>>,
    flags: RwLock<Vec<String>>,
}

impl RepoStore for MemoryRepoStore {
    fn repos(&self) -> Vec<RepoRecord> {
        self.repos.read().map(|r| r.clone()).unwrap_or_default()
    }
    fn save_repo(&self, repo: &RepoRecord) {
        if let Ok(mut r) = self.repos.write() {
            r.retain(|x| x.url != repo.url);
            r.push(repo.clone());
        }
    }
    fn remove_repo(&self, url: &str) {
        if let Ok(mut r) = self.repos.write() {
            r.retain(|x| x.url != url);
        }
    }
    fn flag(&self, key: &str) -> bool {
        self.flags.read().map(|f| f.iter().any(|k| k == key)).unwrap_or(false)
    }
    fn set_flag(&self, key: &str) {
        if let Ok(mut f) = self.flags.write() {
            f.push(key.to_string());
        }
    }
}

pub struct Installed {
    pub entry: RepoEntry,
    pub sha256: String,
    pub source: MediaSource,
}

impl Installed {
    pub fn id(&self) -> i64 {
        self.entry.id()
    }

    pub fn settings(&self) -> &[SettingDef] {
        &self.source.description.settings
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Broken {
    pub id: i64,
    pub name: String,
    pub reason: String,
}

#[derive(Debug, Clone)]
pub struct Available {
    pub entry: RepoEntry,
    pub installed: Option<RepoEntry>,
}

impl Available {
    pub fn has_update(&self) -> bool {
        self.installed.as_ref().is_some_and(|i| self.entry.is_newer_than(i))
    }
}

#[derive(Debug, Clone, Default)]
pub struct Catalog {
    pub available: Vec<Available>,
    /// `(repository, message)` per repo that failed.
    pub failures: Vec<(String, String)>,
}

#[derive(Serialize, Deserialize)]
struct Manifest {
    entry: RepoEntry,
    sha256: String,
}

const SCRIPT_FILE: &str = "source.js";
const MANIFEST_FILE: &str = "source.json";

pub struct Manager {
    dir: PathBuf,
    store: Arc<dyn RepoStore>,
    settings: Arc<dyn SettingsStore>,
    env: HostEnv,
    installed: RwLock<HashMap<i64, Arc<Installed>>>,
    broken: RwLock<HashMap<i64, Broken>>,
}

/// `url?v=<token>`, so a CDN can't hand back a stale file.
pub fn cache_busting(url: &str, token: &str) -> String {
    match url::Url::parse(url) {
        Ok(mut u) => {
            u.query_pairs_mut().append_pair("v", token);
            u.to_string()
        }
        Err(_) => url.to_string(),
    }
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

impl Manager {
    pub fn new(dir: PathBuf, store: Arc<dyn RepoStore>, settings: Arc<dyn SettingsStore>, env: HostEnv) -> Self {
        Self {
            dir,
            store,
            settings,
            env,
            installed: RwLock::new(HashMap::new()),
            broken: RwLock::new(HashMap::new()),
        }
    }

    // ── Repositories ──────────────────────────────────────────────────────────────────────────

    pub fn repositories(&self) -> Vec<RepoRecord> {
        self.store.repos()
    }

    /// Fetches and detects the format, then saves the row.
    pub async fn add_repository(&self, url: &str) -> Result<RepoIndex, MediaError> {
        let index = self.fetch_index(url, true).await?;
        self.store.save_repo(&RepoRecord {
            url: url.to_string(),
            name: index.name.clone(),
            kind: index.format.as_str().into(),
        });
        Ok(index)
    }

    /// Forgets the repo; its installed sources stay.
    pub fn remove_repository(&self, url: &str) {
        self.store.remove_repo(url);
    }

    pub async fn fetch_index(&self, url: &str, reload: bool) -> Result<RepoIndex, MediaError> {
        let target = if reload {
            cache_busting(url, &now_secs().to_string())
        } else {
            url.to_string()
        };
        let data = self.download(&target, url).await?;
        repo::parse(&data, url)
    }

    /// Everything all repos offer, merged with what is installed.
    pub async fn catalog(&self, reload: bool) -> Catalog {
        let mut catalog = Catalog::default();
        for record in self.store.repos() {
            match self.fetch_index(&record.url, reload).await {
                Ok(index) => {
                    let installed = self.installed.read().map(|m| m.clone()).unwrap_or_default();
                    catalog
                        .available
                        .extend(index.entries.into_iter().map(|entry| Available {
                            installed: installed.get(&entry.id()).map(|i| i.entry.clone()),
                            entry,
                        }));
                }
                Err(e) => catalog.failures.push((record.url.clone(), e.to_string())),
            }
        }
        catalog
    }

    async fn download(&self, url: &str, shown: &str) -> Result<Vec<u8>, MediaError> {
        let mut request = yorin_net::Request::get(url);
        request.timeout = Some(std::time::Duration::from_secs(30));
        let response = self
            .env
            .transport
            .send(request)
            .await
            .map_err(|e| MediaError::Repository(format!("{shown}: {e}")))?;
        if !(200..300).contains(&response.status) {
            return Err(MediaError::Repository(format!(
                "{shown} answered HTTP {}.",
                response.status
            )));
        }
        Ok(response.body.to_vec())
    }

    // ── Installed sources ─────────────────────────────────────────────────────────────────────

    /// Loads every installed source (blocking: each load runs the script). Call once at launch.
    pub fn load_installed(&self) {
        let mut installed = HashMap::new();
        let mut broken = HashMap::new();
        let folders = std::fs::read_dir(&self.dir)
            .map(|d| d.filter_map(Result::ok).collect::<Vec<_>>())
            .unwrap_or_default();
        for folder in folders {
            let Some(id) = folder.file_name().to_str().and_then(|n| n.parse::<i64>().ok()) else {
                continue;
            };
            let path = folder.path();
            let mut name = id.to_string();
            let result = (|| -> Result<Installed, MediaError> {
                let manifest: Manifest = serde_json::from_slice(
                    &std::fs::read(path.join(MANIFEST_FILE)).map_err(|e| MediaError::Load(e.to_string()))?,
                )
                .map_err(|e| MediaError::Load(e.to_string()))?;
                name = manifest.entry.name.clone();
                let data = std::fs::read(path.join(SCRIPT_FILE)).map_err(|e| MediaError::Load(e.to_string()))?;
                let digest = sha256_hex(&data);
                if digest != manifest.sha256 {
                    return Err(MediaError::Integrity {
                        expected: short(&manifest.sha256),
                        actual: short(&digest),
                    });
                }
                self.load(&data, manifest.entry, digest, &[])
            })();
            match result {
                Ok(i) => {
                    installed.insert(id, Arc::new(i));
                }
                Err(e) => {
                    broken.insert(
                        id,
                        Broken {
                            id,
                            name: name.clone(),
                            reason: e.to_string(),
                        },
                    );
                }
            }
        }
        if let Ok(mut m) = self.installed.write() {
            *m = installed;
        }
        if let Ok(mut m) = self.broken.write() {
            *m = broken;
        }
    }

    pub fn installed(&self) -> Vec<Arc<Installed>> {
        let mut list: Vec<_> = self
            .installed
            .read()
            .map(|m| m.values().cloned().collect())
            .unwrap_or_default();
        list.sort_by_key(|i| i.entry.name.to_lowercase());
        list
    }

    pub fn broken(&self) -> Vec<Broken> {
        let mut list: Vec<_> = self
            .broken
            .read()
            .map(|m| m.values().cloned().collect())
            .unwrap_or_default();
        list.sort_by(|a, b| a.name.cmp(&b.name));
        list
    }

    pub fn get(&self, id: i64) -> Option<Arc<Installed>> {
        self.installed.read().ok()?.get(&id).cloned()
    }

    /// Downloads (cache-busted by hash), verifies, loads and saves. Also used for updates.
    pub async fn install(&self, entry: &RepoEntry) -> Result<Arc<Installed>, MediaError> {
        if !entry.is_supported() {
            return Err(MediaError::UnsupportedApi {
                required: entry.media_api,
                available: MEDIA_API,
            });
        }
        let token = match &entry.sha256 {
            Some(s) => s.chars().take(16).collect(),
            None => format!("{}-{}", entry.version, now_secs()),
        };
        let data = self
            .download(&cache_busting(&entry.script_url, &token), &entry.script_url)
            .await?;
        self.install_script(&data, entry)
    }

    pub fn install_script(&self, data: &[u8], entry: &RepoEntry) -> Result<Arc<Installed>, MediaError> {
        if !entry.is_supported() {
            return Err(MediaError::UnsupportedApi {
                required: entry.media_api,
                available: MEDIA_API,
            });
        }
        let digest = sha256_hex(data);
        let id = entry.id();
        let current = self.get(id);
        match &entry.sha256 {
            Some(expected) if *expected != digest => {
                return Err(MediaError::Integrity {
                    expected: short(expected),
                    actual: short(&digest),
                })
            }
            Some(_) => {}
            None if entry.format == RepoFormat::Shiori => {
                return Err(MediaError::Integrity {
                    expected: String::new(),
                    actual: short(&digest),
                })
            }
            None => {
                if let Some(c) = &current {
                    if SemVer::parse(&c.entry.version) == SemVer::parse(&entry.version) && c.sha256 != digest {
                        return Err(MediaError::Integrity {
                            expected: short(&c.sha256),
                            actual: short(&digest),
                        });
                    }
                }
            }
        }
        let previous = current.map(|c| c.settings().to_vec()).unwrap_or_default();
        let loaded = self.load(data, entry.clone(), digest.clone(), &previous)?;
        let folder = self.dir.join(id.to_string());
        std::fs::create_dir_all(&folder).map_err(|e| MediaError::Load(e.to_string()))?;
        write_atomic(&folder.join(SCRIPT_FILE), data)?;
        let manifest = serde_json::to_vec_pretty(&Manifest {
            entry: entry.clone(),
            sha256: digest,
        })
        .map_err(|e| MediaError::Load(e.to_string()))?;
        write_atomic(&folder.join(MANIFEST_FILE), &manifest)?;
        let loaded = Arc::new(loaded);
        if let Ok(mut m) = self.installed.write() {
            m.insert(id, loaded.clone());
        }
        if let Ok(mut m) = self.broken.write() {
            m.remove(&id);
        }
        Ok(loaded)
    }

    /// Removes the files and the source's settings, secrets included.
    pub fn uninstall(&self, id: i64) -> Result<(), MediaError> {
        let definitions = self.get(id).map(|i| i.settings().to_vec()).unwrap_or_default();
        let folder = self.dir.join(id.to_string());
        if folder.exists() {
            std::fs::remove_dir_all(&folder).map_err(|e| MediaError::Load(e.to_string()))?;
        }
        for d in &definitions {
            self.settings.set(id, &d.key, d.is_secret(), None);
        }
        if let Ok(mut m) = self.installed.write() {
            m.remove(&id);
        }
        if let Ok(mut m) = self.broken.write() {
            m.remove(&id);
        }
        Ok(())
    }

    fn load(
        &self,
        data: &[u8],
        entry: RepoEntry,
        sha256: String,
        previous: &[SettingDef],
    ) -> Result<Installed, MediaError> {
        let script = std::str::from_utf8(data).map_err(|_| MediaError::Load("The script is not UTF-8".into()))?;
        let id = entry.id();
        // Secrets need the declared settings, known only once the script ran: load with what is known, then inject
        // the full set.
        let source = MediaSource::load(
            script,
            entry.pkg.as_deref().unwrap_or(&entry.script_id),
            &entry.script_id,
            setting_values(self.settings.as_ref(), id, previous),
            self.env.clone(),
        )?;
        let values = setting_values(self.settings.as_ref(), id, &source.description.settings);
        if values != setting_values(self.settings.as_ref(), id, previous) {
            source.set_settings(values);
        }
        Ok(Installed { entry, sha256, source })
    }

    // ── Settings ──────────────────────────────────────────────────────────────────────────────

    pub fn setting_definitions(&self, id: i64) -> Vec<SettingDef> {
        self.get(id).map(|i| i.settings().to_vec()).unwrap_or_default()
    }

    pub fn setting_values(&self, id: i64) -> Map<String, Value> {
        setting_values(self.settings.as_ref(), id, &self.setting_definitions(id))
    }

    /// Stores a value (`None` clears it) and hands the script the new `__settings` immediately.
    pub fn set_setting(&self, id: i64, key: &str, value: Option<&Value>) -> Result<(), MediaError> {
        let source = self.get(id).ok_or(MediaError::NotInstalled(id))?;
        let secret = source
            .settings()
            .iter()
            .find(|d| d.key == key)
            .is_some_and(SettingDef::is_secret);
        self.settings.set(id, key, secret, value);
        source.source.set_settings(self.setting_values(id));
        Ok(())
    }
}

fn short(hash: &str) -> String {
    let head: String = hash.chars().take(12).collect();
    if head.is_empty() {
        head
    } else {
        format!("{head}…")
    }
}

fn write_atomic(path: &std::path::Path, data: &[u8]) -> Result<(), MediaError> {
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, data).map_err(|e| MediaError::Load(e.to_string()))?;
    std::fs::rename(&tmp, path).map_err(|e| MediaError::Load(e.to_string()))
}
