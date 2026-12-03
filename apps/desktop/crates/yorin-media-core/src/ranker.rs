//! Stream ranking for autoplay and failover (iOS `StreamRanker.swift`).

use crate::{
    language,
    models::{MediaStream, StreamContainer, StreamKind},
};

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct StreamPreferences {
    pub kind: Option<StreamKind>,
    pub audio_lang: Option<String>,
    /// The stream label the user last picked for this title.
    pub remembered_label: Option<String>,
    /// Preferred height in pixels (720, 1080 …).
    pub quality: Option<i32>,
    /// Whether the playback engine can open MKV (mpv can; hls.js cannot).
    pub supports_mkv: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RankedStream {
    pub stream: MediaStream,
    pub supported: bool,
}

pub fn is_supported(container: StreamContainer, supports_mkv: bool) -> bool {
    container != StreamContainer::Mkv || supports_mkv
}

/// Height from a quality label ("1080p", "720", "4K", "2160p HDR"); `None` for "auto" and unreadable labels.
pub fn quality_height(quality: Option<&str>) -> Option<i32> {
    let lower = quality?.to_lowercase();
    if lower.contains("4k") {
        return Some(2160);
    }
    let mut digits = String::new();
    for c in lower.chars() {
        if c.is_ascii_digit() {
            digits.push(c);
        } else if (3..=4).contains(&digits.len()) {
            break;
        } else {
            digits.clear();
        }
    }
    if (3..=4).contains(&digits.len()) {
        digits.parse().ok()
    } else {
        None
    }
}

/// Adaptive streams ("auto", "adaptive", "multi").
pub fn is_auto(quality: Option<&str>) -> bool {
    quality.is_some_and(|q| {
        let l = q.to_lowercase();
        l.contains("auto") || l.contains("adaptive") || l.contains("multi")
    })
}

/// Keys, most important first: engine support, remembered label, preferred kind, preferred audio language,
/// quality, container (HLS, MP4, MKV, unknown), then source order.
pub fn rank(streams: &[MediaStream], prefs: &StreamPreferences) -> Vec<RankedStream> {
    let mut keyed: Vec<(Vec<i64>, &MediaStream)> = streams
        .iter()
        .enumerate()
        .map(|(i, s)| {
            let mut key = sort_key(s, prefs);
            key.push(i as i64);
            (key, s)
        })
        .collect();
    keyed.sort_by(|a, b| a.0.cmp(&b.0));
    keyed
        .into_iter()
        .map(|(_, s)| RankedStream {
            supported: is_supported(s.container, prefs.supports_mkv),
            stream: s.clone(),
        })
        .collect()
}

fn sort_key(s: &MediaStream, prefs: &StreamPreferences) -> Vec<i64> {
    let supported = is_supported(s.container, prefs.supports_mkv);
    let remembered = prefs.remembered_label.is_some() && s.label == prefs.remembered_label;
    let kind = prefs.kind.is_some_and(|k| s.kind == k);
    let lang = prefs.audio_lang.is_some() && language::matches(s.audio_lang.as_deref(), prefs.audio_lang.as_deref());
    let container = match s.container {
        StreamContainer::Hls => 0,
        StreamContainer::Mp4 => 1,
        StreamContainer::Mkv => 2,
        StreamContainer::Unknown => 3,
    };
    let b = |v: bool| if v { 0 } else { 1 };
    let mut key = vec![b(supported), b(remembered), b(kind), b(lang)];
    key.extend(quality_key(s.quality.as_deref(), prefs.quality));
    key.push(container);
    key
}

/// Without a preference: auto first, then higher first, unknown last. With one: closest first (higher wins a tie),
/// auto right after an exact match, unknown last.
fn quality_key(quality: Option<&str>, preferred: Option<i32>) -> [i64; 3] {
    let auto = is_auto(quality);
    let height = quality_height(quality).map(i64::from);
    match preferred {
        None => {
            if auto {
                [0, 0, 0]
            } else if let Some(h) = height {
                [0, 1, -h]
            } else {
                [0, 2, 0]
            }
        }
        Some(p) => {
            let p = i64::from(p);
            match height {
                Some(h) if !auto => [(h - p).abs(), 0, -h],
                _ if auto => [0, 1, 0],
                _ => [i64::MAX, 2, 0],
            }
        }
    }
}
