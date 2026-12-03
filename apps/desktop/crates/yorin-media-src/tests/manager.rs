//! The repo manager: install with integrity checks, launch re-hashing, settings and uninstall (`MediaSourceManagerTests`).

use std::{path::Path, sync::Arc};

use serde_json::json;
use yorin_media_src::{
    manager::{Manager, MemoryRepoStore, RepoStore},
    repo, BoxFuture, HostEnv, MediaError, MemorySettings, SettingsStore, Transport,
};
use yorin_net::{NetError, Request, Response};

/// A placeholder repo URL; [`RepoTransport`] serves the fixtures under it.
const REPO: &str = "https://example.com/media.json";

/// Serves the copied `media.json` and scripts by file name.
struct RepoTransport;

impl Transport for RepoTransport {
    fn send(&self, request: Request) -> BoxFuture<Result<Response, NetError>> {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/media");
        let path = request.url.split('?').next().unwrap_or_default().to_string();
        let file = match path.rsplit('/').next().unwrap_or_default() {
            "media.json" => Some(dir.join("media.json")),
            "en.testmedia.js" => Some(dir.join("en.testmedia/script.js")),
            _ => None,
        };
        let response = match file.and_then(|f| std::fs::read(f).ok()) {
            Some(body) => Response {
                status: 200,
                url: request.url.clone(),
                headers: vec![],
                set_cookie: vec![],
                body: body.into(),
            },
            None => Response {
                status: 404,
                url: request.url.clone(),
                headers: vec![],
                set_cookie: vec![],
                body: Vec::new().into(),
            },
        };
        Box::pin(async move { Ok(response) })
    }
}

fn manager(dir: &Path, settings: Arc<MemorySettings>) -> (Manager, Arc<MemoryRepoStore>) {
    let store = Arc::new(MemoryRepoStore::default());
    let env = HostEnv::new(Arc::new(RepoTransport), tokio::runtime::Handle::current());
    (Manager::new(dir.to_path_buf(), store.clone(), settings, env), store)
}

fn scratch(name: &str) -> std::path::PathBuf {
    let dir = std::env::temp_dir().join(format!("yorin-media-src-{name}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn installs_verifies_reloads_and_uninstalls() {
    let dir = scratch("install");
    let settings = Arc::new(MemorySettings::default());
    let (manager, store) = manager(&dir, settings.clone());
    assert!(store.repos().is_empty(), "no repo is built in");

    manager.add_repository(REPO).await.unwrap();
    let catalog = manager.catalog(false).await;
    assert!(catalog.failures.is_empty(), "{:?}", catalog.failures);
    let entry = catalog
        .available
        .iter()
        .find(|a| a.entry.script_id == "testmedia")
        .unwrap()
        .entry
        .clone();
    let installed = manager.install(&entry).await.unwrap();
    assert_eq!(installed.source.description.settings[0].key, "baseUrl");
    let id = entry.id();

    manager
        .set_setting(id, "baseUrl", Some(&json!("https://mirror.example")))
        .unwrap();
    assert_eq!(manager.setting_values(id)["baseUrl"], "https://mirror.example");

    // A second launch loads it again from disk.
    let (again, _) = manager_with(&dir, settings.clone());
    tokio::task::block_in_place(|| again.load_installed());
    assert_eq!(again.installed().len(), 1);
    assert!(again.broken().is_empty());

    // A changed file lands in broken.
    std::fs::write(dir.join(id.to_string()).join("source.js"), "/* changed */").unwrap();
    tokio::task::block_in_place(|| again.load_installed());
    assert!(again.installed().is_empty());
    assert!(again.broken()[0].reason.contains("does not match"));

    // A script that doesn't match the repo's hash is refused.
    let mut wrong = entry.clone();
    wrong.sha256 = Some("0".repeat(64));
    assert!(matches!(
        manager.install(&wrong).await,
        Err(MediaError::Integrity { .. })
    ));

    manager.uninstall(id).unwrap();
    assert!(manager.get(id).is_none());
    assert!(settings.get(id, "baseUrl", false).is_none());
    assert!(!dir.join(id.to_string()).exists());
    let _ = std::fs::remove_dir_all(&dir);
}

fn manager_with(dir: &Path, settings: Arc<MemorySettings>) -> (Manager, Arc<MemoryRepoStore>) {
    manager(dir, settings)
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn zangetsu_scripts_are_trusted_on_first_use() {
    let dir = scratch("tofu");
    let (manager, _) = manager(&dir, Arc::new(MemorySettings::default()));
    let manifest = br#"{"sources":[{"id":"testmedia","name":"Test Media","version":"1.0.0","file":"testmedia.js"}]}"#;
    let index = repo::parse(manifest, "https://example.com/zangetsu/manifest.json").unwrap();
    let entry = &index.entries[0];
    let compat = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/media/compat");
    let first = std::fs::read(compat.join("testmedia.js")).unwrap();
    let installed = tokio::task::block_in_place(|| manager.install_script(&first, entry)).unwrap();
    assert!(!installed.entry.is_verified());
    assert_eq!(installed.source.description.format, "zangetsu");
    // Another script under the same version is refused.
    let other = std::fs::read(compat.parent().unwrap().join("en.testmedia/script.js")).unwrap();
    assert!(matches!(
        tokio::task::block_in_place(|| manager.install_script(&other, entry)),
        Err(MediaError::Integrity { .. })
    ));
    let _ = std::fs::remove_dir_all(&dir);
}
