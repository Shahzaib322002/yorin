//! The shared fixtures in `contracts/fixtures` (the same files iOS `MediaCoreTests` and the Android tests read),
//! with the expectations of the Swift tests.

use std::{collections::HashSet, path::PathBuf};

use serde_json::Value;
use yorin_media_core::{
    aniskip,
    episodes::{EpisodeMapper, EpisodeMapping},
    hls, language,
    models::{MediaStream, SkipSegment, SkipType, StreamContainer, StreamKind},
    opensubtitles, progress,
    ranker::{self, StreamPreferences},
    skip::{self, SkipToggles},
    subtitles::{self, CueIndex, SubtitleCue},
};

fn root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../../../contracts/fixtures")
}

fn data(path: &str) -> Vec<u8> {
    std::fs::read(root().join(path)).unwrap_or_else(|e| panic!("{path}: {e}"))
}

fn json(path: &str) -> Value {
    let v: Value = serde_json::from_slice(&data(path)).unwrap();
    assert!(v.as_object().is_some_and(|o| !o.is_empty()), "{path} is empty");
    v
}

fn i(v: &Value) -> Option<i64> {
    v.as_i64().or_else(|| v.as_f64().map(|f| f as i64))
}
fn s(v: &Value) -> Option<&str> {
    v.as_str()
}
fn b(v: &Value) -> bool {
    v.as_bool().unwrap_or(false)
}
fn arr(v: &Value) -> &[Value] {
    v.as_array().map(Vec::as_slice).unwrap_or(&[])
}

fn logic() -> Value {
    json("logic-cases.json")
}

#[test]
fn sniffs_containers() {
    for item in arr(&logic()["sniff"]) {
        let url = s(&item["url"]).unwrap();
        assert_eq!(
            StreamContainer::sniff(url).as_str(),
            s(&item["container"]).unwrap(),
            "{url}"
        );
    }
}

#[test]
fn classifies_skip_types_and_labels() {
    for pair in arr(&logic()["skipClassify"]) {
        let raw = s(&pair[0]).unwrap();
        assert_eq!(skip::classify(raw).map(SkipType::as_str), s(&pair[1]), "{raw}");
    }
    for item in arr(&logic()["skipLabels"]) {
        let kind = SkipType::from_raw(s(&item["type"]).unwrap()).unwrap();
        assert_eq!(skip::label(kind), s(&item["label"]).unwrap());
        assert_eq!(skip::is_ending(kind), b(&item["isEnding"]));
    }
}

fn segments() -> Vec<SkipSegment> {
    arr(&logic()["skipSegments"])
        .iter()
        .filter_map(|item| {
            Some(SkipSegment::new(
                SkipType::from_raw(s(&item["type"])?)?,
                i(&item["startMs"]).unwrap_or(0),
                i(&item["endMs"]).unwrap_or(0),
            ))
        })
        .collect()
}

type SkipCall = fn(i64, &[SkipSegment], SkipToggles, &HashSet<i64>, bool) -> Option<SkipSegment>;

fn skip_call(item: &Value, call: SkipCall) -> Option<SkipSegment> {
    let fired: HashSet<i64> = arr(&item["fired"]).iter().filter_map(i).collect();
    call(
        i(&item["posMs"]).unwrap_or(0),
        &segments(),
        SkipToggles {
            op: b(&item["op"]),
            ed: b(&item["ed"]),
            recap: b(&item["recap"]),
        },
        &fired,
        b(&item["resumePending"]),
    )
}

#[test]
fn auto_skip_and_pill() {
    for item in arr(&logic()["autoSkip"]) {
        assert_eq!(
            skip_call(item, skip::auto_skip_at).map(|s| s.start_ms),
            i(&item["expectStart"]),
            "{item}"
        );
    }
    for item in arr(&logic()["pill"]) {
        assert_eq!(
            skip_call(item, skip::pill_segment).map(|s| s.start_ms),
            i(&item["expectStart"]),
            "{item}"
        );
    }
}

#[test]
fn watched_jump_guard_and_resume() {
    let l = logic();
    for item in arr(&l["watched"]) {
        let watched = progress::is_watched(
            i(&item["posMs"]).unwrap_or(0),
            i(&item["durMs"]).unwrap_or(0),
            i(&item["edStartMs"]),
            item["threshold"]
                .as_f64()
                .unwrap_or(progress::DEFAULT_WATCHED_THRESHOLD),
        );
        assert_eq!(watched, b(&item["expect"]), "{item}");
    }
    for item in arr(&l["persist"]) {
        let persist = progress::should_persist(
            i(&item["posMs"]).unwrap_or(0),
            i(&item["lastGoodMs"]).unwrap_or(0),
            i(&item["elapsedMs"]).unwrap_or(0),
            i(&item["durMs"]).unwrap_or(0),
            b(&item["userSeek"]),
        );
        assert_eq!(persist, b(&item["expect"]), "{item}");
    }
    for item in arr(&l["resume"]) {
        let resume = progress::resume_position(
            i(&item["savedMs"]).unwrap_or(0),
            i(&item["durMs"]).unwrap_or(0),
            i(&item["edStartMs"]),
            progress::DEFAULT_WATCHED_THRESHOLD,
        );
        assert_eq!(Some(resume), i(&item["expect"]), "{item}");
    }
}

#[test]
fn next_episode() {
    for group in arr(&logic()["nextEpisode"]) {
        let episodes: Vec<progress::EpisodeCandidate> = arr(&group["episodes"])
            .iter()
            .map(|e| progress::EpisodeCandidate {
                id: s(&e["id"]).unwrap_or("").into(),
                number: e["number"].as_f64().unwrap_or(0.0),
                playable: b(&e["playable"]),
                filler: b(&e["filler"]),
            })
            .collect();
        for item in arr(&group["cases"]) {
            let next = progress::next_episode(s(&item["current"]).unwrap_or(""), &episodes, b(&item["skipFiller"]));
            assert_eq!(next.map(|e| e.id.as_str()), s(&item["expect"]), "{item}");
        }
    }
}

#[test]
fn quality_labels_and_ranking() {
    let l = logic();
    for t in arr(&l["quality"]) {
        let label = s(&t[0]);
        assert_eq!(ranker::quality_height(label).map(i64::from), i(&t[1]), "{label:?}");
        assert_eq!(ranker::is_auto(label), b(&t[2]), "{label:?}");
    }
    let spec = &l["ranker"];
    let streams: Vec<MediaStream> = arr(&spec["streams"])
        .iter()
        .map(|item| {
            let mut m = MediaStream::new(s(&item["url"]).unwrap_or(""));
            m.quality = s(&item["quality"]).map(str::to_string);
            m.label = s(&item["label"]).map(str::to_string);
            m.kind = StreamKind::parse(s(&item["kind"]));
            m.audio_lang = s(&item["audioLang"]).map(str::to_string);
            m
        })
        .collect();
    let cases = arr(&spec["cases"]);
    assert!(!cases.is_empty());
    for item in cases {
        let p = &item["prefs"];
        let prefs = StreamPreferences {
            kind: s(&p["kind"]).map(|k| StreamKind::parse(Some(k))),
            audio_lang: s(&p["audioLang"]).map(str::to_string),
            remembered_label: s(&p["rememberedLabel"]).map(str::to_string),
            quality: i(&p["quality"]).map(|q| q as i32),
            supports_mkv: b(&p["supportsMKV"]),
        };
        let ranked = ranker::rank(&streams, &prefs);
        let name = s(&item["name"]).unwrap_or("");
        let order: Vec<&str> = ranked.iter().filter_map(|r| r.stream.label.as_deref()).collect();
        let want: Vec<&str> = arr(&item["order"]).iter().filter_map(s).collect();
        assert_eq!(order, want, "{name}");
        let unsupported: Vec<&str> = ranked
            .iter()
            .filter(|r| !r.supported)
            .filter_map(|r| r.stream.label.as_deref())
            .collect();
        let want: Vec<&str> = arr(&item["unsupported"]).iter().filter_map(s).collect();
        assert_eq!(unsupported, want, "{name}");
    }
}

#[test]
fn subtitle_files() {
    let expected = json("subtitles/expected.json");
    let files = expected["files"].as_object().unwrap();
    assert_eq!(files.len(), 8);
    for (name, spec) in files {
        let doc = subtitles::parse_bytes(&data(&format!("subtitles/{name}")));
        assert_eq!(doc.format.as_str(), s(&spec["format"]).unwrap(), "{name}");
        let cues: Vec<SubtitleCue> = arr(&spec["cues"])
            .iter()
            .map(|c| SubtitleCue {
                start_ms: i(&c["startMs"]).unwrap_or(-1),
                end_ms: i(&c["endMs"]).unwrap_or(-1),
                text: s(&c["text"]).unwrap_or("").into(),
                top: b(&c["top"]),
            })
            .collect();
        assert_eq!(doc.cues, cues, "{name}");
    }
}

#[test]
fn cue_index_and_two_tap_sync() {
    let expected = json("subtitles/expected.json");
    let spec = &expected["cueIndex"];
    let file = s(&spec["file"]).unwrap();
    let index = CueIndex::new(subtitles::parse_bytes(&data(&format!("subtitles/{file}"))).cues);
    for q in arr(&spec["queries"]) {
        let texts: Vec<&str> = index
            .active(
                i(&q["atMs"]).unwrap_or(0),
                i(&q["delayMs"]).unwrap_or(0),
                q["skew"].as_f64().unwrap_or(1.0),
            )
            .into_iter()
            .map(|c| c.text.as_str())
            .collect();
        let want: Vec<&str> = arr(&q["texts"]).iter().filter_map(s).collect();
        assert_eq!(texts, want, "{q}");
    }
    for item in arr(&spec["sync"]) {
        let (delay, skew) = subtitles::solve_sync(
            i(&item["cueAMs"]).unwrap_or(0),
            i(&item["tapAMs"]).unwrap_or(0),
            i(&item["cueBMs"]).unwrap_or(0),
            i(&item["tapBMs"]).unwrap_or(0),
        );
        assert_eq!(Some(delay), i(&item["delayMs"]));
        assert!((skew - item["skew"].as_f64().unwrap_or(0.0)).abs() < 1e-9);
    }
}

#[test]
fn windows1252_fallback_only_when_not_utf8() {
    assert_eq!(subtitles::decode(&[0x63, 0x61, 0x66, 0xC3, 0xA9]), "café");
    assert_eq!(subtitles::decode(&[0x63, 0x61, 0x66, 0xE9]), "café");
    assert_eq!(subtitles::decode(&[0x80, 0x81]), "€\u{81}");
}

#[test]
fn webvtt_output_for_hls_js() {
    let vtt = subtitles::to_webvtt(&data("subtitles/basic.srt"), 0);
    assert!(vtt.starts_with("WEBVTT\n\n"));
    let reparsed = subtitles::parse(&vtt);
    let original = subtitles::parse_bytes(&data("subtitles/basic.srt"));
    assert_eq!(reparsed.cues, original.cues);
    // Every fixture survives the round trip (ASS text included).
    for name in [
        "cp1252.srt",
        "utf16le-bom.srt",
        "overlap-crlf.srt",
        "sample.ass",
        "sample.ssa",
        "bom.vtt",
    ] {
        let doc = subtitles::parse_bytes(&data(&format!("subtitles/{name}")));
        let back = subtitles::parse(&subtitles::document_to_webvtt(&doc, 0));
        assert_eq!(back.cues.len(), doc.cues.len(), "{name}");
        for (a, b) in back.cues.iter().zip(&doc.cues) {
            assert_eq!(
                (a.start_ms, a.end_ms, &a.text),
                (b.start_ms, b.end_ms, &b.text),
                "{name}"
            );
        }
    }
    let shifted = subtitles::parse(&subtitles::srt_to_vtt(
        "1\n00:00:01,000 --> 00:00:02,000\nA & <b>B</b> < C\n",
        1500,
    ));
    assert_eq!(shifted.cues[0].start_ms, 2500);
    assert_eq!(shifted.cues[0].text, "A & <b>B</b> < C");
    assert!(subtitles::srt_to_vtt("1\n00:00:01,000 --> 00:00:02,000\nGone\n", -3000).trim() == "WEBVTT");
}

fn rendition(v: &Value) -> hls::HlsRendition {
    hls::HlsRendition {
        group_id: s(&v["groupId"]).unwrap_or("").into(),
        name: s(&v["name"]).unwrap_or("").into(),
        language: s(&v["language"]).map(str::to_string),
        url: s(&v["url"]).map(str::to_string),
        is_default: b(&v["isDefault"]),
        autoselect: b(&v["autoselect"]),
        channels: i(&v["channels"]),
    }
}

#[test]
fn hls_playlists() {
    let expected = json("hls/expected.json");
    for name in ["master.m3u8", "media.m3u8"] {
        let spec = &expected[name];
        let text = String::from_utf8(data(&format!("hls/{name}"))).unwrap();
        let p = hls::parse(&text, s(&spec["baseUrl"]).unwrap());
        assert_eq!(p.is_master, b(&spec["isMaster"]), "{name}");
        let variants: Vec<hls::HlsVariant> = arr(&spec["variants"])
            .iter()
            .map(|v| hls::HlsVariant {
                url: s(&v["url"]).unwrap_or("").into(),
                bandwidth: i(&v["bandwidth"]).unwrap_or(0),
                average_bandwidth: i(&v["averageBandwidth"]),
                width: i(&v["width"]),
                height: i(&v["height"]),
                codecs: s(&v["codecs"]).map(str::to_string),
                frame_rate: v["frameRate"].as_f64(),
                audio_group: s(&v["audioGroup"]).map(str::to_string),
                subtitle_group: s(&v["subtitleGroup"]).map(str::to_string),
            })
            .collect();
        assert_eq!(p.variants, variants, "{name}");
        let labels: Vec<String> = p.variants.iter().map(hls::HlsVariant::quality_label).collect();
        let want: Vec<&str> = arr(&spec["variants"])
            .iter()
            .filter_map(|v| s(&v["qualityLabel"]))
            .collect();
        assert_eq!(labels, want);
        assert_eq!(
            p.audio,
            arr(&spec["audio"]).iter().map(rendition).collect::<Vec<_>>(),
            "{name}"
        );
        assert_eq!(
            p.subtitles,
            arr(&spec["subtitles"]).iter().map(rendition).collect::<Vec<_>>(),
            "{name}"
        );
    }
}

fn check_mapping(m: Option<&EpisodeMapping>, expect: &Value) {
    if expect.is_null() {
        assert!(m.is_none(), "expected none, got {m:?}");
        return;
    }
    let m = m.unwrap_or_else(|| panic!("missing {expect}"));
    assert_eq!(Some(m.key.as_str()), s(&expect["key"]));
    assert_eq!(m.entry_episode, i(&expect["entryEpisode"]));
    assert_eq!(m.absolute, i(&expect["absolute"]));
    assert_eq!(m.tvdb_season, i(&expect["tvdbSeason"]));
    assert_eq!(m.tvdb_episode, i(&expect["tvdbEpisode"]));
    assert_eq!(m.is_special, b(&expect["isSpecial"]));
    assert_eq!(m.tracker_episode(), i(&expect["trackerEpisode"]));
}

#[test]
fn anizip_episode_mapping() {
    let e = json("anizip/expected.json");
    let mapper = EpisodeMapper::from_anizip(&data("anizip/episodes.json")).unwrap();
    assert_eq!(mapper.episode_count, i(&e["episodeCount"]));
    for item in arr(&e["byEntry"]) {
        check_mapping(mapper.for_entry(i(&item["entry"]).unwrap()), &item["expect"]);
    }
    for item in arr(&e["byAbsolute"]) {
        assert_eq!(
            mapper
                .for_absolute(i(&item["absolute"]).unwrap())
                .and_then(|m| m.entry_episode),
            i(&item["entryEpisode"])
        );
    }
    for item in arr(&e["byTvdb"]) {
        check_mapping(
            mapper.for_tvdb(i(&item["season"]).unwrap(), i(&item["episode"]).unwrap()),
            &item["expect"],
        );
    }
    let specials: Vec<&str> = mapper.specials().iter().map(|m| m.key.as_str()).collect();
    let want: Vec<&str> = arr(&e["specials"]).iter().filter_map(s).collect();
    assert_eq!(specials, want);
    for item in arr(&e["resolveSourceNumber"]) {
        assert_eq!(
            mapper.resolve_source_number(i(&item["number"]).unwrap()),
            i(&item["entryEpisode"]),
            "{item}"
        );
    }
    for item in arr(&e["prequelFallback"]) {
        let counts: Vec<i64> = arr(&item["prequelCounts"]).iter().filter_map(i).collect();
        assert_eq!(
            EpisodeMapper::entry_from_absolute(i(&item["number"]).unwrap(), &counts, i(&item["entryCount"])),
            i(&item["entryEpisode"]),
            "{item}"
        );
    }
}

#[test]
fn aniskip_request_and_responses() {
    let e = json("aniskip/expected.json");
    let r = &e["request"];
    let (mal, ep, dur) = (
        i(&r["malId"]).unwrap(),
        i(&r["episode"]).unwrap(),
        i(&r["durationMs"]).unwrap(),
    );
    assert_eq!(aniskip::url(mal, ep, dur), s(&r["url"]).unwrap());
    assert_eq!(aniskip::cache_key(mal, ep), s(&r["cacheKey"]).unwrap());
    assert_eq!(Some(aniskip::CACHE_TTL_MS), i(&r["cacheTtlMs"]));
    for file in ["found.json", "not-found.json"] {
        let spec = &e["responses"][file];
        assert!(aniskip::is_answer(i(&spec["status"]).unwrap() as u16));
        let want: Vec<SkipSegment> = arr(&spec["segments"])
            .iter()
            .map(|x| {
                SkipSegment::new(
                    SkipType::from_raw(s(&x["type"]).unwrap()).unwrap(),
                    i(&x["startMs"]).unwrap(),
                    i(&x["endMs"]).unwrap(),
                )
            })
            .collect();
        assert_eq!(aniskip::parse(&data(&format!("aniskip/{file}")), dur), want, "{file}");
    }
    assert!(aniskip::parse(b"not json", 0).is_empty());
}

#[test]
fn opensubtitles_urls_languages_and_parsing() {
    let e = json("opensubtitles/expected.json");
    for item in arr(&e["urls"]) {
        assert_eq!(
            opensubtitles::url(s(&item["imdbId"]).unwrap(), i(&item["season"]), i(&item["episode"])),
            s(&item["url"]).unwrap()
        );
    }
    for pair in arr(&e["languageNames"]) {
        assert_eq!(language::display_name(s(&pair[0])), s(&pair[1]).unwrap(), "{}", pair[0]);
    }
    let refs = opensubtitles::parse(&data("opensubtitles/response.json"));
    let want: Vec<(String, String, Option<String>)> = arr(&e["subtitles"])
        .iter()
        .map(|x| {
            (
                s(&x["url"]).unwrap().into(),
                s(&x["label"]).unwrap().into(),
                s(&x["lang"]).map(str::to_string),
            )
        })
        .collect();
    let got: Vec<(String, String, Option<String>)> = refs.into_iter().map(|r| (r.url, r.label, r.lang)).collect();
    assert_eq!(got, want);
}

#[test]
fn write_throttle() {
    use progress::{ProgressWriteThrottle, WriteReason};
    let mut t = ProgressWriteThrottle::default();
    assert!(t.should_write(0, WriteReason::Tick));
    assert!(!t.should_write(5_000, WriteReason::Tick));
    assert!(t.should_write(6_000, WriteReason::Pause));
    assert!(!t.should_write(15_000, WriteReason::Tick));
    assert!(t.should_write(16_000, WriteReason::Tick));
    assert_eq!(WriteReason::parse("threshold"), Some(WriteReason::Threshold));
}
