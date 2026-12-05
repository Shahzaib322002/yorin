//! The stream-text parser and the audio language preference on hand-written add-on strings in the shapes popular
//! stream add-ons and plain HTTP add-ons use (no network). All names are synthetic. Desktop-only: these are not shared fixtures.

use yorin_media_core::{
    audio::{self, AudioMatch, AudioPrefs},
    release::{self, ReleaseInfo},
};

const GB: f64 = 1024.0 * 1024.0 * 1024.0;

fn gb(n: f64) -> Option<u64> {
    Some((n * GB).round() as u64)
}

fn parse(name: &str, title: &str, hint: &str) -> ReleaseInfo {
    release::parse(&format!("{name}\n{title}"), Some(hint))
}

fn s(v: &[&str]) -> Vec<String> {
    v.iter().map(|x| x.to_string()).collect()
}

#[test]
fn addon_cached_4k_dv() {
    let r = parse(
        "[RD+] Example Streams\n4k DV | HDR",
        "Example.Show.S01E01.Go.West.Italian.Man.2160p.WEB-DL.DDP5.1.DV.HDR.H.265-GRP\n👤 152 💾 7.85 GB ⚙️ ExampleSite",
        "Example Show Go West, Italian Man",
    );
    assert_eq!(r.resolution.as_deref(), Some("2160p"));
    assert_eq!(r.hdr, s(&["DV", "HDR"]));
    assert_eq!(r.codec.as_deref(), Some("HEVC"));
    assert_eq!(r.release.as_deref(), Some("WEB-DL"));
    assert_eq!(r.audio_format.as_deref(), Some("DD+ 5.1"));
    assert_eq!(r.source.as_deref(), Some("debrid"));
    assert_eq!(r.debrid.as_deref(), Some("RD"));
    assert_eq!(r.cached, Some(true));
    assert_eq!(r.seeders, Some(152));
    assert_eq!(r.size_bytes, gb(7.85));
    // "Italian" is the episode's name, not its audio.
    assert!(r.audio_langs.is_empty(), "{:?}", r.audio_langs);
    assert!(!r.is_multi_audio());
}

#[test]
fn addon_castellano() {
    let r = parse(
        "[RD+] Example Streams\n1080p",
        "Example Show S01E01 [1080p WEB-DL][Castellano AC3 5.1][Spanish]\n👤 23 💾 2.1 GB ⚙️ ExampleSite\n🇪🇸",
        "Example Show",
    );
    assert_eq!(r.resolution.as_deref(), Some("1080p"));
    assert_eq!(r.audio_langs, s(&["es"]));
    assert_eq!(r.audio_format.as_deref(), Some("DD 5.1"));
    assert_eq!(r.size_bytes, gb(2.1));
}

#[test]
fn addon_dual_latino() {
    let r = parse(
        "[AD+] Example Streams\n1080p",
        "Example.Show.S01E01.1080p.WEB-DL.Dual.Latino.DDP5.1.H.264\n👤 8 💾 3.4 GB ⚙️ ExampleSite\nDual Audio / 🇲🇽",
        "Example Show",
    );
    assert!(r.dual_audio);
    assert_eq!(r.audio_langs, s(&["es-419"]));
    assert_eq!(r.codec.as_deref(), Some("AVC"));
    assert_eq!(r.debrid.as_deref(), Some("AD"));
}

#[test]
fn addon_uncached_and_p2p() {
    let r = parse(
        "[RD download] Example Streams\n720p",
        "Show.S01E01.720p.HDTV.x264\n👤 3 💾 650 MB",
        "Show",
    );
    assert_eq!(r.cached, Some(false));
    assert_eq!(r.debrid.as_deref(), Some("RD"));
    assert_eq!(r.release.as_deref(), Some("HDTV"));
    assert_eq!(r.size_bytes, Some(650 * 1024 * 1024));

    let p = parse(
        "[P2P] Example Streams\n1080p",
        "Show.S01E01.1080p.WEB\n👤 40 💾 1.1 GB",
        "Show",
    );
    assert_eq!(p.source.as_deref(), Some("p2p"));
    assert_eq!(p.debrid, None);
    assert_eq!(p.seeders, Some(40));
}

#[test]
fn addon_multi_audio_flags() {
    let r = parse(
        "Example Streams\n1080p",
        "Movie.2023.MULTi.1080p.BluRay.x264-GRP\n👤 61 💾 9.3 GB ⚙️ ExampleSite\nMulti Audio / 🇬🇧 / 🇫🇷 / 🇮🇹",
        "Movie",
    );
    assert!(r.multi_audio);
    assert_eq!(r.audio_langs, s(&["en", "fr", "it"]));
    assert_eq!(r.release.as_deref(), Some("BluRay"));
}

#[test]
fn mediafusion() {
    let r = parse(
        "Sample Addon | ExampleHost RD ⚡️\n4K HDR",
        "Example Show S01 E01 2160p\n💾 6.2 GB 👤 45\n🔊 Atmos | DD+ 🌐 English, Italian\n🔗 Example Streams",
        "Example Show",
    );
    assert_eq!(r.debrid.as_deref(), Some("RD"));
    assert_eq!(r.cached, Some(true));
    assert_eq!(r.resolution.as_deref(), Some("2160p"));
    assert_eq!(r.hdr, s(&["HDR"]));
    assert_eq!(r.audio_format.as_deref(), Some("Atmos"));
    assert_eq!(r.audio_langs, s(&["en", "it"]));
    assert_eq!(r.size_bytes, gb(6.2));
    assert_eq!(r.seeders, Some(45));
}

#[test]
fn comet() {
    let r = parse(
        "[TB⚡] Sample Addon 1080p",
        "Example.Show.S01E01.1080p.WEB.h264-GRP.mkv\n💿 WEB | H.264\n💾 1.4 GB 🔎 ExampleSite\n🌎 en",
        "Example Show",
    );
    assert_eq!(r.debrid.as_deref(), Some("TB"));
    assert_eq!(r.cached, Some(true));
    assert_eq!(r.release.as_deref(), Some("WEB"));
    assert_eq!(r.codec.as_deref(), Some("AVC"));
    assert_eq!(r.audio_langs, s(&["en"]));
    assert_eq!(r.size_bytes, gb(1.4));
}

#[test]
fn iso_tags_and_subtitles() {
    let r = release::parse(
        "Example.Show.S01E01.iTA.ENG.1080p.WEB-DL.DDP5.1.H.264-GRP Sub ITA",
        Some("Example Show"),
    );
    assert_eq!(r.audio_langs, s(&["it", "en"]));
    assert_eq!(r.sub_langs, s(&["it"]));

    let a = release::parse(
        "[GroupA] Example Anime - 05 (1080p) [ESub] Multi Subs",
        Some("Example Anime"),
    );
    assert_eq!(a.sub_langs, s(&["en", "multi"]));
    assert!(a.audio_langs.is_empty());
    assert!(!a.multi_audio);

    let v = release::parse("Movie.2023.VOSTFR.1080p.WEBRip.x264", Some("Movie"));
    assert_eq!(v.sub_langs, s(&["fr"]));
    assert!(v.audio_langs.is_empty());
    assert_eq!(v.release.as_deref(), Some("WEBRip"));

    let f = release::parse("Movie 2023 MULTi VFF 2160p WEB-DL", Some("Movie"));
    assert!(f.multi_audio);
    assert_eq!(f.audio_langs, s(&["fr"]));

    let h = release::parse("Show S02 Hindi + English Dual Audio 720p WEB-DL ESubs", Some("Show"));
    assert_eq!(h.audio_langs, s(&["hi", "en"]));
    assert!(h.dual_audio);
    assert_eq!(h.sub_langs, s(&["en"]));
}

#[test]
fn title_words_are_not_languages() {
    let r = release::parse("The.Italian.Job.2003.1080p.BluRay.x264", Some("The Italian Job"));
    assert!(r.audio_langs.is_empty());
    let e = release::parse("English.Teacher.S01E01.1080p.WEB", Some("English Teacher"));
    assert!(e.audio_langs.is_empty());
}

#[test]
fn plain_http_addon() {
    let r = release::parse("Test Streams\nMux test stream · 1080p · HLS", None);
    assert_eq!(r.resolution.as_deref(), Some("1080p"));
    assert_eq!(r.source, None);
    assert!(r.audio_langs.is_empty());
    assert_eq!(r.size_bytes, None);
    assert_eq!(r.seeders, None);
}

#[test]
fn seeders_words_and_hdr10_plus() {
    let r = release::parse("Movie 2160p HDR10+ x265 Seeders: 1,204 Size: 18.2 GiB", Some("Movie"));
    assert_eq!(r.seeders, Some(1204));
    assert_eq!(r.hdr, s(&["HDR10+"]));
    assert_eq!(r.size_bytes, gb(18.2));
    // "HDR10+" is not a debrid cache mark.
    assert_eq!(r.cached, None);
    assert_eq!(r.debrid, None);
}

// ── Preferences ──

fn info(langs: &[&str], multi: bool) -> ReleaseInfo {
    ReleaseInfo {
        audio_langs: s(langs),
        multi_audio: multi,
        ..Default::default()
    }
}

#[test]
fn buckets() {
    let en = AudioPrefs::new("en", &["it"]);
    assert_eq!(audio::audio_match(&info(&["en"], false), &en), AudioMatch::Preferred);
    assert_eq!(
        audio::audio_match(&info(&["es", "en"], false), &en),
        AudioMatch::Preferred
    );
    assert_eq!(audio::audio_match(&info(&["it"], false), &en), AudioMatch::AlsoOk);
    assert_eq!(audio::audio_match(&info(&["fr"], true), &en), AudioMatch::Multi);
    assert_eq!(audio::audio_match(&info(&[], false), &en), AudioMatch::Unknown);
    assert_eq!(audio::audio_match(&info(&["es"], false), &en), AudioMatch::Other);
    // Regional forms match their language: a Spanish speaker takes Latino.
    let es = AudioPrefs::new("es", &[]);
    assert_eq!(
        audio::audio_match(&info(&["es-419"], false), &es),
        AudioMatch::Preferred
    );
    // No preference: nothing is "other".
    assert_eq!(
        audio::audio_match(&info(&["es"], false), &AudioPrefs::default()),
        AudioMatch::Unknown
    );
}

#[test]
fn ranking_puts_the_preferred_language_first() {
    let prefs = AudioPrefs::new("en", &[]);
    let streams = [
        (
            "spanish 4k",
            parse(
                "[RD+] Example Streams\n4k",
                "Example Show S01E01 2160p Castellano\n🇪🇸",
                "Example Show",
            ),
        ),
        (
            "unknown 1080p",
            parse(
                "[RD+] Example Streams\n1080p",
                "Example.Show.S01E01.1080p.WEB",
                "Example Show",
            ),
        ),
        (
            "multi 1080p",
            parse(
                "[RD+] Example Streams\n1080p",
                "Example.Show.S01E01.MULTi.1080p",
                "Example Show",
            ),
        ),
        (
            "english 720p",
            parse(
                "[RD+] Example Streams\n720p",
                "Example Show S01E01 720p\n🇬🇧",
                "Example Show",
            ),
        ),
        (
            "uncached english",
            parse(
                "[RD download] Example Streams\n1080p",
                "Example Show S01E01\n🇬🇧",
                "Example Show",
            ),
        ),
    ];
    let mut order: Vec<_> = streams.iter().enumerate().collect();
    order.sort_by_key(|(i, (_, r))| (audio::is_other_language(r, &prefs), audio::choice_key(r, &prefs), *i));
    let names: Vec<_> = order.iter().map(|(_, (n, _))| *n).collect();
    assert_eq!(
        names,
        [
            "english 720p",
            "uncached english",
            "multi 1080p",
            "unknown 1080p",
            "spanish 4k"
        ]
    );
}

#[test]
fn other_language_notice() {
    let prefs = AudioPrefs::new("en", &[]);
    let spanish = info(&["es"], false);
    // Only Spanish streams: play, and say so.
    assert_eq!(
        audio::language_notice(&spanish, false, &[AudioMatch::Other, AudioMatch::Other], &prefs).as_deref(),
        Some("Playing in Spanish — no English stream found")
    );
    assert_eq!(
        audio::language_notice(&info(&["es-419"], false), false, &[], &prefs).as_deref(),
        Some("Playing in Spanish (Latin America) — no English stream found")
    );
    // Something better existed (Play wouldn't have picked Spanish), or the user chose it.
    assert_eq!(
        audio::language_notice(&spanish, false, &[AudioMatch::Unknown], &prefs),
        None
    );
    assert_eq!(audio::language_notice(&spanish, true, &[], &prefs), None);
    // English, multi or unknown audio never warns; neither does no preference.
    assert_eq!(audio::language_notice(&info(&["en"], false), false, &[], &prefs), None);
    assert_eq!(audio::language_notice(&info(&["es"], true), false, &[], &prefs), None);
    assert_eq!(audio::language_notice(&info(&[], false), false, &[], &prefs), None);
    assert_eq!(
        audio::language_notice(&spanish, false, &[], &AudioPrefs::default()),
        None
    );
}
