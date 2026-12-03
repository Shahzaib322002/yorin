//! Media sync (`docs/media-sync.md`): the golden file, the engine through `media/<installID>.json.gz`, and the
//! merge rules (ports of `MediaSyncEngineTests` and `MediaSyncTests`).

mod common;

use common::{fixture, fixture_line, TempFolder, TestDevice};
use yorin_sync::media_model::{MediaSyncEntry, MediaSyncEpisode, MediaSyncKey, MediaSyncSnapshot};
use yorin_sync::model::{Stamped, SyncPositionDevice};
use yorin_sync::{merge, FileError, MediaSyncFile, SyncFile};

const NOW: i64 = 1_764_600_000_000;

#[test]
fn ios_media_file_reencodes_byte_for_byte_and_gzips() {
    let data = fixture_line("ios-media.json");
    let file = MediaSyncFile::decode(&data).unwrap();
    assert_eq!(
        String::from_utf8(file.json()).unwrap(),
        String::from_utf8(data).unwrap()
    );
    let entry = &file.snapshot.media[0];
    assert_eq!(entry.kind, 1);
    assert_eq!(entry.external_ids["mal"], "52991");
    assert_eq!(entry.tracks[0].dates.value, [1_764_400_000_000, 0]);
    assert_eq!(entry.tracks[0].link.value.library_id, None);
    let gz = file.encoded();
    assert_eq!(&gz[..2], &[0x1F, 0x8B]);
    assert_eq!(MediaSyncFile::decode(&gz).unwrap(), file);
}

#[test]
fn ios_media_file_lands_and_is_republished_the_same() {
    let folder = TempFolder::new();
    std::fs::create_dir_all(folder.media()).unwrap();
    std::fs::write(
        folder.media().join("BBB.json.gz"),
        MediaSyncFile::decode(&fixture("ios-media.json")).unwrap().encoded(),
    )
    .unwrap();
    let mut mac = TestDevice::new("MAC", "MacBook Pro");
    let report = mac.run(&folder, NOW);
    assert_eq!(report.media.media_added, 1);
    assert!(report.wrote_media);
    assert_eq!(report.devices_read.len(), 1);
    assert_eq!(report.devices_read[0].name, "iPad");

    let id: i64 = mac.q("SELECT _id FROM media WHERE url = '/watch/frieren'", []);
    assert_eq!(mac.q::<i64>("SELECT kind FROM media WHERE _id = ?", [id]), 1);
    assert_eq!(
        mac.q::<String>("SELECT value FROM media_external_id WHERE provider = 'imdb'", []),
        "tt22248376"
    );
    assert_eq!(mac.q::<String>("SELECT name FROM media_category", []), "Airing");
    assert_eq!(
        mac.q::<i64>("SELECT start_date FROM media_track", []),
        1_764_400_000_000
    );
    // Episode 6's history was cleared after it was watched: none here.
    assert_eq!(mac.q::<i64>("SELECT COUNT(*) FROM media_history", []), 1);
    assert!(mac.q::<bool>("SELECT seen FROM media_episode WHERE url = '/watch/frieren/ep-6'", []));

    let hint = yorin_sync::media_position_hint(&mac.conn, id, "MAC").unwrap().unwrap();
    assert_eq!(hint.label, "Continue at 12:31 · iPad");
    assert_eq!(hint.position, 751_000);
    assert_eq!(hint.episode_number, Some(5.0));

    let ours = MediaSyncFile::decode(&std::fs::read(folder.media().join("MAC.json.gz")).unwrap()).unwrap();
    let mut theirs = MediaSyncFile::decode(&fixture("ios-media.json")).unwrap();
    // Episode 6's history was cleared after its last watch, so no history row exists here and its `h` is not
    // republished: what an iPad taking the same file in would publish too.
    theirs.snapshot.media[0].episodes[1].last_seen = 0;
    assert_eq!(ours.snapshot, theirs.snapshot);
    // The manga file is untouched by media: plain JSON with nothing of the show in it.
    let raw = std::fs::read_to_string(folder.devices().join("MAC.json")).unwrap();
    assert!(!raw.contains("/watch/"));
    assert!(SyncFile::decode(raw.as_bytes()).unwrap().snapshot.manga.is_empty());

    assert!(!mac.run(&folder, NOW + 60_000).wrote_media);
    assert!(mac.run(&folder, NOW + 7 * 3600 * 1000).wrote_media);
}

#[test]
fn installs_exchange_media_through_their_own_files() {
    // `MediaSyncEngineTests.installsExchangeMediaThroughTheirOwnFiles`.
    let folder = TempFolder::new();
    let mut phone = TestDevice::new("AAA", "iPhone");
    let mut mac = TestDevice::new("BBB", "Mac");
    phone.add_show("/show", 1, true);
    phone.at(5000);
    phone.watch("/show/e/1", 751_000, 1_440_000, 0, 5000);
    assert!(phone.run(&folder, 10_000).wrote_media);
    let second = mac.run(&folder, 10_000);
    assert_eq!(second.media.media_added, 1);
    assert!(second.wrote_media);
    let id = mac.media_id("/show").unwrap();
    let hint = yorin_sync::media_position_hint(&mac.conn, id, "BBB").unwrap().unwrap();
    assert_eq!(hint.device_name, "iPhone");
    assert_eq!(hint.label, "Continue at 12:31 · iPhone");
    let mut files: Vec<_> = std::fs::read_dir(folder.media())
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    files.sort();
    assert_eq!(files, ["AAA.json.gz", "BBB.json.gz"]);
}

#[test]
fn a_device_without_media_writes_no_media_file() {
    let folder = TempFolder::new();
    let mut mac = TestDevice::new("AAA", "Mac");
    assert!(!mac.run(&folder, 1000).wrote_media);
    assert!(!folder.media().exists());
}

#[test]
fn newer_media_formats_are_skipped_with_a_reason() {
    let json = br#"{"fv":9,"mr":9,"d":{"id":"Z","n":"Mac","b":"Yorin","m":"","v":""},"at":1,"s":{"c":[],"m":[]}}"#;
    assert_eq!(
        MediaSyncFile::decode(json).unwrap_err(),
        FileError::NewerFormat {
            device: "Mac".into(),
            format: 9
        }
    );
    let folder = TempFolder::new();
    std::fs::create_dir_all(folder.media()).unwrap();
    std::fs::write(folder.media().join("Z.json.gz"), json).unwrap();
    let mut mac = TestDevice::new("AAA", "Mac");
    let report = mac.run(&folder, 1000);
    assert_eq!(report.skipped_newer.len(), 1);
    assert!(report.skipped_newer[0].starts_with("media/Z.json.gz: Mac uses a newer sync format"));
}

#[test]
fn library_and_watch_state_reach_another_device() {
    // `MediaSyncTests.libraryAndWatchStateReachAnotherDevice`.
    let phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    let id = phone.add_show("/a/1", 3, true);
    phone.exec(
        "INSERT INTO media_external_id (media_id, provider, value) VALUES (?, 'mal', '21')",
        [id],
    );
    phone.at(2000);
    phone.watch("/a/1/e/1", 1_400_000, 1_440_000, 600_000, 2000);
    phone.exec("UPDATE media_episode SET seen = 1 WHERE url = '/a/1/e/1'", []);
    phone.watch("/a/1/e/2", 751_000, 1_440_000, 300_000, 2100);
    let report = tablet.sync_media_with(&[&phone]);
    assert_eq!(report.media_added, 1);
    let tablet_id = tablet.media_id("/a/1").unwrap();
    assert!(tablet.q::<bool>("SELECT favorite FROM media WHERE _id = ?", [tablet_id]));
    assert_eq!(
        tablet.q::<String>("SELECT value FROM media_external_id WHERE provider = 'mal'", []),
        "21"
    );
    assert!(tablet.q::<bool>("SELECT seen FROM media_episode WHERE url = '/a/1/e/1'", []));
    assert_eq!(
        tablet.q::<i64>("SELECT duration_ms FROM media_episode WHERE url = '/a/1/e/2'", []),
        1_440_000
    );
    let hint = yorin_sync::media_position_hint(&tablet.conn, tablet_id, "T")
        .unwrap()
        .unwrap();
    assert_eq!(hint.position, 751_000);
    assert_eq!(hint.device_id, "P");
    // On the phone itself the position is its own.
    assert!(yorin_sync::media_position_hint(&phone.conn, id, "P").unwrap().is_none());
}

#[test]
fn a_later_lower_position_wins() {
    // `MediaSyncTests.aLaterLowerPositionWins`.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    phone.add_show("/a/1", 3, true);
    tablet.sync_media_with(&[&phone]);
    phone.at(2000);
    phone.watch("/a/1/e/1", 1_200_000, 1_440_000, 0, 2000);
    tablet.sync_media_with(&[&phone]);
    tablet.at(3000);
    tablet.watch("/a/1/e/1", 60_000, 1_440_000, 0, 3000);
    phone.sync_media_with(&[&tablet]);
    assert_eq!(
        phone.q::<i64>("SELECT position_ms FROM media_episode WHERE url = '/a/1/e/1'", []),
        60_000
    );
    let id = phone.media_id("/a/1").unwrap();
    let hint = yorin_sync::media_position_hint(&phone.conn, id, "P").unwrap().unwrap();
    assert_eq!(hint.device_name, "iPad");
    tablet.sync_media_with(&[&phone]);
    assert_eq!(
        tablet.q::<i64>("SELECT position_ms FROM media_episode WHERE url = '/a/1/e/1'", []),
        60_000
    );
}

#[test]
fn seen_from_any_device_lands_and_an_explicit_unseen_travels() {
    // `MediaSyncTests.seenFromAnyDeviceLandsAndAnExplicitUnseenTravels`.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    phone.add_show("/a/1", 3, true);
    tablet.at(1000);
    tablet.add_show("/a/1", 3, false);
    tablet.sync_media_with(&[&phone]);
    phone.at(2000);
    phone.exec("UPDATE media_episode SET seen = 1 WHERE url = '/a/1/e/2'", []);
    tablet.at(2500);
    tablet.exec("UPDATE media_episode SET seen = 1 WHERE url = '/a/1/e/3'", []);
    tablet.sync_media_with(&[&phone]);
    phone.sync_media_with(&[&tablet]);
    for device in [&phone, &tablet] {
        assert!(device.q::<bool>("SELECT seen FROM media_episode WHERE url = '/a/1/e/2'", []));
        assert!(device.q::<bool>("SELECT seen FROM media_episode WHERE url = '/a/1/e/3'", []));
    }
    tablet.at(4000);
    tablet.exec("UPDATE media_episode SET seen = 0 WHERE url = '/a/1/e/2'", []);
    phone.sync_media_with(&[&tablet]);
    assert!(!phone.q::<bool>("SELECT seen FROM media_episode WHERE url = '/a/1/e/2'", []));
}

#[test]
fn applying_does_not_echo_as_local_changes() {
    // `MediaSyncTests.applyingDoesNotEchoAsLocalChanges`.
    let phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    phone.add_show("/a/1", 3, true);
    phone.at(2000);
    phone.watch("/a/1/e/1", 5000, 10_000, 0, 2000);
    tablet.at(9000);
    tablet.sync_media_with(&[&phone]);
    let max: i64 = tablet.q("SELECT MAX(updated_at) FROM media_sync_changes", []);
    assert!(max > 0 && max < 9000);
    assert_eq!(tablet.sync_media_with(&[&phone]).total(), 0);
    let ours = yorin_sync::media_snapshot(&phone.conn, Some(&phone.position())).unwrap();
    let theirs = yorin_sync::media_snapshot(&tablet.conn, Some(&tablet.position())).unwrap();
    assert_eq!(ours.media[0].episodes, theirs.media[0].episodes);
    assert_eq!(ours.media[0].library, theirs.media[0].library);
}

#[test]
fn removals_tombstones_and_categories_travel() {
    // `MediaSyncTests.removalsAndCategoriesTravel`.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    let id = phone.add_show("/a/1", 3, true);
    phone.exec("INSERT INTO media_category (name) VALUES ('Airing')", []);
    let category = phone.conn.last_insert_rowid();
    phone.exec(
        "INSERT INTO media_categories (media_id, category_id) VALUES (?, ?)",
        [id, category],
    );
    phone.exec(
        "INSERT INTO media_track (media_id, tracker_id, remote_id, title, last_episode_seen) VALUES (?, 2, 555, 'Show', 4)",
        [id],
    );
    tablet.sync_media_with(&[&phone]);
    let tablet_id = tablet.media_id("/a/1").unwrap();
    assert_eq!(tablet.q::<String>("SELECT name FROM media_category", []), "Airing");
    assert_eq!(
        tablet.q::<i64>("SELECT COUNT(*) FROM media_categories WHERE media_id = ?", [tablet_id]),
        1
    );
    assert_eq!(tablet.q::<f64>("SELECT last_episode_seen FROM media_track", []), 4.0);

    phone.at(3000);
    phone.exec("UPDATE media SET favorite = 0", []);
    phone.exec("DELETE FROM media_track", []);
    tablet.sync_media_with(&[&phone]);
    assert!(!tablet.q::<bool>("SELECT favorite FROM media WHERE _id = ?", [tablet_id]));
    assert_eq!(tablet.q::<i64>("SELECT COUNT(*) FROM media_track", []), 0);
    // The tablet's older copy brings neither back.
    phone.sync_media_with(&[&tablet]);
    assert!(!phone.q::<bool>("SELECT favorite FROM media", []));
    assert_eq!(phone.q::<i64>("SELECT COUNT(*) FROM media_track", []), 0);
}

#[test]
fn history_clearing_is_a_tombstone() {
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    phone.add_show("/a/1", 1, true);
    phone.watch("/a/1/e/1", 9000, 10_000, 9000, 1000);
    tablet.sync_media_with(&[&phone]);
    assert_eq!(tablet.q::<i64>("SELECT COUNT(*) FROM media_history", []), 1);
    phone.at(2000);
    phone.exec("DELETE FROM media_history", []);
    tablet.sync_media_with(&[&phone]);
    assert_eq!(tablet.q::<i64>("SELECT COUNT(*) FROM media_history", []), 0);
    phone.sync_media_with(&[&tablet]);
    assert_eq!(phone.q::<i64>("SELECT COUNT(*) FROM media_history", []), 0);
    // Watching again after the clearing brings history back.
    tablet.at(3000);
    tablet.watch("/a/1/e/1", 1000, 10_000, 1000, 3000);
    phone.sync_media_with(&[&tablet]);
    assert_eq!(phone.q::<i64>("SELECT last_seen FROM media_history", []), 3000);
}

#[test]
fn same_name_media_categories_merge_into_one() {
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    phone.exec("INSERT INTO media_category (name) VALUES ('Airing')", []);
    tablet.at(1500);
    tablet.exec("INSERT INTO media_category (name) VALUES ('airing')", []);
    tablet.sync_media_with(&[&phone]);
    phone.sync_media_with(&[&tablet]);
    let uuid = |d: &TestDevice| d.q::<String>("SELECT sync_uuid FROM media_category", []);
    assert_eq!(tablet.q::<i64>("SELECT COUNT(*) FROM media_category", []), 1);
    assert_eq!(uuid(&phone), uuid(&tablet));
}

#[test]
fn merge_is_order_independent_and_keeps_the_winning_device() {
    // `MediaSyncTests.mergeIsOrderIndependentAndKeepsTheWinningDevice`.
    let snapshot = |position: i64, at: i64, device: &str, seen: bool, seen_at: i64| {
        let mut episode = MediaSyncEpisode::new("/x/1");
        episode.position = Stamped::new(position, at);
        episode.position_device = Some(SyncPositionDevice {
            id: device.into(),
            name: device.into(),
        });
        episode.seen = Stamped::new(seen, seen_at);
        let mut media = MediaSyncEntry::new(MediaSyncKey {
            source: 1,
            url: "/x".into(),
        });
        media.episodes = vec![episode];
        MediaSyncSnapshot {
            categories: vec![],
            media: vec![media],
        }
    };
    let early = snapshot(900_000, 100, "A", true, 100);
    let late = snapshot(30_000, 200, "B", false, 0);
    let forward = merge::merge_media(&[&early, &late]).snapshot;
    let backward = merge::merge_media(&[&late, &early]).snapshot;
    assert_eq!(forward, backward);
    let merged = &forward.media[0].episodes[0];
    assert_eq!(merged.position.value, 30_000);
    assert_eq!(merged.position_device.as_ref().unwrap().id, "B");
    assert!(merged.seen.value);
    assert_eq!(merge::merge_media(&[&forward]).snapshot, forward);
}
