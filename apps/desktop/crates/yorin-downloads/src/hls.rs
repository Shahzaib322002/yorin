//! HLS downloads (iOS `MediaDownloadPreparer` + the segment downloader): parse the media playlists, pick one video
//! variant at the Download quality plus the audio and subtitle renditions it refers to, and write local playlists
//! with relative names. Byte-range segments become files of their own; clear AES-128 keys are saved as `k<n>.key`
//! and the players decrypt as they would online (IVs and the media sequence are kept).

use std::collections::HashMap;

use yorin_media_core::hls::{self as master, HlsRendition, HlsVariant};

use crate::{
    fetch::{self, Fetch},
    files::PlanFile,
    DlError,
};

/// Playlists are small; anything bigger is not a playlist.
const PLAYLIST_CAP: usize = 16 * 1024 * 1024;

pub const PROTECTED: &str = "This stream is protected and can't be downloaded";
pub const LIVE: &str = "Live streams can't be downloaded";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Key {
    pub method: String,
    /// Absolute key URL.
    pub uri: Option<String>,
    pub iv: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Map {
    pub uri: String,
    /// Inclusive byte range.
    pub range: Option<(u64, u64)>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Segment {
    pub uri: String,
    pub duration: f64,
    pub title: String,
    /// Inclusive byte range.
    pub range: Option<(u64, u64)>,
    pub key: Option<Key>,
    pub map: Option<Map>,
    pub discontinuity: bool,
}

#[derive(Debug, Clone, PartialEq, Default)]
pub struct MediaPlaylist {
    pub version: Option<u32>,
    pub target_duration: Option<u64>,
    pub media_sequence: u64,
    pub discontinuity_sequence: Option<u64>,
    pub playlist_type: Option<String>,
    pub independent: bool,
    pub endlist: bool,
    pub segments: Vec<Segment>,
}

impl MediaPlaylist {
    pub fn duration(&self) -> f64 {
        self.segments.iter().map(|s| s.duration).sum()
    }
}

/// `n[@o]` → (length, offset).
fn byterange(text: &str) -> Option<(u64, Option<u64>)> {
    let (n, o) = match text.trim().trim_matches('"').split_once('@') {
        Some((n, o)) => (n, Some(o.parse().ok()?)),
        None => (text.trim().trim_matches('"'), None),
    };
    Some((n.parse().ok()?, o))
}

/// Parses a media playlist. Protected keys are refused here; live playlists parse (`endlist == false`).
pub fn parse_media(text: &str, base: &str) -> Result<MediaPlaylist, DlError> {
    let mut pl = MediaPlaylist::default();
    let mut key: Option<Key> = None;
    let mut map: Option<Map> = None;
    let mut duration = 0.0;
    let mut title = String::new();
    let mut range: Option<(u64, Option<u64>)> = None;
    let mut discontinuity = false;
    // End of the last byte range per URI, for ranges without an offset.
    let mut range_end: HashMap<String, u64> = HashMap::new();
    let text = text.trim_start_matches('\u{feff}');
    if !text.trim_start().starts_with("#EXTM3U") {
        return Err(DlError::Invalid("Not an HLS playlist".into()));
    }
    for line in text.lines().map(str::trim).filter(|l| !l.is_empty()) {
        if let Some(rest) = line.strip_prefix("#EXTINF:") {
            let (d, t) = rest.split_once(',').unwrap_or((rest, ""));
            duration = d.trim().parse().unwrap_or(0.0);
            title = t.trim().to_string();
        } else if let Some(rest) = line.strip_prefix("#EXT-X-BYTERANGE:") {
            range = byterange(rest);
        } else if let Some(rest) = line.strip_prefix("#EXT-X-KEY:") {
            let attrs = master::attributes(rest);
            let method = attrs
                .get("METHOD")
                .cloned()
                .unwrap_or_else(|| "NONE".into())
                .to_uppercase();
            let format = attrs.get("KEYFORMAT").map(|f| f.to_ascii_lowercase());
            let uri = attrs.get("URI").cloned();
            if method == "NONE" {
                key = None;
                continue;
            }
            if method != "AES-128"
                || format.as_deref().is_some_and(|f| f != "identity")
                || uri.as_deref().is_some_and(|u| u.starts_with("skd://"))
            {
                return Err(DlError::Unsupported(PROTECTED.into()));
            }
            key = Some(Key {
                method,
                uri: uri.map(|u| master::resolve(&u, base)),
                iv: attrs.get("IV").cloned(),
            });
        } else if let Some(rest) = line.strip_prefix("#EXT-X-MAP:") {
            let attrs = master::attributes(rest);
            let Some(uri) = attrs.get("URI") else { continue };
            let range = attrs
                .get("BYTERANGE")
                .and_then(|b| byterange(b))
                .map(|(n, o)| (o.unwrap_or(0), o.unwrap_or(0) + n - 1));
            map = Some(Map {
                uri: master::resolve(uri, base),
                range,
            });
        } else if let Some(rest) = line.strip_prefix("#EXT-X-TARGETDURATION:") {
            pl.target_duration = rest.trim().parse().ok();
        } else if let Some(rest) = line.strip_prefix("#EXT-X-MEDIA-SEQUENCE:") {
            pl.media_sequence = rest.trim().parse().unwrap_or(0);
        } else if let Some(rest) = line.strip_prefix("#EXT-X-DISCONTINUITY-SEQUENCE:") {
            pl.discontinuity_sequence = rest.trim().parse().ok();
        } else if let Some(rest) = line.strip_prefix("#EXT-X-VERSION:") {
            pl.version = rest.trim().parse().ok();
        } else if let Some(rest) = line.strip_prefix("#EXT-X-PLAYLIST-TYPE:") {
            pl.playlist_type = Some(rest.trim().to_string());
        } else if line == "#EXT-X-INDEPENDENT-SEGMENTS" {
            pl.independent = true;
        } else if line == "#EXT-X-DISCONTINUITY" {
            discontinuity = true;
        } else if line == "#EXT-X-ENDLIST" {
            pl.endlist = true;
        } else if line.starts_with("#EXT-X-STREAM-INF") {
            return Err(DlError::Invalid("Expected a media playlist".into()));
        } else if !line.starts_with('#') {
            let uri = master::resolve(line, base);
            let range = range.take().map(|(n, o)| {
                let start = o.unwrap_or_else(|| range_end.get(&uri).copied().unwrap_or(0));
                range_end.insert(uri.clone(), start + n);
                (start, start + n - 1)
            });
            pl.segments.push(Segment {
                uri,
                duration,
                title: std::mem::take(&mut title),
                range,
                key: key.clone(),
                map: map.clone(),
                discontinuity: std::mem::take(&mut discontinuity),
            });
            duration = 0.0;
        }
    }
    Ok(pl)
}

/// The extension of a URL's last path segment when it looks like one (`ts`, `m4s`, `aac`, `vtt`…).
fn extension(url: &str, fallback: &str) -> String {
    let path = url::Url::parse(url).map(|u| u.path().to_string()).unwrap_or_default();
    let last = path.rsplit('/').next().unwrap_or_default();
    match last.rsplit_once('.') {
        Some((_, ext)) if (1..=4).contains(&ext.len()) && ext.chars().all(|c| c.is_ascii_alphanumeric()) => {
            ext.to_ascii_lowercase()
        }
        _ => fallback.to_string(),
    }
}

/// The local copy of a media playlist under `dir` (`v`, `a0`, `s0`): its text (URIs relative to `dir`) and the
/// files to fetch (paths relative to the item folder).
pub fn localize(pl: &MediaPlaylist, dir: &str, default_ext: &str) -> (String, Vec<PlanFile>) {
    let mut out = String::from("#EXTM3U\n");
    if let Some(v) = pl.version {
        out.push_str(&format!("#EXT-X-VERSION:{v}\n"));
    }
    if let Some(t) = pl.target_duration {
        out.push_str(&format!("#EXT-X-TARGETDURATION:{t}\n"));
    }
    out.push_str(&format!("#EXT-X-MEDIA-SEQUENCE:{}\n", pl.media_sequence));
    if let Some(d) = pl.discontinuity_sequence {
        out.push_str(&format!("#EXT-X-DISCONTINUITY-SEQUENCE:{d}\n"));
    }
    out.push_str("#EXT-X-PLAYLIST-TYPE:VOD\n");
    if pl.independent {
        out.push_str("#EXT-X-INDEPENDENT-SEGMENTS\n");
    }
    let mut files = vec![];
    let mut keys: HashMap<String, String> = HashMap::new();
    let mut maps: HashMap<(String, Option<(u64, u64)>), String> = HashMap::new();
    let mut last_key: Option<Option<Key>> = None;
    let mut last_map: Option<Map> = None;
    for (i, s) in pl.segments.iter().enumerate() {
        if s.discontinuity {
            out.push_str("#EXT-X-DISCONTINUITY\n");
        }
        if last_key.as_ref() != Some(&s.key) {
            match &s.key {
                None if last_key.is_some() => out.push_str("#EXT-X-KEY:METHOD=NONE\n"),
                None => {}
                Some(k) => {
                    let mut line = format!("#EXT-X-KEY:METHOD={}", k.method);
                    if let Some(uri) = &k.uri {
                        let n = keys.len();
                        let name = keys.entry(uri.clone()).or_insert_with(|| {
                            files.push(PlanFile {
                                url: uri.clone(),
                                path: format!("{dir}/k{n}.key"),
                                range: None,
                                optional: false,
                            });
                            format!("k{n}.key")
                        });
                        line.push_str(&format!(",URI=\"{name}\""));
                    }
                    if let Some(iv) = &k.iv {
                        line.push_str(&format!(",IV={iv}"));
                    }
                    out.push_str(&line);
                    out.push('\n');
                }
            }
            last_key = Some(s.key.clone());
        }
        if let Some(m) = &s.map {
            if last_map.as_ref() != Some(m) {
                let n = maps.len();
                let name = maps
                    .entry((m.uri.clone(), m.range))
                    .or_insert_with(|| {
                        let name = format!("init{n}.{}", extension(&m.uri, "mp4"));
                        files.push(PlanFile {
                            url: m.uri.clone(),
                            path: format!("{dir}/{name}"),
                            range: m.range,
                            optional: false,
                        });
                        name
                    })
                    .clone();
                out.push_str(&format!("#EXT-X-MAP:URI=\"{name}\"\n"));
                last_map = Some(m.clone());
            }
        }
        let name = format!("{i}.{}", extension(&s.uri, default_ext));
        files.push(PlanFile {
            url: s.uri.clone(),
            path: format!("{dir}/{name}"),
            range: s.range,
            optional: false,
        });
        out.push_str(&format!("#EXTINF:{},{}\n{name}\n", trim_float(s.duration), s.title));
    }
    out.push_str("#EXT-X-ENDLIST\n");
    (out, files)
}

fn trim_float(v: f64) -> String {
    let s = format!("{v:.6}");
    let s = s.trim_end_matches('0').trim_end_matches('.');
    if s.is_empty() {
        "0".into()
    } else {
        s.to_string()
    }
}

/// The variant to keep: the closest height to `target` (the taller on a tie), the tallest for `None` (Best
/// available). Without resolutions, the highest bandwidth.
pub fn choose_variant(variants: &[HlsVariant], target: Option<i64>) -> Option<&HlsVariant> {
    let with_height: Vec<&HlsVariant> = variants.iter().filter(|v| v.height.is_some()).collect();
    if with_height.is_empty() {
        return variants.iter().max_by_key(|v| v.bandwidth);
    }
    match target {
        None => with_height
            .into_iter()
            .max_by_key(|v| (v.height.unwrap_or(0), v.bandwidth)),
        Some(t) => with_height.into_iter().min_by(|a, b| {
            let (ha, hb) = (a.height.unwrap_or(0), b.height.unwrap_or(0));
            (ha - t)
                .abs()
                .cmp(&(hb - t).abs())
                .then(hb.cmp(&ha))
                .then(b.bandwidth.cmp(&a.bandwidth))
        }),
    }
}

/// What to download for one HLS episode.
#[derive(Debug, Clone, PartialEq)]
pub struct HlsPlan {
    /// Local playlists: (path relative to the item folder, text). `index.m3u8` is the entry.
    pub playlists: Vec<(String, String)>,
    pub files: Vec<PlanFile>,
    pub height: Option<i64>,
    pub duration_s: f64,
    /// Renditions left out because they didn't load.
    pub skipped: Vec<String>,
}

pub const ENTRY: &str = "index.m3u8";

fn media_line(r: &HlsRendition, kind: &str, uri: Option<&str>) -> String {
    let mut line = format!(
        "#EXT-X-MEDIA:TYPE={kind},GROUP-ID=\"{}\",NAME=\"{}\"",
        r.group_id,
        r.name.replace('"', "'")
    );
    if let Some(l) = &r.language {
        line.push_str(&format!(",LANGUAGE=\"{l}\""));
    }
    line.push_str(if r.is_default { ",DEFAULT=YES" } else { ",DEFAULT=NO" });
    line.push_str(if r.autoselect {
        ",AUTOSELECT=YES"
    } else {
        ",AUTOSELECT=NO"
    });
    if let Some(c) = r.channels {
        line.push_str(&format!(",CHANNELS=\"{c}\""));
    }
    if let Some(u) = uri {
        line.push_str(&format!(",URI=\"{u}\""));
    }
    line
}

async fn media_playlist(fetch: &dyn Fetch, url: &str, headers: &[(String, String)]) -> Result<MediaPlaylist, DlError> {
    let (final_url, body) = fetch::get(fetch, url, headers, PLAYLIST_CAP).await?;
    parse_media(&String::from_utf8_lossy(&body), &final_url)
}

/// Builds the plan for the stream at `url`: a master playlist (one variant + its renditions) or a media playlist.
pub async fn plan(
    fetch: &dyn Fetch,
    url: &str,
    headers: &[(String, String)],
    target_height: Option<i64>,
) -> Result<HlsPlan, DlError> {
    let (final_url, body) = fetch::get(fetch, url, headers, PLAYLIST_CAP).await?;
    let text = String::from_utf8_lossy(&body).into_owned();
    if !text.trim_start_matches('\u{feff}').trim_start().starts_with("#EXTM3U") {
        return Err(DlError::Invalid("The stream did not return an HLS playlist".into()));
    }
    let parsed = master::parse(&text, &final_url);
    let mut playlists = vec![];
    let mut files = vec![];
    let mut skipped = vec![];
    let (video, variant) = if parsed.is_master {
        let v = choose_variant(&parsed.variants, target_height)
            .ok_or_else(|| DlError::Invalid("The playlist has no variants".into()))?
            .clone();
        (media_playlist(fetch, &v.url, headers).await?, Some(v))
    } else {
        (parse_media(&text, &final_url)?, None)
    };
    if !video.endlist {
        return Err(DlError::Unsupported(LIVE.into()));
    }
    if video.segments.is_empty() {
        return Err(DlError::Invalid("The playlist has no segments".into()));
    }
    let (vtext, vfiles) = localize(&video, "v", "ts");
    playlists.push(("v/index.m3u8".to_string(), vtext));
    files.extend(vfiles);

    let mut master_text = String::from("#EXTM3U\n");
    let mut audio_group = None;
    let mut subtitle_group = None;
    if let Some(v) = &variant {
        for (kind, list, group, prefix, ext) in [
            ("AUDIO", &parsed.audio, &v.audio_group, "a", "aac"),
            ("SUBTITLES", &parsed.subtitles, &v.subtitle_group, "s", "vtt"),
        ] {
            let Some(group) = group else { continue };
            let mut kept = 0;
            for r in list.iter().filter(|r| &r.group_id == group) {
                let line = match &r.url {
                    None => media_line(r, kind, None),
                    Some(u) => match media_playlist(fetch, u, headers).await {
                        Ok(pl) if pl.endlist && !pl.segments.is_empty() => {
                            let dir = format!("{prefix}{kept}");
                            let (t, mut f) = localize(&pl, &dir, ext);
                            if kind == "SUBTITLES" {
                                f.iter_mut().for_each(|f| f.optional = true);
                            }
                            playlists.push((format!("{dir}/index.m3u8"), t));
                            files.extend(f);
                            media_line(r, kind, Some(&format!("{dir}/index.m3u8")))
                        }
                        _ => {
                            skipped.push(format!("{} {}", kind.to_lowercase(), r.name));
                            continue;
                        }
                    },
                };
                kept += 1;
                master_text.push_str(&line);
                master_text.push('\n');
            }
            if kept > 0 {
                if kind == "AUDIO" {
                    audio_group = Some(group.clone());
                } else {
                    subtitle_group = Some(group.clone());
                }
            }
        }
    }
    let mut inf = format!(
        "#EXT-X-STREAM-INF:BANDWIDTH={}",
        variant
            .as_ref()
            .map(|v| v.bandwidth)
            .filter(|b| *b > 0)
            .unwrap_or(1_000_000)
    );
    if let Some(v) = &variant {
        if let (Some(w), Some(h)) = (v.width, v.height) {
            inf.push_str(&format!(",RESOLUTION={w}x{h}"));
        }
        if let Some(c) = &v.codecs {
            inf.push_str(&format!(",CODECS=\"{c}\""));
        }
    }
    if let Some(g) = &audio_group {
        inf.push_str(&format!(",AUDIO=\"{g}\""));
    }
    if let Some(g) = &subtitle_group {
        inf.push_str(&format!(",SUBTITLES=\"{g}\""));
    }
    master_text.push_str(&inf);
    master_text.push_str("\nv/index.m3u8\n");
    playlists.insert(0, (ENTRY.to_string(), master_text));
    Ok(HlsPlan {
        playlists,
        files,
        height: variant.as_ref().and_then(|v| v.height),
        duration_s: video.duration(),
        skipped,
    })
}

/// Writes the plan's playlists into `dir`.
pub async fn write_playlists(dir: &std::path::Path, plan: &HlsPlan) -> Result<(), DlError> {
    for (path, text) in &plan.playlists {
        let dest = dir.join(path);
        if let Some(parent) = dest.parent() {
            tokio::fs::create_dir_all(parent).await?;
        }
        tokio::fs::write(dest, text).await?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::fetch::mock::MockFetch;

    const MASTER: &str = "#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"English\",LANGUAGE=\"en\",DEFAULT=YES,AUTOSELECT=YES,URI=\"audio/en.m3u8\"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"Broken\",LANGUAGE=\"ja\",URI=\"audio/broken.m3u8\"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"subs\",NAME=\"English\",LANGUAGE=\"en\",URI=\"subs/en.m3u8\"
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,AUDIO=\"aud\",SUBTITLES=\"subs\"
360/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,CODECS=\"avc1.4d401f,mp4a.40.2\",AUDIO=\"aud\",SUBTITLES=\"subs\"
720/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,AUDIO=\"aud\",SUBTITLES=\"subs\"
1080/index.m3u8
";

    const VIDEO: &str = "#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:6
#EXT-X-MEDIA-SEQUENCE:7
#EXT-X-KEY:METHOD=AES-128,URI=\"https://keys.example/k1\",IV=0x00000000000000000000000000000001
#EXTINF:6.0,
seg0.ts?token=a
#EXTINF:6.0,
seg1.ts?token=a
#EXT-X-KEY:METHOD=NONE
#EXT-X-DISCONTINUITY
#EXTINF:4.5,
https://other.example/seg2.ts
#EXT-X-ENDLIST
";

    #[test]
    fn variant_choice_matches_ios() {
        let m = master::parse(MASTER, "https://cdn.example/master.m3u8");
        assert_eq!(choose_variant(&m.variants, Some(720)).unwrap().height, Some(720));
        assert_eq!(choose_variant(&m.variants, None).unwrap().height, Some(1080));
        assert_eq!(choose_variant(&m.variants, Some(480)).unwrap().height, Some(360));
        // 900 is 180 from 720 and 180 from 1080: the taller wins the tie.
        assert_eq!(choose_variant(&m.variants, Some(900)).unwrap().height, Some(1080));
    }

    #[test]
    fn protected_streams_are_refused() {
        for key in [
            "#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://x\"",
            "#EXT-X-KEY:METHOD=AES-128,URI=\"https://k\",KEYFORMAT=\"com.apple.streamingkeydelivery\"",
            "#EXT-X-KEY:METHOD=AES-128,URI=\"skd://abc\"",
        ] {
            let text = format!("#EXTM3U\n{key}\n#EXTINF:1,\na.ts\n#EXT-X-ENDLIST\n");
            assert_eq!(
                parse_media(&text, "https://c.example/x.m3u8"),
                Err(DlError::Unsupported(PROTECTED.into()))
            );
        }
    }

    #[test]
    fn byte_ranges_continue_and_become_files() {
        let text = "#EXTM3U\n#EXT-X-MAP:URI=\"main.mp4\",BYTERANGE=\"700@0\"\n#EXTINF:4,\n#EXT-X-BYTERANGE:1000@700\nmain.mp4\n#EXTINF:4,\n#EXT-X-BYTERANGE:500\nmain.mp4\n#EXT-X-ENDLIST\n";
        let pl = parse_media(text, "https://c.example/v/index.m3u8").unwrap();
        assert_eq!(pl.segments[0].range, Some((700, 1699)));
        assert_eq!(pl.segments[1].range, Some((1700, 2199)));
        let (local, files) = localize(&pl, "v", "ts");
        assert!(local.contains("#EXT-X-MAP:URI=\"init0.mp4\"\n"));
        assert!(!local.contains("BYTERANGE"));
        assert_eq!(files[0].range, Some((0, 699)));
        assert_eq!(files[1].path, "v/0.mp4");
        assert_eq!(files[2].range, Some((1700, 2199)));
    }

    #[test]
    fn local_playlists_keep_keys_sequence_and_discontinuities() {
        let pl = parse_media(VIDEO, "https://cdn.example/720/index.m3u8").unwrap();
        let (local, files) = localize(&pl, "v", "ts");
        assert_eq!(
            local,
            "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n#EXT-X-MEDIA-SEQUENCE:7\n#EXT-X-PLAYLIST-TYPE:VOD\n\
#EXT-X-KEY:METHOD=AES-128,URI=\"k0.key\",IV=0x00000000000000000000000000000001\n#EXTINF:6,\n0.ts\n#EXTINF:6,\n1.ts\n\
#EXT-X-DISCONTINUITY\n#EXT-X-KEY:METHOD=NONE\n#EXTINF:4.5,\n2.ts\n#EXT-X-ENDLIST\n"
        );
        let urls: Vec<_> = files.iter().map(|f| (f.url.as_str(), f.path.as_str())).collect();
        assert_eq!(
            urls,
            [
                ("https://keys.example/k1", "v/k0.key"),
                ("https://cdn.example/720/seg0.ts?token=a", "v/0.ts"),
                ("https://cdn.example/720/seg1.ts?token=a", "v/1.ts"),
                ("https://other.example/seg2.ts", "v/2.ts"),
            ]
        );
    }

    #[tokio::test]
    async fn plans_a_variant_with_its_renditions() {
        let audio = "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\na0.aac\n#EXT-X-ENDLIST\n";
        let subs = "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\ns0.vtt\n#EXT-X-ENDLIST\n";
        let fetch = MockFetch::with(&[
            ("https://cdn.example/master.m3u8", MASTER.as_bytes()),
            ("https://cdn.example/720/index.m3u8", VIDEO.as_bytes()),
            ("https://cdn.example/audio/en.m3u8", audio.as_bytes()),
            ("https://cdn.example/subs/en.m3u8", subs.as_bytes()),
        ]);
        let plan = plan(&fetch, "https://cdn.example/master.m3u8", &[], Some(720))
            .await
            .unwrap();
        assert_eq!(plan.height, Some(720));
        assert_eq!(plan.duration_s, 16.5);
        assert_eq!(plan.skipped, ["audio Broken"]);
        let (entry, text) = &plan.playlists[0];
        assert_eq!(entry, ENTRY);
        assert_eq!(
            text,
            "#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"English\",LANGUAGE=\"en\",DEFAULT=YES,AUTOSELECT=YES,URI=\"a0/index.m3u8\"\n\
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"subs\",NAME=\"English\",LANGUAGE=\"en\",DEFAULT=NO,AUTOSELECT=NO,URI=\"s0/index.m3u8\"\n\
#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,CODECS=\"avc1.4d401f,mp4a.40.2\",AUDIO=\"aud\",SUBTITLES=\"subs\"\nv/index.m3u8\n"
        );
        let paths: Vec<&str> = plan.playlists.iter().map(|(p, _)| p.as_str()).collect();
        assert_eq!(paths, ["index.m3u8", "v/index.m3u8", "a0/index.m3u8", "s0/index.m3u8"]);
        assert!(plan.files.iter().any(|f| f.path == "a0/0.aac" && !f.optional));
        assert!(plan.files.iter().any(|f| f.path == "s0/0.vtt" && f.optional));
    }

    #[tokio::test]
    async fn live_playlists_are_refused() {
        let fetch = MockFetch::with(&[(
            "https://cdn.example/live.m3u8",
            b"#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\na.ts\n" as &[u8],
        )]);
        let err = plan(&fetch, "https://cdn.example/live.m3u8", &[], None)
            .await
            .unwrap_err();
        assert_eq!(err, DlError::Unsupported(LIVE.into()));
    }
}
