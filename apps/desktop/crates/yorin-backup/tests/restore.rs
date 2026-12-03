//! Restore into and export from the iOS schema (yorin-db), with the iOS rules (`BackupRestoreTests`,
//! `MediaBackupRestoreTests`) and the fixture round trips.

mod common;

use common::*;
use yorin_backup::*;
use yorin_db::rusqlite::Connection;

fn db() -> Connection {
    yorin_db::open_in_memory().unwrap()
}

fn count(conn: &Connection, sql: &str) -> i64 {
    conn.query_row(sql, [], |r| r.get(0)).unwrap()
}

fn small() -> Backup {
    decode(&fixture("media_compat_small")).unwrap()
}

fn large() -> Backup {
    decode(&fixture("media_compat_large")).unwrap()
}

/// What the app passes to export: the fixture's media source names and settings.
fn context_for(backup: &Backup) -> ExportContext {
    ExportContext {
        source_names: Vec::new(),
        media_source_names: backup
            .anime_sources
            .iter()
            .map(|s| (s.source_id, s.name.clone()))
            .collect(),
        settings: backup.extras.as_ref().map(|e| e.settings.clone()).unwrap_or_default(),
    }
}

fn full() -> ExportOptions {
    ExportOptions {
        full_episode_lists: true,
        ..Default::default()
    }
}

#[test]
fn restoring_a_fixture_and_exporting_gives_the_same_manga_bytes() {
    let expected = expected();
    for (name, backup) in [("media_compat_small", small()), ("media_compat_large", large())] {
        let mut conn = db();
        // Clock 0: the fixtures' chapters without a fetch time stay without one, as they were exported.
        let summary = restore_at(&mut conn, &backup, &RestoreOptions::default(), 0).unwrap();
        assert!(summary.errors.is_empty(), "{:?}", summary.errors);
        let again = build_backup(&conn, &full(), &context_for(&backup)).unwrap();
        let manga = again.manga_protobuf();
        assert!(manga == backup.manga_protobuf(), "{name}: manga bytes differ");
        assert_eq!(sha256(&manga), expected[name]["mangaOnlySha256"].as_str().unwrap());
    }
}

/// Media can't come back byte-identical, by design: desktop writes its own app id, iOS (and we) export media
/// tracks ordered by tracker id while the fixture lists AniList before MAL, and local ids replace the writing
/// app's 503 ids. With those normalised, the media part decodes equal.
#[test]
fn restoring_a_fixture_and_exporting_gives_the_same_media() {
    for backup in [small(), large()] {
        let mut conn = db();
        restore_at(&mut conn, &backup, &RestoreOptions::default(), 0).unwrap();
        let again = build_backup(&conn, &full(), &context_for(&backup)).unwrap();
        let normalise = |b: &Backup| {
            let mut b = b.clone();
            let ids: std::collections::HashMap<i64, usize> = b
                .anime
                .iter()
                .enumerate()
                .filter_map(|(i, a)| a.id.map(|id| (id, i)))
                .collect();
            for a in &mut b.anime {
                a.tracking.sort_by_key(|t| t.sync_id);
                a.parent_id = a.parent_id.map(|p| ids[&p] as i64);
                a.id = None;
            }
            for c in &mut b.anime_categories {
                c.id = 0;
            }
            if let Some(e) = &mut b.extras {
                e.app_id = String::new();
            }
            // Export lists only the sources the library uses (iOS does the same); the large fixture keeps the
            // small one's Stremio source without any Stremio entry.
            let used: std::collections::HashSet<i64> = b.anime.iter().map(|a| a.source).collect();
            b.anime_sources.retain(|s| used.contains(&s.source_id));
            (b.anime, b.anime_categories, b.anime_sources, b.extras)
        };
        let (ours, theirs) = (normalise(&again), normalise(&backup));
        assert_eq!(ours.0.len(), theirs.0.len());
        for (a, b) in ours.0.iter().zip(&theirs.0) {
            assert_eq!(a.episodes, b.episodes, "{}", a.url);
            assert_eq!(a, b);
        }
        assert_eq!(ours.1, theirs.1);
        assert_eq!(ours.2, theirs.2);
        assert_eq!(ours.3, theirs.3);
        assert_eq!(again.extras.as_ref().unwrap().app_id, DESKTOP_APP_ID);
    }
    // For the small fixture local ids equal the writing app's (1–4), so even the category ids match.
    let backup = small();
    let mut conn = db();
    restore_at(&mut conn, &backup, &RestoreOptions::default(), 0).unwrap();
    let again = build_backup(&conn, &full(), &context_for(&backup)).unwrap();
    assert_eq!(again.anime_categories, backup.anime_categories);
    assert_eq!(
        again.anime.iter().map(|a| a.id).collect::<Vec<_>>(),
        [Some(1), Some(2), Some(3), Some(4)]
    );
    assert_eq!(again.anime[1].parent_id, Some(1));
}

#[test]
fn identical_library_counts_after_restoring_the_large_fixture() {
    let expected = expected();
    let e = &expected["media_compat_large"];
    let backup = large();
    let mut conn = db();
    let summary = restore(&mut conn, &backup, &RestoreOptions::default()).unwrap();
    let p = backup.preview();
    assert_eq!(
        count(&conn, "SELECT COUNT(*) FROM mangas WHERE favorite = 1"),
        e["mangaCount"].as_i64().unwrap()
    );
    assert_eq!(
        count(&conn, "SELECT COUNT(*) FROM chapters"),
        e["chapterCount"].as_i64().unwrap()
    );
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM categories"), i64::from(p.categories));
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM history"), i64::from(p.history));
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM manga_sync"), i64::from(p.tracks));
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM sources"), i64::from(p.sources));
    assert_eq!(
        count(&conn, "SELECT COUNT(*) FROM media WHERE favorite = 1"),
        e["animeCount"].as_i64().unwrap()
    );
    assert_eq!(
        count(&conn, "SELECT COUNT(*) FROM media_episode"),
        e["episodeCount"].as_i64().unwrap()
    );
    assert_eq!(
        count(&conn, "SELECT COUNT(*) FROM media_episode WHERE seen = 1"),
        e["seenEpisodes"].as_i64().unwrap()
    );
    assert_eq!(
        count(&conn, "SELECT SUM(position_ms) FROM media_episode"),
        e["positionMsTotal"].as_i64().unwrap()
    );
    assert_eq!(
        count(&conn, "SELECT SUM(duration_ms) FROM media_episode"),
        e["durationMsTotal"].as_i64().unwrap()
    );
    assert_eq!(
        count(&conn, "SELECT COUNT(*) FROM media_history"),
        e["historyCount"].as_i64().unwrap()
    );
    assert_eq!(
        count(&conn, "SELECT COUNT(*) FROM media_track WHERE tracker_id = 2"),
        e["tracksBySyncId"]["2"].as_i64().unwrap()
    );
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM media_category"), 2);
    assert_eq!(
        count(&conn, "SELECT COUNT(*) FROM media WHERE kind = 1"),
        e["kinds"]["1"].as_i64().unwrap()
    );
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM stremio_addon"), 2);
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM media_source_repo"), 2);

    assert_eq!(summary.mangas, 40);
    assert_eq!(summary.chapters_added, 80);
    assert_eq!(summary.categories_created, 1);
    assert_eq!(summary.history, 40);
    assert_eq!(summary.tracks, 40);
    assert_eq!(summary.media, 400);
    assert_eq!(summary.episodes_added, 9600);
    assert_eq!(summary.media_categories_created, 2);
    assert_eq!(summary.media_history, 400);
    assert_eq!(summary.media_tracks, 80);
    assert_eq!(summary.stremio_addons_added, 2);
    assert_eq!(summary.media_repos_added, 2);
    assert_eq!(
        summary.sources,
        [SourceName {
            id: "42".into(),
            name: "Synthetic".into()
        }]
    );
    assert_eq!(summary.media_sources.len(), 3);
    assert_eq!(summary.media_sources[2].id, STREMIO_SOURCE_ID.to_string());
    assert_eq!(summary.settings.len(), 6);
    assert_eq!(
        summary.settings[5].strings_value,
        Some(vec!["en".to_string(), "de".to_string()])
    );
}

#[test]
fn restoring_twice_changes_nothing() {
    let backup = small();
    let mut conn = db();
    restore(&mut conn, &backup, &RestoreOptions::default()).unwrap();
    let first = build_backup(&conn, &full(), &ExportContext::default()).unwrap();
    let summary = restore(&mut conn, &backup, &RestoreOptions::default()).unwrap();
    assert_eq!((summary.chapters_added, summary.categories_created), (0, 0));
    assert_eq!((summary.episodes_added, summary.media_categories_created), (0, 0));
    assert_eq!((summary.stremio_addons_added, summary.media_repos_added), (0, 0));
    assert_eq!(build_backup(&conn, &full(), &ExportContext::default()).unwrap(), first);
}

#[test]
fn restored_media_looks_right() {
    let mut conn = db();
    restore(&mut conn, &small(), &RestoreOptions::default()).unwrap();
    let id = |url: &str| -> i64 {
        conn.query_row("SELECT _id FROM media WHERE url = ?1", [url], |r| r.get(0))
            .unwrap()
    };
    let (one, two) = (id("/anime/1"), id("/anime/2"));
    let parent: Option<i64> = conn
        .query_row("SELECT parent_id FROM media WHERE _id = ?1", [two], |r| r.get(0))
        .unwrap();
    assert_eq!(parent, Some(one));
    let season: f64 = conn
        .query_row("SELECT season_number FROM media WHERE _id = ?1", [two], |r| r.get(0))
        .unwrap();
    assert_eq!(season, 2.0);
    let year: Option<i64> = conn
        .query_row("SELECT year FROM media WHERE _id = ?1", [one], |r| r.get(0))
        .unwrap();
    assert_eq!(year, Some(2023));
    assert_eq!(
        count(
            &conn,
            &format!("SELECT COUNT(*) FROM media_categories WHERE media_id = {two}")
        ),
        2
    );
    assert_eq!(
        count(
            &conn,
            &format!("SELECT COUNT(*) FROM media_external_id WHERE media_id = {one}")
        ),
        2
    );
    let positions: Vec<i64> = conn
        .prepare("SELECT position_ms FROM media_episode WHERE media_id = ?1 ORDER BY source_order")
        .unwrap()
        .query_map([one], |r| r.get(0))
        .unwrap()
        .map(Result::unwrap)
        .collect();
    assert_eq!(positions, [1_400_000, 751_500]);
    assert_eq!(
        count(&conn, "SELECT MAX(last_seen) FROM media_history"),
        1_700_000_400_000
    );
    let kind: i64 = conn
        .query_row("SELECT kind FROM media WHERE url = 'movie/tt0000099'", [], |r| r.get(0))
        .unwrap();
    assert_eq!(kind, 2);
}

/// iOS `MediaBackupRestoreTests.mergeRules`.
#[test]
fn media_merge_rules() {
    let mut conn = db();
    let base = small();
    restore(&mut conn, &base, &RestoreOptions::default()).unwrap();
    let mut entry = base.anime[0].clone();
    entry.episodes[0].seen = false;
    entry.episodes[0].last_second_seen = 10;
    entry.episodes[1].last_second_seen = 900_000;
    entry.episodes[1].bookmark = false;
    entry.history = vec![BackupHistory::new("/anime/1/ep/2", 1, 1)];
    entry.categories = vec![1];
    entry.tracking[0].last_chapter_read = 2.0;
    let mut extras = ShioriExtras::new("shiori-android");
    extras.stremio_addons = vec![BackupStremioAddon {
        transport_url: "https://v3-cinemeta.strem.io".into(),
        position: 9,
        enabled: true,
        ..Default::default()
    }];
    let mut category = BackupCategory::new("plan to watch", 1);
    category.flags = 0;
    let update = Backup {
        anime: vec![entry],
        anime_categories: vec![category],
        extras: Some(extras),
        ..Default::default()
    };
    let summary = restore(&mut conn, &update, &RestoreOptions::default()).unwrap();
    assert_eq!(summary.media_categories_created, 0);
    assert_eq!(summary.episodes_added, 0);
    assert_eq!(summary.stremio_addons_added, 0);
    let rows: Vec<(bool, i64, bool)> = conn
        .prepare(
            "SELECT seen, position_ms, bookmark FROM media_episode WHERE url LIKE '/anime/1/%' ORDER BY source_order",
        )
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
        .unwrap()
        .map(Result::unwrap)
        .collect();
    assert_eq!(rows, [(true, 1_400_000, false), (false, 900_000, true)]);
    assert_eq!(
        count(&conn, "SELECT MAX(last_seen) FROM media_history"),
        1_700_000_400_000
    );
    assert_eq!(
        count(&conn, "SELECT COUNT(*) FROM media_categories WHERE media_id = 1"),
        2
    );
    let seen: f64 = conn
        .query_row(
            "SELECT last_episode_seen FROM media_track WHERE media_id = 1 AND tracker_id = 2",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(seen, 2.0);
    assert_eq!(
        count(
            &conn,
            "SELECT position FROM stremio_addon WHERE transport_url = 'https://v3-cinemeta.strem.io'"
        ),
        0
    );
}

/// iOS `BackupRestoreTests.restoreMergesIntoAnExistingLibrary`.
#[test]
fn manga_merge_rules() {
    let mut conn = db();
    let base = small();
    restore(&mut conn, &base, &RestoreOptions::default()).unwrap();
    let mut backup = build_backup(&conn, &ExportOptions::default(), &ExportContext::default()).unwrap();
    for chapter in &mut backup.manga[0].chapters {
        chapter.read = true;
        chapter.last_page_read = 99;
    }
    backup.manga[0].chapters.push(BackupChapter::new("/c/3", "Ch.3"));
    backup.manga[0].history = vec![BackupHistory::new("/c/1", 5, 999_999)];
    backup.manga[0].excluded_scanlators = vec!["Other".into()];
    let summary = restore(&mut conn, &backup, &RestoreOptions::default()).unwrap();
    assert_eq!(summary.categories_created, 0);
    assert_eq!(summary.chapters_added, 1);
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM chapters"), 3);
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM chapters WHERE read = 1"), 2);
    // Chapter 2 was unread with page 7: it is read now, and a read chapter keeps its page.
    assert_eq!(
        count(&conn, "SELECT last_page_read FROM chapters WHERE url = '/c/2'"),
        7
    );
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM mangas_categories"), 1);
    // History: the latest read and the longest time win.
    assert_eq!(count(&conn, "SELECT history_last_read FROM history"), 1_700_000_200_000);
    assert_eq!(count(&conn, "SELECT history_time_read FROM history"), 999_999);
    let filtered: String = conn
        .query_row("SELECT filtered_scanlators FROM mangas", [], |r| r.get(0))
        .unwrap();
    assert_eq!(filtered, "[Bad Scans][Other]");
}

/// iOS `restoreAdoptsFetchTimesForChaptersNeverSeenAsUpdates`.
#[test]
fn restore_adopts_fetch_times_for_chapters_never_seen_as_updates() {
    let mut conn = db();
    conn.execute_batch(
        "INSERT INTO mangas (_id, source, url, title, status, favorite, initialized, viewer, hideTitle, chapter_flags, \
         date_added) VALUES (1, 42, '/m/1', 'Berserk', 0, 1, 0, 0, 0, 0, 1000);
         INSERT INTO chapters (manga_id, url, name, read, bookmark, last_page_read, pages_left, chapter_number, \
         source_order, date_fetch, date_upload) VALUES
         (1, '/c/4', 'Ch.4', 0, 0, 0, 0, 4, 0, 9000, 0),
         (1, '/c/3', 'Ch.3', 0, 0, 0, 0, 3, 1, 1000, 0),
         (1, '/c/2', 'Ch.2', 0, 0, 0, 0, 2, 2, 1000, 0),
         (1, '/c/1', 'Ch.1', 0, 0, 0, 0, 1, 3, 1000, 0);",
    )
    .unwrap();
    let mut entry = BackupManga::new(42, "/m/1");
    entry.title = "Berserk".into();
    entry.date_added = 1000;
    entry.chapters = [(1, 5000), (2, 0), (3, 6000), (4, 7000)]
        .into_iter()
        .map(|(n, fetched)| {
            let mut c = BackupChapter::new(format!("/c/{n}"), format!("Ch.{n}"));
            c.date_fetch = fetched;
            c
        })
        .collect();
    let summary = restore(
        &mut conn,
        &Backup {
            manga: vec![entry],
            ..Default::default()
        },
        &RestoreOptions::default(),
    )
    .unwrap();
    assert_eq!(summary.chapters_added, 0);
    let fetched: Vec<(String, i64)> = conn
        .prepare("SELECT url, date_fetch FROM chapters ORDER BY url")
        .unwrap()
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
        .unwrap()
        .map(Result::unwrap)
        .collect();
    let expected: Vec<(String, i64)> = [("/c/1", 5000), ("/c/2", 1000), ("/c/3", 6000), ("/c/4", 9000)]
        .map(|(u, f)| (u.to_string(), f))
        .to_vec();
    assert_eq!(fetched, expected);
}

/// iOS `onlyEpisodesWithStateUnlessFullLists`.
#[test]
fn only_episodes_with_state_unless_full_lists() {
    let mut conn = db();
    let mut entry = BackupAnime::new(3, "/s");
    entry.title = "S".into();
    entry.episodes = (1..=5)
        .map(|n| BackupEpisode::new(format!("/s/{n}"), format!("E{n}")))
        .collect();
    entry.episodes[0].seen = true;
    entry.episodes[1].bookmark = true;
    entry.episodes[2].total_seconds = 100;
    entry.history = vec![BackupHistory::new("/s/3", 5, 0)];
    restore(
        &mut conn,
        &Backup {
            anime: vec![entry],
            ..Default::default()
        },
        &RestoreOptions::default(),
    )
    .unwrap();
    let lean = build_backup(&conn, &ExportOptions::default(), &ExportContext::default()).unwrap();
    let urls: Vec<&str> = lean.anime[0].episodes.iter().map(|e| e.url.as_str()).collect();
    assert_eq!(urls, ["/s/1", "/s/2", "/s/3"]); // /s/3 has history
    let full = build_backup(&conn, &full(), &ExportContext::default()).unwrap();
    assert_eq!(full.anime[0].episodes.len(), 5);
}

/// iOS `importsAnAniyomiBackupIntoMediaTables` and `importsAnAniyomiLegacyBackup`.
#[test]
fn imports_aniyomi_backups() {
    let mut frieren = small().anime[0].clone();
    frieren.kind = 0;
    frieren.external_ids.clear();
    frieren.year = None;
    let current = Backup {
        anime: vec![frieren.clone()],
        anime_categories: vec![BackupCategory::new("Watching", 0)],
        ..Default::default()
    };
    let mut conn = db();
    let summary = restore(
        &mut conn,
        &decode(&current.to_protobuf()).unwrap(),
        &RestoreOptions::default(),
    )
    .unwrap();
    assert_eq!((summary.media, summary.mangas), (1, 0));
    assert_eq!(count(&conn, "SELECT kind FROM media"), 0);
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM media_categories"), 1);
    assert_eq!(count(&conn, "SELECT SUM(duration_ms) FROM media_episode"), 2_880_000);

    let raw = current.to_protobuf();
    let anime = split_fields(&raw).into_iter().find(|(f, _)| *f == 501).unwrap().1;
    let mut legacy = ld(3, &anime);
    legacy.extend(ld(4, &ld(1, b"Watching")));
    let mut source = ld(1, b"Old");
    source.extend(vf(2, 7_001_001));
    legacy.extend(ld(103, &source));
    let mut conn = db();
    let summary = restore(&mut conn, &decode(&legacy).unwrap(), &RestoreOptions::default()).unwrap();
    assert_eq!(summary.media, 1);
    assert_eq!(
        summary.media_sources,
        [SourceName {
            id: "7001001".into(),
            name: "Old".into()
        }]
    );
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM media_categories"), 1);
}

#[test]
fn options_pick_what_is_restored() {
    let mut conn = db();
    let summary = restore(
        &mut conn,
        &small(),
        &RestoreOptions {
            manga: false,
            media: true,
            settings: false,
        },
    )
    .unwrap();
    assert_eq!(summary.mangas, 0);
    assert!(summary.settings.is_empty());
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM mangas"), 0);
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM media"), 4);
    let mut conn = db();
    let summary = restore(
        &mut conn,
        &small(),
        &RestoreOptions {
            manga: true,
            media: false,
            settings: true,
        },
    )
    .unwrap();
    assert_eq!(summary.media, 0);
    assert_eq!(summary.settings.len(), 6);
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM media"), 0);
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM stremio_addon"), 0);
}

#[test]
fn export_options_and_file() {
    let mut conn = db();
    restore(&mut conn, &small(), &RestoreOptions::default()).unwrap();
    let file = export(&conn, &ExportOptions::default()).unwrap();
    assert!(is_gzip(&file));
    let raw = decompress(&file).unwrap();
    assert_eq!(top_level_fields(&raw), [1, 2, 101, 500, 501, 502, 503, 7700]);
    let back = decode(&file).unwrap();
    assert_eq!(back.extras.unwrap().app_id, DESKTOP_APP_ID);
    // Media sources have no table of names: without the app's names they are written nameless.
    assert!(back.anime_sources.iter().all(|s| s.name.is_empty()));

    let bare = ExportOptions {
        categories: false,
        chapters: false,
        history: false,
        tracking: false,
        media: false,
        full_episode_lists: false,
    };
    let backup = build_backup(&conn, &bare, &ExportContext::default()).unwrap();
    assert!(backup.categories.is_empty() && backup.anime.is_empty() && backup.extras.is_none());
    let m = &backup.manga[0];
    assert!(m.chapters.is_empty() && m.categories.is_empty() && m.history.is_empty() && m.tracking.is_empty());
    assert_eq!(top_level_fields(&backup.to_protobuf()), [1, 101]);

    let names = ExportContext {
        source_names: vec![(42, "Renamed".into())],
        ..Default::default()
    };
    assert_eq!(
        build_backup(&conn, &bare, &names).unwrap().sources,
        [BackupSource::new("Renamed", 42)]
    );
}

#[test]
fn a_failing_entry_is_reported_and_the_rest_restores() {
    let mut conn = db();
    conn.execute_batch(
        "CREATE TRIGGER fail_bad BEFORE INSERT ON chapters WHEN NEW.url = '/bad' BEGIN SELECT RAISE(ABORT, 'nope'); END;",
    )
    .unwrap();
    let mut bad = BackupManga::new(1, "/m/bad");
    bad.title = "Bad".into();
    bad.chapters = vec![BackupChapter::new("/bad", "x")];
    let mut good = BackupManga::new(1, "/m/good");
    good.title = "Good".into();
    let summary = restore(
        &mut conn,
        &Backup {
            manga: vec![bad, good],
            ..Default::default()
        },
        &RestoreOptions::default(),
    )
    .unwrap();
    assert_eq!(summary.mangas, 1);
    assert_eq!(summary.errors.len(), 1);
    assert!(summary.errors[0].starts_with("Bad: "));
    // The failed entry was rolled back whole.
    assert_eq!(count(&conn, "SELECT COUNT(*) FROM mangas"), 1);
}
