//! Quick play: Play starts at once on the stream the user would pick. Two inputs beside the language rule:
//!
//! - [`ReleaseKey`]: the release a title last played (add-on, release group, info hash, file name pattern), kept in
//!   `desktop_media_pref.release`. The next episode prefers the same release, torrents included (Play still skips a
//!   torrent that can't start: torrent streaming off, no VPN).
//! - [`QualityPref`]: Settings › Anime, Movies & TV › Preferred quality, and "Prefer smaller files".

use serde::{Deserialize, Serialize};
use yorin_media_core::ranker;

use super::Resolved;

/// What makes a stream "the same release" as one played before.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReleaseKey {
    pub provider: String,
    /// "GroupA" from "[GroupA] Show - 05 (1080p).mkv", "Grp" from "Show.S01E05.1080p.WEB-DL-Grp.mkv".
    #[serde(default)]
    pub group: Option<String>,
    /// Torrents: a season pack has the same hash for every episode.
    #[serde(default)]
    pub info_hash: Option<String>,
    /// The file name with every token that holds a digit replaced (episode, CRC, year): "[groupa] show - # (#)".
    #[serde(default)]
    pub pattern: Option<String>,
    /// "1080p".
    #[serde(default)]
    pub resolution: Option<String>,
    #[serde(default)]
    pub p2p: bool,
}

impl ReleaseKey {
    pub fn of(r: &Resolved) -> ReleaseKey {
        let name = file_name(r);
        ReleaseKey {
            provider: r.provider_id.clone(),
            group: name.as_deref().and_then(release_group),
            info_hash: r.torrent.as_ref().map(|t| t.info_hash.to_lowercase()),
            pattern: name.as_deref().map(name_pattern),
            resolution: resolution(r),
            p2p: r.is_p2p(),
        }
    }

    pub fn parse(json: Option<&str>) -> Option<ReleaseKey> {
        serde_json::from_str(json?).ok()
    }

    pub fn to_json(&self) -> String {
        serde_json::to_string(self).unwrap_or_default()
    }

    /// The same release: the same torrent, or the same add-on with the same file name pattern, or the same add-on,
    /// group and resolution.
    pub fn matches(&self, r: &Resolved) -> bool {
        let other = ReleaseKey::of(r);
        if self.info_hash.is_some() && self.info_hash == other.info_hash {
            return true;
        }
        if self.provider != other.provider || self.p2p != other.p2p {
            return false;
        }
        if self.pattern.is_some() && self.pattern == other.pattern {
            return true;
        }
        self.group.is_some()
            && self.group.as_deref().map(str::to_lowercase) == other.group.as_deref().map(str::to_lowercase)
            && (self.resolution.is_none() || other.resolution.is_none() || self.resolution == other.resolution)
    }
}

fn file_name(r: &Resolved) -> Option<String> {
    r.hints
        .as_ref()
        .and_then(|h| h.filename.clone())
        .or_else(|| {
            // The add-on's text: the line that reads like a release name.
            r.raw.as_deref().and_then(|raw| {
                raw.lines()
                    .map(str::trim)
                    .find(|l| release_group(l).is_some())
                    .map(str::to_string)
            })
        })
        .filter(|n| !n.trim().is_empty())
}

fn resolution(r: &Resolved) -> Option<String> {
    r.info
        .resolution
        .clone()
        .or_else(|| r.stream.quality.clone())
        .and_then(|q| ranker::quality_height(Some(&q)))
        .map(|h| format!("{h}p"))
}

/// The release group: a leading "[Group]" (fansubs) or a trailing "-Group" before the extension (scene).
pub fn release_group(name: &str) -> Option<String> {
    let name = name.trim();
    if let Some(rest) = name.strip_prefix('[') {
        let group = rest.split(']').next()?.trim();
        return (!group.is_empty() && group.len() <= 40).then(|| group.to_string());
    }
    let stem = match name.rsplit_once('.') {
        Some((stem, ext)) if (2..=4).contains(&ext.len()) && ext.chars().all(|c| c.is_ascii_alphanumeric()) => stem,
        _ => name,
    };
    // Scene names have no spaces; "Show - 05" is not a group.
    if stem.contains(' ') {
        return None;
    }
    let (_, group) = stem.rsplit_once('-')?;
    const TAGS: &[&str] = &["dl", "rip", "hd", "sd", "raw", "web", "dts", "aac", "ac3"];
    let ok = (2..=20).contains(&group.len())
        && !TAGS.contains(&group.to_lowercase().as_str())
        && group.chars().all(|c| c.is_ascii_alphanumeric())
        && group.chars().any(|c| c.is_ascii_alphabetic())
        && !ranker::quality_height(Some(group)).is_some_and(|_| group.ends_with('p'));
    ok.then(|| group.to_string())
}

/// The name with every alphanumeric token that holds a digit replaced by `#`, lower case.
pub fn name_pattern(name: &str) -> String {
    let mut out = String::new();
    let mut token = String::new();
    let flush = |token: &mut String, out: &mut String| {
        if token.chars().any(|c| c.is_ascii_digit()) {
            out.push('#');
        } else {
            out.push_str(token);
        }
        token.clear();
    };
    for c in name.to_lowercase().chars() {
        if c.is_alphanumeric() {
            token.push(c);
        } else {
            flush(&mut token, &mut out);
            out.push(c);
        }
    }
    flush(&mut token, &mut out);
    out
}

/// Settings › Anime, Movies & TV › Preferred quality.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct QualityPref {
    /// The height to aim for; `None` = best available.
    pub height: Option<i32>,
    /// Smaller files first among streams of the same quality.
    pub smaller: bool,
}

impl QualityPref {
    /// Lower sorts first: the closest height (higher wins a tie; best available = highest first), unknown last, then
    /// the size when smaller files are preferred.
    pub fn key(&self, r: &Resolved) -> (i64, i64, i64) {
        let height = r
            .info
            .resolution
            .as_deref()
            .or(r.stream.quality.as_deref())
            .and_then(|q| ranker::quality_height(Some(q)))
            .map(i64::from);
        let (distance, tie) = match (height, self.height) {
            (None, _) => (i64::MAX, 0),
            (Some(h), None) => (0, -h),
            (Some(h), Some(p)) => ((h - i64::from(p)).abs(), -h),
        };
        let size = if self.smaller {
            r.info
                .size_bytes
                .or_else(|| r.hints.as_ref().and_then(|h| h.video_size).map(|s| s.max(0) as u64))
                .map_or(i64::MAX, |s| s.min(i64::MAX as u64) as i64)
        } else {
            0
        };
        (distance, tie, size)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn groups_from_fansub_and_scene_names() {
        assert_eq!(
            release_group("[GroupA] Frieren - 05 (1080p) [A1B2C3D4].mkv").as_deref(),
            Some("GroupA")
        );
        assert_eq!(
            release_group("Example.Show.S01E05.1080p.WEB-DL.DDP5.1.H.264-Grp.mkv").as_deref(),
            Some("Grp")
        );
        assert_eq!(release_group("Show - 05.mkv"), None);
        assert_eq!(release_group("Show.S01E05.WEB-1080p"), None);
        assert_eq!(release_group("plain"), None);
        assert_eq!(release_group("Show.S01E05.1080p.WEB-DL.mkv"), None);
    }

    #[test]
    fn patterns_ignore_episode_numbers_and_hashes() {
        assert_eq!(
            name_pattern("[GroupA] Frieren - 05 (1080p) [A1B2C3D4].mkv"),
            name_pattern("[GroupA] Frieren - 06 (1080p) [FFEE0011].mkv")
        );
        assert_ne!(
            name_pattern("[GroupA] Frieren - 05 (1080p).mkv"),
            name_pattern("[GroupC] Frieren - 05 (1080p).mkv")
        );
    }
}
