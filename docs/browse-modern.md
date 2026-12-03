# Browse: Traditional and Modern

iOS ships a second Browse layout, **Modern**, next to today's screen, now called **Traditional**. This is the
spec Android follows when it ports it. iOS code: `apps/ios/App/Browse/Modern/`.

## Style

- `pref_browse_style`: `traditional` (default, also for every existing user) or `modern`. One value for all modes.
- Traditional is today's Browse, unchanged: the source list (manga) and Discover · Sources (anime, Movies & TV). It
  only gains the Browse options menu (toolbar "…") and the one-time hint.
- Where to switch:
  - Browse toolbar "…" (Browse options): Browse style (Traditional / Modern), Customize Browse…, and the page's
    extras (Modern manga moves Migration and Source health here; Modern anime has Schedule).
  - Customize Browse sheet (top: two thumbnails, Traditional / Modern).
  - Settings › Browse › Browse style (same thumbnails) and Customize Browse (with a mode segment when media is on).
- One-time hint on Traditional: a floating card over the tab bar, "Try the new Browse" with Try and ×.
  - `pref_browse_visits` counts launches in which Browse was opened (once per launch, capped at 100).
  - It shows from the 3rd such visit, never within 24 h of installing (iOS: the Documents folder's creation date),
    and during one visit only: `pref_browse_hint_shown_at` keeps the visit it showed in, and the next counted visit
    sets `pref_browse_modern_hint_dismissed`. Try, × or picking Modern anywhere also dismiss it.

## Modern page

Always first, not a section: the **search field** with recent searches as capsules (manga: global search; anime
and Movies & TV: the Search tab's scoped search, opened on the query). Then the hero, then the sections in the
user's order, then the Customize Browse button.

| Section id | Manga | Anime | Movies & TV |
| --- | --- | --- | --- |
| `continue` | Continue reading (history, cover + chapter, progress bar) | Continue watching cards (resume) | Continue watching |
| `pinned_sources` | Pinned sources strip: last used, then pinned (Browse pins); first six if none; then More (+) = extensions | Your sources (pinned first) | Your add-ons |
| shelves (dynamic) | `source:<id>`: Popular (or Latest) from that source | AniList rows `trending`, `schedule`, `season`, `because`, `popular`, `top_rated`, `genres`, then `source:<id>` latest rows | `recommended` (Trakt), each add-on catalog row (`TvDiscoverRows` id), `genres` |
| `all_sources` | Sources grid: 2 columns, icon, name, language · runtime, pin, health dot; language chips filter | Sources grid | Add-ons grid |

Default order per mode (`*shelves*` marks where dynamic shelves go):

- Manga: `continue, pinned_sources, *shelves*, all_sources`
- Anime: `continue, pinned_sources, trending, schedule, season, because, popular, top_rated, genres, *shelves*, all_sources`
- Movies & TV: `continue, pinned_sources, recommended, *shelves*, genres, all_sources`

**Schedule** (anime, `schedule`): AniList's airing schedule from the start of today to 7 days later (the same client,
cache and rate limit as the Schedule page; kept 30 minutes; adult titles only with the Discover adult setting).
Order: today's episodes still to come (live first, then by time), then the rest of the week by time; episodes that
already aired today drop out; at most 30. Each cover gets a time badge at the bottom left: `LIVE` (red, for 30
minutes from air time), `in 2h 14m` today, `Tomorrow 18:30`, `Sat 16:00`; the caption is `Episode 9`. A tap opens
the title through the matcher (as Discover), long press offers Watch / Info / Plan to watch, See all opens the
Schedule page, the header caption is "Today, then this week". Empty week: "Nothing else airs this week."

**Pinned strip language badge**: when two tiles in the strip share a name (case-insensitive), each gets a small
badge with its language code at the bottom right of the icon (`EN`, `FR`, `MULTI` for `all`); VoiceOver reads the
language name.

Default visibility: everything on, except manga source shelves: only pinned sources plus the last used one, at
most three; with neither, the first two sources (by name). Anime source rows and add-on catalogs are on.

Hero (featured carousel), toggled with `hero`:

- Manga: with reading history, the first card is **Jump back in**: the title read last, its chapter, a progress bar
  with the percentage, Continue (opens the reader at that chapter) and ⓘ (details). Then the first six titles with
  covers of the first visible shelf (eyebrow "Popular on <source>", Read and +/✓ library). No history: only the
  popular picks. Covers have no wide art, so a manga card is the cover blurred (scaled 1.3, blur 28) with the cover
  itself at the right (80% of the card's height, tilted 2.5°).
- Anime: AniList trending with a banner; Watch (matcher) and + (Plan to watch).
- Movies & TV: Cinemeta top rated with a background; Watch (page) and + (library).
- Card 16:11, radius 22, neighbours peek; dots (current one a wider capsule). Advances every 7 s while untouched;
  never advances with Reduce Motion.
- Behind the top of the page: the current hero image blurred (60) and faded to the background over ~640 pt.

Shelves: header (title 3 bold, optional source icon 30 pt, caption, "…" menu, See all ›), then a horizontal row.
Loading = card-shaped pulsing skeletons; failure = a quiet card "Couldn't load <title>" + reason + Retry, never the
whole page; empty = the shelf leaves itself out. Manga shelf menu: Show latest / Show popular, Hide shelf, Customize.

Accents: manga uses the theme; anime pink `#FF2D55`, Movies & TV purple `#AF52DE` (ShowKind accents).

## Customization model

Per mode, JSON in `pref_browse_layout_<mode>` (`manga`, `anime`, `moviesTV`):

```json
{
  "order": ["search", "continue", "source:123", "all_sources"],
  "visibility": { "continue": false, "source:456": true },
  "cover_size": "regular",
  "card_style": "cover_title",
  "hero": true,
  "latest_shelves": ["source:123"],
  "pinned": ["42"]
}
```

- `order`: ids as the user arranged them; empty = default. Ids not available now are ignored. Available ids the user
  never placed (new source, section added in an update) go where the default order puts them relative to the placed
  ones (dynamic shelves at `*shelves*`): insert right after the placed id closest before it in the default order
  (wherever the user moved that one), or first when none precedes it.
- `visibility`: only explicit choices; missing = the default above.
- `cover_size`: `compact` (96 pt covers, 220 pt wide cards), `regular` (118 / 264), `large` (148 / 312).
- `card_style`: `cover` (cover only), `cover_title` (cover + 2-line title + caption), `wide` (16:10 card: wide art,
  or the blurred cover with the cover at the right; title over a gradient). Continue uses one size smaller.
- `hero`: the featured carousel.
- `latest_shelves`: manga source shelves showing Latest instead of Popular.
- `pinned`: anime sources / add-ons pinned in Modern (manga uses Browse's own pins, shared with Traditional).
- Migration, applied to every stored layout when it's read (idempotent): `search` is removed from `order` and
  `visibility` (it's no longer a section), and `airing_today` becomes `schedule`, keeping its place and visibility.
- Decoding is lenient: a missing or unknown key or value falls back to its default; one bad key never loses the
  others. Reset to default removes the mode's key (manga pins are kept: they belong to Traditional too).

## Customize Browse sheet

Medium/large sheet, also Settings › Browse › Customize Browse.

1. Style: Traditional / Modern thumbnails. Below sections are disabled while Traditional is picked.
2. Look: Cards (three drawn options), Cover size (segmented), Featured carousel (switch).
3. Sections (the search field isn't listed): every fixed section plus the shelves that are on, drag handles and switches (edit mode always on).
   Manga shelves that are off are listed only under Source shelves, so many sources don't bury the list.
4. Source shelves (manga): each source with a pin button and a Shelf / Add capsule. Pinned sources / add-ons (media).
5. Reset to default (confirmation).

## Loading

- Reuse the existing loaders only: manga shelves = the source listing's page 1 (popular / latest) through the same
  model as opening the source (health, library link, the source's rate limit), at most three shelves at once,
  first 20 items, cached 20 minutes across tab and mode switches; pull to refresh forces. Each manga shelf loads when
  it scrolls into view (lazy column); the hero's shelf loads with the page. Hidden shelves never load.
- Anime/TV use the Discover models as they are (AniList client cache and rate limit, add-on catalogs; their rows
  start loading together when the page opens), kept for the app's lifetime so switching modes or styles is instant.

## Accessibility

Dynamic Type everywhere (grid falls to one column at accessibility sizes; strip tiles scale), one VoiceOver
element per card ("Title, caption, In library, 40 percent"), headers marked as headers, the hero announces title and
eyebrow with its buttons inside, Reduce Motion stops the carousel and its animations, skeletons read "Loading".

## Debug flags (iOS)

`-uitest-browse` (Pepper&Carrot demo sources, CC BY 4.0), `-uitest-browse-style modern|traditional`,
`-uitest-browse-cards cover|cover_title|wide`, `-uitest-browse-size compact|regular|large`, `-uitest-browse-hint`,
`-uitest-browse-customize`, `-uitest-browse-scroll <section id>`; with `-uitest-media -uitest-discover` (anime) or
`-uitest-tv` (Movies & TV).
