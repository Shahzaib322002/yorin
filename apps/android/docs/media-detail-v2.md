# Media detail pages v2: anime, TV and movies

Updated for v56 (after the v55 feedback): every kind shares the manga header with blurred art, the movie page
uses that header too, the tracking sheet is the manga one, and movies play without an episode list.

The Android layouts for the anime, TV show and movie pages after the v54 feedback, written so the iOS app can
match them. It replaces the frame, header, actions and tabs parts of `media-show-page.md`; the Episodes tab, the
display options sheet, the Cast and Relations rows and library categories there still apply unless changed below.
Sizes are dp on Android and pt on iOS. Zangetsu was a visual reference only.

Rule of the pages: the manga page's skeleton everywhere, with each part of the app recognisable at a glance through
its accent colour, its hero and a few small details, never through extra decoration.

## Per-kind identity

| | Manga | Anime | TV series | Movie |
| --- | --- | --- | --- | --- |
| Accent | theme accent (blue by default) | `#FF2D55` (pink, the anime mode's tint) | `#AF52DE` (purple, the Movies & TV mode's tint) | `#E5B045` (warm gold) |
| Text on the accent | theme | white | white | `#1F1606` |
| Hero | blurred cover behind the header | blurred **banner** (AniList `bannerImage`) behind the header | blurred **backdrop** (Cinemeta `background`) behind the header | blurred **backdrop** behind the same header, then tagline, rating pills and a big Play |
| Kind label | none | `ANIME` | `TV SERIES` | `MOVIE` |
| Main list | chapters | episodes with stills | seasons and episodes | none: one big Play, then More like this |

- The accent replaces the theme's primary for the whole page and everything it opens: action tiles, the selected
  season chip, the tab underline, progress bars, the floating Play capsule, the movie Play button, genre chips, the
  "More" link, the overflow menu, the tracking sheet (selected status pills, "+ Track", the log-in row), the
  categories sheet, the stream picker and the loading spinner. Android does this with one theme override
  (`ShowKindTheme`); iOS can set `.tint` on the page and its sheets.
- The kind is known before the page loads (Stremio urls start with `movie/` or `series/`, JS sources declare their
  types), so the loading spinner is already in the right accent.
- Accent text (kind label, genre chips, "More") falls back to the primary text colour where the accent is too light
  to read on the background (gold in light mode): contrast below 3:1 uses the text colour.
- Which kind a page is: a stored entry's kind; else the source's kind for the item (anime sources → anime; a
  Movies & TV item typed `movie` → movie, else TV).
- **Anime films** (AniList format `MOVIE` and at most one episode from the source) use the movie layout (hero,
  Play button, no Episodes tab) but keep the anime identity: pink accent, `ANIME` label, AniList / MAL / Kitsu
  tracking, AniList rating in the pills, year and length from AniList. Their tabs: Cast · Relations · Details.

## Page frame (all kinds)

- **Background**: the theme background, exactly as the manga page. The old tinted page colour and the full-screen
  blurred backdrop are gone.
- **List starts at the very top**, so the hero art runs edge to edge behind the status bar and the top bar ("kissing"
  the back button).
- **Top bar**: back, then the title (fades in once the header has scrolled away), then the 3-dots overflow menu.
  Transparent at rest; it turns opaque (the surface at elevation 3, as on the manga page) as soon as the list moves.
- **Tab bar**: scrolls with the list and pins under the top bar, opaque in the bar's colour while pinned. Picking a
  tab while pinned brings the new tab's top under the bar.
- Side padding 16 for the header, actions and description (as manga); rows inside tabs keep 20.

## Header (all kinds)

Laid out like the manga header (`MangaInfoBox`), the same for anime, TV and movies:

- **Art**: fills the header box from y = 0, **blurred** as on the manga page: radius 18, opacity 0.50 (dark) / 0.45
  (light), the background washed over it 0.15 at the top, 0.35 at 55 %, solid at the foot. Anime uses the banner,
  TV and movies the backdrop; without wide art, the poster.
- **Poster**: max 118 wide, 2:3, corner 8, shadow 8; content starts at top-bar height + 16.
- **Beside it** (16 gap), **top-aligned with the poster**: the kind label's top sits on the poster's top edge,
  whatever the title's length (as in the shipped apps):
  - Kind label: label-small, semibold, letter spacing 1.2, accent.
  - Title: title-large bold, up to 4 lines.
  - **One fact per line**, each a 16 icon and body-medium text at the secondary alpha:
    - Anime: `2023 · TV · 28 episodes` (calendar), status (new-releases icon while airing, hourglass before, done-all
      when finished), main studio (brush).
    - TV: `2008–2013 · TV-MA` (calendar), `5 seasons · 62 episodes` (video library), status, network (hub; TMDB
      `networks[0]`, else the source's studio), runtime (clock).
    - Movie: `2021 · PG-13` (calendar), runtime `2h 35m` (clock), director (person; an anime film shows its studio).
  - Rating: yellow star 16, score with one decimal, source in secondary text (`★ 9.0 AniList`, `★ 9.5 IMDb`).
    Movies leave it out here: their ratings are the pills under the header.
- Facts with no value are left out; no placeholders.

## Movie page

- **Header**: the shared header above (blurred backdrop, poster and title up by the back button).
- **Tagline** (TMDB), italic body-medium, secondary, 14 below.
- **Ratings**: pills side by side (card fill, capsule): `★ 8.0 IMDb` (Cinemeta), `★ 7.8 TMDB` (TMDB `vote_average`,
  only with at least 20 votes).
- **Play button**: full width (16 sides), height 54, corner 14, accent fill. "Play"; "Resume · 52 min left" while
  started, with a 3-high progress line along its foot; "Play · Watched" once watched. A long press opens the stream
  picker. Movies have no floating Play capsule and **no Episodes tab**.
- Then the action row, the description, the genre chips and the tabs **More like this · Cast · Details**.

## Action row (all kinds)

The manga page's tiles: equal width, gap 8, corner 12, padding 4 / 8, icon 24 over a label-small caption. A tile that
is "on" is filled with the accent and its content uses the text-on-accent colour; others use the card fill with
accent content.

1. **Library**: heart; "Add to library" / "In library" (filled). Long press opens the categories sheet once in the
   library.
2. **Tracking**: sync icon and "Tracking", or a check and "2 trackers" (filled) once tracked. Opens the tracking
   sheet.
3. **Trailer** (TV and movies, when there is one): the source's trailer (Stremio `trailers` / `trailerStreams`), else
   TMDB's official YouTube trailer. Opens YouTube.
4. **WebView**: opens the title's page (the source page, or IMDb for Stremio) in the in-app WebView; a long press
   opens it in the browser.

Below the row: the description (3 lines, "More" in the accent expands in place), then genre capsules in one
scrolling row (accent text on 12 % accent fill, as manga tags).

## Overflow menu (top bar, 3 dots)

In this order, each only when it applies:

1. Refresh
2. Mark all as watched / unwatched (anime, TV); Mark as watched / unwatched (movie)
3. Edit categories (in the library)
4. Tracking (opens the sheet)
5. Share
6. Open in browser

Left out on purpose: downloads (not built yet), migrate / change source (no media migration yet), notes.

## Tabs

- Anime: Episodes · Cast · Relations · Details.
- TV: Episodes · More like this · Cast · Details.
- Movie: More like this · Cast · Details.
- A tab with nothing to show is left out (Cast without cast, Relations without anime relations). Tab look as before,
  with the underline in the accent.
- **More like this**: a 3-column poster grid (gap 10, posters as in the library), title and year under each.
  Source: TMDB recommendations from the details call when the build has a TMDB token, else TMDB by id, else Trakt's
  related titles (works without a Trakt login). The TMDB id comes from the source (`moviedb_id`) or TMDB
  `/find/{imdb}`. Tapping opens that title's page (resolving its IMDb id first). Loading shows a spinner; nothing
  found shows "Nothing similar found yet".
- **Cast**: anime as before (AniList characters with Japanese voice actors). Movies and TV use TMDB credits (photo,
  name, character) when available, else Cinemeta's names.
- **Details**: as before, plus Certification and Network (TMDB), a TMDB rating row and a TMDB link.

## Episode rows (anime and TV)

As in `media-show-page.md`, with:

- The selected season chip filled with the accent (was inverted text colour).
- **Ratings**: a yellow star (13) and the score with one decimal (label-medium semibold) before the quiet
  `24 min · date` line. Hidden when unknown; never a made-up number. Still controlled by the "Episode ratings"
  display option (default on).
- Rating sources, first that has a value: the source's own episode field (`rating` / `score`, 0–100 scaled to 10) →
  anime: ani.zip `episodes[n].rating` by episode number → TV: Cinemeta `videos[].rating` by (season, episode) →
  TV: TMDB episode `vote_average` (with at least one vote), fetched with
  `/tv/{id}?append_to_response=season/1,…` (20 seasons per call).

## Trackers by kind

| Kind | Trackers |
| --- | --- |
| Anime | AniList, MyAnimeList, Kitsu |
| TV, movies | Trakt, Simkl |

- One rule (`TrackerScope`) decides it everywhere: the tracking sheet and its "Tracks with …" line, the action
  tile's count, auto-binding and search binding (a tracker of the wrong kind is refused), the first-play "Track on …?"
  prompt, player sync and scrobbling, opening sync, the periodic library sync and the library poster badges.
- A stored link of the wrong kind (from older builds, e.g. a movie bound to AniList) is ignored, not deleted.
- Simkl's "Also track anime" option is removed: anime never shows Simkl.
- The tracking sheet always opens from the tile.

### Tracking sheet (the manga one)

- No title or extra text: one block per tracker of the entry's kind (only logged-in trackers, plus any already
  linked), in the order AniList, MyAnimeList, Kitsu / Trakt, Simkl, 24 apart, padding 16.
- **Linked**: the tracker's logo (48, the manga logos for AniList / MAL / Kitsu; a red `TR` / dark `S` tile for Trakt /
  Simkl; tap opens the entry on the site), the entry's title (tap picks another entry through search), a divider and
  a ⋮ menu (Open in browser, Remove). Under it a rounded box of three cells: **Status** (picker), **Progress** (anime:
  `5 / 28`, wheel picker; TV: `S1E5`, a − / + stepper; movie: Watched / Not watched, a tap toggles it) and
  **Score** (`★ 8` or a faded "Score", picker 1–10 or none; the score is shared by the entry's trackers).
- A failed sync adds one red line under the box: Retry, or Log in when the tracker's login expired.
- **Not linked**: the logo and an "Add tracking" button (binds by id when it can, else opens that tracker's search).
- With no tracker of the kind logged in: "Log in to Trakt / Simkl to track this title" and "Open tracking settings".

## Player: movies

A movie, or an anime film (an anime with at most one episode), plays as one video: the title only (no `E1 · title`
line), no Episodes button or sheet, no previous / next buttons, no up-next pill or countdown, and the watch page under
the video stops after the quick actions (no Episodes list).

## Trailer behind the header (skipped)

A muted trailer playing behind the hero was considered (Zangetsu does this). Skipped: every trailer source available
here (Stremio add-ons, TMDB, AniList) gives YouTube ids only, and YouTube needs a WebView/iframe player, which is
heavy, can't be muted reliably behind other content and breaks YouTube's terms when hidden or overlaid. The static
art stays. If a source with direct video trailers appears, play it muted at the hero's size with a setting to turn
it off and the static art as the fallback.
