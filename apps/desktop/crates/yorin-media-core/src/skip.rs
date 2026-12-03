//! Skip logic (iOS `SkipLogic.swift`): openings, endings and recaps from AniSkip or the source.

use std::collections::HashSet;

use crate::models::{SkipSegment, SkipType};

/// The three auto-skip switches. Openings cover `op` and `mixed-op`, endings `ed` and `mixed-ed`.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct SkipToggles {
    pub op: bool,
    pub ed: bool,
    pub recap: bool,
}

/// The last second of a segment is left alone: skipping there saves nothing and the seek could land past it.
pub const TAIL_MARGIN_MS: i64 = 1000;

/// Maps a provider's type string. Recap is checked first; `mixed-op` is an opening. Unknown types give `None`.
pub fn classify(raw: &str) -> Option<SkipType> {
    let t = raw.trim().to_lowercase();
    if t == "recap" {
        return Some(SkipType::Recap);
    }
    if t.starts_with("mixed") {
        return Some(if t.ends_with("-ed") {
            SkipType::MixedEd
        } else {
            SkipType::MixedOp
        });
    }
    match t.as_str() {
        "op" | "opening" | "intro" => Some(SkipType::Op),
        "ed" | "ending" | "outro" | "credits" => Some(SkipType::Ed),
        _ => None,
    }
}

pub fn is_ending(kind: SkipType) -> bool {
    matches!(kind, SkipType::Ed | SkipType::MixedEd)
}

pub fn label(kind: SkipType) -> &'static str {
    match kind {
        SkipType::Recap => "Skip Recap",
        SkipType::Ed | SkipType::MixedEd => "Skip Ending",
        SkipType::Op | SkipType::MixedOp => "Skip Opening",
    }
}

pub fn is_enabled(kind: SkipType, toggles: SkipToggles) -> bool {
    match kind {
        SkipType::Recap => toggles.recap,
        SkipType::Ed | SkipType::MixedEd => toggles.ed,
        SkipType::Op | SkipType::MixedOp => toggles.op,
    }
}

/// Whether `position_ms` is inside the segment, ignoring its last second.
pub fn covers(segment: &SkipSegment, position_ms: i64) -> bool {
    position_ms >= segment.start_ms && position_ms < segment.end_ms - TAIL_MARGIN_MS
}

/// The segment to auto-skip now. `fired_starts` holds the starts already skipped this episode (each fires once);
/// nothing fires while a resume prompt or resume seek is pending.
pub fn auto_skip_at(
    position_ms: i64,
    segments: &[SkipSegment],
    toggles: SkipToggles,
    fired_starts: &HashSet<i64>,
    resume_pending: bool,
) -> Option<SkipSegment> {
    if resume_pending {
        return None;
    }
    segments
        .iter()
        .find(|s| is_enabled(s.kind, toggles) && !fired_starts.contains(&s.start_ms) && covers(s, position_ms))
        .copied()
}

/// The segment whose "Skip …" pill should show: one covering the position that is not about to be auto-skipped.
pub fn pill_segment(
    position_ms: i64,
    segments: &[SkipSegment],
    toggles: SkipToggles,
    fired_starts: &HashSet<i64>,
    resume_pending: bool,
) -> Option<SkipSegment> {
    let auto = auto_skip_at(position_ms, segments, toggles, fired_starts, resume_pending);
    segments
        .iter()
        .find(|s| Some(**s) != auto && covers(s, position_ms))
        .copied()
}

/// Drops empty or out-of-range segments, clamps them into `[0, duration]` (when known) and sorts by start (stable).
pub fn sanitize(segments: &[SkipSegment], duration_ms: i64) -> Vec<SkipSegment> {
    let mut out: Vec<SkipSegment> = segments
        .iter()
        .filter_map(|s| {
            let mut c = *s;
            c.start_ms = c.start_ms.max(0);
            if duration_ms > 0 {
                if c.start_ms >= duration_ms {
                    return None;
                }
                c.end_ms = c.end_ms.min(duration_ms);
            }
            (c.end_ms > c.start_ms).then_some(c)
        })
        .collect();
    out.sort_by_key(|s| s.start_ms);
    out
}
