# novel-reader

The one novel reader every app hosts in a web view (desktop Tauri webview, iOS `WKWebView`, Android `WebView`).
Plain TypeScript, no framework, built with esbuild. The host talks to it only through the bridge below, so the
reader can be replaced without touching the apps. Plan: `docs/NOVELS_PLAN.md`.

```
just novel-reader-build   # tsc --noEmit, then dist/novel-reader.js, dist/novel-reader.css, dist/reader.html
just novel-reader-test    # vitest (Node + happy-dom) over contracts/fixtures/novels/{blocks,locator}
```

`dist/` is committed; each app copies it in at build time. Font files are not bundled: the host provides
`@font-face` URLs in `settings.fontFaces`.

## Modules (`src/`)

| File | Job |
| --- | --- |
| `sanitize.ts` | Chapter HTML to blocks (rules in its header comment). Pure, DOMParser-based. |
| `paginate.ts` | CSS multi-column pages (paged, 1 or 2 columns a page) or one column (scroll); line length capped at `maxWidth` ch, centred. |
| `locator.ts` | `{chapter, block, offset, progression}`; first visible character; restore to the same character. |
| `settings.ts` | The settings model and `normalizeSettings`, themes and custom colours (4.5:1), CSS variables, profiles, publisher CSS scoping. |
| `tts.ts` | Read aloud: sentences, highlighting, the web view's `speechSynthesis` (desktop). |
| `pace.ts` | Word counts and the measured reading pace (`timeLeft`). |
| `search.ts` | Plain, case- and accent-insensitive matching in block text (`findMatches`, `snippet`); a host reuses it to search chapters it fetched. |
| `sheet.ts` | The layer of one page for cover and curl turns. |
| `notes.ts` | Footnote detection and text (`footnoteText`) for the popover. |
| `bridge.ts` | Message types and transports. |
| `reader.ts` | Wires them, plus tap zones, keys, wheel, swipe. |

## Bridge protocol

Messages are JSON objects with a `type`. Host to reader: call `window.novelReader.receive(msg)` with an object or a
JSON string. Unknown or malformed messages are ignored.

| Host to reader | Fields |
| --- | --- |
| `open` | `html` (raw chapter HTML), `baseUrl`, `chapter` (string or number, an opaque id echoed back in every locator and message), `title`, `locator?`, `settings?` |
| `settings` | `settings` (partial; the position is kept) |
| `goto` | one of `locator`, `page` (0-based), `progression` (0..1) |
| `next`, `prev` | one page (paged) or 90% of the view (scroll) |
| `tts` | `action`: `sentences`, `speakFrom` (`id?`, `engine?: 'web'`), `highlight` (`id` or null), `pause`, `resume`, `stop`, `voices` (see Read aloud) |
| `search` | `query` (empty clears; at least 2 characters), `near?: {block, offset}`. Marks every match in the chapter (`nr-find`), scrolls to the current one (the first at or after the visible text, or the one at `near`), answers `searchResult`. |
| `searchStep` | `dir`: 1 or -1. The next or previous match (wraps); answers `searchResult`. |
| `annotations` | `items: [{id, kind: 'bookmark' or 'highlight', locator, color 0-3, text, note}]`: the chapter's bookmarks and highlights. A highlight's `locator.end` is `{block, offset}`. Every message replaces the list (send it after `open` and after every change). |
| `toggleBookmark` | Bookmark the page on view, or remove the one it has (the reader answers `bookmark`). |
| `closePopups` | Close the selection bar, a highlight's editor, a note box or a footnote popover. |
| `continuous` | `on`: continuous scroll (scroll mode). `append` is only accepted while it is on. Turning it off keeps the first chapter. |
| `append` | `html`, `chapter`, `baseUrl?`, `title?`, `kicker?`, `chapterIndex?`, `before?`: adds a chapter below the last one, under its own opening with rules around the kicker. The reader posts `chapterActive` (`chapter`) when the line a quarter down the screen moves into another chapter; the live chapter (locator, progress, selection, read aloud) is then that one. With `before: true` the chapter goes above the first one held and the scroll position stays put. A later `open` drops the appended chapters. |
| `activateChapter` | `chapter`: scrolls to a chapter already held and makes it the active one (`chapterActive` answers); read aloud uses it to go on in place. |
| `chrome` | `on`: the host's bars are shown; the running header and footer fade out. |
| `hostSelection` | `on`: the host shows the selection actions (the system menu); the reader's own selection bar stays away. |
| `highlightSelection` | `color?` (0..3): highlights the selection and clears it (answers `annotate`). |

`open` also takes `kicker` (a small line above the chapter title: "Chapter 5") and `next: {title, detail?}` (scroll
mode: a card at the end of the chapter, "Next: 6. Low Tide", whose click, and scrolling on past the end, post
`chapterEnd`); `css` (EPUB only): the book's own stylesheets, applied when `publisherStyles` is `on`, cut down to
element selectors and typographic properties scoped under the chapter (sanitised chapters keep no classes or ids).

### Settings

Partial objects; every value is validated and clamped by `normalizeSettings` (golden cases:
`contracts/fixtures/novels/reader/settings-cases.json`; backup keys and ranges: `docs/media-backup-format.md`,
`novels.*`). Defaults keep the original look.

| Group | Keys |
| --- | --- |
| Text | `font` newsreader/atkinson/system-serif/system-sans/custom, `customFontName`, `fontSize` 12-40 (18), `fontWeight` 300-700 step 100 (400), `lineSpacing` 1.0-2.5 step 0.05 (1.6), `paragraphSpacing` 0-2 em step 0.1 (1), `paragraphIndent` 0-3 em step 0.1 (0), `letterSpacing` -0.05-0.2 em step 0.01 (0), `wordSpacing` 0-0.5 em step 0.01 (0), `align` auto/start/justify (auto: justified for `kind: 'book'`, left for `web`), `hyphenate` (true) |
| Page | `marginH` 0-160 px (32), `marginV` 0-120 px (24), `maxWidth` 0 (none) or 40-120 ch (70), `columns` `1`/`2`/`auto` (auto; paged only; auto = a two-page spread when the page is at least 1200 px wide, or at least twice the line length plus margins), `mode` paged/scroll, `pageTurn` none/slide/cover/fade/curl/scroll (slide; none when motion is reduced; scroll turns vertically and swipes up/down) and `pageTurnSpeed` fast/normal/slow (normal), `showHeader` and `showFooter` (true: the status bars, see Status bar) |
| Colours | `theme` paper/sepia/night/black/custom, `customBg`, `customFg`, `customLink` (`#RRGGBB`; text and link shown at 4.5:1 at least), `dim` 0-60 %, `followSystem` with `dayTheme`, `nightTheme` |
| Content | `images` show/hide, `publisherStyles` on/off, `chapterTitle` (true), `dropCap` auto/on/off (auto: on for `kind: 'book'`, off for `web`; a drop cap and small-capitals first line on the chapter's first paragraph), `smartQuotes` auto/on/off (auto: on for books; straight quotes become curly, `--` an em dash, `...` an ellipsis, in text nodes only; the block text and its offsets are those of the changed text, and search finds curly quotes with straight ones) |
| Reading | used by the reader: `tapZones` edges/sides/bottom/grid/off, `tapGrid` (nine cells row by row, comma separated: prev/next/menu/bookmark/none; used by `grid`), `invertTaps`, `headerLeft|Centre|Right` and `footerLeft|Centre|Right` (a status item each, see below), `autoScroll` 0-10, `autoPageSeconds` 5-120, `ttsRate` 0.5-2.0, `ttsVoice`; validated and kept for the host: `status`, `clock`, `battery`, `header`, `volumeKeys`, `keepAwake` |
| Runtime (not stored) | `batteryLevel` (0..1 or null; the host's, desktop omits it), `reduceMotion`, `lang`, `dir` ltr/rtl/auto, `fontFaces` `[{family, url, weight?, style?}]`, `kind` (`book` for EPUB and local files, `web` for web and light novels: decides `dropCap: auto`), `systemDark` (bool or null: the app's appearance for `followSystem`; null = the web view's `prefers-color-scheme`), `wpm` (the pace the host saved, 50-1500, 0 = none) |

Old keys still read: `justify` (bool) is `align`; `margin` s/m/l sets `marginH` 16/32/56 and `marginV` 24; the new
keys win in the same message. The system's `prefers-reduced-motion` is honoured too.

Tap zones (paged mode): `edges` left/right third turn, middle third is `tapCentre`; `sides` left/right half turn,
except a centre strip (40-60 %) for `tapCentre`; `off` every tap is `tapCentre`; `invertTaps` swaps back and
forward. Auto-scroll: in scroll mode the view scrolls at `autoScroll` × 0.12 lines a second; in paged mode the page
turns every `autoPageSeconds`; both post `chapterEnd` once at the end. The host stops it by sending `autoScroll: 0`.

| Reader to host | Fields |
| --- | --- |
| `ready` | The page is loaded; send `open` now. |
| `position` | `locator`, `page` (0-based screen), `pages`, `progress` (0..1 in the chapter), `wordsLeft`, `wpm` (measured pace), `minutesLeft`, `bookmarked` (the page holds a bookmark). Debounced 500 ms after any move, and at once when the page is hidden. |
| `chapterEnd` / `chapterStart` | `chapter`. `next` at the last page / `prev` at the first. Load the neighbour. |
| `tapCentre` | Centre tap or click (or Esc): toggle the host's chrome. |
| `linkTapped` | `href` (in-book links resolved against `baseUrl`), `external`, `chapter`. The reader never navigates. |
| `ttsSentences` | `chapter`, `sentences` `[{id, text, block, offset, end}]`, `start` (the sentence at the first visible character). |
| `ttsSpeaking` | `chapter`, `id`, `locator` (web engine: each sentence as it starts). |
| `ttsState` | `state` playing/paused/stopped/error, `error?` (web engine). |
| `ttsChapterEnd` | `chapter` (web engine: the last sentence finished, or there was none). Open the next chapter, then `speakFrom` again. |
| `ttsVoices` | `voices` `[{id, name, lang, default}]` (the web view's voices; `id` goes in `ttsVoice`). |
| `searchResult` | `count`, `current` (0-based, -1 none), `query`. After `search` and `searchStep`. |
| `annotate` | `chapter`, `action`: `add` (`locator` with `end`, `text` up to 1000 characters, `color` 0-3, `note`), `update` (`id`, `color?`, `note?`) or `remove` (`id`). From the selection bar and the highlight editor; store it, then send `annotations` again (the reader shows its own change at once and swaps in the list). |
| `bookmark` | `chapter`, `action`: `add` (`locator`, `text`: the page's first words) or `remove` (`id`). From `toggleBookmark` and the page's ribbon. |
| `readAloudHere` | `chapter`, `id` (a sentence id): "Read aloud from here" on a selection; answer with `tts speakFrom` and that `id`. |

### Page furniture, annotations and footnotes

- **Chapter opening and book typography:** the title (and `kicker`) is centred in serif with room above; a drop cap
  and small-capitals first line mark the first paragraph (`dropCap`); `<hr>` and paragraphs of only `* * *`, `***`,
  `⁂`, `---` draw one centred ⁂ (the text stays, so offsets do not move).
- **Running header and footer** (paged mode, `showHeader`, `showFooter`, `marginV` at least 12) sit in the page margins.
- **Two-page spread:** `columns: auto` gives two columns at 1200 px and wider. The running header spans both pages (chapter left, book title right, from `open.book`), each page has its own number below, and both pages start on the same line.
- **Chapter headings:** "Chapter 2: The Stair", "Ch. 12", "4. A Letter", "IX. Dusk" become a small kicker ("Chapter two", words up to 100) over the title; a heading that is only a number is drawn large. The hidden part stays in the text (`opening.ts`).
- **Selection bar:** selecting text opens a bar (4 colours, Note, Copy, Read aloud). A colour or a saved note posts
  `annotate add`. Tapping a highlight reopens it (colour, note, Delete). A locator's `end` carries a range.
- **Bookmarks:** a ribbon at the page's top-right while the page holds a bookmark (`annotations` items of kind
  `bookmark`); tapping it removes it.
- **Footnotes:** a tap on an in-book link whose target is a note (`epub:type` footnote/endnote/rearnote, `doc-footnote`,
  ids like `fn1`/`note-2`, or a `1`/`[2]`/`*` marker pointing at a short element of the chapter) shows the note in a
  popover and posts no `linkTapped`. A marker pointing into another file of the book (`notes.xhtml#n1`) is fetched
  with `fetch` through the same resource URL the book's images use (host scheme only; `connect-src 'self'` in
  `reader.html`, and desktop's `READER_CSP`), parsed, and opens the same popover; a file that cannot be fetched, or a
  target that is no note, falls back to `linkTapped`. No host message is needed.
- **Images, tables, code:** a figure (or image followed by a `caption`-class paragraph) and its caption are one unit
  (`.nr-unit`, never split over two pages; the image leaves room for the caption); captions are centred, small, muted.
  Table rows are one box (`.nr-table`) and `pre` blocks (`.nr-code`) keep their lines and spaces; both scroll sideways
  inside their own box (touch drag and horizontal wheel scroll the box, not the page). The block contract is unchanged:
  the roles come from `sanitizeBlocks` next to the blocks.

### Page turning and status bar

- **Turn animations** (paged mode): `slide` glides the scroll offset (the page follows the finger). `cover` and `curl`
  (`sheet.ts`) move a viewport-sized layer (`.nr-sheet`) that holds clones of only the blocks (column fragments) on the
  page that moves, over the real view, which is already on the other page; going forward the old page leaves over the
  new one, going back the previous page arrives over the current one. They follow the finger too. `curl` adds a lift
  (perspective), a fold shade and a larger shadow. `fade` and `scroll` animate the view's opacity/offset. `pageTurnSpeed`
  scales the durations (0.55x, 1x, 1.8x). `none` when `reduceMotion` or the web view cannot animate.
- **Tap zones:** `tapAction(x, y, zones, grid, invert)` gives prev, next, menu (`tapCentre`), bookmark or none. `edges`
  is left/right thirds, `sides` halves with a centre strip, `bottom` the bottom half forward and the top's sides back,
  `grid` the nine cells of `tapGrid`, `off` the menu only. In scroll mode prev/next taps are menu taps.
- **Status items** (`STATUS_ITEMS`): `none`, `chapterTitle`, `bookTitle` (`open.book`), `pageChapter` ("4 / 12"),
  `pageBook` ("142 / 356"), `percentBook`, `percentChapter`, `timeLeftChapter`, `timeLeftBook`, `clock`, `battery`
  (`batteryLevel`, empty when unknown). Defaults: header left = chapter title; footer left = page in chapter, centre =
  page in book, right = time left in chapter. In a spread the left slot shows the left page's number, the others the
  right page's. Paged mode puts them in the margins, scroll mode as a quiet bar over the text; both follow the theme's
  muted colour. `showHeader`/`showFooter` turn a bar off.
- **Book pages:** the host sends `open.chapters` (words per chapter in reading order), `open.chapterIndex` and
  `open.chaptersEstimated`. The reader measures words per page on the open chapter (a chapter of three screens or fewer
  keeps the last measure), keeps it while the layout (font, size, margins, window) does not change, and so counts
  `floor(words before / wordsPerPage) + 1` of `ceil(total words / wordsPerPage)`. Numbers show `~` for web novels or
  guessed counts. `position` carries `bookPage`, `bookPages` and `wordsPerPage` so a host can label its scrubber.

### Read aloud

The reader splits the chapter's text blocks into sentences (`Intl.Segmenter` when present, else a regex for
`. ! ? …` and `。！？`; over 400 characters cut at a space). Ids are indexes in the chapter, valid until the next
`open`; `block`/`offset`/`end` are locator offsets, so a host can save the spoken sentence as a locator.

- **iOS, Android (native speech):** send `sentences`, speak them from `start` with the platform engine at `ttsRate`
  and `ttsVoice`, and send `highlight` with each sentence's `id` as it starts (null to clear). The reader highlights
  it and turns or scrolls to keep it in view. At the end of the list, open the next chapter and ask again.
- **Desktop (`engine: 'web'`):** send `speakFrom` (`id` optional: default the visible sentence) and the reader
  speaks with `speechSynthesis`, highlighting as it goes (`ttsSpeaking`, `ttsState`), then posts `ttsChapterEnd`.
  `pause`, `resume`, `stop` control it; `voices` lists the voices. `speakFrom` without `engine` only highlights.


Transport, first that exists: `window.webkit.messageHandlers.novel.postMessage(object)` (iOS);
`window.NovelHost.post(jsonString)` (Android `@JavascriptInterface`); otherwise `window.__TAURI__.event.emit('novel-reader', msg)`
when present, and always a `CustomEvent('novel-reader', {detail: msg})` on `window` (an embedding page or the
desktop shell can listen to it; a host that embeds the reader in an iframe listens on the iframe's window).

## Locator and blocks

`block` is the index of a sanitised block (`data-b` in the DOM; the title header is not a block). `offset` counts
UTF-16 code units of `Block.text`, with each `<br>` as one `\n`. `progression` = characters before / total characters
(images and rules count 0). The current locator is the first fully visible character; restore puts that character at
the top (scroll) or on its page (paged). The reader keeps it across font, size, spacing, margin, mode and window
changes. Hosts store the locator opaquely, and the raw HTML, never the blocks.

Input: tap zones in paged mode (left third prev, right third next, middle `tapCentre`; any tap in scroll mode is
`tapCentre`), keys (arrows, Space/Shift+Space, PageUp/PageDown, Home/End, Esc), wheel and swipe in paged mode.
Text stays real, selectable text; `lang` and `dir` come from the host or the chapter; the page is focusable.

## Tests

Fixtures live in `contracts/fixtures/novels/`: `blocks/*.html` with `blocks/expected.json`, and
`locator/cases.json` (layout-free arithmetic). Every platform that reuses this bundle gets the same blocks by
construction; the fixtures guard the bundle itself.

Layout is not testable in happy-dom. `just novel-reader-browser-check [shots-dir]` runs `test/browser-check.mjs` in headless Chrome (skipped when none; `CHROME=` overrides): goto, restore after settings changes and resizes, line length (`maxWidth`), two columns (pagination: no line across a page edge, every page reachable, `auto`), custom colours at 4.5:1, dim, spacing and weight, `marginV`, hidden images (position kept, the locator never on a hidden image), page turns, optional screenshots. Manual check (open `dist/reader.html` through any static server, e.g.
`npx serve dist`, then in the console):

```js
novelReader.receive({type:'open', chapter:1, title:'Chapter 1', baseUrl:'http://x.test/', html: '<p>'+'Lorem ipsum dolor sit amet. '.repeat(400)+'</p>'.repeat(1)})
novelReader.receive({type:'goto', progression:0.5})
const a = novelReader.reader.currentLocator()
novelReader.receive({type:'settings', settings:{fontSize:26, lineSpacing:1.9, margin:'l'}})  // also resize the window
JSON.stringify(a) === JSON.stringify(novelReader.reader.currentLocator())  // block and offset must match
```

Repeat for `mode: 'scroll'`, `columns: 2` and the themes; check that `position` events arrive
(`addEventListener('novel-reader', e => console.log(e.detail))`).
