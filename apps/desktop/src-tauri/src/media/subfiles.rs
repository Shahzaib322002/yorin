//! "Load subtitle file…" in the player (and subtitles fetched from SubtitleCat): a file of any kind the player
//! takes — SRT, WebVTT, ASS/SSA, MicroDVD `.sub`, or a zip holding one of them — made into a file the proxy serves
//! (as WebVTT to hls.js, as is to mpv), kept in the cache for the session.

use std::io::Read;

/// What a loaded file became: the extension it is stored with and its text.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Prepared {
    pub ext: &'static str,
    pub text: String,
}

const MAX_BYTES: usize = 8 * 1024 * 1024;
const SUBTITLE_EXTS: [&str; 6] = ["srt", "vtt", "ass", "ssa", "sub", "txt"];

/// The file's name without folders and extension ("Movie.en"), for "Custom · Movie.en".
pub fn display_name(path_or_name: &str) -> String {
    let base = path_or_name.rsplit(['/', '\\']).next().unwrap_or(path_or_name);
    match base.rsplit_once('.') {
        Some((stem, ext)) if !stem.is_empty() && ext.len() <= 4 => stem.to_string(),
        _ => base.to_string(),
    }
}

fn ext_of(name: &str) -> String {
    name.rsplit_once('.')
        .map(|(_, e)| e.to_ascii_lowercase())
        .unwrap_or_default()
}

/// Bytes of a subtitle file (or a zip of one) → a file the player can load. `name` gives the extension hint.
pub fn prepare(name: &str, bytes: &[u8]) -> Result<Prepared, String> {
    if bytes.len() > MAX_BYTES {
        return Err("That file is too big for a subtitle file".into());
    }
    if bytes.starts_with(b"PK\x03\x04") || ext_of(name) == "zip" {
        let (inner, data) = unzip_first(bytes)?;
        return prepare(&inner, &data);
    }
    let text = yorin_media_core::subtitles::decode(bytes);
    let trimmed = text.trim_start_matches(['\u{FEFF}', ' ', '\t', '\r', '\n']);
    if trimmed.is_empty() {
        return Err("The file is empty".into());
    }
    if is_microdvd(trimmed) {
        let srt = microdvd_to_srt(trimmed).ok_or("This .sub file has no lines that can be read")?;
        return Ok(Prepared { ext: "srt", text: srt });
    }
    let doc = yorin_media_core::subtitles::parse(&text);
    if doc.cues.is_empty() {
        return Err(format!(
            "No subtitles found in {}. Supported: .srt, .vtt, .ass, .ssa, .sub and zipped .srt",
            display_name(name)
        ));
    }
    let ext = match doc.format {
        yorin_media_core::subtitles::SubtitleFormat::Vtt => "vtt",
        yorin_media_core::subtitles::SubtitleFormat::Ass => "ass",
        yorin_media_core::subtitles::SubtitleFormat::Srt => "srt",
    };
    Ok(Prepared { ext, text })
}

/// The first subtitle file in a zip (SRT preferred), with its name.
fn unzip_first(bytes: &[u8]) -> Result<(String, Vec<u8>), String> {
    let mut zip =
        zip::ZipArchive::new(std::io::Cursor::new(bytes)).map_err(|_| "This zip file can't be opened".to_string())?;
    let mut best: Option<(usize, String, u8)> = None;
    for i in 0..zip.len() {
        let Ok(f) = zip.by_index(i) else { continue };
        if f.is_dir() {
            continue;
        }
        let Ok(name) = f.name().map(|n| n.to_string()) else {
            continue;
        };
        let ext = ext_of(&name);
        let Some(rank) = SUBTITLE_EXTS.iter().position(|e| *e == ext) else {
            continue;
        };
        if best.as_ref().is_none_or(|b| (rank as u8) < b.2) {
            best = Some((i, name, rank as u8));
        }
    }
    let (i, name, _) = best.ok_or("No subtitle file in this zip")?;
    let mut f = zip.by_index(i).map_err(|e| e.to_string())?;
    let mut out = vec![];
    f.by_ref()
        .take(MAX_BYTES as u64 + 1)
        .read_to_end(&mut out)
        .map_err(|e| e.to_string())?;
    if out.len() > MAX_BYTES {
        return Err("The subtitle file in this zip is too big".into());
    }
    Ok((name, out))
}

/// MicroDVD: `{start}{end}Text|Second line`, frames.
pub fn is_microdvd(text: &str) -> bool {
    text.lines()
        .filter(|l| !l.trim().is_empty())
        .take(3)
        .all(|l| microdvd_line(l).is_some())
        && text.lines().any(|l| !l.trim().is_empty())
}

fn microdvd_line(line: &str) -> Option<(i64, i64, &str)> {
    let l = line.trim();
    let rest = l.strip_prefix('{')?;
    let (a, rest) = rest.split_once('}')?;
    let rest = rest.strip_prefix('{')?;
    let (b, text) = rest.split_once('}')?;
    let start = a.trim().parse().ok()?;
    // An empty end frame means "until the next line"; treated as start + 3 s later.
    let end = if b.trim().is_empty() {
        -1
    } else {
        b.trim().parse().ok()?
    };
    Some((start, end, text))
}

/// MicroDVD → SRT. The frame rate comes from a `{1}{1}23.976` first line, else 23.976. `{y:i}` style codes and
/// other `{…}` tags are dropped; `/` at a line start (italics) is kept as `<i>`.
pub fn microdvd_to_srt(text: &str) -> Option<String> {
    let mut fps = 23.976_f64;
    let mut out = String::new();
    let mut n = 0;
    for (i, line) in text.lines().enumerate() {
        let Some((start, end, body)) = microdvd_line(line) else {
            continue;
        };
        if i == 0 && start <= 1 && end <= 1 {
            if let Ok(f) = body.trim().parse::<f64>() {
                if f > 1.0 && f < 200.0 {
                    fps = f;
                    continue;
                }
            }
        }
        let ms = |frames: i64| (frames as f64 * 1000.0 / fps).round() as i64;
        let start_ms = ms(start);
        let end_ms = if end < 0 { start_ms + 3000 } else { ms(end) };
        let lines: Vec<String> = body
            .split('|')
            .map(|part| {
                let mut s = String::new();
                let mut depth = 0;
                for c in part.chars() {
                    match c {
                        '{' => depth += 1,
                        '}' if depth > 0 => depth -= 1,
                        _ if depth == 0 => s.push(c),
                        _ => {}
                    }
                }
                let s = s.trim().to_string();
                match s.strip_prefix('/') {
                    Some(it) => format!("<i>{}</i>", it.trim()),
                    None => s,
                }
            })
            .filter(|s| !s.is_empty())
            .collect();
        if lines.is_empty() {
            continue;
        }
        n += 1;
        out.push_str(&format!(
            "{n}\n{} --> {}\n{}\n\n",
            srt_time(start_ms),
            srt_time(end_ms.max(start_ms)),
            lines.join("\n")
        ));
    }
    (n > 0).then_some(out)
}

fn srt_time(ms: i64) -> String {
    let ms = ms.max(0);
    format!(
        "{:02}:{:02}:{:02},{:03}",
        ms / 3_600_000,
        ms / 60_000 % 60,
        ms / 1000 % 60,
        ms % 1000
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    const SRT: &str = "1\n00:00:01,000 --> 00:00:02,500\nHello there\n\n2\n00:00:03,000 --> 00:00:04,000\nBye\n";

    #[test]
    fn names_for_the_list() {
        assert_eq!(display_name("/Users/a/Movies/Sintel.en.srt"), "Sintel.en");
        assert_eq!(display_name("C:\\subs\\Show S01E02.ass"), "Show S01E02");
        assert_eq!(display_name("noext"), "noext");
    }

    #[test]
    fn detects_each_format() {
        assert_eq!(prepare("a.srt", SRT.as_bytes()).unwrap().ext, "srt");
        let vtt = "WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHi\n";
        assert_eq!(prepare("a.vtt", vtt.as_bytes()).unwrap().ext, "vtt");
        let ass = "[Script Info]\nScriptType: v4.00+\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Hi\n";
        assert_eq!(prepare("a.ssa", ass.as_bytes()).unwrap().ext, "ass");
        // The extension doesn't decide: SRT text in a .txt still loads.
        assert_eq!(prepare("a.txt", SRT.as_bytes()).unwrap().ext, "srt");
    }

    #[test]
    fn converts_microdvd_with_its_frame_rate() {
        let sub = "{1}{1}25\n{25}{50}Hello|/there\n{75}{}Last {y:i}line\n";
        assert!(is_microdvd(sub));
        let p = prepare("movie.sub", sub.as_bytes()).unwrap();
        assert_eq!(p.ext, "srt");
        assert_eq!(
            p.text,
            "1\n00:00:01,000 --> 00:00:02,000\nHello\n<i>there</i>\n\n2\n00:00:03,000 --> 00:00:06,000\nLast line\n\n"
        );
    }

    #[test]
    fn rejects_files_without_subtitles() {
        assert!(prepare("a.srt", b"").is_err());
        assert!(prepare("notes.srt", b"just some text\nnothing timed").is_err());
    }

    #[test]
    fn opens_a_zipped_srt() {
        let mut buf = std::io::Cursor::new(Vec::new());
        {
            let mut z = zip::ZipWriter::new(&mut buf);
            let opts = zip::write::SimpleFileOptions::default();
            z.start_file("readme.nfo", opts).unwrap();
            z.write_all(b"release notes").unwrap();
            z.start_file("Movie.2010.en.srt", opts).unwrap();
            z.write_all(SRT.as_bytes()).unwrap();
            z.finish().unwrap();
        }
        let p = prepare("Movie.zip", buf.get_ref()).unwrap();
        assert_eq!(p.ext, "srt");
        assert!(p.text.contains("Hello there"));
        assert!(prepare("empty.zip", b"PK\x03\x04garbage").is_err());
    }
}
