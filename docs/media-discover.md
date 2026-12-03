# Discover, Schedule, matcher, search scopes and media onboarding (batch 3, Android)

How the Android app builds batch 3's discovery features, written so iOS can match the layout and the rules. The
code lives in `app/src/main/java/mihon/feature/media/discover/`.

## Browse › Discover

Anime mode only. Browse gets a segmented control **Discover · Sources** under the large title. The last segment is
remembered (`pref_discover_browse_segment`). The bar shows a calendar button (Schedule) while Discover is open, and
the Extensions button as before. Movies & TV keeps the Stremio placeholder without a segment.

Rows, top to bottom by default (`DiscoverRow`):

| Row | Content | Header action |
| --- | --- | --- |
| Featured | Hero carousel: up to 6 trending titles that have a banner | — |
| Continue watching | The library's continue-watching stills (same card as Library) | — |
| Trending now | AniList `TRENDING_DESC` | See all |
| This season | AniList season + year, `POPULARITY_DESC`; caption "Fall 2026" | See all |
| Airing today | Today's `airingSchedule`; poster caption "E9 · in 2h 14m", "E9 · LIVE" or the time | See all → Schedule |
| Because you watched X | One row per seed, up to 3 (see below) | — |
| Popular | `POPULARITY_DESC` | See all |
| Top rated | `SCORE_DESC` | See all |
| Genres | One line of genre capsules; a tap opens the genre's grid | — |
| Latest on <source> | One row per installed anime source: its home row whose id or title says latest / recent / new / update, else its first row; caption is that row's title | See all → the source's row |

Layout decisions:

- **Row header:** title in title-large semibold, sentence case (not the uppercase footnote of settings lists), an
  optional caption under it, and a blue "See all ›" on the right. The whole header is the tap target.
- **Posters:** the library's 2:3 poster cell, 118 dp wide, two title lines, one caption line with at most two facts
  (format and score, or format and year). Rows peek the fourth poster.
- **Hero:** 16:10 cards, 16 dp side insets with a peek of the neighbours, 18 dp corners, banner cropped, a dark
  gradient over the lower 75 %. Bottom-left: "Action · Adventure · 2026" (label, 80 % white), the title (title large
  bold, 2 lines), then a white capsule **Watch** (play glyph) and two round glass buttons **+** (Plan to watch) and
  **ⓘ** (AniList info page). Tapping the card opens the info page. Page dots under the carousel; it advances every
  7 s unless the user is dragging.
- **Loading:** each row shows its header and four pulsing grey poster shapes; the hero shows a grey 16:10 card.
- **Failure:** a row that fails collapses to one quiet line, "Couldn't load Trending now", with a Retry button. A
  failed hero disappears. Empty rows (no recommendations, a source with no home) are left out entirely.
- **Edit Discover:** a text button with the tune glyph at the very bottom of Discover, and in Settings. It opens a
  sheet listing every row (sources included) with a drag handle and a switch. Changes save immediately. "Reset" in the
  sheet's header restores the default. Stored as `pref_discover_order` (comma-separated ids) and
  `pref_discover_hidden` (set). Rows that appear later (a new source, a new row in an update) go next to their
  default neighbour; rows that disappear drop out (`DiscoverLayout.ordered`).

Row ids: `featured`, `continue`, `trending`, `season`, `airing_today`, `because`, `popular`, `top_rated`, `genres`,
`source:<sourceId>`. iOS should use the same ids so a future settings sync can share them.

### Because you watched

Seeds are library anime with an AniList id (stored external id, else an AniList track) that are finished (all
episodes seen) or scored 8+ on a tracker or personally, most recent first, up to 3 (`DiscoverSeeds.pick`). Each seed
gets AniList's `recommendations(sort: RATING_DESC)` minus titles already in the library.

### See all grids

A paged grid (adaptive 112 dp columns, 30 per page) with a row of filter capsules in the bar: **Sort** (Popular,
Trending, Top rated, Newest), **Year**, **Season**, **Format** and **Genre**. Each capsule opens a short menu with
"Any" first. Picking a season without a year uses the current year. A capsule is filled while its filter is set; the
sort capsule stays tinted. Long-press a poster for the info page.

## Tapping a catalog title (the matcher)

Any AniList title (hero Watch, row poster, grid, Schedule, search Top match) goes through `CatalogMatcher`:

1. A saved match in `media_mapping` (provider `anilist`, catalog id = AniList id) whose source is still installed
   wins straight away.
2. Otherwise every installed anime source is searched (in parallel) with up to 3 queries: romaji, English, then
   synonyms (deduplicated by `TitleMatcher.tokens`). A source stops searching at its first strong hit.
3. Results are scored by `CatalogMatchScoring.score`: `TitleMatcher.score` over all AniList titles vs. the item's
   title and English title; then **year** (+4 same year, 0 off by one, −35 further apart), **season numbers**
   ("Season 2", "2nd Season", "Part 2", "Cour 2", "S2", trailing roman numeral; −40 when both name different
   seasons, −15 when only one side names a season above 1) and **format** (−10 movie vs series).
4. The best two candidates per source scoring 60+ are opened with `getDetail`. When both AniList and the source have
   a MAL id, they must be equal (then 60+ is enough and the match counts as verified); a different MAL id rejects the
   candidate however good the title. Without both ids, 88+ is required.
5. Across sources, verified beats unverified, then the higher score. The winner is saved to `media_mapping`.

While this runs a small dialog says "Finding it on your sources…" with Cancel. With a match, the source's show page
opens. Without one, the **AniList info page** opens.

### AniList info page

Banner (or blurred cover) header fading into the background, the cover overlapping it, title, English title and one
facts line ("TV · Fall 2023 · 28 eps · ★ 91%"). Then:

- **Watch** (full width) when matched, with "Matched on ExampleAnime · Change" under it; or the note "None of your
  installed sources has this title yet." and **Find on sources**.
- **Add to Plan to watch** (tonal, full width).
- Next episode countdown, genre capsules, and the description (5 lines, tap to expand).

"Change" / "Find on sources" open a sheet with a search field (prefilled with the romaji title) and results grouped
by source, best score first. Picking one replaces the saved mapping and opens it.

**Add to Plan to watch** (hero "+", info page): already in the library → says so; matched → the entry is added to the
library in the Plan to watch category with its AniList and MAL ids; not matched but logged in to AniList → saved on
the AniList list as Planning; otherwise a message points to Find on sources. One toast reports the result.

## Schedule

Opened from Discover's calendar button and from "Airing today › See all".

- **Bar:** title, back, then a **week strip** (yesterday, today and five more days; weekday abbreviation over the
  day number, today's weekday in the accent colour, the selected day in a filled accent circle) and a segmented
  **All · My library** (remembered, `pref_schedule_library_only`).
- **Timeline:** one inset-grouped card per part of the day, **Morning** (before 12:00), **Afternoon** (12–18) and
  **Evening** (18:00 on), with the uppercase footnote header. Each row: the local time (68 dp column, dimmed once
  aired), a 40 dp poster, the title (2 lines), then "Episode 9" followed by one status: "in 2h 14m" (accent) while
  upcoming, a red filled **LIVE** capsule for 30 minutes after it airs, nothing once aired. A green **Tracked**
  capsule when the title is bound to AniList (or MAL on a library entry), else a tinted **In library** capsule when it
  is in the library. A bell button on upcoming rows (outline; filled accent when a reminder is set).
- Today scrolls to just above the first live or upcoming episode. Countdowns tick every 30 s.
- **Remind me:** a WorkManager one-off job at `airingAt` posts "Episode 9 is out" with the title (hidden when the
  user hides notification content) on the new-chapters channel. Tapping the bell again cancels it. If notifications
  are off, a toast says so.
- Empty day: "Nothing airs this day" / "None of your titles air this day".

## AniList client

`AniListCatalogClient` (public GraphQL, no account):

- One request at a time, 350 ms apart.
- Answers cached on disk (`cacheDir/anilist-catalog`, keyed by the request body's hash) for **6 hours**; the airing
  schedule for 30 minutes.
- **429:** `Retry-After` (seconds, default 60) blocks all requests until then. A wait of 3 s or less is sat out once;
  otherwise the request fails with `AniListRateLimited`. While blocked, a stale cached answer is served if there is
  one; network errors also fall back to a stale answer.
- 404 (AniList's "no match") reads as an empty result.
- `isAdult: false` is sent unless **Show adult titles** is on (Settings, off by default); Schedule, Because you
  watched and the search Top match filter adult titles the same way.

## Search tab scopes

While media is on, the Search tab shows capsules **All · Manga · Anime · Movies & TV** under the search field. It
opens on the current mode's scope (`SearchScopes.default`); the query carries over between scopes.

- **Manga:** the existing global search, with the capsules added under its field.
- **Anime:** a **Top match** card from AniList first (cover, title, English title, "TV · 2023 · 28 eps · ★ 91%", up
  to three genre capsules; tapping it goes through the matcher), then one carousel per anime source. When AniList has
  nothing, the old best source result is shown as the top match instead.
- **All:** the Anime results with source headers suffixed "· Anime", followed by the manga sources' carousels. Both
  search as you type once typing pauses (600 ms).
- **Movies & TV:** the Stremio placeholder until batch 4.

## Media onboarding

The first time the user is in Anime or Movies & TV (after What's new, if one is pending), a sheet with four pages in
the What's new showcase style (gradient stage, title, body, dots, Skip / Next):

1. **Switch modes anytime:** the mode chip cycling through the modes.
2. **Add your sources:** anime sources from Extensions & Add-ons (Movies & TV: Stremio add-ons), with **Get sources**.
3. **Bring your lists:** AniList / MyAnimeList import via **Track your library**.
4. **You're ready:** Discover and Schedule. Button: **Start watching**.

Page buttons close the sheet and navigate. It is shown once (`media_onboarded`).

**Coach mark:** a one-time dark tip under the mode chip, "Switch modes here · Tap to move between Manga, Anime and
Movies & TV.", shown once nothing else is on screen (What's new seen; onboarding done when in a media mode). Tapping
it, outside it, or the chip dismisses it for good.

## Settings

Settings › Anime, Movies & TV gains a **Discover** group: **Edit Discover** (the same sheet) and **Show adult
titles** (off by default).
