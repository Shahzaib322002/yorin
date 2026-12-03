# Media show page and library categories (batch 3, part A)

The layout decisions behind the Android show page (anime and Movies & TV detail) and the media library's category
tools, written so the iOS app can match them. Sizes are dp on Android and pt on iOS. Zangetsu was a behaviour
reference only.

> The page frame, header, actions and tabs here are superseded by `media-detail-v2.md` (manga-style header,
> per-kind identity, movie page, trackers by kind). The Episodes tab, Cast, Relations and library categories still
> apply except where v2 says otherwise.

Rule of the page: clean first. One primary action, quiet secondary ones, extras behind tabs, sheets and options.

## Page frame

- **Backdrop, behind the whole page** (not just the header):
  - Art: the poster while AniList/Cinemeta is loading, then AniList's `bannerImage`, else Cinemeta `background`,
    else the stored backdrop, else the poster.
  - Drawn full-screen, scaled to fill, from a ~96 px copy (already soft) plus a 36 blur where the OS supports it.
  - Opacity 0.80 (dark) / 0.85 (light), multiplied by `1 − 0.7 × fade`, where `fade` goes 0 → 1 over the first
    360 of scroll.
  - A wash of the page colour over it: 0.30 (dark) / 0.20 (light) at the top, 0.70 / 0.60 at 45 %, solid from 80 %.
- **Page colour**:
  - Sampled from the **poster** (always there, rarely grey).
  - Sampler: 48 px copy; pixels with saturation ≥ 0.18 and brightness 0.12–0.98 vote into 24 hue buckets, weighted
    by saturation × brightness, and a bucket also counts half of each neighbour's votes. The winner is the average
    colour of its bucket. Fewer than 4 % colourful pixels means grey: no colour.
  - Fallback order: sampled colour → AniList `coverImage.color` → the theme background.
  - Eased into the theme: dark → HSL lightness clamped to 0.22–0.30 and saturation capped at 0.55, then mixed 75 %
    into the background; light → lightness 0.88–0.92 and saturation ≤ 0.45, mixed 85 %. Animated in over 450 ms.
- **Top bar**: back button only. The list starts under it. The bar fills with the page colour over the first 48 of
  scroll, and the title appears once the header has scrolled away.
- **Floating Play capsule** ("Resume S1·E5" / "Play E1" / "Play"): unchanged, but shown only on the Episodes tab
  (and always for movies), so it never covers cast or details.

## Header

- **Poster**: 116 wide, 2:3, corner 10, shadow 14.
- **Beside it**, bottom-aligned with the poster, 16 gap:
  - Title: title-large, semibold, 3 lines.
  - Meta line (body-small, secondary, 2 lines): `year · format · status · main studio`, for example
    `2023 · TV · Finished · MADHOUSE`. Taken from AniList, else from the source.
  - Rating line, 8 below: a yellow star (16), the score with one decimal (label-large semibold), then the source in
    secondary text: `★ 9.0 AniList`. AniList `averageScore`, else `meanScore`, shown out of 10; Movies & TV use
    Cinemeta's IMDb rating. No rating means no line.
- Side padding 20 everywhere on the page.

## Actions (20 below the header)

- One row, gap 10.
- **Primary capsule** (fills the row, height 44): "Add to library" in the accent colour; once added it turns into a
  translucent "In library" with a filled bookmark.
- **Three round buttons** (44, translucent fill `onSurface` at 7 %): Share, Open on web (the source page), More.
- More menu: Mark all as watched / unwatched, Refresh.
- Tracking chips (unchanged) sit 12 below. Then the description: 3 lines, a quiet "More" that expands in place.

## Tabs

- **Order**: Episodes · Cast · Relations · Details.
  - A tab with nothing to show is left out: Cast without characters or cast names, Relations without anime
    relations.
  - Movies have no Episodes tab (they get Play).
  - With a single tab left, the bar is hidden.
- **Look**: text tabs of equal width; the selected one is semibold, primary text colour, with a 22 × 2.5 rounded
  underline; the others are secondary. Hairline under the bar.
- **Sticky**: the bar sticks under the top bar and turns opaque in the page colour while stuck. Picking a tab while
  stuck brings the new tab's top under the bar.

## Episodes tab

- Season chips (when there is more than one season): capsules; the selected one is inverted (primary text colour
  fill). Below them the Sub / Dub segment (when there is a dub).
- **Header row**: "28 episodes" (title-medium semibold), a small spinner while loading, then two 40 icon buttons:
  Search and Display options.
- **Search**: hidden until the search button is tapped (it becomes ×, which also clears). The field matches an
  episode number ("5", "E5", "ep 5") or part of the title. Nothing matching shows "No episodes match".
- **List row** (padding 20 / 10 at the sides, 9 above and below):
  - Still: 128 wide, 16:9, corner 8. Fallback art is the banner, else the backdrop, else the poster. The progress
    bar runs along its foot. A watched episode is dimmed to 50 % with a white filled check in the middle.
  - Text (14 from the still):
    - Title: title-small, 2 lines, as `E5 · Title`.
    - Then one quiet line: an orange "Filler" capsule, then `26 min · Sep 29, 2023 · ★ 8.3`. While started it
      shows time left instead of the length. The air date and the rating appear only when their options are on and
      the value is known.
  - Download button on the right: a 40 round target with a muted (45 %) download icon. It is not wired up yet:
    tapping it shows "Downloads coming soon" (batch 5).
  - Swipe right toggles watched; a long press opens the menu (mark, mark previous, choose source).
- **Grid**: 5 square tiles per row, gap 10, corner 12, translucent fill.
  - The number sits centred, semibold.
  - Watched: the number dims to 40 % and a small check sits top-right.
  - Filler (when not watched): a 6 orange dot top-right.
  - Progress bar along the foot.
  - Tap plays; a long press opens the source picker.
- **Where the extra fields come from**: the source's own episode fields first (`airDate` / `aired` / `releaseDate`,
  `rating` / `score`, where 0–100 is scaled to 10), then ani.zip by episode number (title when the source's is
  "Episode N", still, runtime, air date, rating), then Cinemeta videos by (season, episode).

### Display options sheet

- **Sort**: segment, Oldest first / Newest first.
- **Layout**: segment, List / Grid.
- **Show**: switches for Air dates (default off) and Episode ratings (default on).
- **Filter**: switches for Hide watched and Hide filler (both default off).
- **Saving**: changes save for this title straight away. The footer says whether the title has its own options or
  follows the default, and "Use for all titles" makes the current options the default and drops the title's own
  copy.
- Storage: `pref_media_episode_display_<hash>` per title and `pref_media_episode_display` for the default, each
  stored as `d=0;g=0;a=0;r=1;w=0;f=0`.

## Cast tab

- **Row** (20 / 8 padding):
  - Character avatar: 48 circle.
  - Name (title-small) with the role below in secondary text (Main / Supporting / Background).
  - On the right, end-aligned: the Japanese voice actor's name with "Japanese" below it, then their 40 circle
    avatar.
- **Length**: the first 10 rows, then a full-width translucent "Show all 25" capsule.
- **Data**: AniList `characters(sort: [ROLE, RELEVANCE, ID], perPage: 25)` with `voiceActors(language: JAPANESE)`.
  Movies & TV list Cinemeta's cast names as plain rows.

## Relations tab

- **Row**: a 52 × 74 cover with corner 6, then:
  - the relation in secondary label text ("Sequel", "Side story")
  - the title (title-small, 2 lines; English title first)
  - `format · year · status`
- **What is listed**: anime only (manga sources and music videos are dropped), in this order: prequel, sequel,
  parent, side story, spin-off, alternative, summary, compilation, contains, character, other.
- **Tap**:
  - A spinner shows on the row while every installed anime source is searched by title, 12 s per source.
  - Results are matched with `TitleMatcher` (strong match only; year within ±1). On a tie, the current source wins.
  - A match opens that source's show page. No match opens the **AniList info page**: the same frame, header and
    rating, an "Open on AniList" capsule, "Not on your sources yet", and Cast · Relations · Details.

## Details tab

- **Card**: corner 14, translucent fill. Label/value rows (label secondary on the left, value end-aligned) with
  hairline dividers. Rows in this order, each only when known:
  - Anime: Watching on (the source), Format, Episodes, Episode length, Status, Season, Aired, Studios, Source,
    Average score, Mean score, Native title.
  - Movies & TV (Cinemeta): Released, Runtime, Director, Writers, Country, IMDb rating, Awards.
  - Without AniList, the source's status, studios and type are used.
- **Then sections**, each with a small semibold title:
  - Genres: chips.
  - Tags: up to 12 chips, spoiler tags left out, rank ≥ 50.
  - Also known as: English title and synonyms, one per line.
  - Links: chips that open the browser (AniList, MyAnimeList, IMDb, then AniList's external links).

## Library categories

- **Selection**:
  - A long press on a poster starts multi-select. While selecting, a tap toggles a poster, and selected posters
    get a 28 % accent wash with a check in the top-left corner.
  - The top bar shows the count and a Select all button (selects the current category's titles). Back clears the
    selection.
  - The tab bar hides, Continue watching hides, and a bottom action bar slides up with Categories · Watched ·
    Unwatched · Remove.
- **Categories sheet**:
  - The title (or "3 selected") and a list of categories with three-state checkboxes. A category that only some of
    the titles have shows a dash and is left alone unless tapped; a tap sets it on, and on again off.
  - "New category", then "Edit categories".
  - Changes apply when the sheet closes.
- **Display** (the tune button in the Library bar):
  - Sort: Title / Last watched / Date added / New episodes, plus Reverse order.
  - Show: Continue watching, Show counts on categories.
  - Edit categories.
- **Edit categories**: the manga category screen as it is (drag handle to reorder, rename, delete, + to create). A
  duplicate name (ignoring case) is refused. Deleting a category leaves its titles in their other categories.
