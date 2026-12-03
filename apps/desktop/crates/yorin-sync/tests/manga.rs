//! Manga folder sync: the iOS golden files, the engine against a real folder, and the database merge rules
//! (ports of `SyncCompatibilityTests`, `SyncEngineTests`, `SyncDatabaseTests`, `SyncMergeTests`,
//! `SyncPositionTests`, `SyncFetchDateTests`, `SyncScanlatorTests`).

mod common;

use common::{fixture, fixture_line, TempFolder, TestDevice};
use yorin_sync::model::{
    Stamped, SyncCategory, SyncChapter, SyncCustomInfo, SyncLibraryState, SyncManga, SyncMangaKey, SyncPositionDevice,
    SyncSnapshot, SyncTrack, SyncTrackLink,
};
use yorin_sync::{merge, FileError, SyncFile};

const MAC_NOW: i64 = 1_764_600_000_000;

// MARK: Golden files

#[test]
fn ios_file_reencodes_byte_for_byte() {
    let data = fixture_line("ios-devices-format3.json");
    let file = SyncFile::decode(&data).unwrap();
    assert_eq!(file.format, 3);
    assert_eq!(file.device.name, "iPhone");
    let manga = &file.snapshot.manga[0];
    assert_eq!(manga.key.source, 2_499_283_573_021_220_255);
    assert_eq!(manga.chapters[0].info.as_ref().unwrap().number, 5.0);
    assert_eq!(
        manga.chapters[1].info.as_ref().unwrap().date_fetch,
        Some(1_764_400_005_000)
    );
    assert_eq!(manga.tracks[0].score.value, 8.5);
    let extras = file.extras.as_ref().unwrap();
    assert_eq!(extras.covers.len(), 1);
    assert_eq!(extras.settings.len(), 2);
    // Sorted keys, no slash escaping, 5.0 written as 5, `\n` in a key escaped: exactly what JSONEncoder wrote.
    assert_eq!(
        String::from_utf8(file.encoded()).unwrap(),
        String::from_utf8(data).unwrap()
    );
}

#[test]
fn ios_file_lands_in_an_empty_database_and_is_republished_the_same() {
    let folder = TempFolder::new();
    std::fs::create_dir_all(folder.devices()).unwrap();
    std::fs::write(folder.devices().join("AAA.json"), fixture("ios-devices-format3.json")).unwrap();
    let mut mac = TestDevice::new("MAC", "MacBook Pro");
    let report = mac.run(&folder, MAC_NOW);
    assert_eq!(report.manga.manga_added, 1);
    assert!(report.changed_local);
    assert!(report.wrote_manga);
    assert!(!report.wrote_media, "no media anywhere: no media file");
    assert_eq!(report.devices_read.len(), 1);
    assert_eq!(report.devices_read[0].name, "iPhone");
    assert_eq!(report.devices_read[0].library_count, 1);
    assert_eq!(report.remote_covers.len(), 1);
    assert_eq!(report.remote_covers[0].url, "/manga/abc");
    assert!(report.errors.is_empty() && report.skipped_newer.is_empty());

    let id: i64 = mac.q("SELECT _id FROM mangas WHERE url = ?", ["/manga/abc"]);
    // A stub, the edited title shown, the source's kept aside; the source's name for the source list.
    assert_eq!(
        mac.q::<String>("SELECT title FROM mangas WHERE _id = ?", [id]),
        "My title"
    );
    assert!(!mac.q::<bool>("SELECT initialized FROM mangas WHERE _id = ?", [id]));
    assert_eq!(
        mac.q::<String>("SELECT source_title FROM manga_custom_info WHERE manga_id = ?", [id]),
        "Frieren"
    );
    assert_eq!(mac.q::<String>("SELECT name FROM sources", []), "MangaDex");
    assert_eq!(
        mac.q::<Option<String>>("SELECT filtered_scanlators FROM mangas WHERE _id = ?", [id]),
        Some("[Bad Scans]".into())
    );
    assert_eq!(mac.q::<String>("SELECT manga_order FROM categories", []), "a");
    assert_eq!(mac.q::<i64>("SELECT COUNT(*) FROM mangas_categories", []), 1);
    assert_eq!(mac.q::<f64>("SELECT score FROM manga_sync", []), 8.5);
    // Chapters with state come with their details; history and the update fetch time too.
    assert_eq!(mac.q::<i64>("SELECT COUNT(*) FROM chapters", []), 2);
    assert_eq!(
        mac.q::<i64>("SELECT last_page_read FROM chapters WHERE url = '/chapter/5'", []),
        22
    );
    assert_eq!(mac.q::<i64>("SELECT history_time_read FROM history", []), 120_000);
    assert_eq!(
        mac.q::<i64>("SELECT date_fetch FROM chapters WHERE url = '/chapter/5.5'", []),
        1_764_400_005_000
    );
    // Times are the phone's, not the Mac's clock.
    let key = "2499283573021220255\n/manga/abc";
    assert_eq!(
        mac.stamp("sync_changes", "manga", key, "favorite"),
        Some(1_764_300_000_000)
    );
    assert_eq!(
        mac.q::<i64>("SELECT MAX(updated_at) FROM sync_changes", []),
        1_764_400_008_000
    );

    // "Continue from page 23 · iPhone".
    let hint = yorin_sync::manga_position_hint(&mac.conn, id, "MAC").unwrap().unwrap();
    assert_eq!(hint.label, "Continue from page 23 · iPhone");
    assert_eq!(hint.position, 22);
    assert_eq!(hint.device_id, "AAA");
    assert_eq!(hint.name, "Ch. 5");
    assert_eq!(hint.updated_at_ms, 1_764_400_003_000);
    assert!(yorin_sync::manga_position_hint(&mac.conn, id, "AAA").unwrap().is_none());

    // What the Mac publishes is field for field what the phone wrote (minus the phone's extras).
    let ours = SyncFile::decode(&std::fs::read(folder.devices().join("MAC.json")).unwrap()).unwrap();
    let theirs = SyncFile::decode(&fixture("ios-devices-format3.json")).unwrap();
    assert_eq!(ours.snapshot, theirs.snapshot);
    assert_eq!(ours.extras, None);
    assert_eq!((ours.format, ours.min_reader, ours.written_at), (3, 1, MAC_NOW));
    assert_eq!(ours.device.name, "MacBook Pro");

    // Nothing new: no rewrite, nothing changed; after the heartbeat the file is written again.
    let again = mac.run(&folder, MAC_NOW + 60_000);
    assert!(!again.wrote_manga);
    assert!(!again.changed_local);
    assert!(mac.run(&folder, MAC_NOW + 7 * 3600 * 1000).wrote_manga);
}

#[test]
fn format1_files_read_with_defaults() {
    // `SyncCompatibilityTests.newBuildsReadOldFiles`.
    let file = SyncFile::decode(&fixture("ios-devices-format1.json")).unwrap();
    assert_eq!(file.extras, None);
    assert_eq!(file.snapshot.categories[0].sort, Stamped::unset(String::new()));
}

#[test]
fn newer_formats_are_refused_with_ios_message() {
    let error = SyncFile::decode(&fixture("ios-devices-newer.json")).unwrap_err();
    assert_eq!(
        error,
        FileError::NewerFormat {
            device: "Future".into(),
            format: 9
        }
    );
    assert_eq!(
        error.to_string(),
        "Future uses a newer sync format. Update the app on this device to sync with it."
    );
}

#[test]
fn older_builds_still_find_their_keys() {
    // `SyncCompatibilityTests.olderBuildsReadNewFiles`: what we write keeps the format-1 keys.
    let mut category = SyncCategory::new("c", Stamped::unset("A".into()));
    category.sort = Stamped::new("c".into(), 5);
    let file = SyncFile::new(
        yorin_sync::SyncDevice {
            install_id: "N".into(),
            name: "New".into(),
            brand: "Yorin".into(),
            model: String::new(),
            app_version: String::new(),
        },
        1,
        SyncSnapshot {
            categories: vec![category],
            manga: vec![],
        },
        None,
    );
    let value: serde_json::Value = serde_json::from_slice(&file.encoded()).unwrap();
    assert_eq!(value["mr"], 1);
    assert_eq!(value["fv"], 3);
    assert_eq!(value["s"]["c"][0]["n"], serde_json::json!(["A", 0]));
    assert_eq!(value["s"]["c"][0]["x"], serde_json::json!([false, 0]));
    assert!(value.get("x").is_none());
}

// MARK: Engine

#[test]
fn installs_exchange_their_libraries() {
    // `SyncEngineTests.installsExchangeTheirLibraries`.
    let folder = TempFolder::new();
    let mut a = TestDevice::new("AAA", "Phone");
    let mut b = TestDevice::new("BBB", "Mac");
    a.add_manga("/a", 0, true);
    b.add_manga("/b", 0, true);
    let first = a.run(&folder, 1000);
    assert!(first.wrote_manga);
    assert!(first.devices_read.is_empty());
    let second = b.run(&folder, 1000);
    assert_eq!(second.manga.manga_added, 1);
    assert_eq!(second.devices_read[0].id, "AAA");
    assert_eq!(a.run(&folder, 1000).manga.manga_added, 1);
    for device in [&a, &b] {
        assert_eq!(device.favorite("/a"), Some(true));
        assert_eq!(device.favorite("/b"), Some(true));
    }
    let mut files: Vec<_> = std::fs::read_dir(folder.devices())
        .unwrap()
        .map(|e| e.unwrap().file_name().into_string().unwrap())
        .collect();
    files.sort();
    assert_eq!(files, ["AAA.json", "BBB.json"]);
}

#[test]
fn pending_newer_and_unreadable_files_are_reported_not_fatal() {
    // `SyncEngineTests.pendingDownloadsAndUnreadableFilesAreReportedNotFatal`.
    let folder = TempFolder::new();
    std::fs::create_dir_all(folder.devices()).unwrap();
    std::fs::create_dir_all(folder.media()).unwrap();
    std::fs::write(folder.devices().join(".CCC.json.icloud"), b"").unwrap();
    std::fs::write(folder.media().join(".CCC.json.gz.icloud"), b"").unwrap();
    std::fs::write(folder.devices().join("DDD.json"), b"not json").unwrap();
    std::fs::write(folder.devices().join("EEE.json"), fixture("ios-devices-newer.json")).unwrap();
    let mut mac = TestDevice::new("MAC", "Mac");
    let report = mac.run(&folder, 1000);
    assert_eq!(report.pending, ["CCC.json", "media/CCC.json.gz"]);
    assert_eq!(report.pending_placeholders, 2);
    assert_eq!(report.errors.len(), 1);
    assert!(report.errors[0].starts_with("DDD.json: "));
    assert_eq!(
        report.skipped_newer,
        ["EEE.json: Future uses a newer sync format. Update the app on this device to sync with it."]
    );
    assert!(report.wrote_manga);
}

#[test]
fn gzipped_manga_files_are_read() {
    // `SyncEngineTests.gzippedFilesAreRead`.
    use std::io::Write;
    let folder = TempFolder::new();
    std::fs::create_dir_all(folder.devices()).unwrap();
    let mut gz = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
    gz.write_all(&fixture("ios-devices-format3.json")).unwrap();
    std::fs::write(folder.devices().join("AAA.json"), gz.finish().unwrap()).unwrap();
    let mut mac = TestDevice::new("MAC", "Mac");
    assert_eq!(mac.run(&folder, MAC_NOW).manga.manga_added, 1);
}

#[test]
fn a_file_carrying_our_install_id_is_never_merged_as_another_device() {
    let folder = TempFolder::new();
    std::fs::create_dir_all(folder.devices()).unwrap();
    std::fs::write(folder.devices().join("copy.json"), fixture("ios-devices-format3.json")).unwrap();
    let mut mac = TestDevice::new("AAA", "Mac");
    let report = mac.run(&folder, MAC_NOW);
    assert_eq!(report.manga.manga_added, 0);
    assert!(report.devices_read.is_empty());
}

// MARK: Database

#[test]
fn write_paths_record_when_fields_changed() {
    // `SyncDatabaseTests.writePathsRecordWhenFieldsChanged`: the yorin-db triggers stamp as iOS does.
    let phone = TestDevice::new("P", "iPhone");
    phone.at(1000);
    let id = phone.add_manga("/m/1", 3, true);
    assert_eq!(phone.stamp("sync_changes", "manga", "7\n/m/1", "favorite"), Some(1000));
    phone.at(2000);
    phone.exec("UPDATE chapters SET read = 1 WHERE url = '/m/1/c/1'", []);
    assert_eq!(
        phone.stamp("sync_changes", "chapter", "7\n/m/1\n/m/1/c/1", "read"),
        Some(2000)
    );
    assert_eq!(
        phone.stamp("sync_changes", "chapter", "7\n/m/1\n/m/1/c/1", "bookmark"),
        None
    );
    phone.at(3000);
    phone.exec(
        "INSERT INTO categories (name, sort, flags, manga_order) VALUES ('Reading', 0, 0, '')",
        [],
    );
    let category = phone.conn.last_insert_rowid();
    phone.exec(
        "INSERT INTO mangas_categories (manga_id, category_id) VALUES (?, ?)",
        [id, category],
    );
    assert_eq!(
        phone.stamp("sync_changes", "manga", "7\n/m/1", "categories"),
        Some(3000)
    );
}

#[test]
fn applying_twice_changes_nothing() {
    // `SyncDatabaseTests.applyingTwiceChangesNothing`.
    let phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    phone.add_manga("/m/1", 3, true);
    phone.exec("UPDATE chapters SET read = 1 WHERE url = '/m/1/c/2'", []);
    tablet.add_manga("/m/1", 3, true);
    tablet.at(2000);
    tablet.exec("UPDATE chapters SET bookmark = 1 WHERE url = '/m/1/c/3'", []);
    let first = tablet.sync_with(&[&phone]);
    assert_eq!(first.chapters_changed, 1);
    let snapshot = yorin_sync::manga_snapshot(&tablet.conn, None).unwrap();
    let second = tablet.sync_with(&[&phone]);
    assert_eq!(second.total(), 0);
    assert_eq!(yorin_sync::manga_snapshot(&tablet.conn, None).unwrap(), snapshot);
}

#[test]
fn removals_do_not_come_back_until_re_added() {
    // `SyncDatabaseTests.removalsDoNotComeBackUntilReAdded`.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    phone.add_manga("/m/1", 3, true);
    tablet.sync_with(&[&phone]);
    tablet.at(2000);
    tablet.exec("UPDATE mangas SET favorite = 0", []);
    phone.sync_with(&[&tablet]);
    assert_eq!(phone.favorite("/m/1"), Some(false));
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.favorite("/m/1"), Some(false));
    phone.at(3000);
    phone.exec("UPDATE mangas SET favorite = 1", []);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.favorite("/m/1"), Some(true));
}

#[test]
fn manual_unread_after_read_wins() {
    // `SyncDatabaseTests.manualUnreadAfterReadWins`.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.add_manga("/m/1", 3, true);
    tablet.add_manga("/m/1", 3, true);
    phone.at(1000);
    phone.exec("UPDATE chapters SET read = 1 WHERE url = '/m/1/c/1'", []);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.chapter_read("/m/1/c/1"), Some(true));
    tablet.at(2000);
    tablet.exec("UPDATE chapters SET read = 0 WHERE url = '/m/1/c/1'", []);
    phone.sync_with(&[&tablet]);
    tablet.sync_with(&[&phone]);
    assert_eq!(phone.chapter_read("/m/1/c/1"), Some(false));
    assert_eq!(tablet.chapter_read("/m/1/c/1"), Some(false));
}

#[test]
fn same_name_categories_merge_into_one_by_sync_uuid() {
    // `SyncDatabaseTests.sameNameCategoriesMergeIntoOne`.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    let manga = phone.add_manga("/m/1", 3, true);
    phone.at(1000);
    phone.exec(
        "INSERT INTO categories (name, sort, flags, manga_order) VALUES ('Reading', 0, 0, '')",
        [],
    );
    let category = phone.conn.last_insert_rowid();
    phone.exec(
        "INSERT INTO mangas_categories (manga_id, category_id) VALUES (?, ?)",
        [manga, category],
    );
    tablet.at(1500);
    tablet.exec(
        "INSERT INTO categories (name, sort, flags, manga_order) VALUES ('reading ', 0, 0, '')",
        [],
    );
    tablet.sync_with(&[&phone]);
    phone.sync_with(&[&tablet]);
    let live = |d: &TestDevice| -> Vec<String> {
        yorin_sync::manga_snapshot(&d.conn, None)
            .unwrap()
            .categories
            .into_iter()
            .filter(|c| !c.deleted.value)
            .map(|c| c.id)
            .collect()
    };
    assert_eq!(live(&phone).len(), 1);
    assert_eq!(live(&phone), live(&tablet));
    assert_eq!(tablet.q::<i64>("SELECT COUNT(*) FROM categories", []), 1);
    assert_eq!(tablet.q::<i64>("SELECT COUNT(*) FROM mangas_categories", []), 1);

    phone.at(3000);
    phone.exec("UPDATE categories SET name = 'Current'", []);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.q::<String>("SELECT name FROM categories", []), "Current");
}

#[test]
fn category_sorts_sync_but_manual_orders_stay_put() {
    // `SyncDatabaseTests.categorySortsSyncButManualOrdersStayPut`.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    phone.exec(
        "INSERT INTO categories (name, sort, flags, manga_order) VALUES ('Reading', 0, 0, '')",
        [],
    );
    tablet.sync_with(&[&phone]);
    tablet.at(1500);
    tablet.exec("UPDATE categories SET manga_order = '5/3'", []);
    tablet.exec("UPDATE categories SET manga_order = '3/5'", []);
    phone.sync_with(&[&tablet]);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.q::<String>("SELECT manga_order FROM categories", []), "3/5");
    assert_eq!(phone.q::<String>("SELECT manga_order FROM categories", []), "");
    phone.at(2000);
    phone.exec("UPDATE categories SET manga_order = 'f'", []);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.q::<String>("SELECT manga_order FROM categories", []), "f");
}

#[test]
fn three_devices_converge() {
    // `SyncDatabaseTests.threeDevicesConverge`.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    let mut laptop = TestDevice::new("L", "Mac");
    phone.at(1000);
    phone.add_manga("/m/1", 3, true);
    tablet.at(1100);
    tablet.add_manga("/m/2", 3, true);
    laptop.at(1200);
    laptop.add_manga("/m/1", 3, true);
    laptop.at(1300);
    laptop.exec("UPDATE chapters SET read = 1 WHERE url = '/m/1/c/2'", []);
    for _ in 0..2 {
        phone.sync_with(&[&tablet, &laptop]);
        tablet.sync_with(&[&phone, &laptop]);
        laptop.sync_with(&[&phone, &tablet]);
    }
    for device in [&phone, &tablet, &laptop] {
        let snapshot = yorin_sync::manga_snapshot(&device.conn, None).unwrap();
        let library: Vec<_> = snapshot
            .manga
            .iter()
            .filter(|m| m.library.value.favorite)
            .map(|m| m.key.url.as_str())
            .collect();
        assert_eq!(library, ["/m/1", "/m/2"]);
        let read = snapshot.manga[0].chapters.iter().find(|c| c.url == "/m/1/c/2").unwrap();
        assert!(read.read.value);
    }
    assert!(!tablet.q::<bool>("SELECT initialized FROM mangas WHERE url = '/m/1'", []));
}

#[test]
fn history_reaches_a_device_without_the_chapters_and_clearing_sticks() {
    // `SyncDatabaseTests.historyReachesADeviceWithoutTheChapters`, plus the history tombstone.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    phone.add_manga("/m/1", 3, true);
    let chapter = phone.chapter_id("/m/1/c/2");
    phone.exec(
        "INSERT INTO history (history_chapter_id, history_last_read, history_time_read) VALUES (?, 900, 120000)",
        [chapter],
    );
    tablet.at(5000);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.q::<i64>("SELECT history_time_read FROM history", []), 120_000);
    phone.at(6000);
    phone.exec("DELETE FROM history", []);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.q::<i64>("SELECT COUNT(*) FROM history", []), 0);
    // The tablet's own copy of the old history doesn't bring it back on the phone.
    phone.sync_with(&[&tablet]);
    assert_eq!(phone.q::<i64>("SELECT COUNT(*) FROM history", []), 0);
}

#[test]
fn tracker_removals_and_scanlator_filters_travel() {
    let phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    let id = phone.add_manga("/m/1", 1, true);
    phone.exec(
        "INSERT INTO manga_sync (manga_id, sync_id, remote_id, title, last_chapter_read, total_chapters, status, \
         score, remote_url, start_date, finish_date) VALUES (?, 2, 9, 'T', 4, 0, 1, 8, '', 0, 0)",
        [id],
    );
    phone.exec("UPDATE mangas SET filtered_scanlators = '[x][a]'", []);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.q::<f64>("SELECT last_chapter_read FROM manga_sync", []), 4.0);
    assert_eq!(
        tablet.q::<String>("SELECT filtered_scanlators FROM mangas", []),
        "[a][x]"
    );
    phone.at(2000);
    phone.exec("DELETE FROM manga_sync", []);
    phone.exec("UPDATE mangas SET filtered_scanlators = NULL", []);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.q::<i64>("SELECT COUNT(*) FROM manga_sync", []), 0);
    assert_eq!(
        tablet.q::<Option<String>>("SELECT filtered_scanlators FROM mangas", []),
        None
    );
}

#[test]
fn custom_info_edits_and_resets_travel() {
    let phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.at(1000);
    let id = phone.add_manga("/m/1", 0, true);
    phone.exec(
        "INSERT INTO manga_custom_info (manga_id, title, source_title, source_status) VALUES (?, 'Mine', 'Manga /m/1', 0)",
        [id],
    );
    phone.exec("UPDATE mangas SET title = 'Mine'", []);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.q::<String>("SELECT title FROM mangas", []), "Mine");
    phone.at(2000);
    phone.exec("DELETE FROM manga_custom_info", []);
    phone.exec("UPDATE mangas SET title = 'Manga /m/1'", []);
    tablet.sync_with(&[&phone]);
    assert_eq!(tablet.q::<String>("SELECT title FROM mangas", []), "Manga /m/1");
    assert_eq!(tablet.q::<i64>("SELECT COUNT(*) FROM manga_custom_info", []), 0);
}

// MARK: Positions

#[test]
fn another_devices_position_is_remembered_and_passed_on() {
    // `SyncPositionTests.anotherDevicesPositionIsRememberedAndPassedOn` and `positionsSetHereAreLabelled...`.
    let mut phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.add_manga("/m/1", 3, true);
    tablet.add_manga("/m/1", 3, true);
    phone.at(1000);
    phone.exec("UPDATE chapters SET last_page_read = 22 WHERE url = '/m/1/c/2'", []);
    // On the phone itself the position is its own: no hint.
    let phone_id = phone.manga_id("/m/1").unwrap();
    assert!(yorin_sync::manga_position_hint(&phone.conn, phone_id, "P")
        .unwrap()
        .is_none());
    let own = yorin_sync::manga_snapshot(&phone.conn, Some(&phone.position())).unwrap();
    let chapter = own.manga[0].chapters.iter().find(|c| c.url == "/m/1/c/2").unwrap();
    assert_eq!(chapter.last_page_device, Some(phone.position()));

    tablet.sync_with(&[&phone]);
    let tablet_id = tablet.manga_id("/m/1").unwrap();
    let hint = yorin_sync::manga_position_hint(&tablet.conn, tablet_id, "T")
        .unwrap()
        .unwrap();
    assert_eq!(hint.device_name, "iPhone");
    assert_eq!(hint.position, 22);
    assert_eq!(hint.chapter_or_episode_id, tablet.chapter_id("/m/1/c/2"));
    // The tablet republishes the phone's position as the phone's.
    let republished = yorin_sync::manga_snapshot(&tablet.conn, Some(&tablet.position())).unwrap();
    let chapter = republished.manga[0]
        .chapters
        .iter()
        .find(|c| c.url == "/m/1/c/2")
        .unwrap();
    assert_eq!(chapter.last_page_device, Some(phone.position()));

    // Reading on the tablet makes the position its own again.
    tablet.at(2000);
    tablet.exec("UPDATE chapters SET last_page_read = 25 WHERE url = '/m/1/c/2'", []);
    assert!(yorin_sync::manga_position_hint(&tablet.conn, tablet_id, "T")
        .unwrap()
        .is_none());
    phone.sync_with(&[&tablet]);
    let hint = yorin_sync::manga_position_hint(&phone.conn, phone_id, "P")
        .unwrap()
        .unwrap();
    assert_eq!(hint.label, "Continue from page 26 · iPad");
}

#[test]
fn positions_from_older_builds_have_no_device() {
    // `SyncPositionTests.positionsFromOlderBuildsHaveNoDevice`.
    let phone = TestDevice::new("P", "iPhone");
    let mut tablet = TestDevice::new("T", "iPad");
    phone.add_manga("/m/1", 3, true);
    tablet.add_manga("/m/1", 3, true);
    phone.at(1000);
    phone.exec("UPDATE chapters SET last_page_read = 3 WHERE url = '/m/1/c/1'", []);
    let snapshot = yorin_sync::manga_snapshot(&phone.conn, None).unwrap();
    let me = tablet.position();
    yorin_sync::apply_manga(&mut tablet.conn, &[&snapshot], Some(&me)).unwrap();
    let id = tablet.manga_id("/m/1").unwrap();
    assert!(yorin_sync::manga_position_hint(&tablet.conn, id, "T")
        .unwrap()
        .is_none());
    assert_eq!(
        tablet.q::<i64>("SELECT last_page_read FROM chapters WHERE url = '/m/1/c/1'", []),
        3
    );
}

// MARK: Merge

fn key() -> SyncMangaKey {
    SyncMangaKey {
        source: 7,
        url: "/m/1".into(),
    }
}

fn manga(favorite: bool, at: i64, change: impl FnOnce(&mut SyncManga)) -> SyncManga {
    let mut manga = SyncManga::new(key());
    manga.title = "Title".into();
    manga.library = Stamped::new(
        SyncLibraryState {
            favorite,
            date_added: 100,
        },
        at,
    );
    change(&mut manga);
    manga
}

fn chapter(url: &str, read: bool, at: i64) -> SyncChapter {
    let mut chapter = SyncChapter::new(url);
    chapter.read = Stamped::new(read, at);
    chapter
}

fn snap(manga: Vec<SyncManga>) -> SyncSnapshot {
    SyncSnapshot {
        categories: vec![],
        manga,
    }
}

#[test]
fn merge_later_change_wins_per_field_and_read_races() {
    // `SyncMergeTests.laterChangeWinsPerField`, `readAndUnreadRaces`.
    let first = snap(vec![manga(true, 1, |m| {
        m.viewer_flags = Stamped::new(1, 10);
        m.chapter_flags = Stamped::new(5, 30);
    })]);
    let second = snap(vec![manga(true, 1, |m| {
        m.viewer_flags = Stamped::new(2, 20);
        m.chapter_flags = Stamped::new(6, 25);
    })]);
    let result = &merge::merge(&[&first, &second]).snapshot.manga[0];
    assert_eq!(result.viewer_flags, Stamped::new(2, 20));
    assert_eq!(result.chapter_flags, Stamped::new(5, 30));

    let read_latest = snap(vec![manga(true, 1, |m| m.chapters = vec![chapter("/c/1", true, 30)])]);
    let unread_same = snap(vec![manga(true, 1, |m| m.chapters = vec![chapter("/c/1", false, 30)])]);
    for order in [[&read_latest, &unread_same], [&unread_same, &read_latest]] {
        assert!(merge::merge(&order).snapshot.manga[0].chapters[0].read.value);
    }
}

#[test]
fn merge_is_idempotent_and_order_independent_across_three_devices() {
    // `SyncMergeTests.mergeIsIdempotentAndOrderIndependentAcrossThreeDevices`.
    let in_a = manga(true, 5, |m| {
        m.categories = Stamped::new(vec!["a".into()], 5);
        m.chapters = vec![chapter("/c/1", true, 6), chapter("/c/2", true, 8)];
    });
    let a = SyncSnapshot {
        categories: vec![SyncCategory::new("a", Stamped::new("Reading".into(), 3))],
        manga: vec![in_a],
    };
    let in_b = manga(true, 5, |m| {
        m.chapters = vec![chapter("/c/2", false, 12)];
        m.custom_info = Stamped::new(
            Some(SyncCustomInfo {
                title: Some("Mine".into()),
                ..Default::default()
            }),
            11,
        );
        m.tracks = vec![SyncTrack {
            sync_id: 2,
            link: Stamped::new(
                SyncTrackLink {
                    media_id: 42,
                    library_id: None,
                    title: "On AniList".into(),
                    url: String::new(),
                    total_chapters: 0,
                    is_private: false,
                },
                1,
            ),
            status: Stamped::new(1, 10),
            score: Stamped::unset(0.0),
            progress: Stamped::unset(0.0),
            deleted: Stamped::unset(false),
        }];
    });
    let b = SyncSnapshot {
        categories: vec![SyncCategory::new("a", Stamped::new("Now reading".into(), 9))],
        manga: vec![in_b],
    };
    let c = snap(vec![manga(false, 4, |m| m.viewer_flags = Stamped::new(3, 2))]);
    let orders = [
        [&a, &b, &c],
        [&a, &c, &b],
        [&b, &a, &c],
        [&b, &c, &a],
        [&c, &a, &b],
        [&c, &b, &a],
    ];
    let results: Vec<_> = orders.iter().map(|o| merge::merge(o)).collect();
    assert!(results.iter().all(|r| *r == results[0]));
    let result = &results[0];
    assert_eq!(merge::merge(&[&result.snapshot]), *result);
    assert_eq!(merge::merge(&[&result.snapshot, &a, &b, &c]).snapshot, result.snapshot);
    let entry = &result.snapshot.manga[0];
    assert!(entry.library.value.favorite);
    assert_eq!(
        entry.chapters.iter().map(|c| c.read.value).collect::<Vec<_>>(),
        [true, false]
    );
    assert_eq!(entry.custom_info.value.as_ref().unwrap().title.as_deref(), Some("Mine"));
    assert_eq!(entry.viewer_flags.value, 3);
    assert_eq!(entry.tracks[0].status.value, 1);
    assert_eq!(result.snapshot.categories[0].name.value, "Now reading");
}

#[test]
fn merge_same_name_categories_alias_to_smallest_id() {
    // `SyncMergeTests.sameNameCategoriesBecomeOne` and `categoryRenameAndDeletion`.
    let mine = SyncCategory::new("b", Stamped::new("Reading".into(), 1));
    let theirs = SyncCategory::new("a", Stamped::new("reading ".into(), 2));
    let other = SyncCategory::new("c", Stamped::new("Done".into(), 1));
    let first = SyncSnapshot {
        categories: vec![mine, other],
        manga: vec![manga(true, 1, |m| {
            m.categories = Stamped::new(vec!["b".into(), "c".into()], 4)
        })],
    };
    let second = SyncSnapshot {
        categories: vec![theirs],
        manga: vec![],
    };
    let result = merge::merge(&[&first, &second]);
    assert_eq!(result.category_aliases.get("b").map(String::as_str), Some("a"));
    assert_eq!(result.category_aliases.len(), 1);
    let ids: Vec<_> = result.snapshot.categories.iter().map(|c| c.id.as_str()).collect();
    assert_eq!(ids, ["a", "c"]);
    assert_eq!(result.snapshot.manga[0].categories.value, ["a", "c"]);

    let renamed = SyncCategory::new("a", Stamped::new("Current".into(), 20));
    let mut deleted = SyncCategory::new("a", Stamped::unset(String::new()));
    deleted.deleted = Stamped::new(true, 10);
    let after = merge::merge(&[
        &SyncSnapshot {
            categories: vec![renamed],
            manga: vec![],
        },
        &SyncSnapshot {
            categories: vec![deleted],
            manga: vec![],
        },
    ]);
    assert!(after.snapshot.categories[0].deleted.value);
}

#[test]
fn merge_positions_carry_their_device() {
    // `SyncPositionTests.theNewerPositionBringsItsDevice`, `aRelayedPositionKeepsTheKnownDevice`.
    let phone = SyncPositionDevice {
        id: "P".into(),
        name: "iPhone".into(),
    };
    let tablet = SyncPositionDevice {
        id: "T".into(),
        name: "iPad".into(),
    };
    let mut older = SyncChapter::new("/c/1");
    older.last_page_read = Stamped::new(4, 100);
    older.last_page_device = Some(phone.clone());
    let mut newer = SyncChapter::new("/c/1");
    newer.last_page_read = Stamped::new(9, 200);
    newer.last_page_device = Some(tablet.clone());
    for order in [[&older, &newer], [&newer, &older]] {
        let merged = merge::merge_chapters(order.into_iter());
        assert_eq!(merged[0].last_page_read.value, 9);
        assert_eq!(merged[0].last_page_device, Some(tablet.clone()));
    }
    let mut relayed = SyncChapter::new("/c/1");
    relayed.last_page_read = Stamped::new(4, 100);
    for order in [[&older, &relayed], [&relayed, &older]] {
        assert_eq!(
            merge::merge_chapters(order.into_iter())[0].last_page_device,
            Some(phone.clone())
        );
    }
}

#[test]
fn merge_keeps_the_latest_update_fetch_time() {
    // `SyncFetchDateTests.mergeKeepsTheLatestUpdateFetchTime`.
    let with_fetch = |f: Option<i64>| {
        let mut c = SyncChapter::new("/c/1");
        c.info = Some(yorin_sync::model::SyncChapterInfo {
            name: "Ch".into(),
            number: 1.0,
            scanlator: None,
            date_upload: 0,
            source_order: 0,
            date_fetch: f,
        });
        c
    };
    let (a, b, none) = (with_fetch(Some(5)), with_fetch(Some(9)), with_fetch(None));
    let merged = merge::merge_chapters([&none, &a, &b].into_iter());
    assert_eq!(merged[0].info.as_ref().unwrap().date_fetch, Some(9));
}
