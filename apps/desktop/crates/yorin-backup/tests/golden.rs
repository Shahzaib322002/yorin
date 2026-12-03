//! Wire-level golden tests: the iOS fixtures decode to the iOS summary, re-encode byte for byte, and the
//! iOS wire tests (`MediaBackupWireTests`, `ProtobufTests`) hold here too.

mod common;

use common::*;
use yorin_backup::model::top;
use yorin_backup::*;

const FIXTURES: [(&str, bool); 2] = [("media_compat_small", true), ("media_compat_large", false)];

/// iOS `MangaGolden.backup()`.
fn golden_manga() -> Backup {
    let mut manga = BackupManga::new(42, "/m/1");
    manga.title = "Synthetic Manga".into();
    manga.author = Some("Author".into());
    manga.genre = vec!["Action".into(), "Drama".into()];
    manga.status = 2;
    manga.thumbnail_url = Some("https://example.org/c.jpg".into());
    manga.date_added = 1_700_000_000_000;
    let mut chapter = BackupChapter::new("/c/1", "Ch.1");
    chapter.read = true;
    chapter.chapter_number = 1.0;
    chapter.date_fetch = 1_700_000_100_000;
    let mut second = BackupChapter::new("/c/2", "Ch.2");
    second.last_page_read = 7;
    second.pages_left = 3;
    second.chapter_number = 2.5;
    manga.chapters = vec![chapter, second];
    manga.categories = vec![0];
    let mut track = BackupTracking::new(2);
    track.media_id = 123_456;
    track.title = "Synthetic Manga".into();
    track.last_chapter_read = 1.0;
    track.score = 8.5;
    track.status = 1;
    manga.tracking = vec![track];
    manga.viewer_flags = Some(0);
    manga.history = vec![BackupHistory::new("/c/1", 1_700_000_200_000, 60000)];
    manga.excluded_scanlators = vec!["Bad Scans".into()];
    Backup {
        manga: vec![manga],
        categories: vec![BackupCategory::new("Reading", 0)],
        sources: vec![BackupSource::new("Synthetic", 42)],
        ..Default::default()
    }
}

/// iOS `MangaGolden.preChangeHex`: the pre-media encoder's bytes (plus the libraryId fix).
const PRE_CHANGE_HEX: &str =
    "0adc01082a12042f6d2f311a0f53796e746865746963204d616e67612a06417574686f723a06416374696f6e3a054472616d6140024a1968\
747470733a2f2f6578616d706c652e6f72672f632e6a70676880d095ffbc3182011a0a042f632f31120443682e31200138a0dd9bffbc314d\
0000803f8201160a042f632f32120443682e3230074d00002040803203880100920126080210002a0f53796e746865746963204d616e6761\
350000803f45000008414801a006c0c407a00601b80600c206110a042f632f3110c0eaa1ffbc3118e0d403e20609426164205363616e7312\
090a0752656164696e67aa060d0a0953796e746865746963102a";

fn hex(s: &str) -> Vec<u8> {
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
        .collect()
}

#[test]
fn fixtures_match_the_ios_summary() {
    let expected = expected();
    for (name, detailed) in FIXTURES {
        let raw = raw(name);
        let backup = Backup::from_protobuf(&raw).unwrap();
        let ours = summary(&backup, &raw, detailed);
        if let Err(diff) = json_eq(&ours, &expected[name], name) {
            panic!("{diff}");
        }
    }
}

#[test]
fn fixtures_reencode_byte_for_byte() {
    let expected = expected();
    for (name, _) in FIXTURES {
        let raw = raw(name);
        assert_eq!(sha256(&raw), expected[name]["protobufSha256"].as_str().unwrap());
        let backup = decode(&fixture(name)).unwrap();
        assert!(backup.to_protobuf() == raw, "{name}: re-encoded bytes differ");
        let manga = backup.manga_protobuf();
        assert_eq!(sha256(&manga), expected[name]["mangaOnlySha256"].as_str().unwrap());
        // The manga fields lead the file unchanged: stock Mihon reads exactly these bytes.
        assert!(raw.starts_with(&manga));
        // A gzip round trip through our own compressor decodes to the same model.
        assert_eq!(decode(&backup.encode().unwrap()).unwrap(), backup);
    }
}

#[test]
fn manga_only_backup_is_byte_identical_to_the_pre_media_encoder() {
    assert_eq!(golden_manga().to_protobuf(), hex(PRE_CHANGE_HEX));
}

#[test]
fn stock_mihon_sees_exactly_the_pre_media_manga_bytes() {
    let raw = raw("media_compat_small");
    let mihon: Vec<u8> = split_fields(&raw)
        .into_iter()
        .filter(|(f, _)| matches!(f, 1 | 2 | 101))
        .flat_map(|(f, p)| ld(f, &p))
        .collect();
    assert_eq!(mihon, hex(PRE_CHANGE_HEX));
    assert_eq!(Backup::from_protobuf(&raw).unwrap().manga, golden_manga().manga);
}

#[test]
fn media_fields_follow_aniyomis_layout() {
    let raw = raw("media_compat_small");
    let fields = split_fields(&raw);
    let numbers = top_level_fields(&raw);
    assert_eq!(numbers, [1, 2, 101, 500, 501, 502, 503, 7700]);
    assert!(numbers.iter().all(|f| !top::NEVER_WRITE.contains(f)));
    assert!(fields.iter().any(|(f, p)| *f == 500 && p.is_empty()));
    let anime: Vec<&Vec<u8>> = fields.iter().filter(|(f, _)| *f == 501).map(|(_, p)| p).collect();
    assert_eq!(anime.len(), 4);
    for entry in &anime {
        let inner = top_level_fields(entry);
        assert!(inner.contains(&1) && inner.contains(&2));
        assert!(inner.iter().all(|f| ![4, 501, 504, 506].contains(f)));
        // kotlinx requires `libraryId` (no default), so it is written even when 0.
        for (_, track) in split_fields(entry).iter().filter(|(f, _)| *f == 18) {
            assert!(top_level_fields(track).contains(&2));
        }
    }
    let backup = Backup::from_protobuf(&raw).unwrap();
    let first = &backup.anime[0];
    assert_eq!(first.title, "Synthetic Anime One");
    assert_eq!(first.tracking.iter().map(|t| t.sync_id).collect::<Vec<_>>(), [2, 1]);
    assert_eq!(first.episodes[1].last_second_seen, 751_500);
    assert_eq!(backup.anime[1].season_number, 2.0);
    assert!(backup.anime[1].episodes[0].fillermark);
    assert_eq!(backup.anime[3].source, STREMIO_SOURCE_ID);
}

#[test]
fn no_media_means_no_media_fields() {
    let mut backup = golden_manga();
    backup.extras = Some(ShioriExtras::new(DESKTOP_APP_ID));
    assert_eq!(top_level_fields(&backup.to_protobuf()), [1, 2, 101]);
}

#[test]
fn settings_keep_their_types() {
    let backup = decode(&fixture("media_compat_small")).unwrap();
    let extras = backup.extras.unwrap();
    assert_eq!(extras.app_id, "shiori-ios");
    assert_eq!(extras.format_version, 1);
    assert!(!extras.stremio_addons[1].enabled);
    let values: Vec<_> = extras.settings.iter().map(|s| s.value.clone()).collect();
    assert_eq!(
        values,
        [
            SettingValue::Bool(false),
            SettingValue::Int(85),
            SettingValue::Int(-10),
            SettingValue::Double(1.25),
            SettingValue::String("ja".into()),
            SettingValue::Strings(vec!["en".into(), "de".into()]),
        ]
    );
}

/// iOS `readsAniyomisLegacyLayout`: anime at 3, categories at 4, sources at 103, no field 500.
#[test]
fn reads_aniyomis_legacy_layout() {
    let small = decode(&fixture("media_compat_small")).unwrap();
    let raw = small.to_protobuf();
    let fields = split_fields(&raw);
    let manga = &fields.iter().find(|(f, _)| *f == 1).unwrap().1;
    let frieren = &fields.iter().find(|(f, _)| *f == 501).unwrap().1;
    let mut bytes = ld(1, manga);
    bytes.extend(ld(3, frieren));
    bytes.extend(ld(4, &ld(1, b"Watching")));
    let mut source = ld(1, b"Old Source");
    source.extend(vf(2, 7_001_001));
    bytes.extend(ld(103, &source));
    let backup = Backup::from_protobuf(&bytes).unwrap();
    assert_eq!(backup.manga.len(), 1);
    assert_eq!(backup.anime, [small.anime[0].clone()]);
    assert_eq!(backup.anime_categories[0].name, "Watching");
    assert_eq!(backup.anime_sources[0].name, "Old Source");
    assert_eq!(backup.anime_sources[0].source_id, 7_001_001);
}

/// iOS `ignoresLegacyFieldsInACurrentBackup`.
#[test]
fn ignores_legacy_fields_in_a_current_backup() {
    let small = decode(&fixture("media_compat_small")).unwrap();
    let raw = small.to_protobuf();
    let anime: Vec<Vec<u8>> = split_fields(&raw)
        .into_iter()
        .filter(|(f, _)| *f == 501)
        .map(|(_, p)| p)
        .collect();
    let mut bytes = vf(500, 0);
    bytes.extend(ld(3, &anime[0]));
    bytes.extend(ld(501, &anime[2]));
    let backup = Backup::from_protobuf(&bytes).unwrap();
    assert_eq!(
        backup.anime.iter().map(|a| a.title.as_str()).collect::<Vec<_>>(),
        ["Synthetic Show"]
    );
}

/// iOS `decodesKotlinxWireFormat`: a BackupChapter as kotlinx writes it, with an unknown field 13 (memo).
#[test]
fn decodes_kotlinx_chapter_bytes() {
    let mut chapter = ld(1, b"/c/1");
    chapter.extend(ld(2, b"Ch. 1"));
    chapter.extend([0x20, 0x01]);
    chapter.push(0x4D);
    chapter.extend(12.5f32.to_bits().to_le_bytes());
    chapter.extend(ld(13, b"{}"));
    let mut manga = vf(1, 2);
    manga.extend(ld(2, b"/m"));
    manga.extend(ld(16, &chapter));
    let backup = Backup::from_protobuf(&ld(1, &manga)).unwrap();
    let c = &backup.manga[0].chapters[0];
    assert_eq!(
        (c.url.as_str(), c.name.as_str(), c.read, c.chapter_number),
        ("/c/1", "Ch. 1", true, 12.5)
    );
}

/// iOS `readsPackedAndUnpackedRepeatedInts` and `readsTheOldHistoryField`.
#[test]
fn reads_packed_categories_and_old_history() {
    let mut manga = vec![0x08, 0x02, 0x12, 0x02, b'/', b'm'];
    manga.extend([0x8A, 0x01, 0x03, 0x02, 0xAC, 0x02]); // 17 packed: [2, 300]
    manga.extend([0x88, 0x01, 0x05]); // 17 unpacked: 5
    let history = [&[0x02, 0x04][..], b"/c/9", &[0x08, 0x64]].concat(); // 102: url in field 0, last read in 1
    manga.extend(ld(102, &history));
    let backup = Backup::from_protobuf(&ld(1, &manga)).unwrap();
    let m = &backup.manga[0];
    assert_eq!(m.source, 2);
    assert_eq!(m.categories, [2, 300, 5]);
    assert_eq!(m.history, [BackupHistory::new("/c/9", 100, 0)]);
}

/// iOS `decodesKotlinxAnimeBytes`: positions are milliseconds; favorite defaults to true.
#[test]
fn decodes_kotlinx_anime_bytes() {
    let mut episode = ld(1, b"/e");
    episode.extend(ld(2, b"E1"));
    episode.extend([0x30, 0xE0, 0xA7, 0x12]);
    episode.extend([0x80, 0x01, 0x80, 0xF2, 0x57]);
    episode.extend([0xA8, 0x1F, 0x01]);
    let mut anime = vec![0x08, 0x05, 0x12, 0x02, b'/', b'a'];
    anime.extend(ld(16, &episode));
    anime.extend([0x8A, 0x01, 0x02, 0x00, 0x01]);
    let mut top = vf(500, 0);
    top.extend(ld(501, &anime));
    let backup = Backup::from_protobuf(&top).unwrap();
    let a = &backup.anime[0];
    assert_eq!(a.source, 5);
    assert_eq!(a.categories, [0, 1]);
    assert!(a.favorite);
    assert_eq!(a.episodes[0].last_second_seen, 300_000);
    assert_eq!(a.episodes[0].total_seconds, 1_440_000);
    assert!(a.episodes[0].fillermark);
}

#[test]
fn old_source_list_is_read() {
    let mut source = ld(0, b"Old");
    source.extend(vf(1, 42));
    let backup = Backup::from_protobuf(&ld(100, &source)).unwrap();
    assert_eq!(backup.sources, [BackupSource::new("Old", 42)]);
}

#[test]
fn preview_counts() {
    let expected = expected();
    let large = preview(&fixture("media_compat_large")).unwrap();
    let e = &expected["media_compat_large"];
    assert_eq!(u64::from(large.mangas), e["mangaCount"].as_u64().unwrap());
    assert_eq!(u64::from(large.chapters), e["chapterCount"].as_u64().unwrap());
    assert_eq!(u64::from(large.anime), e["animeCount"].as_u64().unwrap());
    assert_eq!(u64::from(large.episodes), e["episodeCount"].as_u64().unwrap());
    assert_eq!(
        large,
        BackupPreview {
            mangas: 40,
            library_mangas: 40,
            chapters: 80,
            categories: 1,
            history: 40,
            tracks: 40,
            sources: 1,
            anime: 400,
            episodes: 9600,
            app_id: Some("shiori-ios".into()),
        }
    );
}
