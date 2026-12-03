# Anime seasons

Anime pages get a season row like TV shows have. On AniList (and on sources like ExampleAnime or OtherAnime) every season
is its own entry: "Jujutsu Kaisen" and "Jujutsu Kaisen 2nd Season" are two titles, linked only under Relations.
This spec builds the franchise's seasons from AniList and lets the page switch between them in place. iOS is the
reference, Android matches it, desktop follows from this file.

Golden fixtures: `contracts/fixtures/anilist-seasons/` (real AniList responses saved by hand, plus `cases.json`
with the expected seasons). Every platform's tests read the same files; Android's copy is
`docs/media-fixtures/anilist-seasons/`.

## 1. The franchise walk

Input: the AniList id of the open title. It comes from the source (`anilistId`), else the stored external id
(`anilist`, written by tracking or matching), else the AniList id the show page's info lookup found by MAL id or
title. Without one there is no season row.

### Request

One GraphQL request per round, all ids of the round batched with `id_in`:

```graphql
query ($ids: [Int]) {
  Page(perPage: 50) {
    media(id_in: $ids, type: ANIME) {
      ...F
      relations { edges { relationType(version: 2) node { ...F
        relations { edges { relationType(version: 2) node { ...F } } }
      } } }
    }
  }
}
fragment F on Media { id idMal type format status episodes seasonYear startDate { year month day }
  title { romaji english } synonyms coverImage { large } }
```

- AniList answers nested relations two levels deep; a third level comes back as an empty `edges` list, so it is not
  asked for. A node counts as **expanded** only when its `relations` object is present; a node without it is a
  leaf whose edges are unknown.
- The same entry appears many times in one response. Keep the first expanded copy; a leaf copy never replaces an
  expanded one.

### Rounds

1. Round 1 asks for the open entry. That knows everything two hops away.
2. Walk the known graph from the open entry over `PREQUEL` and `SEQUEL` edges only, in both directions, only to
   `type == ANIME` nodes, at most **12 hops**. Every reached node that is not expanded goes into the next round.
3. Repeat until nothing is left to expand, at most **6 rounds**. A long franchise (Attack on Titan, Demon Slayer)
   takes 3–4 requests; most take 1–2.
4. Any failure (network, HTTP 429, GraphQL `errors`) stops the walk: use what is known if it has at least the open
   entry, and don't cache a partial result for longer than a day.

The walk goes through every format (TV → movie → TV is how Demon Slayer's Mugen Train links), but only the formats
below end up in the row.

### Cache and rate limits

- Cache the finished season list per franchise for **7 days** (disk), keyed by every member's AniList id, so opening
  any season of a franchise hits the same entry. Keep at most 300 franchises.
- AniList allows 90 requests a minute (30 while it is degraded). The page asks at most once per franchise a week;
  the library's grouping fill (section 5) asks one franchise every 2 seconds, at most 30 per run.
- Requests carry the app's usual tracker HTTP session; nothing personal is sent.

## 2. Ordering and labels

Take the reached nodes (the open one included). Drop `NOT_YET_RELEASED` entries and `MUSIC`. Sort by start date
(year, month, day; a missing part sorts after any known one), then by the walk's signed position (`SEQUEL` +1,
`PREQUEL` −1 from the open entry), then by id.

**Main seasons** are `TV`, `TV_SHORT` and `ONA`, except an `ONA` with 1–3 known episodes (a PV or promo), which is
an extra. They are numbered in order:

- **Season number**: the title's own number when it states one higher than the last (`Season 3`, `2nd Season`,
  `Third Season`, from the English then the romaji title); otherwise the last number + 1.
- **Parts**: a title with `Part 2`, `2nd Cour`, `Cour 2` or the romaji `Kouhen` / `Chuuhen` continues the previous
  main season when its own season number is absent or equal to it: same number, part 2 (or 3…). `Part 1` and
  `Zenpen` don't change anything.
- Label: `S1`, `S2`, `S3 P2`. Header text: `Season 2 of 3`, a part adds ` · Part 2` (`Season 3 of 4 · Part 2`). The
  "of" count is the highest season number.

**Extras** are `MOVIE`, `SPECIAL`, `OVA` (and the short `ONA` above), in the same order. Label by kind: `Movie`,
`Special`, `OVA`, `ONA`; when a kind has more than one, they are numbered in order: `Movie 1`, `Movie 2`.

Examples (from the fixtures):

| Franchise | Main | Extras |
| --- | --- | --- |
| Jujutsu Kaisen | S1, S2, S3 (`Season 3: The Culling Game Part 1`; part 2 not aired, dropped) | Movie 1 (0), Movie 2, Movie 3 |
| Attack on Titan | S1, S2, S3, S3 P2, S4 (`The Final Season`), S4 P2 | OVA, Special 1, Special 2 |
| Mob Psycho 100 (opened on II) | S1, S2, S3 | none |
| Demon Slayer | S1, S2 (Mugen Train TV), S3, S4, S5 | Movie 1 (Mugen Train), Movie 2 (Infinity Castle) |

The row shows only when there are **at least two main seasons**, or one main season plus extras when the open
title is one of those extras.

## 3. The page

Anime only, non-Stremio pages, on the Episodes tab above the episode list (where TV shows have their season chips;
an anime page never has both, since sources give anime season 0).

- **Chip row**, the TV season chips' look: `S1  S2  S3`, the open season filled in the accent colour. Extras follow
  after a hairline gap only when expanded: a last chip `Movies & more` (with the extras count) toggles them; the
  choice is remembered app-wide (default collapsed). When the open title is itself an extra, the extras show.
- **Header**: the anime facts gain a first line `Season 2 of 3` (icon: stacked squares). Extras show no line.
- **Selecting a season** loads it in place: the page swaps its content for that entry on the same source, the
  navigation stack does not grow (Back still leaves the page), and the Episodes tab stays selected.
  1. Look up the remembered mapping `(sourceID, anilistID) → source url` (the page remembers one for every anime
     page it opens with a known AniList id).
  2. Else search the open title's source with the season's romaji title, then English, then the first two
     synonyms, stopping at the first strong match (12 s timeout each), and remember it.
  3. Matching is strict (the library matcher's `TitleSimilarity`, strong ≥ 90, alternative titles at 95 %): the
     candidate's best score over the season's titles must be strong; a known source year more than one year off
     the season's year rejects it; and a candidate that scores higher against **another** season of the same
     franchise is rejected (so "Kimetsu no Yaiba" never stands in for "Yuukaku-hen"). Ties prefer the higher
     score, then the earlier search result.
  4. No match: an inline card under the row: `Not on <source>` with a `Search other sources` button (the
     Relations tab's finder over every installed anime source, then AniList's page when nothing matches). Misses
     are remembered for a day so the row doesn't search again on every tap.
- **Progress and tracking** stay per season entry: each season is its own library row, its own watched episodes
  and its own tracker entries (AniList and MAL count seasons separately). The switched-to page writes the AniList
  (and MAL) id it was opened for as the entry's external ids when it has none, so tracking links the right season.

### Episode numbers

Keep the source's numbers in storage, for tracking and for the player's progress. Only the page shows them
renumbered, when a source counts continuously across seasons (`Jujutsu Kaisen 2nd Season` listed as 25–47):

- Consider whole episode numbers ≥ 1. Let `min`/`max` be the lowest/highest, `count` the season's AniList episode
  count, `prior` the summed AniList episode counts of the main seasons before it (all known, else unknown).
- `min ≤ 1` → no change.
- `prior` known and `min == prior + 1` → subtract `prior`.
- else `count` known, `max > count` and `max − min < count` → subtract `min − 1` (a part numbered on from its
  first half, `S3 P2` listed as 13–22).
- otherwise no change.

Rows, the episode search and ani.zip's per-episode extras use the renumbered value; it reads `Episode 1`, and the
Play capsule reads `Play S2·E1` style labels through the same number.

## 4. Strings

`Season %d of %d`, `Part %d`, `Movies & more`, `Not on %s`, `Search other sources`, `Searching %s…`,
`Group anime seasons` and its footer `One card per franchise in the anime library, continuing the season you
watched last.`

## 5. Library: Group anime seasons

A Library setting (anime), **off by default**. Off changes nothing.

On: in each library tab, anime entries of the same franchise collapse into one card:

- The franchise key is the smallest AniList id among the franchise's main seasons (from the cache above). Entries
  without an AniList id, or whose franchise isn't cached yet, stay single cards.
- The card is the member watched most recently (else the latest season added); its badge reads
  `Continue S2 · E5` (the next unwatched episode of that season, or `S2` when unknown). Opening it opens that
  season's page, where the row switches seasons.
- Unread/new counts are summed over the members; the tab a franchise lands in is the one of its card's member.
- Turning it on fills the cache for library anime with AniList ids that aren't cached, one request every 2 s, at
  most 30 per run, in the background.

## 6. Platform notes

- **iOS**: pure logic in `MediaCore/AnimeSeasons.swift` (graph, walk, labels, renumbering; tested on the fixtures);
  the client, cache, source finder and UI in `App/MediaShow/AnimeSeasons*.swift`; matcher tests in `AppTests`.
- **Android**: `mihon.feature.media.seasons` (same split: pure Kotlin logic + tests on the fixtures, client/cache,
  Compose row).
- **Desktop**: port section 1–3 into the Rust/TS media layer the same way; the fixtures and `cases.json` are the
  contract.
