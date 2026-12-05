//! Matching an anime source's search results to the title AniList identifies (`docs/anime-match.md`, shared with
//! iOS `AnimeMatch` and Android `AnimeMatch`, checked against `contracts/fixtures/anime-match`).
//!
//! The score is [`titles::match_score`] over AniList's titles (romaji, English, native, synonyms) plus the episode
//! rule: a result with more than one episode beyond AniList's count is another show (-15). The pick walks the two
//! best results scoring at least [`titles::MATCH_VERIFY_FLOOR`]: with MAL ids on both sides they must agree (and
//! then it is verified), without them the score must reach [`titles::MATCH_ACCEPT`].

use crate::titles::{self, CandidateTitle, CatalogTitle};

/// Episodes beyond AniList's count that still count as the same show (a source listing a recap or a special).
pub const EPISODE_SLACK: i64 = 1;
pub const EPISODE_PENALTY: i32 = 15;
/// Results whose MAL id is checked, best first.
pub const VERIFY_COUNT: usize = 2;

/// The title as AniList knows it.
#[derive(Debug, Clone, Default)]
pub struct AnimeIdentity {
    pub anilist_id: i64,
    pub mal_id: Option<i64>,
    pub romaji: Option<String>,
    pub english: Option<String>,
    pub native: Option<String>,
    pub synonyms: Vec<String>,
    pub year: Option<i64>,
    /// AniList format (`TV`, `MOVIE`, `OVA` …).
    pub format: Option<String>,
    pub episodes: Option<i64>,
}

impl AnimeIdentity {
    /// Romaji, English, native, then synonyms; trimmed, empty ones and case-insensitive repeats dropped.
    pub fn titles(&self) -> Vec<String> {
        let mut seen = std::collections::HashSet::new();
        [&self.romaji, &self.english, &self.native]
            .into_iter()
            .flatten()
            .chain(self.synonyms.iter())
            .map(|t| t.trim().to_string())
            .filter(|t| !t.is_empty() && seen.insert(t.to_lowercase()))
            .collect()
    }

    /// What to search a source for: romaji, English, then synonyms, at most `max`, skipping ones with the same words.
    pub fn queries(&self, max: usize) -> Vec<String> {
        let mut seen = std::collections::HashSet::new();
        [&self.romaji, &self.english]
            .into_iter()
            .flatten()
            .chain(self.synonyms.iter())
            .filter(|t| {
                let words = titles::tokens(t);
                !words.is_empty() && seen.insert(words)
            })
            .take(max)
            .cloned()
            .collect()
    }
}

/// One search result of a source.
#[derive(Debug, Clone, Default)]
pub struct AnimeCandidate {
    pub url: String,
    pub title: String,
    pub english_title: Option<String>,
    pub year: Option<String>,
    pub kind: Option<String>,
    pub episodes: Option<i64>,
}

/// The result the pick settled on.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AnimeMatch {
    pub url: String,
    pub score: i32,
    /// The source's MAL id agreed with AniList's.
    pub verified: bool,
}

/// 0–100: how well `candidate` is the title AniList identified.
pub fn score(identity: &AnimeIdentity, candidate: &AnimeCandidate) -> i32 {
    let catalog = CatalogTitle {
        titles: identity.titles(),
        start_year: identity.year,
        format: identity.format.clone(),
    };
    let mut s = titles::match_score(
        &catalog,
        &CandidateTitle {
            title: candidate.title.clone(),
            english_title: candidate.english_title.clone(),
            year: candidate.year.clone(),
            kind: candidate.kind.clone(),
        },
    );
    if let (Some(ours), Some(theirs)) = (
        identity.episodes.filter(|n| *n > 0),
        candidate.episodes.filter(|n| *n > 0),
    ) {
        if theirs > ours + EPISODE_SLACK {
            s -= EPISODE_PENALTY;
        }
    }
    s.clamp(0, 100)
}

/// The results with their scores, best first (ties keep the source's order); a repeated URL counts once.
pub fn rank<'a>(identity: &AnimeIdentity, candidates: &'a [AnimeCandidate]) -> Vec<(&'a AnimeCandidate, i32)> {
    let mut seen = std::collections::HashSet::new();
    let mut ranked: Vec<_> = candidates
        .iter()
        .filter(|c| seen.insert(c.url.as_str()))
        .map(|c| (c, score(identity, c)))
        .collect();
    ranked.sort_by_key(|(_, s)| std::cmp::Reverse(*s));
    ranked
}

/// The results worth a MAL-id check (the detail call), best first.
pub fn to_verify<'a>(ranked: &[(&'a AnimeCandidate, i32)]) -> Vec<(&'a AnimeCandidate, i32)> {
    ranked
        .iter()
        .filter(|(_, s)| *s >= titles::MATCH_VERIFY_FLOOR)
        .take(VERIFY_COUNT)
        .copied()
        .collect()
}

/// Matching MAL ids accept anything worth verifying, different ones reject even a perfect title, and without ids
/// on both sides only a strong title match counts.
pub fn accepts(identity: &AnimeIdentity, score: i32, source_mal_id: Option<i64>) -> bool {
    match (identity.mal_id, source_mal_id) {
        (Some(ours), Some(theirs)) => ours == theirs && score >= titles::MATCH_VERIFY_FLOOR,
        _ => score >= titles::MATCH_ACCEPT,
    }
}

/// The match among `candidates`; `mal_id` answers the source's MAL id for a result (asked only for
/// [`to_verify`]'s results and only when AniList has a MAL id).
pub fn pick(
    identity: &AnimeIdentity,
    candidates: &[AnimeCandidate],
    mut mal_id: impl FnMut(&AnimeCandidate) -> Option<i64>,
) -> Option<AnimeMatch> {
    let ranked = rank(identity, candidates);
    for (candidate, s) in to_verify(&ranked) {
        let theirs = if identity.mal_id.is_some() {
            mal_id(candidate)
        } else {
            None
        };
        if accepts(identity, s, theirs) {
            return Some(AnimeMatch {
                url: candidate.url.clone(),
                score: s,
                verified: theirs.is_some() && theirs == identity.mal_id,
            });
        }
    }
    None
}
