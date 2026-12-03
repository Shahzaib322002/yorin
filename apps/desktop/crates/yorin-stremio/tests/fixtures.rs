//! `contracts/fixtures/stremio` and the rules of `docs/media-stremio.md`, as the iOS `StremioTests` check them.

use std::{
    path::PathBuf,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc,
    },
    time::Duration,
};

use yorin_stremio::{
    addons::{self, AddonRef},
    defaults, fixture, library,
    models::{parse_catalog, parse_meta, parse_subtitles},
    routes, streams, BoxFuture, Fetch, Manifest, StremioClient,
};

fn fixture_bytes(name: &str) -> Vec<u8> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../contracts/fixtures/stremio")
        .join(name);
    std::fs::read(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

#[test]
fn manifests_parse_and_answer() {
    let cinemeta = Manifest::parse(&fixture_bytes("cinemeta_manifest.json")).unwrap();
    assert!(cinemeta.serves("meta") && cinemeta.serves("catalog"));
    assert!(cinemeta.answers("meta", "movie", Some("tt1375666")));
    assert!(!cinemeta.answers("stream", "movie", Some("tt1375666")));
    let subs = Manifest::parse(&fixture_bytes("opensubtitles_manifest.json")).unwrap();
    assert!(subs.serves("subtitles"));
    assert!(
        Manifest::parse(br#"{"name":"x"}"#).is_none(),
        "no id means not an add-on"
    );
    assert_eq!(defaults::addons().len(), 2);
    assert!(defaults::is_default(defaults::CINEMETA_URL));
}

#[test]
fn install_links_and_routes() {
    let n = routes::normalize_install_link;
    assert_eq!(
        n("stremio://v3-cinemeta.strem.io/manifest.json").as_deref(),
        Some("https://v3-cinemeta.strem.io/manifest.json")
    );
    assert_eq!(
        n(" example.com/addon ").as_deref(),
        Some("https://example.com/addon/manifest.json")
    );
    assert!(n("ftp://x/y").is_none());
    assert!(n("").is_none());
    assert_eq!(
        routes::meta(defaults::CINEMETA_URL, "series", "tt0903747"),
        "https://v3-cinemeta.strem.io/meta/series/tt0903747.json"
    );
    assert_eq!(
        routes::stream("https://a.example/manifest.json", "series", "tt0903747:1:2"),
        "https://a.example/stream/series/tt0903747:1:2.json"
    );
    assert_eq!(
        routes::configure_url("https://a.example/manifest.json"),
        "https://a.example/configure"
    );
}

#[test]
fn configured_urls_are_secrets() {
    assert!(addons::is_secret("https://a.example/manifest.json?token=abc", false));
    assert!(addons::is_secret(
        "https://a.example/abcdefghijklmnopqrstuvwxyz0123/manifest.json",
        false
    ));
    assert!(addons::is_secret("https://a.example/some/manifest.json", true));
    assert!(!addons::is_secret(defaults::CINEMETA_URL, false));
    let key = addons::placeholder_key("https://a.example/manifest.json?token=abc");
    assert!(key.starts_with("stremio-secret://a.example/"));
    assert_eq!(key.len(), "stremio-secret://a.example/".len() + 16);
    assert!(addons::is_placeholder(&key));
}

#[test]
fn metas_map_to_library_entries() {
    let series = parse_meta(&fixture_bytes("cinemeta_meta_series.json")).unwrap();
    let episodes = library::episodes(&series);
    assert!(!episodes.is_empty());
    assert!(episodes.iter().all(|e| e.season != Some(0)), "specials are left out");
    assert!(episodes[0].url.starts_with("series/tt0903747:"));
    assert_eq!(library::meta_entry_url(&series), "series/tt0903747");
    let movie = parse_meta(&fixture_bytes("cinemeta_meta_movie.json")).unwrap();
    let one = library::episodes(&movie);
    assert_eq!(one.len(), 1);
    assert_eq!(one[0].season, None);
    assert!(library::external_ids(&movie)
        .iter()
        .any(|(k, v)| k == "imdb" && v == "tt1375666"));
    assert_eq!(
        parse_catalog(&fixture_bytes("cinemeta_catalog_movie_top.json")).len(),
        3
    );
    assert_eq!(library::source_id(), library::SOURCE_ID);
}

#[test]
fn streams_hide_torrents_and_keep_links() {
    let parsed = yorin_stremio::models::parse_streams(fixture::STREAMS_JSON.as_bytes());
    let result = streams::map(&parsed, "Test Streams");
    assert_eq!(result.playable.len(), 3);
    assert_eq!(result.hidden_torrents, 2);
    // Torrents are kept apart (never among the playable streams), with what the picker shows.
    assert_eq!(result.torrents.len(), 2);
    let sintel = &result.torrents[0];
    let t = sintel.torrent.as_ref().unwrap();
    assert_eq!(t.info_hash, "08ada5a7a6183aae1e09d831df6748d566095a10");
    assert_eq!(t.file_idx, None);
    assert_eq!(t.seeders, Some(25));
    assert_eq!(t.sources.len(), 2);
    assert_eq!(sintel.stream.quality.as_deref(), Some("1080p"));
    assert_eq!(sintel.video_size, Some(129 * 1024 * 1024));
    assert_eq!(
        result.torrents[1].stream.url,
        "magnet:?xt=urn:btih:0000000000000000000000000000000000000002&so=0"
    );
    assert!(result.playable.iter().all(|p| p.torrent.is_none()));
    assert_eq!(result.trailers.len(), 1);
    assert_eq!(result.external_links.len(), 1);
    assert_eq!(result.playable[0].stream.quality.as_deref(), Some("1080p"));
    assert_eq!(result.playable[0].binge_group.as_deref(), Some("fixture-hls"));
    let mp4 = result
        .playable
        .iter()
        .find(|p| p.stream.url.contains("TearsOfSteel"))
        .unwrap();
    assert_eq!(mp4.stream.headers.get("User-Agent").map(String::as_str), Some("Yorin"));
    assert_eq!(
        streams::hidden_torrents_text(2).as_deref(),
        Some("2 torrent streams hidden")
    );
    assert_eq!(streams::quality("Movie 4K HDR"), Some("2160p"));
}

#[test]
fn torrent_text_gives_seeders_and_size() {
    assert_eq!(
        streams::seeders("Movie.2010.1080p\n👤 52 💾 1.2 GB ⚙️ ExampleSite"),
        Some(52)
    );
    assert_eq!(streams::seeders("Seeders: 7"), Some(7));
    assert_eq!(streams::seeders("no peers info"), None);
    assert_eq!(streams::size_bytes("👤 52 💾 1.5 GB ⚙️ x"), Some(1_610_612_736));
    assert_eq!(streams::size_bytes("700 MB"), Some(734_003_200));
    assert_eq!(streams::size_bytes("1080p"), None);
    // A magnet url stream counts as a torrent with its trackers as sources.
    let parsed = yorin_stremio::models::parse_streams(
        br#"{"streams":[{"name":"x","url":"magnet:?xt=urn:btih:08ADA5A7A6183AAE1E09D831DF6748D566095A10&tr=udp%3A%2F%2Fa.example%3A1"}]}"#,
    );
    let result = streams::map(&parsed, "Magnets");
    assert_eq!(result.hidden_torrents, 1);
    let t = result.torrents[0].torrent.as_ref().unwrap();
    assert_eq!(t.info_hash, "08ada5a7a6183aae1e09d831df6748d566095a10");
    assert_eq!(t.sources, vec!["tracker:udp://a.example:1".to_string()]);
}

#[test]
fn subtitles_are_numbered_per_language() {
    let subs = parse_subtitles(&fixture_bytes("opensubtitles_subtitles.json"));
    let refs = streams::subtitle_refs(&subs);
    assert_eq!(refs.len(), 3);
    let labels: Vec<_> = refs.iter().map(|r| r.label.clone()).collect();
    assert_eq!(labels[0], "English");
    assert_eq!(labels[1], "English 2");
}

struct CountingFetch(AtomicUsize);

impl Fetch for CountingFetch {
    fn get(&self, url: &str, _timeout: Duration) -> BoxFuture<Result<(u16, Vec<u8>), String>> {
        self.0.fetch_add(1, Ordering::SeqCst);
        let answer = if url.contains("/meta/movie/tt1375666") {
            Ok((200, fixture_bytes("cinemeta_meta_movie.json")))
        } else {
            Ok((404, vec![]))
        };
        Box::pin(async move { answer })
    }
}

#[tokio::test]
async fn client_caches_metas_and_asks_stream_addons() {
    let dir = std::env::temp_dir().join(format!("yorin-stremio-cache-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let fetch = Arc::new(CountingFetch(AtomicUsize::new(0)));
    let client = StremioClient::new(Arc::new(fixture::FixtureFetch(fetch.clone())), Some(dir.clone()));
    let meta = client
        .meta(defaults::CINEMETA_URL, "movie", "tt1375666")
        .await
        .unwrap()
        .unwrap();
    assert_eq!(meta.name, "Inception");
    client.meta(defaults::CINEMETA_URL, "movie", "tt1375666").await.unwrap();
    assert_eq!(
        fetch.0.load(Ordering::SeqCst),
        1,
        "the second meta comes from the disk cache"
    );
    assert!(client
        .meta(defaults::CINEMETA_URL, "movie", "tt0000001")
        .await
        .unwrap()
        .is_none());

    let manifest = Manifest::parse_str(fixture::MANIFEST_JSON).unwrap();
    let mut all = defaults::addons();
    all.push(AddonRef::new(fixture::MANIFEST_URL, manifest, true, 2));
    let (merged, outcomes) = client.streams_from(&all, "movie", "tt1375666").await;
    assert_eq!(outcomes.len(), 1, "only the stream add-on is asked");
    assert_eq!(merged.playable.len(), 3);
    assert_eq!(merged.hidden_torrents, 2);
    assert_eq!(merged.torrents.len(), 2);
    let _ = std::fs::remove_dir_all(&dir);
}
