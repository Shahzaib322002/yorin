//! Title matching: `TitleSimilarity` (iOS `App/Tracking/TitleSimilarity.swift`, identical to Android) and the
//! season/year/format adjustments of `CatalogMatchScoring` (iOS `App/Media/Discover/CatalogMatcher.swift`), used to
//! match a catalog entry (AniList, Cinemeta) to a media source's search results.
//!
//! Normalising: NFKD with accent marks dropped, lowercase, "&" → "and", "×" → "x", apostrophes dropped, split on
//! anything that isn't a letter or digit. A leading "the"/"a"/"an" and every "the" go; ordinals and roman numerals
//! II–IX (not V) become digits; when the title has a number, "season"/"part"/"vol"/"volume" go; romanised long
//! vowels are folded ("ou"/"oo" → "o", "uu" → "u", the particle "wo" → "o").
//!
//! Scoring: 100 when the words are the same in any order, or the same with spaces removed; otherwise the mean of the
//! token-set and token-sort ratios, rounded. Different numbers cap it (60 when both have numbers, 80 when one does).

use std::collections::BTreeSet;

use unicode_normalization::{char::is_combining_mark, UnicodeNormalization};

/// A best match at or above this is a "strong" match.
pub const STRONG_THRESHOLD: i32 = 90;
pub const BOTH_NUMBERS_CAP: i32 = 60;
pub const ONE_NUMBER_CAP: i32 = 80;
pub const ALTERNATIVE_WEIGHT: f64 = 0.95;

/// Catalog matching: good enough without a MAL id to confirm it.
pub const MATCH_ACCEPT: i32 = 88;
/// Catalog matching: worth a detail call to compare MAL ids.
pub const MATCH_VERIFY_FLOOR: i32 = 60;

/// Our title (and alternatives) against a remote title (and alternatives); a hit through an alternative counts 95 %
/// unless exact.
pub fn score_with_alternatives(
    title: &str,
    alternatives: &[String],
    remote: &str,
    remote_alternatives: &[String],
) -> i32 {
    let mut best = score(title, remote);
    if best >= 100 {
        return best;
    }
    let mut pairs: Vec<(&str, &str)> = alternatives.iter().map(|a| (a.as_str(), remote)).collect();
    for mine in std::iter::once(title).chain(alternatives.iter().map(String::as_str)) {
        for theirs in remote_alternatives {
            pairs.push((mine, theirs.as_str()));
        }
    }
    for (mine, theirs) in pairs {
        let pair = score(mine, theirs);
        let weighted = if pair == 100 {
            100
        } else {
            (f64::from(pair) * ALTERNATIVE_WEIGHT).round() as i32
        };
        best = best.max(weighted);
        if best == 100 {
            break;
        }
    }
    best
}

/// The similarity of two titles, 0–100.
pub fn score(first: &str, second: &str) -> i32 {
    let left = tokens(first);
    let right = tokens(second);
    if left.is_empty() || right.is_empty() {
        return 0;
    }
    let mut ls = left.clone();
    ls.sort();
    let mut rs = right.clone();
    rs.sort();
    if ls == rs || left.concat() == right.concat() {
        return 100;
    }
    let set_l: BTreeSet<String> = left.iter().cloned().collect();
    let set_r: BTreeSet<String> = right.iter().cloned().collect();
    let mean = (token_set_ratio(&set_l, &set_r) + ratio(&ls.join(" "), &rs.join(" "))) / 2.0;
    let mut result = mean.round() as i32;
    let ln = numbers(&left);
    let rn = numbers(&right);
    if ln != rn {
        let cap = if !ln.is_empty() && !rn.is_empty() {
            BOTH_NUMBERS_CAP
        } else {
            ONE_NUMBER_CAP
        };
        result = result.min(cap);
    }
    result
}

fn token_set_ratio(left: &BTreeSet<String>, right: &BTreeSet<String>) -> f64 {
    let join = |set: Vec<&String>| set.into_iter().cloned().collect::<Vec<_>>().join(" ");
    let common = join(left.intersection(right).collect());
    let only_l = join(left.difference(right).collect());
    let only_r = join(right.difference(left).collect());
    let combine = |a: &str, b: &str| {
        [a, b]
            .into_iter()
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join(" ")
    };
    let cl = combine(&common, &only_l);
    let cr = combine(&common, &only_r);
    let mut best = ratio(&cl, &cr);
    if !common.is_empty() {
        best = best.max(ratio(&common, &cl)).max(ratio(&common, &cr));
    }
    best
}

/// The indel similarity, 2·LCS / (|a| + |b|), 0–100 (rapidfuzz's `ratio`).
pub fn ratio(first: &str, second: &str) -> f64 {
    let l: Vec<char> = first.chars().collect();
    let r: Vec<char> = second.chars().collect();
    let total = l.len() + r.len();
    if total == 0 {
        return 100.0;
    }
    if l.is_empty() || r.is_empty() {
        return 0.0;
    }
    let mut prev = vec![0usize; r.len() + 1];
    let mut cur = prev.clone();
    for lc in &l {
        for (i, rc) in r.iter().enumerate() {
            cur[i + 1] = if lc == rc { prev[i] + 1 } else { prev[i + 1].max(cur[i]) };
        }
        std::mem::swap(&mut prev, &mut cur);
    }
    (2 * prev[r.len()]) as f64 / total as f64 * 100.0
}

fn is_number(w: &str) -> bool {
    !w.is_empty() && w.chars().all(char::is_numeric)
}

fn numbers(tokens: &[String]) -> BTreeSet<String> {
    tokens.iter().filter(|t| is_number(t)).cloned().collect()
}

fn numbered(word: String) -> String {
    let roman = match word.as_str() {
        "ii" => Some("2"),
        "iii" => Some("3"),
        "iv" => Some("4"),
        "vi" => Some("6"),
        "vii" => Some("7"),
        "viii" => Some("8"),
        "ix" => Some("9"),
        _ => None,
    };
    if let Some(d) = roman {
        return d.into();
    }
    let chars: Vec<char> = word.chars().collect();
    if chars.len() > 2 {
        let suffix: String = chars[chars.len() - 2..].iter().collect();
        let number: String = chars[..chars.len() - 2].iter().collect();
        if ["st", "nd", "rd", "th"].contains(&suffix.as_str()) && is_number(&number) {
            return number;
        }
    }
    word
}

fn romanised(word: String) -> String {
    if word == "wo" {
        return "o".into();
    }
    word.replace("ou", "o").replace("oo", "o").replace("uu", "u")
}

/// The title's normalised words, in order.
pub fn tokens(title: &str) -> Vec<String> {
    let folded: String = title
        .nfkd()
        .filter(|c| !is_combining_mark(*c))
        .collect::<String>()
        .to_lowercase();
    let folded = folded.replace('&', " and ").replace('×', "x").replace(['\'', '’'], "");
    let mut words: Vec<String> = folded
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .map(str::to_string)
        .collect();
    if words.first().is_some_and(|w| w == "the" || w == "a" || w == "an") {
        words.remove(0);
    }
    let mut words: Vec<String> = words.into_iter().filter(|w| w != "the").map(numbered).collect();
    if words.iter().any(|w| is_number(w)) {
        words.retain(|w| !matches!(w.as_str(), "season" | "part" | "vol" | "volume"));
    }
    words.into_iter().map(romanised).collect()
}

/// The title without its subtitle (after ":" or " - ") and a trailing "(…)", for searching only.
pub fn searchable_main_title(title: &str) -> String {
    let mut main = title.to_string();
    if main.ends_with(')') {
        if let Some(open) = main.rfind('(').filter(|o| *o > 0) {
            main.truncate(open);
        }
    }
    for sep in [":", " - "] {
        if let Some(i) = main.find(sep).filter(|i| *i > 0) {
            main.truncate(i);
        }
    }
    main.trim().to_string()
}

/// The season or part number a title names ("Season 2", "2nd Season", "Part 2", "Cour 2", "S2", a trailing "II").
pub fn season_number(title: &str) -> Option<i64> {
    let lower = title.to_lowercase();
    let words: Vec<&str> = lower
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .collect();
    let num = |w: &str| w.parse::<i64>().ok().filter(|_| w.bytes().all(|b| b.is_ascii_digit()));
    // Patterns in the order iOS tries them.
    for (i, w) in words.iter().enumerate() {
        if *w == "season" {
            if let Some(n) = words.get(i + 1).and_then(|n| num(n)) {
                return Some(n);
            }
        }
        if let Some(rest) = w.strip_prefix("season").and_then(num) {
            return Some(rest);
        }
    }
    for (i, w) in words.iter().enumerate() {
        let n = w.trim_end_matches(|c: char| c.is_ascii_alphabetic());
        if n.len() < w.len() && ["st", "nd", "rd", "th"].contains(&&w[n.len()..]) && words.get(i + 1) == Some(&"season")
        {
            if let Some(n) = num(n) {
                return Some(n);
            }
        }
    }
    for key in ["part", "cour"] {
        for (i, w) in words.iter().enumerate() {
            if *w == key {
                if let Some(n) = words.get(i + 1).and_then(|n| num(n)) {
                    return Some(n);
                }
            }
            if let Some(n) = w.strip_prefix(key).and_then(num) {
                return Some(n);
            }
        }
    }
    for w in &words {
        if let Some(n) = w.strip_prefix('s').and_then(num) {
            return Some(n);
        }
    }
    let trimmed = title.trim();
    if !trimmed.contains(' ') {
        return None;
    }
    match trimmed.split(' ').next_back()? {
        "II" => Some(2),
        "III" => Some(3),
        "IV" => Some(4),
        "V" => Some(5),
        "VI" => Some(6),
        _ => None,
    }
}

/// A catalog entry as the matcher sees it.
#[derive(Debug, Clone, Default)]
pub struct CatalogTitle {
    /// Main title first, then alternatives (English, synonyms).
    pub titles: Vec<String>,
    pub start_year: Option<i64>,
    /// AniList format (`TV`, `MOVIE` …).
    pub format: Option<String>,
}

/// A source search result as the matcher sees it.
#[derive(Debug, Clone, Default)]
pub struct CandidateTitle {
    pub title: String,
    pub english_title: Option<String>,
    /// `"2023"` or `"2023-10-01"`.
    pub year: Option<String>,
    /// The source's type text (`TV`, `Movie`).
    pub kind: Option<String>,
}

/// Scores a source result against a catalog entry, 0–100 (iOS `CatalogMatchScoring.score`).
pub fn match_score(media: &CatalogTitle, item: &CandidateTitle) -> i32 {
    let ours: Vec<String> = media.titles.iter().filter(|t| !t.is_empty()).cloned().collect();
    let theirs: Vec<String> = std::iter::once(item.title.clone())
        .chain(item.english_title.clone())
        .filter(|t| !t.is_empty())
        .collect();
    let (Some(first), Some(remote)) = (ours.first(), theirs.first()) else {
        return 0;
    };
    let mut s = score_with_alternatives(first, &ours[1..], remote, &theirs[1..]);
    if let (Some(year), Some(their)) = (
        media.start_year,
        item.year
            .as_deref()
            .and_then(|y| y.get(..4).unwrap_or(y).parse::<i64>().ok()),
    ) {
        match (year - their).abs() {
            0 => s += 4,
            1 => {}
            _ => s -= 35,
        }
    }
    let our_season = ours.iter().find_map(|t| season_number(t));
    let their_season = theirs.iter().find_map(|t| season_number(t));
    match (our_season, their_season) {
        (Some(a), Some(b)) if a != b => s -= 40,
        (Some(a), None) if a > 1 => s -= 15,
        (None, Some(b)) if b > 1 => s -= 15,
        _ => {}
    }
    if let Some(kind) = item.kind.as_deref().filter(|k| !k.is_empty()) {
        let their_movie = kind.to_lowercase().contains("movie");
        if their_movie != (media.format.as_deref() == Some("MOVIE")) {
            s -= 10;
        }
    }
    s.clamp(0, 100)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matches_ios_title_similarity_cases() {
        assert_eq!(score("Kusuriya no Hitorigoto", "Kusuriya no Hitorigoto Maomao"), 93);
        assert_eq!(score("Kaguya-sama: Love Is War", "kaguya sama love is war"), 100);
        assert_eq!(score("Pokémon Adventures", "Pokemon Adventures"), 100);
        assert_eq!(score("Ｏｎｅ Ｐｉｅｃｅ", "One Piece"), 100);
        assert_eq!(score("Dr. Stone", "Dr.STONE"), 100);
        assert_eq!(score("Oshi no Ko", "[Oshi no Ko]"), 100);
        assert_eq!(score("Hunter x Hunter", "Hunter × Hunter"), 100);
        assert_eq!(score("Spy x Family", "SPY×FAMILY"), 100);
        assert_eq!(score("The Beginning After The End", "Beginning After the End"), 100);
        assert_eq!(score("A Silent Voice", "Silent Voice"), 100);
        assert_eq!(tokens("The Tower of the Gods"), ["tower", "of", "gods"]);
        assert_eq!(tokens("Tower of God Season 2 Vol 3"), ["tower", "of", "god", "2", "3"]);
        assert_eq!(tokens("Season of Love"), ["season", "of", "love"]);
        assert_eq!(score("Shoujo Shuumatsu Ryokou", "Shōjo Shūmatsu Ryokō"), 100);
        assert_eq!(score("Kimi wo Aishita", "Kimi o Aishita"), 100);
        assert_eq!(score("Na Honjaman Level Up", "Na Honjaman Level-Up"), 100);
        assert_eq!(score("Ga-ram", "Garam"), 100);
        assert!(score("Jeonjijeok Dokja Sijeom", "Jeonjijeok Dokja Sijum") >= STRONG_THRESHOLD);
        assert!(score("Re:Zero", "Re:ZERO -Starting Life in Another World-") < STRONG_THRESHOLD);
        assert!(score("Mushoku Tensei", "Mushoku Tensei: Jobless Reincarnation") < STRONG_THRESHOLD);
        assert!(score("Monster", "Monster Musume no Iru Nichijou") < 70);
        assert!(score("Re:Zero", "Re:Monster") < 50);
        assert!(score("Naruto", "Bleach") < 30);
        assert_eq!(score("", "Bleach"), 0);
        assert_eq!(score("Tower of God", "Tower of God Season 2"), ONE_NUMBER_CAP);
        assert_eq!(
            score("Tower of God Season 2", "Tower of God Season 3"),
            BOTH_NUMBERS_CAP
        );
        assert_eq!(score("Mushoku Tensei II", "Mushoku Tensei 2nd Season"), 100);
    }

    #[test]
    fn season_numbers_and_main_titles() {
        assert_eq!(season_number("Show Season 2"), Some(2));
        assert_eq!(season_number("Show 2nd Season"), Some(2));
        assert_eq!(season_number("Show Part 3"), Some(3));
        assert_eq!(season_number("Show S4"), Some(4));
        assert_eq!(season_number("Show III"), Some(3));
        assert_eq!(season_number("Show"), None);
        assert_eq!(searchable_main_title("Show: The Subtitle (2020)"), "Show");
        let media = CatalogTitle {
            titles: vec!["Show Season 2".into()],
            start_year: Some(2020),
            format: Some("TV".into()),
        };
        let same = CandidateTitle {
            title: "Show Season 2".into(),
            year: Some("2020".into()),
            kind: Some("TV".into()),
            ..Default::default()
        };
        assert_eq!(match_score(&media, &same), 100);
        let other = CandidateTitle {
            title: "Show Season 3".into(),
            year: Some("2022".into()),
            ..Default::default()
        };
        assert_eq!(match_score(&media, &other), 0);
    }
}
