//! What a stream's text says about it: Stremio stream add-ons put the
//! release in `name`/`title`/`description` as free text ("[RD+] Example\n4k DV", "👤 52 💾 5.2 GB ⚙️ …",
//! "🇬🇧 / 🇪🇸", "Multi Audio", "VOSTFR"). [`parse`] reads it into fields the stream list shows as chips and the
//! ranker uses for the audio language. Nothing here is guessed from the network; the raw text stays the truth.

use serde::{Deserialize, Serialize};

use crate::{language, models::StreamKind};

/// The parsed release. Empty fields mean the text didn't say.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ReleaseInfo {
    /// "2160p", "1080p" … ("4k" and "uhd" read as 2160p).
    pub resolution: Option<String>,
    /// "DV", "HDR10+", "HDR10", "HDR", "HLG", most specific first.
    pub hdr: Vec<String>,
    pub size_bytes: Option<u64>,
    /// "debrid", "p2p" or "http"; `None` when the text doesn't say (the caller knows url vs infoHash).
    pub source: Option<String>,
    /// "RD", "AD", "PM", "TB", "DL", "ED", "OC", "PikPak".
    pub debrid: Option<String>,
    /// Debrid only: cached (⚡, `+`) or not yet (⏳, "download").
    pub cached: Option<bool>,
    /// "HEVC", "AVC", "AV1", "VP9", "XviD".
    pub codec: Option<String>,
    /// "Atmos", "TrueHD 7.1", "DD+ 5.1", "AAC 2.0" …
    pub audio_format: Option<String>,
    /// "REMUX", "BluRay", "WEB-DL", "WEBRip", "WEB", "HDTV", "DVD", "CAM".
    pub release: Option<String>,
    /// Audio languages, canonical codes ("en", "es", "es-419", "pt-br"), in the order the text gives them.
    pub audio_langs: Vec<String>,
    /// "MULTi", "Multi Audio".
    pub multi_audio: bool,
    /// "Dual Audio", "DUAL".
    pub dual_audio: bool,
    /// Subtitle languages; "multi" for "Multi Subs".
    pub sub_langs: Vec<String>,
    pub seeders: Option<u32>,
}

impl ReleaseInfo {
    /// Multi or dual audio.
    pub fn is_multi_audio(&self) -> bool {
        self.multi_audio || self.dual_audio
    }

    fn add_audio(&mut self, code: &str) {
        let c = language::canonical(code);
        if !self.audio_langs.contains(&c) {
            self.audio_langs.push(c);
        }
    }

    fn add_sub(&mut self, code: &str) {
        let c = if code == "multi" {
            code.to_string()
        } else {
            language::canonical(code)
        };
        if !self.sub_langs.contains(&c) {
            self.sub_langs.push(c);
        }
    }
}

/// Reads a stream's text. `title` is the title being played: its words never count as languages or tags
/// ("The Italian Job" is not Italian audio).
pub fn parse(text: &str, title: Option<&str>) -> ReleaseInfo {
    let mut info = ReleaseInfo::default();
    let lower = text.to_lowercase();
    let title_words: Vec<String> = title.map(words).unwrap_or_default();
    let skip = |w: &str| title_words.iter().any(|t| t == w);

    info.resolution = resolution(text).map(str::to_string);
    let all: Vec<String> = words(text);
    let has = |w: &str| all.iter().any(|t| t == w) && !skip(w);

    // Picture.
    if has("dv") || has("dovi") || lower.contains("dolby vision") || lower.contains("dolby.vision") {
        info.hdr.push("DV".into());
    }
    if lower.contains("hdr10+") || has("hdr10plus") {
        info.hdr.push("HDR10+".into());
    } else if has("hdr10") {
        info.hdr.push("HDR10".into());
    } else if has("hdr") {
        info.hdr.push("HDR".into());
    }
    if has("hlg") {
        info.hdr.push("HLG".into());
    }
    info.codec = if has("hevc") || has("x265") || has("h265") || lower.contains("h.265") {
        Some("HEVC")
    } else if has("av1") {
        Some("AV1")
    } else if has("vp9") {
        Some("VP9")
    } else if has("x264") || has("h264") || has("avc") || lower.contains("h.264") {
        Some("AVC")
    } else if has("xvid") || has("divx") {
        Some("XviD")
    } else {
        None
    }
    .map(str::to_string);
    info.release = if has("remux") {
        Some("REMUX")
    } else if has("bluray") || lower.contains("blu-ray") || has("bdrip") || has("brrip") || has("bdremux") {
        Some("BluRay")
    } else if has("webdl") || lower.contains("web-dl") || lower.contains("web dl") {
        Some("WEB-DL")
    } else if has("webrip") || lower.contains("web-rip") {
        Some("WEBRip")
    } else if has("hdtv") {
        Some("HDTV")
    } else if has("dvdrip") || has("dvd") {
        Some("DVD")
    } else if has("cam") || has("camrip") || has("hdcam") || has("telesync") || has("hdts") || has("telecine") {
        Some("CAM")
    } else if has("web") {
        Some("WEB")
    } else {
        None
    }
    .map(str::to_string);
    info.audio_format = audio_format(&lower, &all);

    // Size and peers.
    info.size_bytes = after_marker(text, &["💾", "📦"]).and_then(size).or_else(|| size(text));
    info.seeders = after_marker(text, &["👤", "👥", "🌱"])
        .and_then(leading_number)
        .or_else(|| after_word(&lower, &["seeders", "seeds", "seeders:", "peers"]).and_then(leading_number));

    // Where it comes from.
    debrid(text, &lower, &all, &mut info);
    if info.debrid.is_some() {
        info.source = Some("debrid".into());
    } else if has("p2p") {
        info.source = Some("p2p".into());
    }

    languages(text, &skip, &mut info);
    info
}

/// The words of a text, lowercased: runs of letters and digits.
fn words(text: &str) -> Vec<String> {
    text.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(str::to_string)
        .collect()
}

/// "1080p" from a stream's text ("4k" and "uhd" read as 2160p); `None` when none says.
pub fn resolution(text: &str) -> Option<&'static str> {
    text.to_lowercase()
        .split(|c: char| !(c.is_alphanumeric() || c == '_'))
        .find_map(|t| {
            Some(match t {
                "4320p" | "8k" => "4320p",
                "2160p" | "4k" | "uhd" => "2160p",
                "1440p" => "1440p",
                "1080p" | "1080i" | "fhd" => "1080p",
                "720p" => "720p",
                "576p" => "576p",
                "480p" | "sd" => "480p",
                "360p" => "360p",
                "240p" => "240p",
                _ => return None,
            })
        })
}

/// The text after the first of `markers`, up to the next marker-looking emoji or line end.
fn after_marker<'a>(text: &'a str, markers: &[&str]) -> Option<&'a str> {
    let (at, len) = markers
        .iter()
        .filter_map(|m| text.find(m).map(|i| (i, m.len())))
        .min_by_key(|(i, _)| *i)?;
    let rest = &text[at + len..];
    let rest = rest.trim_start_matches(|c: char| c.is_whitespace() || c == '\u{fe0f}' || c == ':');
    Some(rest.split('\n').next().unwrap_or(rest))
}

fn after_word<'a>(lower: &'a str, names: &[&str]) -> Option<&'a str> {
    names.iter().find_map(|n| {
        let at = lower.find(n)?;
        let rest = &lower[at + n.len()..];
        Some(rest.trim_start_matches(|c: char| c.is_whitespace() || c == ':' || c == '='))
    })
}

fn leading_number(s: &str) -> Option<u32> {
    let digits: String = s
        .trim_start()
        .chars()
        .take_while(|c| c.is_ascii_digit() || *c == ',')
        .filter(char::is_ascii_digit)
        .collect();
    digits.parse().ok()
}

/// The first "5.2 GB", "700MB", "1,4 GiB" in the text, in bytes.
fn size(text: &str) -> Option<u64> {
    let chars: Vec<char> = text.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        if !chars[i].is_ascii_digit() || (i > 0 && (chars[i - 1].is_alphanumeric() || chars[i - 1] == '.')) {
            i += 1;
            continue;
        }
        let start = i;
        while i < chars.len() && (chars[i].is_ascii_digit() || chars[i] == '.' || chars[i] == ',') {
            i += 1;
        }
        let number: String = chars[start..i].iter().collect();
        let mut j = i;
        while j < chars.len() && chars[j] == ' ' {
            j += 1;
        }
        let unit_start = j;
        while j < chars.len() && chars[j].is_ascii_alphabetic() {
            j += 1;
        }
        let unit: String = chars[unit_start..j].iter().collect::<String>().to_lowercase();
        let scale: f64 = match unit.as_str() {
            "tb" | "tib" => 1024f64.powi(4),
            "gb" | "gib" => 1024f64.powi(3),
            "mb" | "mib" => 1024f64.powi(2),
            "kb" | "kib" => 1024.0,
            _ => continue,
        };
        // "1,024 MB" is a thousands separator; "1,4 GB" a decimal comma.
        let normalized = match number.split_once(',') {
            Some((_, frac)) if frac.len() == 3 && !number.contains('.') => number.replace(',', ""),
            _ => number.replace(',', "."),
        };
        if let Ok(n) = normalized.trim_end_matches('.').parse::<f64>() {
            if n > 0.0 {
                return Some((n * scale).round() as u64);
            }
        }
    }
    None
}

fn audio_format(lower: &str, all: &[String]) -> Option<String> {
    let has = |w: &str| all.iter().any(|t| t == w);
    let format = if has("atmos") {
        Some("Atmos")
    } else if has("truehd") {
        Some("TrueHD")
    } else if lower.contains("dts-hd") || lower.contains("dts-x") || has("dtsx") || has("dtshd") {
        Some("DTS-HD")
    } else if has("dts") {
        Some("DTS")
    } else if lower.contains("dd+") || has("ddp") || has("eac3") || lower.contains("e-ac-3") || has("ddp5") {
        Some("DD+")
    } else if has("ac3") || has("dd") || has("dd5") {
        Some("DD")
    } else if has("aac") || has("aac2") {
        Some("AAC")
    } else if has("flac") {
        Some("FLAC")
    } else if has("opus") {
        Some("Opus")
    } else {
        None
    }?;
    let channels = ["7.1", "5.1", "2.0"].into_iter().find(|c| lower.contains(c));
    Some(match channels {
        Some(c) if format != "Atmos" => format!("{format} {c}"),
        _ => format.to_string(),
    })
}

const SERVICES: &[(&str, &str)] = &[
    ("rd", "RD"),
    ("ad", "AD"),
    ("pm", "PM"),
    ("tb", "TB"),
    ("dl", "DL"),
    ("ed", "ED"),
    ("oc", "OC"),
    ("pkp", "PikPak"),
];

const SERVICE_NAMES: &[(&str, &str)] = &[
    ("real-debrid", "RD"),
    ("realdebrid", "RD"),
    ("alldebrid", "AD"),
    ("premiumize", "PM"),
    ("torbox", "TB"),
    ("debrid-link", "DL"),
    ("debridlink", "DL"),
    ("offcloud", "OC"),
    ("easydebrid", "ED"),
    ("pikpak", "PikPak"),
];

/// `[RD+]`, `[RD⚡]`, `[RD download]`, `RD+`, "ElfHosted RD ⚡️", "Real-Debrid".
fn debrid(text: &str, lower: &str, all: &[String], info: &mut ReleaseInfo) {
    let service_of = |w: &str| SERVICES.iter().find(|(c, _)| *c == w).map(|(_, n)| *n);
    // Inside a tag `+` means cached; elsewhere only the words and emoji do ("HDR10+" is not a cache mark).
    let cached_mark = |s: &str, plus: bool| {
        if s.contains('⏳') || s.contains("download") || s.contains("uncached") {
            Some(false)
        } else if s.contains('⚡') || (plus && s.contains('+')) || s.contains("cached") || s.contains("instant") {
            Some(true)
        } else {
            None
        }
    };
    // Bracketed tags first: the service is the first word inside.
    let mut rest = lower;
    while let Some(open) = rest.find('[') {
        let Some(close) = rest[open..].find(']') else { break };
        let inner = &rest[open + 1..open + close];
        if let Some(service) = words(inner).first().and_then(|w| service_of(w)) {
            info.debrid = Some(service.into());
            info.cached = cached_mark(inner, true);
            return;
        }
        rest = &rest[open + close + 1..];
    }
    // "RD+" / "AD+" anywhere.
    for (code, name) in SERVICES.iter().filter(|(c, _)| *c != "dl") {
        let tag = format!("{code}+");
        let found = lower
            .match_indices(&tag)
            .any(|(i, _)| i == 0 || !lower[..i].chars().next_back().is_some_and(char::is_alphanumeric));
        if found {
            info.debrid = Some((*name).into());
            info.cached = Some(true);
            return;
        }
    }
    // A full name, or a bare code next to a cache mark ("ElfHosted RD ⚡️").
    let mark = cached_mark(lower, false);
    if let Some((_, name)) = SERVICE_NAMES.iter().find(|(n, _)| lower.contains(n)) {
        info.debrid = Some((*name).into());
        info.cached = mark;
        return;
    }
    if text.contains('⚡') || text.contains('⏳') {
        if let Some(service) = all.iter().filter(|w| *w != "dl").find_map(|w| service_of(w)) {
            info.debrid = Some(service.into());
            info.cached = mark;
        }
    }
}

/// Words that put a nearby language on the subtitles.
fn is_sub_word(w: &str) -> bool {
    matches!(
        w,
        "sub"
            | "subs"
            | "subbed"
            | "subtitle"
            | "subtitles"
            | "subtitled"
            | "subtitulado"
            | "subtitulada"
            | "subtitulos"
            | "legendado"
            | "legenda"
            | "vost"
            | "softsub"
            | "softsubs"
            | "hardsub"
            | "hardsubs"
    )
}

/// Full language names as release names write them.
fn language_word(w: &str) -> Option<&'static str> {
    Some(match w {
        "english" | "inglés" | "ingles" => "en",
        "spanish" | "español" | "espanol" | "castellano" | "castilian" | "spain" => "es",
        "latino" | "latam" | "latinoamericano" => "es-419",
        "italian" | "italiano" => "it",
        "french" | "français" | "francais" | "truefrench" => "fr",
        "german" | "deutsch" => "de",
        "portuguese" | "português" | "portugues" => "pt",
        "brazilian" | "dublado" => "pt-br",
        "russian" => "ru",
        "japanese" => "ja",
        "korean" => "ko",
        "chinese" | "mandarin" | "cantonese" => "zh",
        "hindi" => "hi",
        "tamil" => "ta",
        "telugu" => "te",
        "arabic" => "ar",
        "turkish" => "tr",
        "polish" => "pl",
        "dutch" => "nl",
        "ukrainian" => "uk",
        "thai" => "th",
        "vietnamese" => "vi",
        "indonesian" => "id",
        "czech" => "cs",
        "hungarian" => "hu",
        "greek" => "el",
        "hebrew" => "he",
        "swedish" => "sv",
        "norwegian" => "no",
        "danish" => "da",
        "finnish" => "fi",
        "romanian" => "ro",
        "persian" | "farsi" => "fa",
        "bengali" => "bn",
        "urdu" => "ur",
        _ => return None,
    })
}

/// Three-letter tags release names use ("ENG", "SPA", "iTA", "LAT"). Ambiguous ones ("dan", "fin", "chi") are out.
fn language_tag(w: &str) -> Option<&'static str> {
    Some(match w {
        "eng" => "en",
        "spa" | "esp" => "es",
        "lat" => "es-419",
        "ita" => "it",
        "fre" | "fra" | "vf" | "vff" | "vfq" | "vfi" | "vf2" => "fr",
        "ger" | "deu" => "de",
        "por" => "pt",
        "rus" => "ru",
        "jpn" | "jap" => "ja",
        "kor" => "ko",
        "chn" | "zho" => "zh",
        "hin" => "hi",
        "tam" => "ta",
        "ara" => "ar",
        "tur" => "tr",
        "pol" => "pl",
        "ukr" => "uk",
        "cze" => "cs",
        "hun" => "hu",
        "gre" => "el",
        "heb" => "he",
        "vie" => "vi",
        "swe" => "sv",
        "dut" | "nld" => "nl",
        "rum" | "ron" => "ro",
        _ => return None,
    })
}

/// One-word subtitle tags: "ESub", "VOSTFR", "SubITA".
fn sub_tag(w: &str) -> Option<&'static str> {
    Some(match w {
        "esub" | "esubs" | "engsub" | "engsubs" | "subeng" => "en",
        "msub" | "msubs" | "multisub" | "multisubs" => "multi",
        "vostfr" | "subfrench" | "stfr" => "fr",
        "vose" | "subesp" => "es",
        "subita" | "subsita" => "it",
        _ => return None,
    })
}

/// Lines that name languages outright: a 🌐 / 🗣 / 🔊 marker or an "Audio:"/"Languages:" label. Two-letter codes
/// ("en/es") count only there.
fn is_language_line(line: &str) -> bool {
    let l = line.to_lowercase();
    ['🌐', '🌎', '🌍', '🌏', '🗣', '🔊', '🎧']
        .iter()
        .any(|c| line.contains(*c))
        || l.contains("audio:")
        || l.contains("languages:")
        || l.contains("language:")
        || l.contains("lang:")
}

fn is_sub_line(line: &str) -> bool {
    let l = line.to_lowercase();
    line.contains('💬') || line.contains('📝') || l.contains("subs:") || l.contains("subtitles:")
}

fn languages(text: &str, skip: &dyn Fn(&str) -> bool, info: &mut ReleaseInfo) {
    for line in text.lines() {
        let sub_line = is_sub_line(line);
        let lang_line = is_language_line(line);
        // Flags: 🇬🇧 🇪🇸 🇲🇽 … and 🏴󠁧󠁢󠁥󠁮󠁧󠁿 (England).
        for code in flags(line) {
            if sub_line {
                info.add_sub(code);
            } else {
                info.add_audio(code);
            }
        }
        let tokens = words(line);
        for (i, t) in tokens.iter().enumerate() {
            let prev = i.checked_sub(1).and_then(|p| tokens.get(p)).map(String::as_str);
            let next = tokens.get(i + 1).map(String::as_str);
            let near_sub = sub_line || prev.is_some_and(is_sub_word) || next.is_some_and(is_sub_word);
            match t.as_str() {
                "multi" | "multiaudio" | "multilang" | "multilanguage" => {
                    if next.is_some_and(is_sub_word) {
                        info.add_sub("multi");
                    } else if !sub_line {
                        info.multi_audio = true;
                    }
                    continue;
                }
                "dual" | "dualaudio" => {
                    if !near_sub {
                        info.dual_audio = true;
                    }
                    continue;
                }
                _ => {}
            }
            if let Some(code) = sub_tag(t) {
                info.add_sub(code);
                continue;
            }
            if skip(t) {
                continue;
            }
            let code = language_word(t).or_else(|| language_tag(t)).or_else(|| {
                (lang_line && t.len() == 2 && language::display_name(Some(t)) != t.to_uppercase()).then_some(t.as_str())
            });
            if let Some(code) = code {
                if near_sub {
                    info.add_sub(code);
                } else {
                    info.add_audio(code);
                }
            }
        }
    }
}

/// The language codes of the flag emoji in a line, in order.
fn flags(line: &str) -> Vec<&'static str> {
    const A: u32 = 0x1F1E6;
    let chars: Vec<char> = line.chars().collect();
    let mut out = vec![];
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i] as u32;
        if (A..A + 26).contains(&c) && i + 1 < chars.len() {
            let d = chars[i + 1] as u32;
            if (A..A + 26).contains(&d) {
                let country: String = [c - A, d - A].iter().map(|x| char::from(b'A' + *x as u8)).collect();
                if let Some(code) = language::from_country(&country) {
                    out.push(code);
                }
                i += 2;
                continue;
            }
        }
        // 🏴 + tag letters (England, Scotland, Wales) → English.
        if c == 0x1F3F4 {
            let tag: String = chars[i + 1..]
                .iter()
                .take_while(|x| (0xE0061..=0xE007A).contains(&(**x as u32)))
                .map(|x| char::from((*x as u32 - 0xE0000) as u8))
                .collect();
            if tag.starts_with("gb") {
                out.push("en");
            }
        }
        i += 1;
    }
    out
}

/// How an anime release carries its audio (`docs/stremio-anime.md`): dual or multi audio is both, a dub word is a
/// dub, anything else (subtitle tags, flags, nothing) is the original audio with subtitles.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AnimeAudio {
    Sub,
    Dub,
    Both,
}

impl AnimeAudio {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Sub => "sub",
            Self::Dub => "dub",
            Self::Both => "both",
        }
    }

    /// The stream's kind for ranking and the list: `Both` is whatever the title asks for (Sub or Dub), a dub when it
    /// asks for nothing.
    pub fn kind(self, asked: Option<StreamKind>) -> StreamKind {
        match (self, asked) {
            (Self::Sub, _) => StreamKind::Sub,
            (Self::Dub, _) => StreamKind::Dub,
            (Self::Both, Some(StreamKind::Sub)) => StreamKind::Sub,
            (Self::Both, _) => StreamKind::Dub,
        }
    }
}

/// Words that say the audio is dubbed.
const DUB_WORDS: [&str; 7] = ["dub", "dubs", "dubbed", "engdub", "dublado", "doblado", "doblaje"];

/// Reads an anime stream's text (name, title, filename) for Sub/Dub. `title`'s words never count ("Dubai Detective").
/// Flags alone never make a dub: anime releases flag their subtitle languages.
pub fn anime_audio(text: &str, title: Option<&str>) -> AnimeAudio {
    let info = parse(text, title);
    if info.is_multi_audio() {
        return AnimeAudio::Both;
    }
    let title_words: Vec<String> = title.map(words).unwrap_or_default();
    let all: Vec<String> = words(text).into_iter().filter(|w| !title_words.contains(w)).collect();
    let dub_word = all.iter().any(|w| DUB_WORDS.contains(&w.as_str()));
    let english_audio = all
        .windows(2)
        .any(|p| matches!(p[0].as_str(), "english" | "eng") && p[1] == "audio");
    if dub_word || english_audio {
        AnimeAudio::Dub
    } else {
        AnimeAudio::Sub
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn anime_audio_kinds() {
        assert_eq!(
            anime_audio("[GroupA] Frieren - 01 (1080p)", Some("Frieren")),
            AnimeAudio::Sub
        );
        assert_eq!(
            anime_audio("Frieren [Dual Audio] 1080p", Some("Frieren")),
            AnimeAudio::Both
        );
        assert_eq!(anime_audio("JJK S02E01 English Dub", Some("JJK")), AnimeAudio::Dub);
        assert_eq!(
            anime_audio("[GroupA] Dubai Detective - 01", Some("Dubai Detective")),
            AnimeAudio::Sub
        );
        assert_eq!(AnimeAudio::Both.kind(Some(StreamKind::Sub)), StreamKind::Sub);
        assert_eq!(AnimeAudio::Both.kind(None), StreamKind::Dub);
        assert_eq!(AnimeAudio::Sub.kind(Some(StreamKind::Dub)), StreamKind::Sub);
    }

    #[test]
    fn sizes() {
        assert_eq!(size("💾 5.2 GB"), Some((5.2 * 1024f64.powi(3)).round() as u64));
        assert_eq!(size("700MB"), Some(700 * 1024 * 1024));
        assert_eq!(size("1,4 GiB"), Some((1.4 * 1024f64.powi(3)).round() as u64));
        assert_eq!(size("1,024 MB"), Some(1024 * 1024 * 1024));
        assert_eq!(size("x264 10 Mbps"), None);
        assert_eq!(size("H.264 5.1"), None);
    }

    #[test]
    fn flag_codes() {
        assert_eq!(flags("🇬🇧 / 🇪🇸 / 🇲🇽"), vec!["en", "es", "es-419"]);
        assert_eq!(
            flags("🏴\u{e0067}\u{e0062}\u{e0065}\u{e006e}\u{e0067}\u{e007f}"),
            vec!["en"]
        );
        assert!(flags("👤 12 💾 1 GB").is_empty());
    }
}
