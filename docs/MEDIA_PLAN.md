# Shiori Media: anime and TV alongside manga

The plan for adding watching to both Shiori apps: iOS (this repo) and Android (the `mihon` fork).
Written 2026-11-29 from four planning passes: player, data/backup, sources/Stremio/tracking and UI.
Zangetsu (Flutter, GPL-3.0) was studied for behaviour and UX only. No code from it is copied.
Its provider scripts (zangetsu-providers, MIT per its README) may be ported, with credit in every file.

## Decisions

| Topic | Decision |
|---|---|
| Builds | Media ships in both **Shiori** and **Shiori Friends**. It isn't social. iOS work goes on `phase-2-sources` and is merged into `friends`, as usual. |
| Switch | Everything sits behind `FeatureSwitch.media` ("Anime, Movies & TV"), offered in What's new. While it's off, the manga app is unchanged. |
| Modes | One app-wide mode, **Manga · Anime · Movies & TV** (three separate modes; Anime is never mixed with Movies & TV), picked from a chip in Library, Recents, Browse and Search (a segment in the iPad sidebar / Android rail). The last mode is remembered. |
| Data | Separate `media_*` tables. Manga tables are never touched. Android uses its own `MediaDatabase` (`media.db`, module `data-media`) so upstream Mihon migrations never collide. |
| Backups | Manga bytes stay identical. Media is written in **Aniyomi's fields** (500 `isLegacy=false`, 501 anime, 502 anime categories, 503 anime sources), and our extras go in one message at field **7700**. A Shiori backup restores manga in stock Tachiyomi/J2K/Mihon (media ignored) and restores anime in Aniyomi. Both apps import stock Mihon and Aniyomi backups. |
| Sources | A new **media runtime** (one JS context per source), separate from the frozen manga host (API level 2). It runs our SDK sources and Zangetsu-format scripts unchanged. We port ExampleAnime, OtherAnime and ThirdAnime into `tachiyomi-ios-extensions` and publish them as `dist/media.json`, separate from the manga `index.json`. |
| Stremio | Add an add-on by pasting its URL. Cinemeta (catalogs and show info) and OpenSubtitles v3 come built in. Torrent (`infoHash`) streams are hidden: "3 torrent streams hidden". |
| Not seeded | Movie piracy sites and TorBox. Users can still add a repo themselves; it gets a warning and an "unverified" badge. No Cloudflare or captcha bypassing (the house rule): a challenge opens the WebView for the user to solve. |
| Player, iOS | **AVPlayer** first, for HLS and MP4, which is what the anime sources return. Our own subtitle renderer. A loopback proxy for header-strict hosts. MKV, WebM and ASS/SSA play on a second engine, MPVKit (LGPL build, batch 6; `docs/media-mpv-ios.md`), picked per stream (Settings › Watching › Player engine). The deployment target stays iOS 17. |
| Player, Android | **Media3 ExoPlayer** (HLS, DASH, MKV), MediaSession plus a foreground service, PiP. This adds Media3 to `gradle/libs.versions.toml`, approved by the media request. |
| Metadata | AniList for anime (trending, season, airing schedule, recommendations). Cinemeta for TV; TMDB optional, with the user's own key. ani.zip for id and episode mapping (MAL / AniList / Kitsu / TMDB / IMDb / TVDB). |
| Tracking | **Anime:** AniList, MAL and Kitsu lists, reusing the existing logins. **TV and movies:** Trakt and Simkl, both opt-in. All media track records go in a new `media_track` table, kept apart from `manga_sync`. |
| Watched | 90% watched, or the start of the AniSkip ending segment if that comes earlier (setting: 75/85/90%). Trackers update then, only ever forward, with a toast and Undo. |

## Architecture

```
            ┌──────── Mode: Manga | Anime | Movies & TV ────────┐
 Library · Recents (History/Updates) · Browse (Discover/Sources) · Search · Settings→Watching
            │                     │                      │
      MediaLibrary          MediaDetails ───────── PlayerView/PlayerScreen
            │                     │                      │
        media_* DB  ◄──── MediaRepository ────► MediaProvider (one interface)
            │                     │               ├─ JS media source (our SDK / Zangetsu format)
       backups (501…/7700)   Trackers (anime)      └─ Stremio add-on (catalog/meta/stream/subtitles)
       iOS media sync file   AniSkip · ani.zip · AniList · Cinemeta
```

### Media source contract (`mediaApi: 1`)
- **Entry points:** `getInfo`, `getHome`, `getHomePage`, `search`, `getDetail` (`malId?`, `tmdbId?`, `tmdbIsTv?`), `getEpisodes`, `getVideoSources` → `[{url, quality, container: hls|mp4|mkv, headers, kind: sub|dub|raw, audioLang, subtitles[], skips?}]`, `getSettings`.
- **Prelude** (written by us, bundled in each app and in the Node harness, checked by sha256): `fetch` returns `{ok, status, headers, url, body, text(), json()}` and takes `timeoutMs` (default 20 s, max 60 s). Also `setTimeout`, `atob`/`btoa`, `unpackJs`, `htmlText`, `absUrl`, `sha256Hex`, `base64ToBytes`, and a native `aesDecrypt` (CBC/CTR/ECB). `extractVideo` rejects in v1.
- **Safety:** separate contexts per source; no LAN or loopback access; settings and secrets scoped to their own source (secrets in Keychain / EncryptedSharedPreferences); `browser:true`/`cf:true` never trigger a solver.
- **Repo formats:** `{sources:[…]}` is Zangetsu format (trust on first use, unverified badge, semver compare). An array with `kind:"media"` is ours (strict sha256). Source id = `md5(repoURL|id)`.
- **Android** also gets multi-repo support here, which closes the manga single-repo gap at the same time.

### Matching and episode numbers
- Catalog entry → source: search by romaji / english / synonyms; score with the existing `TitleSimilarity` / `TitleMatcher` plus year and season; **verify `getDetail.malId == AniList idMal`**. The mapping is saved, with "Matched on ExampleAnime · change" so the user can fix it.
- `EpisodeMapper` uses ani.zip for entry ↔ absolute ↔ TVDB season numbering. Trackers and AniSkip always get the episode number relative to the AniList/MAL entry. Specials are never sent to trackers.

### Player (both apps, same model and names)
- **State:** phase, streams/activeStream/triedStreams, qualities, audio, subtitle tracks + delay, skip segments, up-next, resume prompt, rate/fit/zoom/lock. Position is published at 1 Hz; only the seek bar watches the fast value.
- **Pure logic, unit-tested from shared fixtures:** `SubtitleParser` (SRT, VTT, ASS basics, encodings), `CueIndex`, `HLSMasterParser`, `SkipLogic`, `WatchProgressPolicy` (jump guard, watched rule, resume floor of 30 s), `NextEpisodeRule`, `StreamRanker`, `AniSkipClient`, `OpenSubtitlesAddon`.
- **Gestures** (one UIKit gesture view / raw `pointerInput`, no 300 ms double-tap delay): 3 tap zones; stacked double-tap seek (5/10/15/30 s); left = brightness, right = volume up to 200%; horizontal scrub; long-press 2×; pinch zoom 1–4×; lock.
- **Chrome:** the reader's glass look (iOS `ReaderGlass`/`ReaderControl`, Android `GlassPanel` pulled out of `ReaderAppBars`).
  - Top: title and episode, AirPlay, PiP, lock, settings.
  - Middle: previous / play / next.
  - Bottom: seek bar with skip-segment notches, then Speed · Audio & Subs · Quality · Sources | Episodes · Fit · More.
  - Skip pill, "Next episode" pill, "Up next in 5" card.
  - Sheets are a right-side glass panel in landscape and detent sheets in portrait.
- **Features:** server/source switching and automatic failover (next mirror, then next source; dead-end dialog only when nothing ever played), sub/dub switch at the current position, quality per title and default, subtitle styling plus delay and two-tap sync, per-title subtitle/audio memory, auto-skip OP/ED/recap toggles, autoplay with optional filler skip, prefetching the next episode at 85%, in-player episode panel, sleep timer, PiP, Now Playing / lock screen, background audio (an Info.plist key, fine on a free account), portrait watch page, iPad side panel and keyboard shortcuts.
- **Progress:** reuse `ProgressWriteThrottle` (10 s), plus a write on pause, seek, background, PiP, episode change, the watched threshold and close. Incognito skips all writes.

### P2P: next episode, start deadline, retries (every app; iOS and desktop since 2026-12-04, Android to match)
The owner's ask: "finish an episode on a P2P source, start the next one: don't let it fail before the P2P one even
starts; prefer the same source; if it is Seeder, retry it when it really gets no peers, then the next Seeder
stream." The rules, in pure tested functions on each platform (iOS `MediaCore/Stremio/P2PContinuity.swift`
`SameSourceRule` / `P2PRetryRule`; desktop `src/lib/player/p2p-continuity.ts`):

1. **The next episode keeps the source and kind.** When the next episode starts after one played (autoplay / Up
   next, the Next button, picking it in the player's episode list, or Play on the title page with "Continue with last
   source"), the streams of the provider the last episode played on (the add-on name; a P2P offer's "Seeder · P2P"
   counts as "Seeder") and of the same kind (P2P vs web/debrid) go first, closest to the last stream: same
   resolution, then the same release group, then the nearest size. Then the provider's other kind, then everything
   else in the usual order. A P2P torrent that can't fit in free space (`TorrentSpace`, size + 1 GiB) is never
   preferred and never started on its own. The provider is remembered per title for P2P too, so "Continue with
   Seeder" also finds its P2P streams (the lock matches the provider, not the exact label).
2. **A P2P start always gets the torrent deadline** (100 s for torrent info and peers; the engine itself gives up
   resolving after 60 s), never the web stream timeout, whichever way it started: Play, a pick, the next episode,
   autoplay, failover, a retry. Late live results, ranking refreshes and the source lock never cancel or replace a
   torrent that is still starting. The loading line shows what it does: "Getting torrent info…" → "Finding peers
   (N)…" → "Buffering x% of size".
3. **Retry, then the next torrent of the same add-on.** When a P2P torrent gets no torrent info or no peers by its
   deadline (or the engine reports "No peers found"), the same torrent starts again once from scratch (closed,
   data removed, opened again; one retry per episode, for the first torrent that got no peers) with the notice
   "No peers yet · retrying…". If that fails too, the next-best P2P torrent from the same add-on for the same
   episode that fits in free space starts, notice "Trying the next Seeder stream…" (the add-on's name).
   At most 3 torrents from that add-on per episode (retries don't count). A torrent that didn't fit or failed for
   another reason (no video file, stalled) is not retried, the next one is tried. A torrent that can't start at all (torrent streaming off, needs a VPN, the explanation not accepted) stops P2P.
   Only when the add-on is exhausted does failover go on to other sources as before (web/debrid, the readable "P2P
   failed: … · trying X…" notice; other P2P torrents are not started on their own; the source lock still closes to
   Where to watch).
4. **Movies too:** rule 3 applies to any P2P stream that plays, picked by hand or continued.

### Data (both apps)
- **Tables:**
  - `media` (kind anime/tv/movie, source + url unique, parent/season for split seasons)
  - `media_external_id`
  - `media_episode` (season, number, position_ms, duration_ms, seen, filler, preview)
  - `media_history`, `media_category`, `media_categories`, `media_track`
  - `stremio_addon`, `media_source_repo`, `media_mapping` (catalog id ↔ source url)
- **Movies** are one entry with one episode. **Stremio items** get a fixed synthetic source id (`md5("stremio/all/1")`).
- **Recents / Updates** merge manga and media in code: two queries on iOS, two Flows on Android.

### Backups
- **Fields:** 500/501/502/503 (Aniyomi, current format). Never write 3/4/103/504/506, which are Aniyomi's legacy-detection trap. Position goes in Aniyomi's own episode fields 6/16 (check the unit: ms vs s).
- **Our extras:**
  - `BackupAnime` gets 7700 kind, 7701 external ids, 7702 year, 7703 Stremio ref.
  - `BackupEpisode` gets 7700 season.
  - Top-level 7700 `ShioriExtras`: Stremio add-ons, media repos, media settings, and an optional password-encrypted blob for add-on URLs that carry keys.
- **Size:** only episodes that carry state are written (an option turns on full lists).
  - iOS gets a streaming gzip/protobuf writer and reader (it currently holds about 3× the backup in memory).
  - Android streams anime entries like manga ones (`BackupReader.nextEntry` returns an entry kind).
- **Restore rules:** match on (source, url); seen = OR; higher position wins unless the episode is seen; latest history wins; tracks upsert; add-ons union.
- **Golden tests across both apps:** iOS-made fixtures are decoded on Android by stock Mihon's `Backup.serializer()` (manga must be equal) and by Aniyomi's models (anime must survive), and the reverse. A large-backup memory test. Manual check before each release: restore into stock Mihon, J2K and Aniyomi on an emulator.
- **iOS sync:** its own `media_sync_changes` table and a `Shiori Sync/media/<install>.json.gz` file. Old builds ignore it. Positions are last-writer-wins (rewatching can lower them), with device attribution: "Continue at 12:31 · iPad".

### TV and movie tracking (batch 4)
- **Trakt** (the most widely used):
  - Login: **PKCE** with the user's client id (Trakt issues no secret). Redirects `tachiyomi://trakt-auth` (iOS) and `mihon://trakt-auth` (Android), the same pattern as MAL.
  - Scrobble: `/scrobble/start|pause|stop` at play, pause and the watched threshold.
  - History sync: `/sync/history`. Watchlist ↔ Plan to watch. Ratings 1–10 ↔ personal score.
  - Per-show progress: `/shows/{id}/progress/watched`, which feeds "next episode" and Updates.
  - Ids are IMDb/TMDB/TVDB, from Cinemeta and ani.zip.
  - Free accounts have list size limits, so the app treats the watchlist as best effort.
- **Simkl** (anime + TV + movies in one):
  - Login: PIN OAuth with the user's own client id.
  - `/sync/history`, `/sync/add-to-list` (watching / plantowatch / completed / hold / dropped), `/sync/ratings`, `/scrobble/*`.
  - Matches by IMDb/TMDB/TVDB/MAL id. It can also track anime for users who don't use AniList.
- **Not supported:** Letterboxd and TV Time have no public write API. TMDB has ratings and watchlists only (optional, with a TMDB key).
- **Same rules as anime:** only forward, retry queue offline, chips / badges / toast + Undo. Movies are marked watched at the threshold, and a rewatch adds a history play.

### Tracking UX
- **Poster:** a status dot with the tracker initial (Watching is not drawn on every cover); a red ring when the last sync failed.
- **Detail chips:** "[AL] Watching · 5/28 · ★8 ✓" with states synced / syncing / queued / failed (Retry, Log in again). "+ Track" when nothing is linked.
- **Toast:** "AniList updated · Episode 5 · Undo" (merged when there are several trackers); failures stay until dismissed.
- **Two-way sync:** pull on opening the detail page and in refresh jobs; a "tracker is ahead" catch-up prompt; scores through `PersonalScoreSync` / `PersonalRatings`.
- **Status rules:** the first episode sets Watching plus a start date; the last episode of a finished show sets Completed plus a finish date; watching again after Completed sets Rewatching. Offline changes wait in a retry queue.
- **"Track your library"** gains an Anime scope that imports AniList/MAL anime lists. It doubles as onboarding.

## UI summary
- **Library (Anime / Movies & TV):** Continue watching (16:9 stills with progress), New episodes, Airing this week, then status categories Watching · Plan to watch · Completed · On hold · Dropped. Movies & TV has a Shows / Movies chip.
- **Recents:** watch history with time left; Updates shows new episodes plus "Upcoming: E12 in 2d 4h".
- **Browse → Discover:** featured hero carousel, Trending, This season, Airing today → Schedule (week strip and timeline, "Remind me"), Because you watched, genres, per-source rows; "Edit Discover". **Browse → Sources:** media sources plus Stremio add-ons.
- **Detail:** sharp backdrop, actions, tracking chips, description, More like this (ANIME), season picker, sub/dub, "Source: X · 3 more have it", episode rows (still, progress, watched check, filler, download), a floating "Resume S1·E5" button. Movies get a single Play.
- **Source picker:** Play starts straight away on the last-used source; long-press opens "Where to watch E5", which checks the sources and lists only those that have the episode, then streams per quality.
- **Extensions & Add-ons:** a Sources / Add-ons segment with the same structure as the manga Extensions screen.
- **Settings → Watching:** modes, player, audio and subtitles (with a style preview), quality and data, playback flow (autoplay, skip intro, watched %), sources, tracking.
- **Onboarding:** a 4-page sheet the first time you switch to Anime or Movies & TV (sources, import lists). Empty states always offer a next step.
- **Accessibility:** spoken labels for badges and rows, Dynamic Type, Reduce Motion / Transparency, 44 pt / 48 dp targets. Haptics: selection / toggle / press / success / warning / failure.

## User feedback (2026-11-29, after testing v50 / iOS batch 1)
- **The iOS player is the approved design.** Android copies it 1:1 (portrait and fullscreen).
- **On by default and easy to find:** `FeatureSwitch.media` defaults to ON (new and existing installs). Its settings move out of Settings › Library into their own top-level **"Anime, Movies & TV"** row near the top of Settings (modes, player, subtitles, sources, tracking). A friend couldn't find the switch.
- **Search everywhere:** a visible search button and field on every media source page, plus global search in the Search tab per mode.
- **Show page, modelled on Zangetsu's show page (behaviour and design reference only):**
  - **Dynamic background:** the show's banner/backdrop drives a blurred, colour-sampled background behind the whole page, not just the header.
  - **Tabs:** **Episodes · Cast · Relations · Details**, with AniList data for cast (characters + voice actors), relations (prequel/sequel/side stories, tappable) and details (studios, season, format, status, scores, genres/tags, external links). An **Open on web** action.
  - **Episodes tab:**
    - a header with the episode count ("28 episodes"), episode search, and display options (sort ascending/descending, list/grid, show air dates on/off, hide watched, hide filler)
    - rows with a 16:9 still, number + title, **length**, optional **air date**, **episode rating with a star** when available (AniList/TMDB/source), a progress bar, a watched check, a filler tag, and a **download button on the side** (enabled once downloads ship in batch 5; shown disabled or hidden until then)
  - The anime show page also shows the series rating with a star.
- **Library:** the same category tools as manga (create, rename, reorder, delete, set categories on titles, multi-select).
- **Overall:** both apps must feel polished and "really nice": **super clean, never cluttered**. The friend on Android especially prefers a clean UI. Rich features go behind tabs, sheets, display options and progressive disclosure, not crammed onto one screen: generous spacing, few accents, secondary info shown on demand, sensible defaults with extras opt-in. This direction is approved; keep raising the bar.

## Release notes
The user asked for a **showcase "What's new"** on both apps for this feature: not one line, but a rich, animated multi-page sheet (hero art per mode, the mode switch shown moving, player gestures, skip intro, tracking chips, Discover, Stremio), with the "Anime, Movies & TV" switch on its first page. Each batch that ships visible features adds its own entry too (short, with switches where relevant). The big entry lands with batch 1 and grows as batches ship.

## Batches
Each batch ships as an IPA and an APK at the end, with tests run once at the end. Android follows iOS within the same batch.

| Batch | Contents | Rough size |
|---|---|---|
| **0. Groundwork** | Extensions repo: media SDK, prelude, harness and fixtures, `media.json`, ports of ExampleAnime / OtherAnime / ThirdAnime, Zangetsu compatibility suite, `docs/ADDING-A-MEDIA-SOURCE.md`. Both apps: shared player fixtures and pure logic (MediaCore), media tables and migrations, backup field plan with golden tests (Mihon, Aniyomi). Player spikes: AVPlayer headers on segments, VTT overlay, Media3 headers. | large |
| **1. Anime you can watch** | Feature switch and mode chip; media runtime and multi-repo management; anime Library and Detail; source picker; player v1 (controls, gestures, sources, quality, sub/dub, subtitles from the source, resume, watched, history); Recents history. | very large |
| **2. Binge and tracking** | Full subtitles (styles, delay, OpenSubtitles); skip intro/outro (AniSkip); next-up and autoplay; episode panel; PiP, Now Playing, background audio; AniList/MAL/Kitsu anime tracking with chips, badges, toasts and Undo; Updates and Upcoming. | large |
| **3. Discover** | AniList Discover, schedule and reminders; ani.zip `EpisodeMapper` and the matcher with manual override; Because you watched; search scopes; Settings → Watching; onboarding; iPad two-pane. | large |
| **4. TV, movies and Stremio** | Add-on manager; Cinemeta and OpenSubtitles defaults; catalogs, meta, streams; Movies & TV mode (Shows/Movies, movie detail, seasons); Trakt and Simkl tracking (scrobble, history, watchlist, ratings, progress); TV Updates from Trakt progress / Cinemeta release dates; the anime → Stremio id bridge. | large |
| **5. Offline and sync** | Episode downloads (iOS `AVAssetDownloadURLSession` / files; Android Media3 downloads), storage cleanup, caches; iOS media sync; loopback proxy; failover hardening; streaming backup writer. | large |
| **6. Optional** | MPVKit engine (MKV/ASS) for iOS (done: `docs/media-mpv-ios.md`); TMDB key (stills, where to watch); IntroDB; Arena watch XP and friends' watch suggestions; widgets/intents. | pick and choose |

## Risks
- **Sites break and keys rotate** (MegaPlay AES, Zoko XOR). Script updates need no app update. Live probes run nightly, source health shows in the UI, and the `baseUrl` can be overridden.
- **AVPlayer headers** on segments use a private key. The loopback proxy is the fallback; spike it in batch 0.
- **MKV share is unknown.** Measure it in batch 0 before committing to MPVKit.
- **Backups:** field collisions with unchecked forks (7700+ looks clear; verify against SY, Komikku and J2K); stock Mihon behaviour with a media-only backup; Aniyomi units. All are covered by the golden tests.
- **App Store:** streaming sources and add-ons make an App Store release unrealistic. Sideloading is the path.
- **Licences:** Zangetsu app code is GPL, so we study it only. Its providers are MIT but have no LICENSE file; credit Spyou in every ported file and in NOTICE.
- **Size:** the player UI is big. Plan small files (under 600 lines) from the start, one extension per concern.
