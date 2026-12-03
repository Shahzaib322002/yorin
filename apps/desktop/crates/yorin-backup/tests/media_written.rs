//! Media written by the desktop media repository (M2: `yorin_db::media`) goes out as Aniyomi 500–503 plus the 7700
//! extras, and comes back the same: export → decode → re-encode is byte-identical, a configured add-on travels only as
//! its `stremio-secret://` placeholder, and restoring the export into a fresh database gives the same rows.

use yorin_backup::*;
use yorin_db::media::{self as db, MediaKind, NetworkEpisode};

fn episode(url: &str, n: f64, season: f64) -> NetworkEpisode {
    NetworkEpisode {
        url: url.into(),
        name: format!("Episode {n}"),
        number: n,
        season,
        ..Default::default()
    }
}

#[test]
fn desktop_media_round_trips() {
    let mut conn = yorin_db::open_in_memory().unwrap();
    let show = db::upsert(
        &conn,
        STREMIO_SOURCE_ID,
        "series/tt0000001",
        MediaKind::Tv,
        "Caminandes",
        None,
    )
    .unwrap();
    db::sync_episodes(
        &mut conn,
        show.id,
        &[
            episode("series/tt0000001:1:1", 1.0, 1.0),
            episode("series/tt0000001:1:2", 2.0, 1.0),
        ],
    )
    .unwrap();
    db::set_external_id(&conn, show.id, "imdb", "tt0000001").unwrap();
    let watching = db::create_category(&conn, "Watching").unwrap();
    db::set_favorite(&conn, show.id, true, &[watching.id as i64]).unwrap();
    let eps = db::episodes(&conn, show.id).unwrap();
    db::record_progress(&conn, eps[0].id as i64, 300_000, 300_000, true).unwrap();
    db::record_progress(&conn, eps[1].id as i64, 61_500, 300_000, false).unwrap();

    let movie = db::upsert(
        &conn,
        STREMIO_SOURCE_ID,
        "movie/tt0000002",
        MediaKind::Movie,
        "Sintel",
        None,
    )
    .unwrap();
    db::sync_episodes(&mut conn, movie.id, &[episode("movie/tt0000002", 1.0, -1.0)]).unwrap();
    db::set_favorite(&conn, movie.id, true, &[]).unwrap();

    let anime = db::upsert(
        &conn,
        4242,
        "/watch/sprite-fright",
        MediaKind::Anime,
        "Sprite Fright",
        None,
    )
    .unwrap();
    db::sync_episodes(&mut conn, anime.id, &[episode("src://1", 1.0, -1.0)]).unwrap();
    db::set_favorite(&conn, anime.id, true, &[watching.id as i64]).unwrap();

    for (url, pos) in [
        ("https://v3-cinemeta.strem.io/manifest.json", 0),
        ("stremio-secret://addon.example/0123456789abcdef", 1),
    ] {
        db::save_addon(
            &conn,
            &db::AddonRow {
                transport_url: url.into(),
                manifest_json: r#"{"id":"x","name":"X","version":"1","resources":["stream"],"types":["movie"]}"#.into(),
                position: pos,
                enabled: true,
                added_at: 1,
            },
        )
        .unwrap();
    }
    db::save_source_repo(
        &conn,
        &db::SourceRepoRow {
            url: "https://raw.githubusercontent.com/example/extensions/repo/media.json".into(),
            name: "example/extensions".into(),
            kind: "shiori".into(),
        },
    )
    .unwrap();

    let options = ExportOptions {
        full_episode_lists: true,
        ..Default::default()
    };
    let context = ExportContext {
        media_source_names: vec![(4242, "Test Source".into())],
        ..Default::default()
    };
    let backup = build_backup(&conn, &options, &context).unwrap();
    assert_eq!(backup.anime.len(), 3);
    let extras = backup.extras.as_ref().unwrap();
    assert_eq!(extras.app_id, DESKTOP_APP_ID);
    assert_eq!(extras.stremio_addons.len(), 2);
    assert!(
        extras.stremio_addons.iter().all(|a| !a.transport_url.contains('?')),
        "a configured URL never leaves the keychain"
    );
    assert_eq!(extras.media_source_repos.len(), 1);

    // Decode → re-encode is byte-identical.
    let bytes = backup.to_protobuf();
    let decoded = Backup::from_protobuf(&bytes).unwrap();
    assert_eq!(decoded, backup);
    assert!(decoded.to_protobuf() == bytes, "re-encoded bytes differ");

    // Restored into a fresh database, the export is the same again.
    let mut fresh = yorin_db::open_in_memory().unwrap();
    let summary = restore_at(&mut fresh, &decoded, &RestoreOptions::default(), 0).unwrap();
    assert!(summary.errors.is_empty(), "{:?}", summary.errors);
    let again = build_backup(&fresh, &options, &context).unwrap();
    assert_eq!(again.anime, backup.anime);
    assert_eq!(again.anime_categories, backup.anime_categories);
    let seen: Vec<bool> = db::episodes(
        &fresh,
        db::media_by_url(&fresh, STREMIO_SOURCE_ID, "series/tt0000001")
            .unwrap()
            .unwrap()
            .id,
    )
    .unwrap()
    .iter()
    .map(|e| e.seen)
    .collect();
    assert_eq!(seen, [true, false]);
}
