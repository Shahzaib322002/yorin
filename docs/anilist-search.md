# AniList search, AniList-backed anime and "Watching from"

Shared spec for Android, iOS and desktop. Builds on `docs/stremio-anime.md` (add-ons take Kitsu ids mapped from the
AniList/MAL id; source results don't carry one).

## Search

Anime search shows a **Catalog** row first: AniList `Page(media(search:, type: ANIME))` results (poster, title in
the English titles setting, "TV · 2023 · 28 eps"). The per-source rows follow, unchanged. Opening a Catalog result
opens its AniList-backed page.

## AniList-backed title

- Source id `md5("anilist/anime/1")` (= `3808240170661014678`), url `anime/<id>` (its path on anilist.co), episode
  urls `anime/<id>/<n>`.
- Details from AniList (title, description, genres, cover, banner, AniList and MAL ids), stored like a source's
  detail; tracking binds by the AniList id. The season row works as on source pages; another season opens that
  season's AniList page.
- Episodes: up to `nextAiringEpisode - 1` when airing, else AniList's `episodes`, else ani.zip's count; a released
  movie has 1. Titles and stills from ani.zip (`episodes[n].title.en`, else `x-jat`; `image`). The library update
  refreshes them like a source's.
- Streams: the Stremio add-ons on for anime (`kitsu:<id>:<n>`, existing code) plus every installed anime source that
  **strictly** matches the title (AniList's titles searched, the catalog matcher's accept score, MAL id checked when
  the platform's matcher does). The source's episode is the one with the same number, else the n-th when the source
  counts on from the previous season. Source streams are labelled "Source · server".

## Match with AniList

A source's anime without a known AniList id (not from the source, the season row or a stored link) gets **Match
with AniList** (menu / tile): AniList's results for the title, the best title score first, marked "Best match" when
it reaches the matcher's accept score. Picking one stores the AniList and MAL ids; the page reloads its info.

## Watching from

Anime pages (not Stremio items) show **Watching from: <source> ⌄** near Play; the player's Sources panel has
**Switch source for this show**. Choices: "Stremio add-ons" (when one is on for anime), then the installed anime
sources. An AniList-backed title with no choice shows "All sources".

- Picking a source re-maps the stored entry to that source: the strict match with AniList's titles (the entry's
  AniList entry, else its title). Picking the add-ons needs the AniList id and a Kitsu id; the entry moves to its
  AniList-backed url with "add-ons only" set (Android `pref_media_addons_only_<key hash>`, iOS
  `media.addonsOnly.<url>`, desktop flag `anilist.addonsOnly:<media id>`).
- The move keeps the entry's id (tracks, history, categories, library state) and its episode rows: each new episode
  takes over the stored row with its number (its progress, a new url); when the numbers hardly overlap (fewer than
  half), they pair in watching order. Rows the new source doesn't have are removed. A browsed row already stored at
  the target gives its progress by number and is deleted.
- Remembered by the move itself: next Play, next episode and restarts use the new source.
- When the chosen source doesn't have the title: "<source> doesn't have this title. Still watching from <current>."
  and nothing changes.
- In the player the same episode number goes on from the same position.
