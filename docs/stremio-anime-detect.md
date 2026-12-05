# Anime that Stremio catalogs list as TV shows or movies

Shared spec for desktop, iOS and Android (owner, 2026-12-04: "I find Overgeared in TV Shows from Stremio (Cinemeta).
Make those say Anime, and when added to library go into Anime; and when I open it there, where it says TV SHOW, also
show it for anime extensions."). Code: desktop `crates/yorin-media-core/src/anime_detect.rs` (+ the app's lookup in
`src-tauri/src/media/anime_detect.rs`), iOS `MediaCore/AnimeDetect.swift`, Android
`mihon.feature.media.stremio.AnimeDetect`. Fixtures: `contracts/fixtures/anime-detect/cases.json`.

## 1. Detection

Input, from the Stremio meta (Cinemeta's `meta` or a catalog's `MetaPreview`): the IMDb id (`tt…`), the type
(`series` / `movie`), the name, the start year (first four digits of `year` / `releaseInfo`: `"2026–"` → 2026), the
genres (`genres`, else `genre`) and the country (`country`, a free text like `"Japan, United States"`).

1. **Gate, no network.** Not a `tt` id → not anime. Genres known and none of them is `Animation` or `Anime`
   (case-insensitive) → not anime (live action never costs a request).
2. **ani.zip by IMDb id**: `https://api.ani.zip/mappings?imdb_id=<tt…>` (verified live 2026-12-04: Cowboy Bebop
   `tt0213338` → AniList 1; unknown ids answer HTTP 404). A 200 whose `mappings.anilist_id` is set → **anime**, with
   `anilist_id`, `mal_id`, `kitsu_id`. ani.zip only knows anime, so no further check.
3. **Country gate**: Cinemeta's country, when known, must name Japan, China, Korea / South Korea, Taiwan or Hong
   Kong (comma-separated list, any one of them); otherwise → not anime (South Park, Arcane-style western animation).
   Unknown country passes.
4. **AniList search** for the name (`type: ANIME`, `perPage: 8`; query in `anime_detect.rs` `ANILIST_QUERY`). Each
   result is scored with the shared anime matcher (`docs/anime-match.md` §2: `AnimeMatch.score`), the AniList result
   as the identity and the Stremio name, year and type (`TV` / `Movie`) as the result. A result is accepted when:
   - the score reaches **88** (`MATCH_ACCEPT`; the matcher's year rule already drops a result two or more years off),
   - its format fits: a Stremio movie needs `MOVIE`, `OVA`, `ONA` or `SPECIAL`; a series anything but `MOVIE`,
   - its `countryOfOrigin` is `JP`, `CN`, `KR` or `TW` (the origin hint).
   The best accepted score wins (ties: AniList's order) → **anime** with its AniList and MAL ids (no Kitsu id: the
   add-on bridge looks that up as usual, `docs/stremio-anime.md`).
5. Otherwise **not anime**. When a request failed and nothing was certain (AniList failed, or ani.zip failed and
   AniList had no match) the answer is **unknown**: treated as not anime, not cached, asked again next time.

`contracts/fixtures/anime-detect/cases.json` gives the answers of both lookups per case and the expected result,
ids, score and which lookups were made. Every platform runs the cases through its own three pure steps
(`beforeLookup`, `afterAniZip`, `afterAniList`).

**Cache** (disk, keyed by IMDb id): anime 30 days, not anime (after a lookup) 1 day, unknown never. A title stored
as anime never needs the lookup again. **Rate**: at most one detection in flight per app; 10 s timeout per request.

## 2. Where it runs

- **Title page** of a Stremio title (series or movie) that isn't already anime: on open, in the background. The page
  never waits for it.
- **Cards** in Stremio catalogs and search: a card says "Anime" when the title is stored as anime or the cache says
  anime. Cards whose genres include Animation may be detected in the background (serially, cached), so the label
  appears the next time the row is drawn; other cards are never looked up.

## 3. What changes when it is anime

- **Label**: "Anime" instead of "TV show" / "Movie" on the page (kind line, chips) and on its cards.
- **Not in the library yet**: the stored title becomes the anime kind (desktop `media.kind` 0, iOS/Android the anime
  kind of the platform's model) with external ids `anilist`, `mal`, `kitsu` (when known) and `imdb`. Adding it to the
  library then puts it in the **Anime** library. The title stays a Stremio title (Cinemeta metadata and episodes).
- **Already in the library as TV / movie**: nothing changes by itself. The page shows a line "This is an anime" with
  a one-tap **Move to Anime**, which does the same as above (kind + ids; the title keeps its progress, history and
  categories where the platform shares categories across kinds). Dismissing it is not remembered (it shows again
  next time, it is just one line).
- **Where to watch** on such a title offers, in addition to what a Stremio title already asks (every add-on with the
  IMDb video id, the plugins with the TMDB id):
  - the **anime sources** (installed anime extensions) matched through AniList exactly as an AniList-backed title
    (`docs/anime-match.md`: auto match, "Matched: … · Not right? Choose another", fallback labels), for the AniList
    id found above, asked for the episode's number. The IMDb id maps to the franchise's first AniList entry, so
    anime sources are asked for **season 1** (and season-less) episodes only; later seasons list the add-ons and
    plugins as before.
  - Sub/Dub chips on the anime-source streams as on any anime title.
- Progress, tracking and history are unchanged (the same episodes).

## Tests (each platform)

- The fixture cases through the platform's three steps (result, ids, score, lookups made) and the `years` list.
- The apply rule: not in library → kind becomes anime with the ids; in library → kind unchanged and "Move to Anime"
  offered; Move to Anime → kind anime with the ids.
