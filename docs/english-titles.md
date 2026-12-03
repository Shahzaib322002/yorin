# English titles (all three apps)

One switch, **Settings › Library › English titles**, off by default, footer: "Anime and manga show their English
name when AniList or MyAnimeList has one." When it is on, every place that shows a library series' title shows its
English title instead (when one is known), the series page keeps the original title visible as a second line, and
search finds a series by either name. Movies & TV are untouched: Cinemeta, TMDB and Trakt titles are already
English.

The same rules run on iOS (`apps/ios`), desktop (`apps/desktop`) and Android (the Mihon fork, `friends` branch), so
a library shows the same names everywhere. This file is the contract; the test vectors at the end are what each
platform's unit tests check.

## The setting

| Platform | Key | Where |
| --- | --- | --- |
| iOS | `titles.english` (`UserDefaults`) | Settings › Library |
| Desktop | `englishTitles` (settings store, existing) | Settings › Library › Titles |
| Android | `pref_english_titles` (`LibraryPreferences.englishTitles`) | Settings › Library |

It replaces the older "English titles in More like this" switch (iOS `details.moreLikeThisEnglishTitles`, Android
`pref_details_more_like_this_english`): those AniList covers now follow the one switch. On first launch after the
update, if the old switch was on, the new one is turned on; the old key is then removed. Desktop already had one
switch for its AniList cards (Discover, Home, schedule); it now also covers the library.

When the switch is off nothing is fetched. Turning it on starts a refresh pass (below).

## Where the English title comes from

For each **library** series of kind manga or anime, first match wins:

1. **AniList link.** The series is tracked on AniList (manga: `manga_sync.sync_id = 2`; anime: `media_track.tracker_id
   = 2` or `media_external_id.provider = 'anilist'`). Fetch `Media(id) { id type title { english romaji native }
   synonyms }`. The English title is `title.english`.
2. **MyAnimeList link.** Tracked on MAL (manga: `sync_id = 1`; anime: `tracker_id = 1` or provider `'mal'`). Fetch
   `GET https://api.myanimelist.net/v2/{manga|anime}/{id}?fields=alternative_titles` with the app's
   `X-MAL-CLIENT-ID` (no user login needed). The English title is `alternative_titles.en`.
3. **AniList search, strict.** Neither link: search AniList by the library title, same type (`MANGA` without
   `NOVEL`, or `ANIME`), first 10 results, and apply the [matching rule](#matching-rule). A match gives its
   `title.english`; no match gives nothing. Never guess.
4. **Movies & TV:** not applicable, nothing is looked up.

A link that answers "not found" (deleted entry) falls through to the next step. An empty or blank English title is
"none". An English title equal to the library title after [normalising](#normalising) is stored but never shown
(nothing to switch to).

A series whose title the user edited (iOS `manga_custom_info.title`, Android/desktop custom title) keeps the user's
title: it is never looked up or replaced.

## Matching rule

Candidates are the search results of the right type. A candidate **matches** when the normalised library title equals
the normalised form of any of its names: `title.romaji`, `title.native`, `title.english`, or any of `synonyms`.

- Exactly one candidate matches: take its English title (which may be none).
- Several candidates match: take the English title only if every matching candidate has the same normalised
  English title; otherwise none (ambiguous, e.g. a manga and its remake).
- No candidate matches: none. Fuzzy scores, "close enough" and the first result are never used.

### Normalising

Applied to both sides before comparing, and to library titles for the cache key:

1. Unicode NFKC, then lowercase (locale-independent).
2. Every character that is not a letter or digit (Unicode `L*`/`N*`) becomes a space.
3. Runs of spaces collapse to one; trim.

So `"Kaguya-sama: Love Is War"` → `"kaguya sama love is war"`, `"ＯＮＥ ＰＩＥＣＥ"` → `"one piece"`, `"Re:Zero"` →
`"re zero"`. Accents are kept (`"Pokémon"` stays `"pokémon"`), native scripts are kept as-is.

## Storage

A rebuildable cache, **not** in `.tachibk` backups or folder sync, so backups stay compatible across the apps:

```sql
CREATE TABLE title_alias(
    title_key TEXT NOT NULL,        -- normalised library title
    kind TEXT NOT NULL,             -- 'manga' or 'anime'
    english TEXT,                   -- NULL: looked up, none found
    source TEXT NOT NULL,           -- 'anilist', 'mal', 'search' or 'none'
    remote_id INTEGER,              -- AniList or MAL id it came from (NULL for 'none')
    fetched_at INTEGER NOT NULL,    -- milliseconds since 1970
    PRIMARY KEY(title_key, kind)
);
```

- iOS: GRDB migration `v8-title-alias` (after `v102-media-sync`). Desktop's `yorin-db` gets the same migration from
  `tools/export-schema` (`012_v8-title-alias.sql`) and its schema snapshot is regenerated.
- Android: the same table in its own database (SQLDelight, `title_alias.sq` in `data`), Mihon's backup format
  untouched.

Keyed by title (not row id) so the same series on two sources, or in two apps' databases, shares one row.

## Refresh policy

A row is **due** when any of these hold:

- there is no row (newly added series: looked up on demand, soon after it joins the library);
- `fetched_at` is 7 days old or more (`english` rows and "none" rows alike);
- the wanted source changed: the series is now linked to AniList (or MAL) but the row came from a different source or
  a different `remote_id` (tracking a series fixes a "none" right away).

Rows that are not due are never fetched. A network failure or a 429 writes nothing (the row stays due) and ends the
pass; the next pass is at the next trigger.

Triggers, only while the switch is on: switching it on, app launch (after the library loads, at low priority), and a
series joining the library or getting a new AniList/MAL link.

Rate limits:

- AniList: batch with GraphQL aliases, up to **25** `Media(id:)` lookups or **10** searches per request
  (`a0: Media(id: 1, type: MANGA) {…}`, `s0: Page(perPage: 10) { media(search: "…", type: MANGA, format_not_in:
  [NOVEL]) {…} }`), and at least **2.5 s** between requests (AniList allows 30–90 a minute). On 429, stop the pass.
- MAL: one request at a time, at least **1 s** apart.
- A pass handles at most 500 series; the rest wait for the next trigger.

## Display

One helper per platform, used by every title label:

```
displayTitle(title, kind, englishOn, alias) =
    englishOn && kind in {manga, anime} && alias.english is not blank
        && normalise(alias.english) != normalise(title)  ? alias.english : title
```

| iOS | Desktop | Android |
| --- | --- | --- |
| `TitleAliases.shared.display(_:kind:)` (`App/Library/TitleAliases.swift`) | `displayTitle()` / `libraryTitle()` (`src/lib/tracking/titles.ts`) | `TitleAliases.display()` (`mihon.feature.titles`) |

Uses: library grid and list, the series page, history / recents, updates, Continue rows, downloads, update
notifications, the reader and player headers, and AniList covers ("More like this", Discover).

- **Series page:** the big title is the display title; the other name is a second line under it (the original
  when English is shown; the English one, when cached, while the switch is off).
- **Sorting** by title sorts by the display title.
- **Search** in the library (and the history/updates filters) matches the library title or the cached English title,
  whether or not the switch is on.
- Share sheets, tracker search queries, source search and migration keep the library (source) title: those talk to
  sources and trackers, which know that name.

## Test vectors

Normalising:

| Input | Normalised |
| --- | --- |
| `Kaguya-sama: Love Is War` | `kaguya sama love is war` |
| `  ＯＮＥ　ＰＩＥＣＥ ` | `one piece` |
| `Re:Zero kara Hajimeru Isekai Seikatsu` | `re zero kara hajimeru isekai seikatsu` |
| `Pokémon` | `pokémon` |
| `進撃の巨人` | `進撃の巨人` |

Matching (library title `Shingeki no Kyojin`, kind anime):

| Candidates | Result |
| --- | --- |
| #16498 ANIME romaji `Shingeki no Kyojin`, english `Attack on Titan` | `Attack on Titan` |
| #16498 as above and #20958 ANIME romaji `Shingeki no Kyojin Season 2`, english `Attack on Titan Season 2` | `Attack on Titan` |
| #1 ANIME romaji `Shingeki no Kyojin`, english `Attack on Titan`; #2 ANIME synonym `shingeki no kyojin`, english `AoT: Remake` | none (ambiguous) |
| #3 ANIME romaji `Shingeki no Kyojin: Lost Girls`, english `Attack on Titan: Lost Girls` | none (no exact match) |
| #4 MANGA romaji `Shingeki no Kyojin`, english `Attack on Titan` | none (wrong type) |
| #5 ANIME native `進撃の巨人`, english `Attack on Titan` (library title `進撃の巨人`) | `Attack on Titan` |

Display (`englishOn`, title, alias english → shown):

| On | Kind | Title | English | Shown |
| --- | --- | --- | --- | --- |
| yes | manga | `Kaguya-sama wa Kokurasetai` | `Kaguya-sama: Love Is War` | `Kaguya-sama: Love Is War` |
| no | manga | `Kaguya-sama wa Kokurasetai` | `Kaguya-sama: Love Is War` | `Kaguya-sama wa Kokurasetai` |
| yes | anime | `One Piece` | `ONE PIECE` | `One Piece` (same after normalising) |
| yes | anime | `Frieren` | none | `Frieren` |
| yes | movie / tv | `Dune` | `Dune: Part One` | `Dune` (not applicable) |

Refresh (now = day 10):

| Row | Wanted source | Due |
| --- | --- | --- |
| none | search | yes |
| `anilist` #5, fetched day 5 | AniList #5 | no |
| `anilist` #5, fetched day 3 | AniList #5 | yes (7 days old) |
| `none`, fetched day 9 | AniList #7 (just tracked) | yes (source changed) |
| `anilist` #5, fetched day 9 | AniList #6 (re-linked) | yes (different id) |
| `search` #5, fetched day 9 | search | no |
| `none`, fetched day 9 | search | no |
