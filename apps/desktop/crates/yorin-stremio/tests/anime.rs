//! `contracts/fixtures/stremio-anime` and the rules of `docs/stremio-anime.md`: mapping, capability, request ids and
//! Sub/Dub, against saved metadata replies and a synthetic stream add-on manifest.

use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{
        atomic::{AtomicUsize, Ordering},
        Arc, Mutex,
    },
    time::Duration,
};

use serde_json::Value;
use yorin_media_core::release::{anime_audio, AnimeAudio};
use yorin_stremio::{
    addons::AddonRef,
    anime::{self, Known, Site, Support},
    BoxFuture, Fetch, Manifest, StremioClient,
};

fn fixture(name: &str) -> Vec<u8> {
    let path = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../contracts/fixtures/stremio-anime")
        .join(name);
    std::fs::read(&path).unwrap_or_else(|e| panic!("{}: {e}", path.display()))
}

fn manifest(json: &str) -> Manifest {
    Manifest::parse(json.as_bytes()).unwrap()
}

fn addon(m: Manifest, position: i64) -> AddonRef {
    AddonRef::new(format!("https://a{position}.example/manifest.json"), m, true, position)
}

#[test]
fn kitsu_mappings_parse() {
    let s = anime::parse_kitsu_mapping(&fixture("kitsu_mapping_anilist_series.json")).unwrap();
    assert_eq!(
        (s.id, s.subtype.as_deref(), s.episode_count),
        (46474, Some("TV"), Some(28))
    );
    assert!(!s.is_movie());
    let s2 = anime::parse_kitsu_mapping(&fixture("kitsu_mapping_anilist_season2.json")).unwrap();
    assert_eq!(s2.id, 45857, "the season 2 entry has its own Kitsu id");
    let movie = anime::parse_kitsu_mapping(&fixture("kitsu_mapping_anilist_movie.json")).unwrap();
    assert!(movie.is_movie());
    assert_eq!(anime::parse_kitsu_mapping(&fixture("kitsu_mapping_empty.json")), None);
    assert_eq!(anime::parse_kitsu_mapping(b"<html>"), None);
}

#[test]
fn mapping_precedence_and_imdb_numbering() {
    let anizip = fixture("anizip_season2.json");
    let kitsu = anime::parse_kitsu_mapping(&fixture("kitsu_mapping_anilist_season2.json"));
    let known = Known {
        anilist: Some(145064),
        ..Default::default()
    };
    let ids = anime::combine(&known, kitsu.as_ref(), Some(&anizip));
    assert_eq!(ids.ids.kitsu, Some(45857));
    assert_eq!(ids.ids.mal, Some(51009));
    assert_eq!(ids.ids.imdb.as_deref(), Some("tt12343534"));
    assert!(!ids.movie);
    let refs: Vec<String> = ids.refs(1).iter().map(|r| r.url()).collect();
    assert_eq!(
        refs,
        [
            "series/kitsu:45857:1",
            "anime/kitsu:45857:1",
            "series/mal:51009:1",
            "anime/mal:51009:1",
            "series/tt12343534:2:1",
            "anime/tt12343534:2:1",
        ],
        "entry-relative for kitsu, TVDB season 2 for IMDb"
    );
    // No episode numbering for an episode: no IMDb form.
    assert!(ids.refs(9).iter().all(|r| !r.id.starts_with("tt")));

    // Kitsu's own answer wins over ani.zip's; a source's Kitsu id wins over both.
    let other = anime::KitsuEntry {
        id: 1,
        subtype: Some("TV".into()),
        episode_count: None,
    };
    assert_eq!(anime::combine(&known, Some(&other), Some(&anizip)).ids.kitsu, Some(1));
    assert_eq!(anime::combine(&known, None, Some(&anizip)).ids.kitsu, Some(45857));
    let from_source = Known {
        kitsu: Some(7),
        ..known.clone()
    };
    assert_eq!(
        anime::combine(&from_source, Some(&other), Some(&anizip)).ids.kitsu,
        Some(7)
    );

    // Movies use the bare ids.
    let movie = anime::parse_kitsu_mapping(&fixture("kitsu_mapping_anilist_movie.json"));
    let ids = anime::combine(&Known::default(), movie.as_ref(), None);
    assert!(ids.movie);
    assert_eq!(ids.refs(1)[0].url(), "movie/kitsu:11614");
}

#[test]
fn capability_and_defaults() {
    let streams = Manifest::parse(&fixture("stream_addon_manifest.json")).unwrap();
    assert_eq!(anime::support(&streams), Support::Kitsu, "resource-level idPrefixes");
    assert!(anime::use_for_anime(&streams, None));
    assert!(!anime::use_for_anime(&streams, Some(false)));

    let imdb_only = manifest(
        r#"{"id":"x.imdb","name":"IMDb only","types":["movie","series"],"idPrefixes":["tt"],"resources":["stream"]}"#,
    );
    assert_eq!(anime::support(&imdb_only), Support::ImdbOnly);
    assert!(
        !anime::use_for_anime(&imdb_only, None),
        "IMDb-only is off until switched on"
    );
    assert!(anime::use_for_anime(&imdb_only, Some(true)));

    let cinemeta = manifest(
        r#"{"id":"com.linvo.cinemeta","name":"Cinemeta","types":["movie","series"],"idPrefixes":["tt"],"resources":["catalog","meta"]}"#,
    );
    assert_eq!(anime::support(&cinemeta), Support::None);
    assert!(!anime::use_for_anime(&cinemeta, Some(true)));

    let anime_type = manifest(
        r#"{"id":"x.anime","name":"Anime only","types":["anime"],"resources":[{"name":"stream","types":["anime"],"idPrefixes":["kitsu"]}]}"#,
    );
    assert_eq!(anime::support(&anime_type), Support::Kitsu);
}

#[test]
fn each_addon_gets_the_first_id_it_answers() {
    let anizip = fixture("anizip_season2.json");
    let ids = anime::combine(
        &Known {
            anilist: Some(145064),
            ..Default::default()
        },
        anime::parse_kitsu_mapping(&fixture("kitsu_mapping_anilist_season2.json")).as_ref(),
        Some(&anizip),
    );
    let refs = ids.refs(3);
    let addons = vec![
        addon(Manifest::parse(&fixture("stream_addon_manifest.json")).unwrap(), 0),
        addon(
            manifest(
                r#"{"id":"x.anime","name":"Anime","types":["anime"],"resources":[{"name":"stream","types":["anime"],"idPrefixes":["kitsu"]}]}"#,
            ),
            1,
        ),
        addon(
            manifest(r#"{"id":"x.imdb","name":"IMDb","types":["series"],"idPrefixes":["tt"],"resources":["stream"]}"#),
            2,
        ),
        addon(
            manifest(r#"{"id":"x.off","name":"Off","types":["series"],"idPrefixes":["kitsu"],"resources":["stream"]}"#),
            3,
        ),
    ];
    let asked: Vec<(String, String)> = anime::requests(&addons, &refs, |a| a.manifest.id != "x.off")
        .into_iter()
        .map(|(a, r)| (a.manifest.id.clone(), r.url()))
        .collect();
    assert_eq!(
        asked,
        [
            ("test.example.streams".into(), "series/kitsu:45857:3".into()),
            ("x.anime".into(), "anime/kitsu:45857:3".into()),
            ("x.imdb".into(), "series/tt12343534:2:3".into()),
        ]
    );
}

#[test]
fn release_kinds() {
    let root: Value = serde_json::from_slice(&fixture("release-kinds.json")).unwrap();
    for case in root["cases"].as_array().unwrap() {
        let text = case["text"].as_str().unwrap();
        let got = anime_audio(text, case["title"].as_str());
        assert_eq!(got.as_str(), case["kind"].as_str().unwrap(), "{text}");
    }
    assert_eq!(anime_audio("", None), AnimeAudio::Sub);
}

/// Answers from a map; counts requests.
struct Stub {
    bodies: HashMap<String, (u16, Vec<u8>)>,
    hits: AtomicUsize,
    accepts: Mutex<Vec<String>>,
}

impl Fetch for Stub {
    fn get(&self, url: &str, _: Duration) -> BoxFuture<Result<(u16, Vec<u8>), String>> {
        self.hits.fetch_add(1, Ordering::SeqCst);
        let r = self.bodies.get(url).cloned().unwrap_or((404, vec![]));
        Box::pin(async move { Ok(r) })
    }

    fn get_accepting(&self, url: &str, t: Duration, accept: &'static str) -> BoxFuture<Result<(u16, Vec<u8>), String>> {
        self.accepts.lock().unwrap().push(accept.into());
        self.get(url, t)
    }
}

#[tokio::test]
async fn lookups_are_cached_and_kitsu_pauses_on_429() {
    let dir = std::env::temp_dir().join(format!("yorin-anime-map-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let mut bodies = HashMap::new();
    bodies.insert(
        anime::kitsu_mapping_url(Site::Anilist, 145064),
        (200, fixture("kitsu_mapping_anilist_season2.json")),
    );
    bodies.insert(
        anime::anizip_url(Site::Anilist, 145064),
        (200, fixture("anizip_season2.json")),
    );
    bodies.insert(anime::kitsu_mapping_url(Site::Anilist, 1), (429, vec![]));
    let stub = Arc::new(Stub {
        bodies,
        hits: AtomicUsize::new(0),
        accepts: Mutex::new(vec![]),
    });
    let client = StremioClient::new(stub.clone(), Some(dir.clone()));
    let known = Known {
        anilist: Some(145064),
        ..Default::default()
    };
    let a = client.anime_ids(&known).await;
    assert_eq!(a.ids.kitsu, Some(45857));
    assert_eq!(stub.hits.load(Ordering::SeqCst), 2);
    assert_eq!(stub.accepts.lock().unwrap().as_slice(), ["application/vnd.api+json"]);
    let b = client.anime_ids(&known).await;
    assert_eq!(b.ids.imdb.as_deref(), Some("tt12343534"));
    assert_eq!(
        stub.hits.load(Ordering::SeqCst),
        2,
        "the second lookup is served from the cache"
    );

    // A 429 pauses Kitsu: the next lookup of another id doesn't ask it.
    let none = client
        .anime_ids(&Known {
            anilist: Some(1),
            ..Default::default()
        })
        .await;
    assert_eq!(none.ids.kitsu, None);
    let before = stub.hits.load(Ordering::SeqCst);
    client
        .anime_ids(&Known {
            anilist: Some(2),
            ..Default::default()
        })
        .await;
    assert_eq!(
        stub.hits.load(Ordering::SeqCst),
        before + 1,
        "only ani.zip is asked while Kitsu is paused"
    );
    let _ = std::fs::remove_dir_all(&dir);
}
