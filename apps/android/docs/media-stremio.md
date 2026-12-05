# Stremio add-ons and Movies & TV (batch 4, part A)

How the Android app does Stremio add-ons and the Movies & TV mode, written so iOS can match the rules and the
layout. Code: `app/src/main/java/mihon/feature/media/stremio/` (pure client and rules) and `.../stremio/ui/`.
Zangetsu was a behaviour reference only. Sizes are dp on Android and pt on iOS.

## Client

- **Manifest** (`StremioManifest`): `id`, `name`, `version`, `description`, `logo`, `background`, `types`,
  `idPrefixes`, `resources` (strings or `{name, types, idPrefixes}` objects that narrow the manifest's values for
  that resource only), `catalogs` (`type`, `id`, `name`, `extra[]` with `name`, `isRequired`, `options`; the older
  `extraSupported` / `extraRequired` / `genres` are folded in), `behaviorHints.configurable` and
  `configurationRequired`. No `id`, `name` or resources means "not an add-on".
- **Routes**: `<base>/<resource>/<type>/<id>[/<extra>].json`, base = the manifest URL without `/manifest.json` and its
  query. The id and extra values are encoded like `encodeURIComponent`, except `:` stays readable. Extras are one
  segment, `name=value&name=value`. Configure page: `<base>/configure`.
- **Install link**: trimmed; `stremio://` becomes `https://`; no scheme gets `https://`; `/manifest.json` is
  appended when missing (a query string is kept after it). Anything else is refused.
- **Which add-on answers** (`StremioSelection.answering`): enabled, not "needs setup", lists the resource, lists the
  type (the resource's own types, else the manifest's; an empty list means any), and, when id prefixes are given,
  the id starts with one. Results keep the user's order (`stremio_addon.position`).
- **Responses**: `metas[]` (catalog), `meta` (with `videos[]`: `id`, `name`/`title`, `season`, `episode`/`number`,
  `released`/`firstAired`, `thumbnail`, `overview`, `rating`; `links[]`; `trailerStreams[].ytId`;
  `behaviorHints.defaultVideoId`), `streams[]`, `subtitles[]`. Entries without what they need are skipped.
- **Cache**: catalogs 6 h, metas 24 h, on disk (`cacheDir/stremio`), keyed by a SHA-256 of the URL so configured URLs
  never appear in file names. A failed request falls back to a stale answer. 404 = "nothing here". Streams and
  subtitles are never cached (their URLs expire).
- **Timeouts**: streams 15 s per add-on, subtitles 12 s; all add-ons are asked in parallel and a slow or failing one
  adds nothing.

## Storage

- `stremio_addon` rows: `transport_url` (key), `manifest_json`, `position`, `enabled`, `added_at`.
- **Configured URLs are secrets.** A URL with a query string, a path segment that looks like a token (24+ URL-safe
  characters) or any path on a `configurable` add-on is stored encrypted (Android Keystore AES-GCM / iOS Keychain);
  the row's key is `stremio-secret://<host>/<first 8 bytes of sha256(url) as hex>`. Backups therefore carry only the
  placeholder; a restored placeholder without its secret shows "Needs setting up again" (orange) and is never asked.
- **Defaults**, seeded once from bundled manifest snapshots (so they work offline on first launch): Cinemeta
  (`https://v3-cinemeta.strem.io/manifest.json`, position 0) and OpenSubtitles v3
  (`https://opensubtitles-v3.strem.io/manifest.json`, position 1). Removing them is allowed and sticks.
- **Manifest refresh**: once a day in the background on first use; a changed manifest replaces the stored one; a
  failure keeps the old one.
- **Health**: every request's outcome is recorded in source health under id `md5("stremio-addon/<manifest id>")`
  using the same status rules as manga sources. The add-ons list shows a 7 dot (orange degraded, red failing); the
  add-on page has a Health row ("Working", "Not used yet", "Some requests failed", "Not responding" + last error).

## Library mapping

- Source id: `md5("stremio/all/1")` (`MediaSources.STREMIO_ID`), one synthetic source for every add-on title.
- Entry url: `type/id` (`series/tt0903747`, `movie/tt1375666`); kind `tv` for series, `movie` for movies.
- Episodes: url `type/videoId` (`series/tt0903747:1:2`), season and episode from the video, ordered by (season,
  episode, release). **Season 0 (specials) is left out** for now. A movie has one episode `movie/<defaultVideoId or
  id>`, number 1, no season.
- External ids: `imdb` (subtitles, Trakt/Simkl), `tmdb` (Cinemeta's `moviedb_id`, for More like this) and
  `stremio:<type>` → id (the backup's Stremio ref).
- Entries created elsewhere (Track your library imports, recommendations) may exist with no episodes
  (`initialized = false`); opening the show page loads the meta and fills the episodes.
- Show info: the first meta add-on that answers (Cinemeta by default, then the next on failure). The show page's
  Cast and Details tabs read the meta (cast, director, writer, runtime, released, country, IMDb rating, awards).
- Share / Open on web: the IMDb page when there is an IMDb id, else `https://web.stremio.com/#/detail/<type>/<id>`.

## Streams

| Field | What happens |
| --- | --- |
| `url` (http/https) | Played. Label = add-on name (the picker's first step and the player's remembered server). Quality from `name`/`title`/`description`/`filename` (`4k`/`uhd` → 2160p). Container from the URL, else the `filename`. `behaviorHints.proxyHeaders.request` → player request headers. `notWebReady` ignored. |
| `bingeGroup` | Kept on the stream. The player ranks a stream of the same group as the previous episode first (above the remembered label), so autoplay stays on the release. |
| `filename`, `videoSize`, `videoHash` | Kept and sent to subtitle add-ons as extras when the stream plays. |
| `subtitles[]` | Added to the stream's tracks. |
| `ytId` | A link "Trailer · <add-on> · opens YouTube" (`https://www.youtube.com/watch?v=<id>`). |
| `externalUrl` | A link "<add-on> · opens outside the app". |
| `infoHash`, `magnet:` | Counted, and kept with `fileIdx` and `sources` for opt-in torrent streaming (README, "Torrent streaming"). Off or without the VPN it needs, the picker says "3 torrent streams hidden". |

- **Play** asks every enabled stream add-on that answers, merges in add-on order (duplicates by URL dropped), and
  starts on the remembered add-on for the title, else the usual ranking (quality preference, HLS before MP4).
- **Source picker** (long-press Play): step 1 = add-ons (row subtitle: their qualities), step 2 = streams best
  quality first (title = quality, subtitle = the add-on's own line: release name · size, then container). Under the
  add-ons: "Torrents (P2P)" when torrent streaming may run, "Trailers and links", then the quiet hidden-torrents
  line. An add-on with one stream plays on tap.
- **Subtitles** in the player (the existing OpenSubtitles button and auto-fetch): every subtitle add-on that
  answers `subtitles/<movie|series>/<imdb>[:S:E]`, in parallel, merged and numbered per language ("English 2").
  OpenSubtitles v3 says nothing about format; the parser sniffs content, so SRT works.

## Anime → Stremio bridge

For an anime library entry with an AniList or MAL id, ani.zip's `mappings` give Kitsu, MAL and IMDb ids. The picker
asks each stream add-on for the first of these it answers: `kitsu:<id>:<ep>`, `mal:<id>:<ep>`, then
`tt…:<tvdbSeason>:<tvdbEpisode>` (episode via ani.zip's TVDB numbering), each as type `series` and `anime`; movies
use the bare ids. Results are appended to the anime source's streams in the picker (picker only; autoplay stays on
the anime source). Nothing is asked when no installed add-on would answer.

## Browse › Discover (Movies & TV)

Same segment as Anime: **Discover · Sources**, remembered. No Schedule button in Movies & TV.

Rows (ids for a future settings sync), top to bottom by default:

| Id | Content |
| --- | --- |
| `featured` | Hero carousel: up to 6 Cinemeta top rated movies with a background (popular movies if that fails). Facts line: two genres · year. White **Watch** capsule (opens the show page) and a round **+** (adds to the library, toast). No ⓘ button; tapping the card opens the show page. |
| `continue` | Movies & TV library continue-watching stills. |
| `recommended` | Trakt's "Recommended for you" (see media-tv-tracking.md); left out when not logged in or empty. |
| `popular_movies`, `popular_series` | Cinemeta `top`. |
| `top_movies`, `top_series` | Cinemeta `imdbRating`. |
| `new_movies`, `new_series` | Cinemeta `year` with `genre=<this year>`; caption = the year. |
| `genres` | Genre capsules (Cinemeta popular movies' genre options); a tap opens that catalog's grid filtered by the genre. |
| `catalog:<manifest id>/<type>/<id>` | One row per other add-on catalog with no required extra. Title = the catalog's name; caption "Movies · <add-on>". |

- Posters: the library poster cell (118 wide), caption at most two facts: `2010 · ★ 8.8`.
- Loading = header + pulsing shapes; failure = one quiet line with Retry; empty rows are left out.
- **See all** (shown when the catalog pages with `skip` or the row has 10+ items): an adaptive 112 grid paged with
  `skip=<count so far>`; capsules for the type (when the add-on has the same catalog id for the other type:
  Movies ↔ Shows) and the genre (when the catalog has genre options; "Any" only if genre isn't required).
- **Edit Discover**: the Anime sheet with Movies & TV's own storage: `pref_tv_discover_order`,
  `pref_tv_discover_hidden`. Catalog rows read "<name> · Movies · <add-on>" there. The add-on page's "Show on
  Discover" switches write the same hidden set (Cinemeta's catalogs map to the fixed row ids).

**Sources** segment: the installed add-ons (name, "Catalogs · Show info · Streams · Subtitles", "Off" when disabled)
opening the add-on page, then a "Manage add-ons" row.

## Search › Movies & TV

Search field placeholder "Search movies and shows". Once typing pauses (600 ms), every enabled catalog with a
non-required-other `search` extra is asked. A **Top match** card (first result of the first catalog: poster, title,
"Movie · 2010 · ★ 8.8", two-line description, up to three genre capsules), then one carousel per catalog headed
"Movies · Cinemeta".

## Show page

The batch 3 show page as is (see media-show-page.md): backdrop from the meta `background`, IMDb rating line, Add
to library / Share / Open on web / More. Series: season chips, episodes from `videos` with stills, release dates and
ratings (display options as for anime). Movies: no Episodes tab, a single **Play** capsule (Resume once started),
Cast and Details tabs from the meta.

## Extensions & Add-ons › Add-ons

- Top: a full-width tinted **Add add-on** button (corner 12, 48 high).
- **Installed** list (inset-grouped rows, 60 high): drag handle, 36 logo tile (corner 9, hub glyph without a logo),
  name (+ health dot), one quiet line of what it serves (or "Needs setting up again" in orange), a switch. Footer:
  "Streams are listed in this order. Drag to change it." The order is saved when the drag ends.
- **Add sheet**: title, one hint line, a rounded field (Paste when empty, Preview when filled; Go on the keyboard
  previews). The **preview card** (corner 14, translucent): 48 logo, name, `v1.2.0 · host`, description (4 lines),
  capsules for types (grey) and resources (tinted), an orange line when configuration is required. Then a primary
  capsule **Install**, or **Update add-on** when an add-on with the same manifest id is installed — it replaces that
  one keeping its position and switch (how a reconfigured URL is applied).
- **Add-on page**: centred 72 logo, name, `v… · host`, "Built in" capsule for the defaults, description. Group:
  Enabled switch; for configurable add-ons **Configure** (opens `<base>/configure` in the browser) and **Paste a new
  link** (the add sheet). "Show on Discover": a switch per discoverable catalog (name, type). About: Types,
  Provides, Health. A red **Remove add-on** with a confirmation ("Titles in your library stay").

## Debug fixture

Debug builds answer `https://fixture.yorin.invalid/manifest.json` in-process: an add-on "Test Streams" that serves
streams for any `tt` id: Mux's public HLS test stream (1080p, binge group), Blender's Tears of Steel and Sintel MP4s
(one with `proxyHeaders` and file hints), a YouTube trailer, an external link and two torrents, Sintel and a dead one
(listed only with torrent streaming on). It
exists only to try the stream picker; release builds don't have it.
