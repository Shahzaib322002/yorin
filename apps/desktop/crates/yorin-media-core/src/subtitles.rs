//! Subtitles (iOS `SubtitleParser.swift`, `SubtitleEncoding.swift`, `CueIndex.swift`): SRT, WebVTT and ASS/SSA
//! parsing, the byte decoding rules both apps share, a cue index for overlapping cues, two-tap sync, and WebVTT
//! output for the hls.js engine (which only takes VTT).

use serde::Serialize;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum SubtitleFormat {
    Srt,
    Vtt,
    Ass,
}

impl SubtitleFormat {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Srt => "srt",
            Self::Vtt => "vtt",
            Self::Ass => "ass",
        }
    }
}

/// One cue. `text` keeps only `<i>`/`<b>` markup, lines separated by `\n`. `top` is set by `{\an7-9}`, legacy
/// `{\a5-7}` or a WebVTT `line:` setting in the upper half.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SubtitleCue {
    pub start_ms: i64,
    pub end_ms: i64,
    pub text: String,
    pub top: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct SubtitleDocument {
    pub format: SubtitleFormat,
    /// Sorted by start time; cues with equal starts keep file order.
    pub cues: Vec<SubtitleCue>,
}

// ── Encoding ──────────────────────────────────────────────────────────────────────────────────

/// Code points for bytes 0x80–0x9F.
const CP1252_HIGH: [u16; 32] = [
    0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D,
    0x017D, 0x008F, 0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A,
    0x0153, 0x009D, 0x017E, 0x0178,
];

/// Bytes → text: a BOM decides (UTF-8, UTF-16 LE/BE), then strict UTF-8, then Windows-1252 (never fails; undefined
/// bytes map to the same code point, as browsers do).
pub fn decode(bytes: &[u8]) -> String {
    if let Some(rest) = bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]) {
        return String::from_utf8(rest.to_vec()).unwrap_or_else(|_| decode_windows1252(rest));
    }
    if let Some(rest) = bytes.strip_prefix(&[0xFF, 0xFE]) {
        let units: Vec<u16> = rest.as_chunks::<2>().0.iter().map(|c| u16::from_le_bytes(*c)).collect();
        return String::from_utf16(&units).unwrap_or_default();
    }
    if let Some(rest) = bytes.strip_prefix(&[0xFE, 0xFF]) {
        let units: Vec<u16> = rest.as_chunks::<2>().0.iter().map(|c| u16::from_be_bytes(*c)).collect();
        return String::from_utf16(&units).unwrap_or_default();
    }
    match std::str::from_utf8(bytes) {
        Ok(s) => s.to_string(),
        Err(_) => decode_windows1252(bytes),
    }
}

pub fn decode_windows1252(bytes: &[u8]) -> String {
    bytes
        .iter()
        .map(|&b| {
            let v = if (0x80..=0x9F).contains(&b) {
                u32::from(CP1252_HIGH[(b - 0x80) as usize])
            } else {
                u32::from(b)
            };
            char::from_u32(v).unwrap_or('\u{FFFD}')
        })
        .collect()
}

// ── Parsing ───────────────────────────────────────────────────────────────────────────────────

pub fn parse_bytes(bytes: &[u8]) -> SubtitleDocument {
    parse(&decode(bytes))
}

pub fn parse(raw: &str) -> SubtitleDocument {
    let text = normalize_newlines(raw);
    let format = detect_format(&text);
    let cues = match format {
        SubtitleFormat::Ass => parse_ass(&text),
        _ => parse_blocks(&text, format == SubtitleFormat::Vtt),
    };
    SubtitleDocument {
        format,
        cues: sort_stable(cues),
    }
}

pub fn detect_format(text: &str) -> SubtitleFormat {
    let head = text.trim_start_matches(|c: char| c == '\u{FEFF}' || c.is_whitespace());
    if head.starts_with("WEBVTT") {
        return SubtitleFormat::Vtt;
    }
    let lower = text.to_lowercase();
    if lower.contains("[script info]") || lower.contains("[events]") {
        SubtitleFormat::Ass
    } else {
        SubtitleFormat::Srt
    }
}

fn is_space(c: char) -> bool {
    c.is_whitespace() && c != '\n' && c != '\r'
}

fn trim_ws(s: &str) -> &str {
    s.trim_matches(is_space)
}

fn parse_blocks(text: &str, is_vtt: bool) -> Vec<SubtitleCue> {
    let offset = if is_vtt { timestamp_map_offset(text) } else { 0 };
    let mut cues = vec![];
    let mut block: Vec<&str> = vec![];
    let flush = |block: &mut Vec<&str>, cues: &mut Vec<SubtitleCue>| {
        let lines = std::mem::take(block);
        let Some(timing) = lines.iter().position(|l| l.contains("-->")) else {
            return;
        };
        if is_vtt {
            if let Some(first) = lines.first() {
                if first.starts_with("NOTE") || first.starts_with("STYLE") || first.starts_with("REGION") {
                    return;
                }
            }
        }
        let parts: Vec<&str> = lines[timing].split("-->").collect();
        if parts.len() < 2 {
            return;
        }
        let Some(start) = parse_timestamp(trim_ws(parts[0])) else {
            return;
        };
        let mut right = parts[1].split([' ', '\t']).filter(|s| !s.is_empty());
        let Some(end) = right.next().and_then(parse_timestamp) else {
            return;
        };
        let settings: Vec<&str> = right.collect();
        let body = lines[timing + 1..].join("\n");
        let (cleaned, brace_top) = clean_markup(&body);
        let top = if is_vtt {
            vtt_line_is_top(&settings).unwrap_or(brace_top)
        } else {
            brace_top
        };
        if cleaned.is_empty() {
            return;
        }
        cues.push(SubtitleCue {
            start_ms: start + offset,
            end_ms: end + offset,
            text: cleaned,
            top,
        });
    };
    for line in text.split('\n') {
        if line.chars().all(char::is_whitespace) {
            flush(&mut block, &mut cues);
        } else {
            block.push(line);
        }
    }
    flush(&mut block, &mut cues);
    cues
}

/// `X-TIMESTAMP-MAP=MPEGTS:<90 kHz ticks>,LOCAL:<timestamp>` shifts every cue by `MPEGTS / 90 - LOCAL` ms.
pub fn timestamp_map_offset(text: &str) -> i64 {
    let Some(line) = text.split('\n').find(|l| l.starts_with("X-TIMESTAMP-MAP=")) else {
        return 0;
    };
    let mut mpegts = 0i64;
    let mut local = 0i64;
    for pair in line["X-TIMESTAMP-MAP=".len()..].split(',') {
        let t = trim_ws(pair);
        if let Some(v) = t.strip_prefix("MPEGTS:") {
            mpegts = v.parse().unwrap_or(0);
        } else if let Some(v) = t.strip_prefix("LOCAL:") {
            local = parse_timestamp(v).unwrap_or(0);
        }
    }
    mpegts / 90 - local
}

/// `line:N` counts from the top when N ≥ 0; `line:P%` is top when P < 50.
fn vtt_line_is_top(settings: &[&str]) -> Option<bool> {
    let setting = settings.iter().find(|s| s.starts_with("line:"))?;
    let value = setting[5..].split(',').next().unwrap_or("");
    if let Some(p) = value.strip_suffix('%') {
        return p.parse::<f64>().ok().map(|p| p < 50.0);
    }
    value.parse::<f64>().ok().map(|l| l >= 0.0)
}

fn digits(text: &str) -> Option<i64> {
    if text.is_empty() || !text.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    text.parse().ok()
}

/// `[[h:]m:]s[.,]fff` → milliseconds. The fraction is read as a decimal (`.5` is 500 ms).
pub fn parse_timestamp(raw: &str) -> Option<i64> {
    let parts: Vec<&str> = raw.split(':').collect();
    if !(2..=3).contains(&parts.len()) {
        return None;
    }
    let seconds_part = parts[parts.len() - 1];
    let (sec, frac) = match seconds_part.find([',', '.']) {
        Some(i) => (&seconds_part[..i], Some(&seconds_part[i + 1..])),
        None => (seconds_part, None),
    };
    let seconds = digits(sec)?;
    let mut millis = 0;
    if let Some(frac) = frac {
        let mut f: String = frac.chars().take(3).collect();
        while f.chars().count() < 3 {
            f.push('0');
        }
        millis = digits(&f)?;
    }
    let minutes = digits(parts[parts.len() - 2])?;
    let hours = if parts.len() == 3 { digits(parts[0])? } else { 0 };
    Some(((hours * 60 + minutes) * 60 + seconds) * 1000 + millis)
}

/// Drops `{…}` override blocks (reading their alignment) and every HTML-ish tag except `<i>`/`<b>`, decodes the
/// common entities, trims each line and drops empty ones.
fn clean_markup(raw: &str) -> (String, bool) {
    let mut top = false;
    let mut out = String::new();
    let mut i = 0;
    while i < raw.len() {
        let c = raw[i..].chars().next().unwrap_or(' ');
        if c == '{' {
            if let Some(close) = raw[i..].find('}') {
                if let Some(aligned) = override_alignment_top(&raw[i + 1..i + close]) {
                    top = aligned;
                }
                i += close + 1;
                continue;
            }
        } else if c == '<' {
            if let Some(close) = raw[i..].find('>') {
                out.push_str(kept_tag(&raw[i + 1..i + close]));
                i += close + 1;
                continue;
            }
        }
        out.push(c);
        i += c.len_utf8();
    }
    (tidy_lines(&decode_entities(&out)), top)
}

fn kept_tag(body: &str) -> &'static str {
    let closing = body.starts_with('/');
    let name: String = body[usize::from(closing)..]
        .chars()
        .take_while(|c| *c != '.' && *c != ' ' && *c != '\t')
        .collect::<String>()
        .to_lowercase();
    match (name.as_str(), closing) {
        ("i", false) => "<i>",
        ("i", true) => "</i>",
        ("b", false) => "<b>",
        ("b", true) => "</b>",
        _ => "",
    }
}

fn decode_entities(text: &str) -> String {
    if !text.contains('&') {
        return text.to_string();
    }
    text.replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&nbsp;", " ")
        .replace("&lrm;", "")
        .replace("&rlm;", "")
        .replace("&amp;", "&")
}

/// Reads `\anN` (top for 7–9) and legacy SSA `\aN` (top for 5–7) in one override block; the last wins.
fn override_alignment_top(block: &str) -> Option<bool> {
    let mut result = None;
    for (name, value) in override_tags(block) {
        if let Some(v) = value {
            if name == "an" {
                result = Some((7..=9).contains(&v));
            }
            if name == "a" {
                result = Some((5..=7).contains(&v));
            }
        }
    }
    result
}

/// `\name<digits>` pairs in an override block (`\an8` → ("an", 8), `\pos(…)` → ("pos", None)).
fn override_tags(block: &str) -> Vec<(String, Option<i64>)> {
    let mut tags = vec![];
    let bytes = block.as_bytes();
    let mut i = 0;
    while let Some(off) = block[i..].find('\\') {
        let mut c = i + off + 1;
        let name_start = c;
        while c < bytes.len() && bytes[c].is_ascii_alphabetic() {
            c += 1;
        }
        let name = block[name_start..c].to_lowercase();
        let digit_start = c;
        while c < bytes.len() && bytes[c].is_ascii_digit() {
            c += 1;
        }
        tags.push((name, block[digit_start..c].parse().ok()));
        i = c;
    }
    tags
}

fn tidy_lines(text: &str) -> String {
    text.split('\n')
        .map(trim_ws)
        .filter(|l| !l.is_empty())
        .collect::<Vec<_>>()
        .join("\n")
}

fn normalize_newlines(text: &str) -> String {
    let r = text.replace("\r\n", "\n").replace('\r', "\n");
    r.strip_prefix('\u{FEFF}').map(str::to_string).unwrap_or(r)
}

fn sort_stable(mut cues: Vec<SubtitleCue>) -> Vec<SubtitleCue> {
    cues.sort_by_key(|c| c.start_ms);
    cues
}

// ── ASS / SSA ─────────────────────────────────────────────────────────────────────────────────

const ASS_DEFAULT_FORMAT: [&str; 10] = [
    "layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text",
];

fn parse_ass(text: &str) -> Vec<SubtitleCue> {
    let mut in_events = false;
    let mut format: Vec<String> = ASS_DEFAULT_FORMAT.iter().map(|s| s.to_string()).collect();
    let mut cues = vec![];
    for raw in text.split('\n').filter(|l| !l.is_empty()) {
        let line = trim_ws(raw);
        if line.starts_with('[') {
            in_events = line.to_lowercase() == "[events]";
            continue;
        }
        let Some(colon) = line.find(':') else { continue };
        if !in_events {
            continue;
        }
        let key = line[..colon].to_lowercase();
        let value = line[colon + 1..].trim_start_matches(' ');
        if key == "format" {
            format = value.split(',').map(|f| trim_ws(f).to_lowercase()).collect();
        } else if key == "dialogue" {
            if let Some(cue) = ass_dialogue(value, &format) {
                cues.push(cue);
            }
        }
    }
    cues
}

fn ass_dialogue(value: &str, format: &[String]) -> Option<SubtitleCue> {
    let idx = |name: &str| format.iter().position(|f| f == name);
    let (si, ei, ti) = (idx("start")?, idx("end")?, idx("text")?);
    let fields: Vec<&str> = value.splitn(format.len(), ',').collect();
    if fields.len() != format.len() {
        return None;
    }
    let start = parse_timestamp(trim_ws(fields[si]))?;
    let end = parse_timestamp(trim_ws(fields[ei]))?;
    let (text, top) = ass_clean_text(fields[ti]);
    if text.is_empty() {
        return None;
    }
    Some(SubtitleCue {
        start_ms: start,
        end_ms: end,
        text,
        top,
    })
}

/// `\N` is a line break; `\n` and `\h` read as spaces. Override blocks are dropped after reading alignment and
/// drawing mode (`\p1` … `\p0` text is vector drawing, not words).
fn ass_clean_text(raw: &str) -> (String, bool) {
    let mut out = String::new();
    let mut top = false;
    let mut drawing = false;
    let mut i = 0;
    while i < raw.len() {
        let c = raw[i..].chars().next().unwrap_or(' ');
        let next = i + c.len_utf8();
        if c == '{' {
            if let Some(close) = raw[i..].find('}') {
                let block = &raw[next..i + close];
                if let Some(aligned) = override_alignment_top(block) {
                    top = aligned;
                }
                if let Some((_, Some(mode))) = override_tags(block)
                    .into_iter()
                    .rev()
                    .find(|(n, v)| n == "p" && v.is_some())
                {
                    drawing = mode > 0;
                }
                i += close + 1;
                continue;
            }
        }
        if c == '\\' {
            if let Some(n) = raw[next..].chars().next().filter(|n| "Nnh".contains(*n)) {
                if !drawing {
                    out.push(if n == 'N' { '\n' } else { ' ' });
                }
                i = next + 1;
                continue;
            }
        }
        if !drawing {
            out.push(c);
        }
        i = next;
    }
    (tidy_lines(&out), top)
}

// ── Cue index and sync ────────────────────────────────────────────────────────────────────────

/// Finds the cues on screen at a position in O(log n + k), overlapping cues included. A cue at time `t` shows at
/// `t × skew + delay`.
#[derive(Debug, Clone)]
pub struct CueIndex {
    pub cues: Vec<SubtitleCue>,
    max_end: Vec<i64>,
}

impl CueIndex {
    pub fn new(cues: Vec<SubtitleCue>) -> Self {
        let cues = sort_stable(cues);
        let mut running = i64::MIN;
        let max_end = cues
            .iter()
            .map(|c| {
                running = running.max(c.end_ms);
                running
            })
            .collect();
        Self { cues, max_end }
    }

    /// Cues with `start ≤ t < end` for the adjusted time, in start order.
    pub fn active(&self, position_ms: i64, delay_ms: i64, skew: f64) -> Vec<&SubtitleCue> {
        let query = (position_ms - delay_ms) as f64 / if skew > 0.0 { skew } else { 1.0 };
        let (mut low, mut high) = (0usize, self.cues.len());
        while low < high {
            let mid = (low + high) / 2;
            if self.cues[mid].start_ms as f64 <= query {
                low = mid + 1;
            } else {
                high = mid;
            }
        }
        let mut result = vec![];
        let mut index = low as isize - 1;
        while index >= 0 && self.max_end[index as usize] as f64 > query {
            let cue = &self.cues[index as usize];
            if cue.end_ms as f64 > query {
                result.push(cue);
            }
            index -= 1;
        }
        result.reverse();
        result
    }
}

/// Two-tap subtitle sync: solves `tap = cue × skew + delay` from two taps. With one distinct point (or a skew
/// outside 0.5–2) only the delay is solved and skew stays 1.
pub fn solve_sync(cue_a_ms: i64, tap_a_ms: i64, cue_b_ms: i64, tap_b_ms: i64) -> (i64, f64) {
    if cue_a_ms != cue_b_ms {
        let skew = (tap_b_ms - tap_a_ms) as f64 / (cue_b_ms - cue_a_ms) as f64;
        if (0.5..=2.0).contains(&skew) {
            return ((tap_a_ms as f64 - cue_a_ms as f64 * skew).round() as i64, skew);
        }
    }
    (tap_a_ms - cue_a_ms, 1.0)
}

// ── WebVTT output ─────────────────────────────────────────────────────────────────────────────

fn vtt_time(ms: i64) -> String {
    let ms = ms.max(0);
    format!(
        "{:02}:{:02}:{:02}.{:03}",
        ms / 3_600_000,
        (ms / 60_000) % 60,
        (ms / 1000) % 60,
        ms % 1000
    )
}

/// Escapes `&`, `<` and `>` but keeps the `<i>`/`<b>` tags the parser left in.
fn vtt_escape(text: &str) -> String {
    const KEEP: [&str; 4] = ["<i>", "</i>", "<b>", "</b>"];
    let mut out = String::with_capacity(text.len());
    let mut i = 0;
    while i < text.len() {
        if let Some(tag) = KEEP.iter().find(|t| text[i..].starts_with(**t)) {
            out.push_str(tag);
            i += tag.len();
            continue;
        }
        let c = text[i..].chars().next().unwrap_or(' ');
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            _ => out.push(c),
        }
        i += c.len_utf8();
    }
    out
}

/// A document as WebVTT, every cue shifted by `delay_ms` (positive = later). Cues that end before 0 are dropped;
/// top cues get `line:10%`.
pub fn document_to_webvtt(doc: &SubtitleDocument, delay_ms: i64) -> String {
    let mut out = String::from("WEBVTT\n\n");
    for cue in &doc.cues {
        let (start, end) = (cue.start_ms + delay_ms, cue.end_ms + delay_ms);
        if end <= 0 || end <= start.max(0) {
            continue;
        }
        out.push_str(&vtt_time(start));
        out.push_str(" --> ");
        out.push_str(&vtt_time(end));
        if cue.top {
            out.push_str(" line:10%");
        }
        out.push('\n');
        out.push_str(&vtt_escape(&cue.text));
        out.push_str("\n\n");
    }
    out
}

/// Any supported subtitle file (SRT, VTT, ASS/SSA, any of the encodings above) as WebVTT for hls.js.
pub fn to_webvtt(bytes: &[u8], delay_ms: i64) -> String {
    document_to_webvtt(&parse_bytes(bytes), delay_ms)
}

/// SRT text as WebVTT (the common case for OpenSubtitles results).
pub fn srt_to_vtt(srt: &str, delay_ms: i64) -> String {
    document_to_webvtt(&parse(srt), delay_ms)
}
