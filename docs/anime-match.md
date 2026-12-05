# Anime "Where to watch" matching through AniList

Shared spec for desktop, iOS and Android (owner, 2026-12-04: "Make results come from AniList UNLESS AniList fails —
we need a failsafe"). Picking a source for an anime title no longer shows that source's search results to choose
from: AniList identifies the title and the source's matching entry is picked automatically. Code: desktop
`crates/yorin-media-core/src/anime_match.rs`, iOS `MediaCore/AnimeMatch.swift`, Android
`mihon.feature.media.discover.AnimeMatch`. Fixtures and answer key: `contracts/fixtures/anime-match/`
(`cases.json`, `answers.json`).

## 1. Identify the title (AniList)

The identity is the AniList entry: id, MAL id, romaji, English, native, synonyms, start year, format, episode count.

1. The entry's AniList id (external ids, the source's own `anilistId`, or an AniList-backed title) → AniList `Media(id)`.
2. Without one: AniList search for the title; the best result is used when its title score reaches **88**
   (`MATCH_ACCEPT`, the "Match with AniList" sheet's "Best match" rule).
3. AniList **unavailable** = the request failed or timed out (10 s). AniList **doesn't know the title** = no id and no
   search result scoring 88. Both fall back to section 4.

The identity is cached in memory for the session per AniList id; the match per source is remembered as today
(`media_mapping`, `manual` when the user chose it).

## 2. Score a source's results

`score(identity, result)`, 0–100, is the catalog matcher's score (`TitleSimilarity` + `CatalogMatchScoring`, already
identical on the three platforms) over the identity's titles, **romaji, English, native, then synonyms** (trimmed,
empty and case-insensitive repeats dropped; the first is the main title), plus one rule:

- **Episodes**: when both sides know their count (> 0) and the result has more than **1** episode beyond AniList's,
  it is another show: **-15**. The result's count is only a search result's own `episodes` field, never its
  sub/dub counts (some sources number those from the series' start, so later seasons would lose points).

Then clamped to 0–100.

## 3. Pick the result

1. **Queries**: romaji, English, then synonyms, at most 3, skipping one whose words (`TitleSimilarity.tokens`) repeat
   an earlier one. A source is searched with them in order, stopping once a result scores 88.
2. **Rank**: every result (first 8 per query), a repeated URL counted once (first wins), by score, best first; ties
   keep the source's order.
3. **Verify**: the first **2** ranked results scoring at least **60** (`MATCH_VERIFY_FLOOR`) are checked in order.
   When AniList has a MAL id, the source's detail page is asked for its MAL id (`getDetail().malId`; only then).
   - both MAL ids known: accepted when they are equal (and the match is **verified**); different ids reject even a
     perfect title;
   - otherwise: accepted when the score is at least 88.
4. The first accepted result is the match; none → the source has no confident match.

`answers.json` gives, per case: the ranked URLs with scores, the URLs whose MAL id was asked (`malAsked`) and the pick
(`url`, `score`, `verified`, or `null`).

## 4. What the user sees

- **Matched**: "Matched: <source's title> · <source>" with the confidence ("Verified by MAL id" or "<score>% title
  match") and a small **Not right? Choose another**, which opens that source's search results (the old list, best
  score first, searched with the main title and editable). A result chosen there is remembered as a manual match and
  wins next time.
- **No confident match** on a source (AniList knows the title): "Couldn't find <title> on <source>" with **Choose
  manually** (same search list).
- **AniList unavailable / doesn't know the title**: today's source search, labelled **"AniList unavailable — showing
  <source> search"** (or "AniList doesn't know this title — showing <source> search"), so the user picks.
- A stored match (from an earlier pick or the user) is used without asking AniList again.

## Tests (each platform)

The fixture cases through the platform's `rank` / `pick` / `queries` equal `answers.json` exactly (scores included),
plus the fallback decision: identity found → auto pick; AniList error → labelled source search; AniList without a
confident result → labelled "doesn't know".
