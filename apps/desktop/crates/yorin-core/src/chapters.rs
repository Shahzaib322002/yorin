//! Chapter names and numbers: ports of the iOS `ChapterRecognition` / `ChapterSanitizer` (themselves ports of
//! J2K's). Same regular expressions in the same order; numbers are computed as `f32`, as on iOS, so stored values
//! match exactly.

use std::sync::LazyLock;

use fancy_regex::Regex;

fn re(p: &str) -> Regex {
    Regex::new(p).expect("chapter regex")
}

static BASIC: LazyLock<Regex> = LazyLock::new(|| re(r"(?<=ch\.) *([0-9]+)(\.[0-9]+)?(\.?[a-z]+)?"));
static OCCURRENCE: LazyLock<Regex> = LazyLock::new(|| re(r"([0-9]+)(\.[0-9]+)?(\.?[a-z]+)?"));
static WITHOUT_MANGA: LazyLock<Regex> = LazyLock::new(|| re(r"^([0-9]+)(\.[0-9]+)?(\.?[a-z]+)?"));
static UNWANTED: LazyLock<Regex> = LazyLock::new(|| re(r"(?<![a-z])(v|ver|vol|version|volume|season|s).?[0-9]+"));
static UNWANTED_WHITESPACE: LazyLock<Regex> = LazyLock::new(|| re(r"(\s)(extra|special|omake)"));

fn matches(regex: &Regex, text: &str) -> Vec<String> {
    regex
        .find_iter(text)
        .filter_map(|m| m.ok())
        .map(|m| m.as_str().to_string())
        .collect()
}

fn number_from(caps: &fancy_regex::Captures<'_>) -> Option<f32> {
    let initial: f32 = caps.get(1)?.as_str().parse().ok()?;
    Some(initial + decimal(caps.get(2).map(|m| m.as_str()), caps.get(3).map(|m| m.as_str())))
}

fn first_number(regex: &Regex, text: &str) -> Option<f32> {
    regex.captures(text).ok().flatten().and_then(|c| number_from(&c))
}

fn decimal(decimal: Option<&str>, alpha: Option<&str>) -> f32 {
    if let Some(v) = decimal.filter(|d| !d.is_empty()).and_then(|d| d.parse::<f32>().ok()) {
        return v;
    }
    let Some(alpha) = alpha.filter(|a| !a.is_empty()) else {
        return 0.0;
    };
    if alpha.contains("extra") {
        return 0.99;
    }
    if alpha.contains("omake") {
        return 0.98;
    }
    if alpha.contains("special") {
        return 0.97;
    }
    let letter = alpha.strip_prefix('.').unwrap_or(alpha).chars().next();
    match letter {
        Some(c) if c.is_ascii() => format!("0.{}", c as i32 - 96).parse().unwrap_or(0.0),
        _ => 0.0,
    }
}

/// The chapter number for `name` in a manga called `manga_title`, or `current` when the source already gave one
/// (anything above -1, or -2 which means "not a number" upstream).
pub fn parse_chapter_number(chapter_name: &str, manga_title: &str, current: f32) -> f32 {
    if current == -2.0 || current > -1.0 {
        return current;
    }
    let mut name = chapter_name.to_lowercase().replace([',', '-'], ".");
    for m in matches(&UNWANTED_WHITESPACE, &name) {
        name = name.replace(&m, m.trim());
    }
    for m in matches(&UNWANTED, &name) {
        name = name.replace(&m, "");
    }
    if let Some(n) = first_number(&BASIC, &name) {
        return n;
    }
    let occurrences: Vec<_> = OCCURRENCE.captures_iter(&name).filter_map(|c| c.ok()).collect();
    if occurrences.len() == 1 {
        if let Some(n) = number_from(&occurrences[0]) {
            return n;
        }
    }
    let without = name.replace(&manga_title.to_lowercase(), "");
    let without = without.trim();
    if let Some(n) = first_number(&WITHOUT_MANGA, without) {
        return n;
    }
    if let Some(n) = first_number(&OCCURRENCE, without) {
        return n;
    }
    current
}

/// Trims, drops a leading manga title, then trims whitespace and the separators `-`, `_`, `,` and `:`.
pub fn sanitize_chapter_name(name: &str, manga_title: &str) -> String {
    let mut name = name.trim();
    if !manga_title.is_empty() {
        if let Some(rest) = name.strip_prefix(manga_title) {
            name = rest;
        }
    }
    name.trim_matches(|c: char| c.is_whitespace() || "\u{85}\u{a0}-_,:".contains(c))
        .to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recognises_numbers_like_j2k() {
        let p = |n: &str, t: &str| parse_chapter_number(n, t, -1.0);
        assert_eq!(
            p("Mokushiroku Alice Vol.1 Ch. 4: Misrepresentation", "Mokushiroku Alice"),
            4.0
        );
        assert_eq!(p("Bleach 567: Down With Snowwhite", "Bleach"), 567.0);
        assert_eq!(p("Solanin 028 Vol. 2", "Solanin"), 28.0);
        assert_eq!(p("Ch.10.5", "x"), 10.5);
        assert_eq!(p("Ch. 12a", "x"), 12.1);
        assert_eq!(p("One Piece 12 special", "One Piece"), 12.97);
        assert_eq!(
            p("Prison School 12 v.1 vol004 version1243 volume64", "Prison School"),
            12.0
        );
        assert_eq!(parse_chapter_number("whatever", "x", 7.0), 7.0);
        assert_eq!(p("Prologue", "x"), -1.0);
    }

    #[test]
    fn sanitizes_names() {
        assert_eq!(
            sanitize_chapter_name("  Blue Lock - Chapter 3 ", "Blue Lock"),
            "Chapter 3"
        );
        assert_eq!(sanitize_chapter_name("Ch. 1", ""), "Ch. 1");
    }
}
