//! The audio language preference (Settings › Anime, Movies & TV): which streams Play may pick on its own, and the
//! "Playing in Spanish — no English stream found" notice when it has no choice.
//!
//! A stream's parsed audio ([`crate::release::ReleaseInfo`]) falls in one of five buckets, best first: it names the
//! preferred language, it names an "also OK" one, it is multi/dual audio, it says nothing, it names only other
//! languages. Play never picks an "other language" stream while a stream from a better bucket exists.

use serde::{Deserialize, Serialize};

use crate::{language, release::ReleaseInfo};

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AudioPrefs {
    /// A language code ("en"); `None` turns the preference off.
    pub preferred: Option<String>,
    /// Languages that are fine too.
    pub also_ok: Vec<String>,
}

impl AudioPrefs {
    pub fn new(preferred: &str, also_ok: &[&str]) -> Self {
        Self {
            preferred: Some(preferred.into()),
            also_ok: also_ok.iter().map(|s| s.to_string()).collect(),
        }
    }

    fn preferred(&self) -> Option<&str> {
        self.preferred.as_deref().filter(|p| !p.trim().is_empty())
    }
}

/// How a stream's audio fits the preference, best first.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum AudioMatch {
    Preferred,
    AlsoOk,
    Multi,
    Unknown,
    Other,
}

impl AudioMatch {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Preferred => "preferred",
            Self::AlsoOk => "ok",
            Self::Multi => "multi",
            Self::Unknown => "unknown",
            Self::Other => "other",
        }
    }
}

pub fn audio_match(info: &ReleaseInfo, prefs: &AudioPrefs) -> AudioMatch {
    let Some(preferred) = prefs.preferred() else {
        return AudioMatch::Unknown;
    };
    let has = |code: &str| info.audio_langs.iter().any(|l| language::same_base(l, code));
    if has(preferred) {
        AudioMatch::Preferred
    } else if prefs.also_ok.iter().any(|c| has(c)) {
        AudioMatch::AlsoOk
    } else if info.is_multi_audio() {
        AudioMatch::Multi
    } else if info.audio_langs.is_empty() {
        AudioMatch::Unknown
    } else {
        AudioMatch::Other
    }
}

/// Whether Play must pass over this stream while any other is left: it is clearly in another language. This key
/// goes before the binge group and the remembered add-on.
pub fn is_other_language(info: &ReleaseInfo, prefs: &AudioPrefs) -> bool {
    audio_match(info, prefs) == AudioMatch::Other
}

/// The rest of Play's order from the release text (after the binge group and the remembered add-on): the language
/// bucket, cached debrid before uncached, anything before a camera copy. Lower sorts first.
pub fn choice_key(info: &ReleaseInfo, prefs: &AudioPrefs) -> (u8, u8, u8) {
    (
        audio_match(info, prefs) as u8,
        u8::from(info.cached == Some(false)),
        u8::from(info.release.as_deref() == Some("CAM")),
    )
}

/// The notice for a stream Play picked on its own: "Playing in Spanish — no English stream found" when it is in
/// another language and nothing better was there (`others` are every other stream's buckets). `None` when the user
/// picked the stream, when there is no preference, or when the stream's language is fine or unknown.
pub fn language_notice(
    chosen: &ReleaseInfo,
    picked_by_user: bool,
    others: &[AudioMatch],
    prefs: &AudioPrefs,
) -> Option<String> {
    let preferred = prefs.preferred()?;
    if picked_by_user || audio_match(chosen, prefs) != AudioMatch::Other {
        return None;
    }
    if others.iter().any(|m| *m != AudioMatch::Other) {
        return None;
    }
    let playing = chosen
        .audio_langs
        .iter()
        .map(|l| language::display_name(Some(l)))
        .collect::<Vec<_>>()
        .join(" / ");
    Some(format!(
        "Playing in {playing} — no {} stream found",
        language::display_name(Some(preferred))
    ))
}
