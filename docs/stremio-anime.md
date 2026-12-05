# Stremio add-ons for anime

Shared spec for desktop, iOS and Android: Anime mode asks the user's Stremio add-ons (an example torrent add-on, MediaFusion, Comet,
AIOStreams…) for an anime episode's streams, next to the title's own anime source (ExampleAnime, OtherAnime…). Movies & TV
is unchanged. This replaces the "Anime → Stremio bridge" paragraph of `media-stremio.md` (ani.zip only, picker
only) with the rules below. Code: desktop `crates/yorin-stremio/src/anime.rs`, iOS
`MediaCore/Stremio/AnimeStremioBridge.swift` + `AnimeStremioMapping.swift`, Android
`mihon.feature.media.stremio.AnimeStremio*`.

## Ids add-ons take

Stremio's anime convention (the Kitsu add-on's catalogs, which an example torrent add-on, MediaFusion, Comet and AIOStreams follow):

| What | Id | Stremio type |
| --- | --- | --- |
| A series episode | `kitsu:<kitsuId>:<episode>` | `series` (some add-ons list `anime`) |
| A movie | `kitsu:<kitsuId>` | `movie` |
| IMDb fallback (Cinemeta knows the show) | `tt…:<season>:<episode>` (series) / `tt…` (movie) | `series` / `movie` |
| MAL (a few add-ons) | `mal:<malId>:<episode>` / `mal:<malId>` | as above |

`<episode>` is the entry-relative number: the episode number within this AniList entry (one AniList entry = one
season = one Kitsu entry). Kitsu ids are per season, so `kitsu:<id of season 2>:3` is season 2 episode 3. Never send
an absolute number to `kitsu:`. The IMDb form uses ani.zip's TVDB season and episode for that entry episode
(`episodes[n].seasonNumber` / `episodeNumber`; season > 0 only); without them the IMDb form is not built.

For each add-on the candidates are tried in this order and the add-on is asked only for the **first one its manifest
answers** (`answers("stream", type, id)`): series `kitsu:K:E`, anime `kitsu:K:E`, series `mal:M:E`, anime
`mal:M:E`, series `tt:S:E`, anime `tt:S:E`. Movies: movie `kitsu:K`, movie `mal:M`, movie `tt`. A title is a movie
when Kitsu's `subtype` is `movie` (else ani.zip `mappings.type` is `MOVIE`, else the library entry says so).

Verified live (Nov 30 2026): an example torrent add-on's public manifest declares `resources: [{name: "stream", types: ["movie",
"series", "anime"], idPrefixes: ["tt", "kitsu"]}]` with no top-level `idPrefixes`, and
`/stream/series/kitsu:46474:1.json` (Frieren episode 1) answers a `streams` array.

## Mapping AniList/MAL → Kitsu and IMDb

Inputs: the library entry's AniList id and/or MAL id (external ids, or the source's own `anilistId`/`malId`), and a
Kitsu id when the source gave one (`kitsuId`; used as is, no lookup).

1. **Kitsu id — Kitsu's own mappings API** (official, the database the `kitsu:` ids come from):
   `https://kitsu.io/api/edge/mappings?filter[externalSite]=anilist/anime&filter[externalId]=<anilistId>&include=item&fields[mappings]=externalSite,externalId,item&fields[anime]=subtype,episodeCount`
   (brackets percent-encoded: `filter%5BexternalSite%5D=anilist%2Fanime`…), header `Accept: application/vnd.api+json`.
   The Kitsu id is `data[0].relationships.item.data.id` where `item.data.type == "anime"`; `subtype` and
   `episodeCount` come from the matching `included[]` entry. Empty `data` = no mapping. Without an AniList id, or
   when it has no mapping, the same request with `externalSite=myanimelist/anime` and the MAL id. Host `kitsu.io`
   (same as the Kitsu tracker; `kitsu.app` serves the same API).
2. **IMDb id, TVDB numbering and a Kitsu fallback — ani.zip** (`https://api.ani.zip/mappings?anilist_id=<id>`, or
   `mal_id=<id>`): `mappings.kitsu_id`, `mappings.imdb_id` (only `tt…`), `mappings.type`, and the `episodes` map the
   episode mapper already reads. The apps already fetch this body for episode numbering; reuse that fetch.
3. Kitsu id = (1), else ani.zip's `kitsu_id`. IMDb = ani.zip's `imdb_id` (desktop: else looked up from ani.zip's
   `themoviedb_id` through TMDB with the user's key). MAL = the entry's MAL id, else ani.zip's
   `mal_id`.
4. **No anime id at all** (a title opened from a source's search, e.g. an anime source): AniList identifies it from
   the title first (`docs/anime-match.md`, accepted only on a confident match) and its AniList and MAL ids are saved on
   the title, so later episodes skip the search; then (1)-(3). AniList unavailable or unsure: nothing is asked, as
   before. When AniList knows it but neither Kitsu nor ani.zip give a Kitsu or IMDb id, Cinemeta's search
   (`https://v3-cinemeta.strem.io/catalog/series/top/search=<title>.json`, English then romaji title) gives the IMDb
   id, accepted only on the exact title and the AniList year, and it is saved too.

Why: Kitsu is the authority for Kitsu ids (ani.zip and ARM copy them and lag on new seasons); ani.zip is the only one
of the three that also gives per-episode TVDB season numbers, which the IMDb form needs, and every platform already
uses it. ARM (arm.haglund.dev) and Fribb's anime-lists hold the same ids without episode numbering, so they are not
used.

**Cache**: each mapping answer is cached on disk for **30 days**, keyed by SHA-256 of the request URL (the Stremio
cache layout: first line = save time in ms, then the body). An empty answer (no mapping) is cached for **1 day**, so a
new season is picked up soon. A failed request falls back to a stale cached answer. **Rate limits**: lookups happen
only when an episode's streams are asked and at least one add-on is on for anime; at most one Kitsu request in
flight per app (a mutex/serial queue), 10 s timeout, and a 429/5xx from Kitsu skips Kitsu for 10 minutes (ani.zip's
`kitsu_id` is used meanwhile).

## Which add-ons

An add-on is **anime-capable** when it is usable (enabled, not "needs setting up again") and its `stream` resource
answers a `kitsu:` id for type `series`, `anime` or `movie` (resource `idPrefixes`, else the manifest's; no prefixes =
answers anything). It is **IMDb-only** when it answers `tt` ids for those types but not `kitsu:`.

- **Every** anime-capable or IMDb-only add-on is asked for anime. There is no per-add-on switch (owner's call,
  2026-12-04: the "Use for anime" switch was removed on every platform; the stored switches are ignored). The
  add-on's own Enabled switch still decides: a disabled add-on is never asked.
- Anime mode › Sources lists these add-ons (logo, name, "Kitsu ids" or "IMDb ids only" + host) as information, with
  the way to the add-on manager.
- A title opened from the AniList catalog that isn't saved yet is looked up by its AniList id alone.

## Plugins on an anime title

Nuvio and SkyStream plugins (`docs/NUVIO_PLUGINS.md`) are asked for anime too, next to the add-ons. A plugin needs a
TMDB id: ani.zip's `mappings.themoviedb_id` for the AniList entry (the season's own AniList id when the page knows it).
A movie (see above) is asked as a movie. A series episode is asked as TV with ani.zip's TVDB `seasonNumber` and
`episodeNumber` for that entry episode (TMDB's numbering mostly follows TVDB's for anime), else season 1 and the entry
episode. Without a TMDB id each plugin's row says "This anime has no TMDB id on ani.zip". SkyStream plugins get the
title to search for.

## Streams on an anime title

- Asked in parallel with the anime source, every anime-capable add-on with its own id (above). Each add-on and plugin
  is its own row in the live stream list (`docs/LIVE_STREAMS.md`): a spinner until it answers, about 10 s before
  "Timed out" with Retry.
- Nothing is asked (and no mapping is looked up) when no add-on answers anime ids and no plugin is installed.
- Each add-on is its own provider (name = the add-on's name, its logo), listed after the title's anime source.
- **Torrents**: every platform lists `infoHash`/`magnet:` streams when torrent streaming is on (on by default) and its
  gate allows it (the one-time explanation, then a VPN unless that rule is off), after HTTP/debrid streams, as for
  Movies & TV. Otherwise they are counted in the "N torrent streams hidden" line. A torrent plays only when picked.
- Playback, progress, tracking, skip times and failover are the anime episode's: the add-on stream is just another
  stream of that episode (the player's failover moves on to the next stream in Play's order).

### Sub / Dub

Each add-on stream gets a kind from its text (`name`, `title`/`description`, `behaviorHints.filename`) with the
release parser (desktop `release.rs`, iOS `ReleaseText`, Android `ReleaseText`):

| Text says | Kind |
| --- | --- |
| "Dual Audio", "Dual-Audio", "DUAL", "Multi Audio", "Multi-Audio", "MULTi" | **both** (dub and original audio) |
| a dub word: `dub`, `dubs`, `dubbed`, `engdub`, `eng-dub`, "English Dub", "English Audio", `dublado`, `doblado`, `doblaje` | **dub** |
| otherwise ("Multi-Subs", "VOSTFR", flags only, nothing) | **sub** (original audio, subtitles) |

Flags alone never mean dub: anime release flags list subtitle languages. "Both" counts as the kind the title asks
for (Sub or Dub), and shows as "Dub" when nothing is asked. The per-title Sub/Dub choice then ranks them exactly as
anime source streams: the asked kind first, then the remembered provider / binge group, then quality.

## UI per platform

- **Desktop**: the episode's "Where to watch" uses the existing StreamList (provider chips, language/quality chips,
  Sub/Dub chip per stream, P2P chip and the VPN gate). Sources page (Anime mode) gets the Add-ons section.
- **iOS**: the anime source picker lists the add-ons after the anime source (same rows as the Movies & TV Stremio
  picker: add-on → streams, quality title, release line, Sub/Dub capsule); the hidden-torrents line at the bottom.
  Anime › Sources gets the Add-ons section.
- **Android**: same as iOS in the anime source picker sheet and Anime › Sources (Sources › Stremio add-ons stays the
  manager).

## Tests (each platform)

- Mapping: Kitsu mappings body → Kitsu id, subtype, episode count; empty body → none; ani.zip body → IMDb + TVDB
  season/episode; precedence (Kitsu over ani.zip `kitsu_id`; a source's `kitsuId` skips lookups). Fixtures in
  `contracts/fixtures/stremio-anime/`.
- Capability: the an example torrent add-on manifest (resource-level `idPrefixes`) is anime-capable; Cinemeta-only manifests are not;
  an IMDb-only stream add-on is IMDb-only; every capable add-on is used.
- Request ids: `series/kitsu:46474:1`; an add-on with `anime` type only gets `anime/kitsu:…`; IMDb-only gets
  `series/tt22248376:1:1`; a movie gets `movie/kitsu:<id>`; no TVDB season = no IMDb form.
- Sub/Dub: the release names in `contracts/fixtures/stremio-anime/release-kinds.json`.
- Desktop only, `#[ignore]` live test: the public an example torrent add-on manifest (no debrid key) is anime-capable and
  `stream/series/kitsu:1:1.json` (Cowboy Bebop episode 1) answers a `streams` array. Nothing is played.
