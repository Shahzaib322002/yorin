# Shiori Desktop: plan

This is the plan for **Shiori Desktop**, one app for Windows, macOS and Linux. In it you can watch
anime, movies and TV, read manga (and books later), track all of it, discover new titles, download
for offline use and get notified. Social features come later and are opt-in. It is written to be
decision-ready: every choice gives a recommendation and the reason for it, and the choices the user
still has to make are listed under [Open decisions](#13-open-decisions) at the end.

Written 2026-11-29. It builds on `docs/MEDIA_PLAN.md`, `docs/media-runtime.md`,
`docs/media-backup-format.md` (this repo), the extension repo's `docs/ARCHITECTURE.md` and
`docs/MEDIA-HOST.md`, the iOS app (`App/`, `Packages/MangaKit`) and the Android app (`mihon`,
`friends` branch). This is planning only. No desktop code exists yet.

**Stack (chosen by the user):** Tauri 2 (Rust core, web UI) with libmpv for playback.
**Hard rule:** clean, uncluttered, premium. This is the "User feedback" section of `MEDIA_PLAN.md`
carried over to desktop. Rich features go behind tabs, panels, display options and progressive
disclosure. Spacing is generous, accents are few, secondary information appears on hover or on
demand, defaults are sensible and extras are opt-in.

---

## 0. Summary of recommendations

| Topic | Recommendation |
|---|---|
| Shell | Tauri **2.x**, one Rust workspace (`desktop/crates/*`) plus the Tauri app crate (`desktop/src-tauri`). |
| Frontend | **Svelte 5 (runes) + SvelteKit 2 in SPA mode** (`adapter-static`, `ssr = false`), TypeScript, Vite. |
| UI kit | Our own design system on CSS custom properties, with **bits-ui** (headless, accessible) primitives and Lucide icons. Mobile palettes are ported 1:1. |
| IPC | **tauri-specta** (generated `bindings.ts` for typed commands and events), `tauri::ipc::Channel` for streams, and a custom `shiori://` URI scheme for images and pages. |
| JS sources | **rquickjs** (QuickJS-NG). One runtime and context per source, a memory limit and an interrupt-based timeout. It runs the manga host (API level 2) and the media host (mediaApi 1) **unchanged**, with `media-prelude.js` embedded and pinned by SHA-256. |
| HTML for manga host | `scraper` (html5ever + `selectors`) with a Jsoup-extension layer (`:contains`, `:containsOwn`, `:matches`, `:has`, `:eq/:lt/:gt`, `abs:`). Conformance comes from the extension repo's `tests.json` fixtures. |
| Database | SQLite through **sqlx 0.8** (bundled SQLite, WAL). The schema copies iOS: J2K v20 manga tables plus `media_*`, sync and habits tables, with the same names and columns. |
| Backups | `.tachibk` read/write in Rust (prost-style hand-written messages), with the same field plan as iOS/Android (1/2/101, Aniyomi 500–503, Shiori 7700) and golden tests against `docs/media-fixtures/backup`. |
| Sync | The `Shiori Sync` folder format (devices/`<install>`.json, format 3), pointed at iCloud Drive, Dropbox, OneDrive or Syncthing. Media sync follows batch 5. Supabase comes later and only for social. |
| Player | **libmpv** with a native video surface **under** a transparent webview in the player window (macOS, Linux/GTK), and a **synced overlay window** where airspace blocks this (Windows; X11 if needed). **hls.js + the header proxy** is the fallback and drives hover previews. A one-week spike on all three OSes decides this before M2. |
| Media keys | `souvlaki` (SMTC on Windows, MPNowPlayingInfoCenter on macOS, MPRIS on Linux). |
| Downloads | Chapters are saved as **CBZ** (`zip`). Episodes are saved as HLS segments fetched in Rust, then remuxed to **MP4 with an ffmpeg sidecar** (`-c copy`). The queue is persistent and resumable. |
| Trackers | AniList, MAL, Kitsu, MangaUpdates (manga); AniList, MAL, Kitsu, Simkl (anime); Trakt, Simkl (TV/movies). OAuth uses a `shiori://` deep link, with a loopback redirect as the fallback. |
| Books | EPUB through **foliate-js**, PDF through **pdf.js** (pdfjs-dist 5.x), with progress stored per book. |
| Distribution | NSIS + MSI (Windows), DMG (macOS, ad-hoc signed and **not notarized**, since there is no paid account), AppImage + deb (Linux). The Tauri updater serves releases from a public **yorinapp/yorin-desktop** releases repo. |
| Repo | New repo laid out as a future monorepo slice (`desktop/`, `shared/`). Contracts and fixtures are synced by script, the same way the media prelude is today. |
| Social | A compile-time `social` feature, **off** in public builds. It is designed against the existing Supabase contract and evolves later into open profiles, follows and activity. |

---

## 1. Product scope and information architecture

### 1.1 What the app is

| Pillar | v1 (M0–M4) | Later |
|---|---|---|
| Read manga | Library, sources (JS API 2), reader, history, updates, downloads (CBZ), local CBZ/folders | Aidoku (`.aix`, WASM) sources through `wasmtime`, as iOS does with WasmKit |
| Watch anime | Media sources (mediaApi 1, incl. Zangetsu format), AniList metadata, player, AniSkip, tracking | |
| Watch movies & TV | Stremio add-ons (Cinemeta, OpenSubtitles built in), Trakt/Simkl | TMDB "where to watch" (user key) |
| Track | Unified tracking dashboard, two-way sync, forward-only updates with Undo | Stats, recaps (the iOS `Recaps` and `Habits` ported) |
| Discover | AniList trending/season/schedule/recs, Trakt/TMDB recs, "Because you watched/read" | Cross-media recommendations |
| Download | Chapters, episodes, a queue with resume, storage management | Scheduled and auto-downloads of new episodes |
| Notify | New chapters/episodes, airing reminders, download done | |
| Read books | | EPUB/PDF (M5) |
| Social | | Opt-in module (M6), open later |

**Modes:** **Manga · Anime · Movies & TV · Books** (Books hidden until M5). These are the same
modes as mobile, never mixed. The difference on desktop is that the mode lives in the **sidebar**,
not in a chip on each tab. Home and Library can also show an **All** view, a cross-media
"Continue" view that mobile does not have.

### 1.2 Window layout (sidebar first)

```
┌──────────────────────────────────────────────────────────────────────────────────────────┐
│ ● ● ●                         ⌕  Search or jump to…            ⌘K           ⤓ 2   ◐   ⚙  │  ← title bar (custom, draggable)
├───────────────┬──────────────────────────────────────────────────────────────────────────┤
│  SHIORI       │  Library · Anime                         ▤ Grid ▾  ⇅ Recent ▾   ⚲ Filter │
│               │  ─────────────────────────────────────────────────────────────────────── │
│  ⌂ Home       │  Watching  Plan to watch  Completed  On hold  Dropped  + Category        │
│  ▦ Library    │                                                                          │
│  ✦ Discover   │  Continue watching                                                 See all│
│  ⧉ Sources    │  ┌──────────────────┐ ┌──────────────────┐ ┌──────────────────┐          │
│  ⤓ Downloads  │  │  16:9 still       │ │                  │ │                  │          │
│               │  │ ▶ E5 · 12:31 left │ │ E12 · 3:02 left  │ │ Movie · 48 min   │          │
│  MODES        │  │━━━━━━━━━━━━──────│ │━━━━━━━━━━━━━━━━──│ │━━━━━─────────────│          │
│  ▸ Manga      │  └──────────────────┘ └──────────────────┘ └──────────────────┘          │
│  ▸ Anime   ●  │   Frieren S2            Dandadan              Perfect Days              │
│  ▸ Movies & TV│                                                                          │
│  ▹ Books      │  Watching · 14                                                           │
│               │  ┌────┐ ┌────┐ ┌────┐ ┌────┐ ┌────┐ ┌────┐ ┌────┐ ┌────┐                 │
│  CATEGORIES   │  │    │ │    │ │  3 │ │    │ │    │ │    │ │  1 │ │    │                 │
│   Watching    │  │    │ │    │ │new │ │    │ │    │ │    │ │new │ │    │                 │
│   Seasonal    │  └────┘ └────┘ └────┘ └────┘ └────┘ └────┘ └────┘ └────┘                 │
│   Favourites  │  Title   Title   Title   Title   Title   Title   Title   Title           │
│               │                                                                          │
│  ───────────  │                                                                          │
│  ☺ Social     │  (hover a cover → enlarged card: synopsis, next ep, tracker chips, ▶)    │
│               │                                                                          │
│ ▶ Mini player │                                                                          │
│ Frieren E6 ❚❚ │                                                                          │
└───────────────┴──────────────────────────────────────────────────────────────────────────┘
```

- **Sidebar** (collapsible to icons at 64 px, resizable 200–280 px): sections first, then modes,
  then the current mode's library categories (drag to reorder, drop titles on a category to
  move them), then Social (hidden unless enabled). A docked **mini player** sits at the bottom
  while something plays in a closed or popped-out player.
- **Sections:**

| Section | Content |
|---|---|
| **Home** | Per mode, or All: Continue (watching + reading, by recency), New episodes/chapters, Airing today, Up next from trackers, Recommendations. Sections are cards, at most 6 rows by default; "Edit Home" hides or reorders them. |
| **Library** | The mobile library: categories, filters, sort, display (grid/list/compact), multi-select, smart categories. For media: Continue watching, New episodes, Airing this week, then status categories. For Movies & TV: a Shows / Movies segment. |
| **Discover** | Hero carousel, Trending, This season, Schedule (week strip + timeline), Because you watched/read, genres, per-source rows; "Edit Discover". |
| **Sources** | Manga extensions, media sources and Stremio add-ons in one place (segments: Sources · Add-ons · Repos), plus browse/search inside a source. |
| **Downloads** | Queue (drag to reorder, pause/resume), finished, storage per title, cleanup rules. |
| **History** | Lives under Home → "History" (a `⌘Y` shortcut), not in the sidebar, to keep it short. |
| **Social** | Later (M6). |
| **Settings** | Its own window on macOS (`⌘,`) and a full-page route on Windows/Linux. Top-level groups: General, Appearance, Library, Reader, **Anime, Movies & TV** (player, subtitles, sources, playback flow), Tracking, Downloads, Notifications, Sync & Backup, Advanced. This matches the approved mobile layout. |

### 1.3 Command palette (`⌘K` / `Ctrl+K`)

One fuzzy palette (bits-ui `Command`) over:

- **Navigate:** sections, modes, settings pages ("subtitle style", "trackers").
- **Library:** titles across all modes. Enter opens, `⌘Enter` resumes (plays/reads), `⌥Enter`
  opens in a new window.
- **Search:** "Search *frieren* in all sources", "…in ExampleAnime", "…on AniList".
- **Actions:** "Update library", "Back up now", "Pause downloads", "Toggle incognito", "Import
  backup…", "Add Stremio add-on…".
- **Player/reader context:** "Next episode", "Subtitle delay +100 ms", "Switch to dub", "Reader:
  long strip".

Recent items and commands are shown first. Prefixes: `>` for commands, `@` for sources, `#` for
categories. Ranking uses a port of the iOS `FuzzySearch`.

### 1.4 Keyboard map

All shortcuts can be remapped in Settings › Keyboard. On Windows and Linux, `⌘` is `Ctrl`.

| Scope | Keys |
|---|---|
| Global | `⌘K` palette · `⌘F` search in view · `⌘1…5` sections · `⌥1…4` modes · `⌘[`/`⌘]` back/forward · `⌘,` settings · `⌘R` refresh/update · `⌘Y` history · `⌘⇧D` downloads · `⌘\` toggle sidebar · `⌘⇧I` incognito |
| Lists/grids | Arrows move · `Enter` open · `Space` Quick Look (large hover card) · `⌘A` select all · `⇧`-click range · `⌘`-click toggle · `M` mark read/watched · `C` set category · `Del` remove from library (Undo toast) |
| Show/manga page | `P`/`Enter` resume · `T` tracking panel · `1…4` tabs (Episodes/Cast/Relations/Details) · `/` filter episodes |
| Player | `Space`/`K` play-pause · `←/→` ±5 s (`⇧` ±30 s, `J/L` ±10 s) · `↑/↓` volume · `F` fullscreen · `Esc` exit fullscreen/close panel · `M` mute · `S` skip segment · `N`/`⇧N` next/previous episode · `C` subtitles on/off · `V` cycle subtitle track · `A` cycle audio · `[`/`]` speed −/+ · `Z`/`X` subtitle delay −/+ 100 ms · `,`/`.` frame step (paused) · `I` stats overlay · `⌘⇧M` mini player · `⌘⇧P` picture-in-picture/pop out · `0…9` seek to 0–90% · `E` episode panel |
| Reader | `←/→` or `A/D` page (direction-aware) · `Space`/`⇧Space` scroll-page in strip · `↑/↓` smooth scroll · `Home`/`End` first/last page · `⌘+`/`⌘−`/`⌘0` zoom · `F` fullscreen · `R` cycle mode (paged/spread/strip) · `G` go to page · `B` bookmark page · `[`/`]` previous/next chapter · `Tab` toggle UI · `Esc` close |

### 1.5 Multi-window

| Window | Behaviour |
|---|---|
| **Main** | Sidebar shell. Size, position and maximised state are restored (`tauri-plugin-window-state`). |
| **Player** | Opens inside the main window by default (a full-bleed route). `⌘⇧P` pops it out into its own window. Only one player is active at a time, and opening a second one asks before replacing it. |
| **Reader** | Like the player: in-window by default, pop-out on request. Several readers may be open (comparing chapters, reading while watching). |
| **Mini player** | A 320×180 card in a corner of the main window (drag to another corner) while the app is browsed; hover shows play/pause, seek, next, expand, pop out and close. Video keeps playing (built: `desktop/leftovers`; with mpv the native surface moves into the card and the shell gets a transparent hole there). The always-on-top window is the pop-out. |
| **Settings** | Separate window on macOS (platform convention), a route elsewhere. |
| **Challenge WebView** | A visible window for Cloudflare/captcha that the **user** solves (never automated). Cookies and UA are copied to the Rust cookie store afterwards. |
| **Title in new window** | `⌥Enter` or the context menu opens a show/manga page in a secondary window (for split work). |

Windows share state through the Rust core, which is the source of truth, and receive changes as
events. There is no frontend-to-frontend syncing.

### 1.6 Tray / menu bar

- **macOS:** a menu bar extra (optional, off by default) with Now Playing, play/pause/next, "New
  episodes (3)", Update library, Downloads, Quit. The full native app menu (File, Edit, View,
  Playback, Go, Window, Help) carries every shortcut, as a premium Mac app should.
- **Windows/Linux:** a tray icon with the same menu. "Close to tray" is a setting, off by default,
  and is offered when downloads are running.
- Autostart (`tauri-plugin-autostart`) is opt-in, for background update checks.

### 1.7 Notifications

`tauri-plugin-notification` delivers native toasts (Windows Action Center, macOS Notification
Center, libnotify).

| Event | Default | Action |
|---|---|---|
| New chapters in library (update job) | on, grouped ("3 new chapters in 2 series") | Opens Updates |
| New episode available on your source | on | "Watch" opens the player |
| Airing reminder (AniList schedule, "Remind me") | per title | At air time + source delay setting |
| Download finished / failed | on when the app is in the background | |
| Tracker sync failed | in-app only (a sidebar badge) | |
| App update ready | in-app pill | "Restart to update" |

Background checks run while the app or tray is alive, on a schedule (default every 6 h, as the
library update on mobile does). We don't ship an OS background service in v1, so we never need
LaunchAgents or Windows services.

### 1.8 Drag and drop import

Drop onto the window:

- `.tachibk` / `.proto.gz`: the restore sheet (preview counts, choose manga/media/settings).
- `.cbz` / `.zip` / folders of images: added to the Local manga source.
- `.epub` / `.pdf` (M5): Books.
- `.srt` / `.ass` / `.vtt` onto the player: loaded as a subtitle track.
- A URL (source page, AniList/MAL link, Stremio manifest URL `…/manifest.json`): routed to the
  matching source, title or add-on dialog.
- Drag a cover out to save the image. Drag a title onto a sidebar category to move it.

### 1.9 Onboarding

A first-run flow of 4 short pages, skippable, in the style of the mobile "What's new" showcase.

1. Welcome and mode picker ("What do you want here?": manga / anime / movies & TV; this sets the
   visible modes).
2. **Bring your library:** import a `.tachibk` from a phone, point at the `Shiori Sync` folder, or
   start fresh.
3. **Sources:** add the default manga repo and the media repo (one click each, with what they are
   and the "unverified" explanation), plus Stremio defaults.
4. **Track:** log in to AniList / MAL / Trakt (optional), then offer "Track your library".

Every empty state offers a next step.

### 1.10 Accessibility

- Full keyboard operation, a visible focus ring (2 px accent, offset), and a roving tabindex in
  grids.
- Screen readers: bits-ui primitives are ARIA-complete, and every badge has a text label ("3 new
  episodes", "Synced with AniList"). Webview a11y reaches the OS (WebView2 UIA, WKWebView AX,
  WebKitGTK ATK).
- Follows OS **reduced motion**, **reduced transparency** (falls back to solid surfaces) and
  **high contrast / forced colors** (Windows). Text scale works through a root font-size setting
  (90–130%) and also respects the webview zoom.
- Pointer targets are at least 32 px on desktop, 40 px in the player.
- Subtitles support size, outline, background and position presets (the mobile style preview).

### 1.11 Theming

- **Palettes are ported 1:1 from `App/Theme/AppTheme.swift`**: White/Dark (Tachiyomi), Aidoku,
  Spring blossom/Midnight dusk, Strawberry daiquiri/Chocolate strawberries, Teal & turquoise/Sapphire
  dusk, Lavender/Violet, Tokyo light/Tokyo night, Tako, Blue Tako, Yang/Yin, Lime time/Flat lime,
  Yotsuba. Each `Palette(primary, secondary, onPrimary, background, onSurface)` becomes a set of CSS
  variables. Surfaces and elevations are derived the same way as `Palette.surface`.
- The JSON of palettes lives in `shared/design/palettes.json`, generated once from the Swift
  source, so all three apps can converge on it.
- Theme mode: System / Light / Dark, plus an optional **pure black** for OLED.
- Accent use is minimal: the primary colour appears on the current selection, primary buttons,
  progress and focus, and almost nowhere else.
- Typography: the system UI font (SF Pro on macOS via `-apple-system`, Segoe UI Variable on
  Windows, Inter as a bundled fallback on Linux). The type scale is 12/13/15/17/22/28/34. Numbers
  use tabular digits.
- Platform touches: vibrancy/mica behind the sidebar where available (`window-vibrancy` crate:
  macOS `NSVisualEffectView` sidebar material, Windows 11 Mica), with a solid fallback. On macOS
  the traffic lights sit inset in the custom title bar. Windows uses its own caption buttons; Linux
  can use native decorations.

### 1.12 What makes it feel premium

These are the desktop patterns, each with a concrete rule:

1. **Hover previews.** After 400 ms on a cover, the card grows to a larger card (synopsis 3
   lines, next episode/chapter, tracker chip, Play/Read buttons) without shifting the grid. In
   Anime/TV with "Hover trailers" on (off by default), a muted 16:9 trailer or episode still plays
   through hls.js after 1.2 s.
2. **Split views.** Library + detail side by side above 1400 px (the iPad `LibrarySplit` idea).
   The detail opens in a resizable right pane, `Esc` closes it, and double-click opens it full.
3. **Density.** Comfortable / Cozy / Compact per view (cover sizes 180 / 150 / 120 px, list row
   heights 72 / 56 / 40). Compact is for list power users, Comfortable is the default.
4. **Motion.** Durations are 120–240 ms and spring-like for panels. Shared-element transitions
   (cover → show page header) use the View Transitions API where the engine supports it (WebView2,
   WKWebView on macOS 15+), with a crossfade elsewhere. Lists never animate layout on every update.
   Everything honours reduced motion.
5. **Instant feel.** Optimistic updates (mark watched, move category) with an Undo toast. Skeletons
   only after 150 ms. Images are decoded off the main thread and shown with a 120 ms fade, never a
   pop.
6. **Dynamic colour.** The show page samples its banner (in Rust: `image` + a k-means/median-cut
   palette) and tints a blurred page background, as approved for the Zangetsu-style page.
7. **Context menus everywhere** (native-looking, our component): right-click on any title, episode,
   chapter, source or download.
8. **Never cluttered.** One primary action per surface. Secondary info appears on hover, in
   tooltips, in panels and in display options. Settings use progressive disclosure ("Advanced" is
   collapsed).
9. **Quiet chrome.** No permanent toolbars in the player or reader. Controls fade after 2.5 s of no
   pointer movement, and the cursor hides with them.
10. **Performance budgets** (§2.13).

---

## 2. Architecture

### 2.1 Overview

```
┌──────────────────────────── Webview (Svelte 5 SPA) ────────────────────────────┐
│  routes: home · library · discover · sources · downloads · title · player ·   │
│          reader · settings · social(later)                                    │
│  design system · TanStack Query (server state) · rune stores (UI state)       │
│  bindings.ts (tauri-specta: commands + events, generated)                     │
└───────▲──────────────────────────────▲──────────────────────────▲────────────┘
        │ invoke / events              │ Channel<T> streams       │ shiori:// (images, pages,
        │                              │ (progress, player time)  │ proxied HLS for hls.js)
┌───────┴──────────────────────────────┴──────────────────────────┴────────────┐
│                         src-tauri (app crate)                                 │
│  commands/* · windows · tray · menu · deep links · updater · notifications    │
├──────────────────────────────────────────────────────────────────────────────┤
│ shiori-core      models, ids, chapter recognition, title matching            │
│ shiori-db        sqlx SQLite, migrations (J2K v20 + media_* + sync)           │
│ shiori-net       reqwest client, cookie jar, UA, rate limits, network guard   │
│ shiori-js        rquickjs runtime pool, timers, interrupt/memory limits       │
│ shiori-manga-src host API 2 (__host), HTML (scraper + Jsoup ext), repos       │
│ shiori-media-src mediaApi 1 (__mediaHost), media-prelude.js, repos            │
│ shiori-stremio   add-on client (catalog/meta/stream/subtitles)                │
│ shiori-media-core pure logic: HLS parse, skip, progress policy, ranker, map   │
│ shiori-metadata  AniList, ani.zip, Cinemeta, TMDB, AniSkip, OpenSubtitles     │
│ shiori-trackers  AniList, MAL, Kitsu, MangaUpdates, Trakt, Simkl + queue      │
│ shiori-backup    .tachibk read/write (1/2/101, 500–503, 7700)                 │
│ shiori-sync      Shiori Sync folder (format 3), media sync file (later)       │
│ shiori-downloads queue, CBZ, HLS fetch + ffmpeg remux, resume                 │
│ shiori-player    libmpv wrapper, video surface per OS, media controls         │
│ shiori-proxy     loopback HTTP proxy: stream headers for hls.js and mpv       │
│ shiori-local     local manga/books import (CBZ/folders/EPUB/PDF metadata)     │
│ shiori-social    (feature "social", off by default) Supabase REST client      │
└──────────────────────────────────────────────────────────────────────────────┘
```

**Principle:** the Rust core owns every piece of state that matters (DB, network, sources, player,
downloads). The webview is a view and holds no secrets. It cannot reach the network for source
traffic; all of it goes through Rust, so the network guard and cookie rules apply.

### 2.2 Crate and library choices

Versions are those known as of mid-2026. M0 pins exact versions in `Cargo.lock` / `pnpm-lock.yaml`.

| Need | Choice | Notes |
|---|---|---|
| App shell | `tauri` 2.x (≥ 2.5), `tauri-build` 2.x | Multi-window, custom protocols, capabilities |
| Plugins | `tauri-plugin-updater`, `-notification`, `-deep-link`, `-single-instance` (with deep-link forwarding), `-window-state`, `-dialog`, `-fs` (scoped), `-opener`, `-global-shortcut` (media keys fallback), `-autostart`, `-positioner`, `-clipboard-manager`, `-os`, `-log`, `-process` (relaunch after update), `-shell` (ffmpeg sidecar only) | All official 2.x |
| Typed IPC | `specta` 2.0.0-rc, `tauri-specta` 2.0.0-rc (with `typescript` feature) | Generates `src/lib/bindings.ts` in debug builds; CI fails if it is stale |
| Async | `tokio` 1.x (Tauri's runtime) | |
| JS engine | `rquickjs` 0.9.x (QuickJS-NG), features `futures`, `loader`, `macro`, `classes` | §2.3 |
| HTML | `scraper` 0.2x (html5ever + selectors); `ego-tree` arena handles | Jsoup ext selectors in our code |
| HTTP | `reqwest` 0.12 (`rustls-tls`, `gzip`, `brotli`, `zstd`, `cookies`, `stream`), `reqwest_cookie_store` + `cookie_store` 0.21 | One shared jar, persisted to disk encrypted at rest (secret in keyring) |
| DNS guard | `hickory-resolver` 0.25 behind `reqwest::dns::Resolve` | Refuses private/loopback/CGNAT/link-local after resolution (the `MediaNetworkGuard` rules) |
| Rate limit | `governor` 0.8+ | Per source host, as `__host.http` `rateLimit` asks |
| DB | **`rusqlite`** (bundled SQLite) — chosen over `sqlx` in M0: synchronous and cheap behind `spawn_blocking`, no build-time database or `.sqlx/` data, and a GRDB-compatible migrator (`grdb_migrations`) in a few lines | WAL, `foreign_keys=ON`, FTS5 for library search (a `v900+` migration with M1 search) |
| Protobuf | `prost` 0.13/0.14 with **hand-written** message structs (or `quick-protobuf`) | Hand-written to control field order and pass-through, matching `Protobuf.swift` |
| Gzip | `flate2` 1.x (`zlib-rs` backend) | Streaming encode/decode, so a backup is never held 3× in memory |
| Crypto | `md-5`, `sha2`, `aes` 0.8 + `cbc` 0.1 + `ctr` 0.9 + `ecb` 0.1, `base64` 0.22 | `__mediaHost.aes`, source ids, sync keys |
| HLS | `m3u8-rs` 6.x | Master/media playlists for downloads and quality lists |
| Archives | `zip` 2.x+ | CBZ write/read; `ComicInfo.xml` written like Mihon |
| Images | `image` 0.25 (+ `fast_image_resize` 5) | Thumbnails, palette sampling, descramble/tile transforms (`getImageTransform`) |
| Secrets | `keyring` 3.x | Keychain / Windows Credential Manager / Secret Service: tracker tokens, source secrets, Stremio keyed URLs |
| OAuth | `oauth2` 5.x (PKCE), `tauri-plugin-oauth` 2 (loopback fallback) | §2.8 |
| Player | `libmpv2` 4.x (or a thin `bindgen` over `client.h`/`render.h`) | §3 |
| Media controls | `souvlaki` 0.8 | SMTC / MPNowPlaying / MPRIS |
| File watch | `notify` 8.x | Sync folder changes |
| Window effects | `window-vibrancy` 0.6 | Mica / NSVisualEffect |
| Logging | `tracing` + `tracing-subscriber` + `tauri-plugin-log` | Per-source log targets, like `extension.<pkg>` on iOS |
| Errors | `thiserror` 2, `anyhow` (app crate only) | Typed errors cross IPC as tagged enums |
| WASM (later) | `wasmtime` | Aidoku `.aix` sources (the iOS AixRuntime equivalent) |

Frontend (pnpm workspace):

| Need | Choice |
|---|---|
| Framework | `svelte` 5.x, `@sveltejs/kit` 2.x, `@sveltejs/adapter-static`, `vite` 6/7, `typescript` 5.x |
| Headless UI | `bits-ui` 2.x (Dialog, Popover, Menu, ContextMenu, Command, Tabs, Slider, Tooltip, Select) |
| Server state | `@tanstack/svelte-query` 5+ over tauri-specta commands |
| Virtualisation | `@tanstack/svelte-virtual` 3 (grids, episode lists, long strip) |
| Toasts | `svelte-sonner` |
| Keys | `tinykeys` + our scope stack (palette > dialog > player > page) |
| Icons | `lucide-svelte` (one stroke family; custom SVGs for tracker logos) |
| i18n | `@inlang/paraglide-js` 2 (compile-time, typed, tree-shaken); English first |
| Players | `hls.js` 1.6 (fallback/previews) |
| Books | `foliate-js` (git-pinned), `pdfjs-dist` 5.x |
| Tests | `vitest`, `@testing-library/svelte`, Playwright for E2E via `tauri-driver` (Windows/Linux) |
| Lint | `eslint` + `eslint-plugin-svelte`, `prettier`, `svelte-check` |

### 2.3 Sources runtime: embedded JS engine

Both contracts must run **unchanged**:

- **Manga host API level 2** (`__host`: `http`, `parseHtml` returning `HostElement`, `prefGet/Set`,
  `evaluate`, `md5`, `sha256`, `base64*`, `log`, `webview`). The scripts are esbuild IIFEs defining
  `__extension`. They get only ECMAScript built-ins and `__host`.
- **Media host mediaApi 1** (`__mediaHost`: `apiLevel`, `http`, `setTimer`/`clearTimer`, `aes`,
  `log`, optional `parseHtml`). Load order: `__SOURCE_ID`, `__settings`, then `media-prelude.js`
  (SHA-256 must equal `sdk/media/media-prelude.sha256`), then the script, then
  `__mediaRuntime.describe()` and `invoke(method, argsJSON, cb)`.

| Option | Pros | Cons | Verdict |
|---|---|---|---|
| **rquickjs (QuickJS-NG)** | Small (~1–2 MB), starts in about 1 ms per context, ES2023, Promises and async jobs, memory limit and interrupt handler (hard timeouts), safe Rust bindings with classes (needed for `HostElement`). **The Android app already runs these same scripts on QuickJS**, so engine quirks are already shaken out, and the SDK documents QuickJS as the `evaluate` engine. | C engine, so we audit `unsafe` boundaries; no JIT (fine: scripts are I/O-bound). | **Recommended** |
| Boa (`boa_engine` 0.20/0.21) | Pure Rust, memory-safe | Slower (noticeable on crypto-heavy key unpacking such as MegaPlay AES or packer `unpackJs`), conformance still has gaps, async job integration is less mature, and no other app of ours runs it, so it would be a third engine with new quirks | Reject; keep as a "pure Rust" fallback idea |
| Hidden webview / Web Worker in the Tauri webview | A real browser engine (JIT, full ES) | Three different engines per OS (WebView2/WKWebView/WebKitGTK); scripts would get `fetch`/DOM unless carefully stripped, which breaks the "only `__host`" sandbox and the network guard; every `http` call is an IPC round trip; lifetime tied to a window; background update jobs need a window | Reject for running sources. **Use only for `__host.webview` (level 2 `runWebView`)**, which needs a real browser anyway |
| `deno_core` (V8) | Fast, full ES | +30–40 MB, heavy build, overkill | Reject |

Design of `shiori-js`:

- **One `rquickjs::Runtime` + `Context` per source.** Contexts are never shared between sources or
  between manga and media, as both host docs require. Each source runs on its own async task with
  an `AsyncRuntime`. A memory limit applies per runtime (64 MB default) and the stack is limited.
- **Timeouts:** an interrupt handler checks a deadline: 60 s per call, 90 s for `getVideoSources`
  (the iOS `MediaSourceHost.Configuration`). Cancellation, for example leaving a screen, sets the
  same flag.
- **Bridges** are implemented in Rust as async host functions. `http` hands the request to
  `shiori-net` and calls the callback exactly once. `setTimer`/`clearTimer` use the tokio timer and
  run in the context's job queue. `aes` uses RustCrypto (CBC/CTR/ECB as the iOS `MediaAES`).
- **`parseHtml`:** parse with html5ever into an arena, keyed by a `DocId` scoped to the call. The
  arena is freed when the call ends. `HostElement` is a JS class holding `(DocId, NodeId)` with the
  26 methods of `host.ts`. Selector support is `selectors` plus Jsoup's extensions (`:contains`,
  `:containsOwn`, `:matches`, `:matchesOwn`, `:has`, `:not`, `:eq/:lt/:gt`, `:matchText`,
  `[attr~=regex]`, `abs:` attributes). Class matching is **case-insensitive** to match Jsoup/
  SwiftSoup (the documented difference from the Node harness). Text normalisation follows the
  SwiftSoup rules listed in `ARCHITECTURE.md`.
- **`evaluate(script)`:** a fresh, empty QuickJS context (exactly upstream's model), with a 5 s
  interrupt.
- **`prefGet/prefSet`:** JSON per (source id, key) in the `source_prefs` table. Secrets go to the
  keyring.
- **The prelude** is `include_str!`-embedded from `shared/contracts/media/media-prelude.js` with the
  `.sha256` pin. A unit test checks the pin, and also checks the sibling extensions checkout when
  present (as `MediaPreludeTests` does). A `scripts/sync-media-prelude.sh` copies it, the same way
  iOS does.
- **Repos:** the manga `index.json` (Tachiyomi `index.min.json` shape) and the media `media.json`
  (strict sha256) plus Zangetsu `{sources:[…]}` (trust on first use, semver, "Unverified" badge).
  Source ids: manga = Kotlin `generateId` (`md5("<name>/<lang>/<versionId>")`, first 8 bytes, sign
  bit cleared); media = `md5("<repo URL>|<id>")`, first 8 bytes, positive `i64`. These are ported
  with the same tests as `SourceID.swift` / `MediaSourceID`. Installed scripts are re-hashed at
  launch, and a changed file lands in "Broken".
- **Conformance:** a Rust test runner reads each extension's `tests.json` (manga and `media`
  cases) and its fixtures, through a fixture transport using the same URL matching as the iOS
  `ExtensionConformanceTests` and the Node harness. A copy of the cases lives in
  `desktop/crates/*/tests/fixtures`, refreshed by script. **This is the gate for M1 and M2.**

### 2.4 Networking, challenges, proxy

- **`shiori-net`:** one `reqwest::Client` with the shared cookie jar, Brotli/gzip and HTTP/2. The
  default UA is the platform browser UA (Chrome-like on Windows/Linux, Safari-like on macOS),
  recorded per host when a challenge WebView passed. The rules of `URLSessionMediaTransport` apply:
  `timeoutMs` default 20 s and capped at 60 s, lower-cased headers, `setCookie[]`, a 20 MB body cap,
  base64 responses and redirect control.
- **Network guard:** URL check, then a resolver that drops private, loopback, CGNAT, link-local,
  multicast, `localhost`, `.local`, `.lan` and `.internal` addresses, then a check on every redirect
  hop. This applies to **sources only**. User-configured targets such as a LAN Komga/Kavita server
  (later) use a separate client.
- **Challenge flow (house rule: never bypass Cloudflare/captcha).** When a manga response is a
  challenge, or a media call fails with `challenge: <host> …`, the UI shows a calm inline banner:
  "*ExampleAnime* wants you to confirm you're human · Open". "Open" shows the **visible** challenge
  window (a Tauri `WebviewWindow` on `https://<host>/` with the recorded UA). After the user passes
  it, the window's cookies for that host are copied into the Rust jar (via the webview cookie APIs:
  `ICoreWebView2CookieManager`, `WKHTTPCookieStore`, `WebKitCookieManager`; recent Tauri 2.x releases expose
  `Webview::cookies_for_url`, to be confirmed at M0) together with the UA, and the call is retried. There are no headless
  solvers and no automatic clicking.
- **`__host.webview` (`runWebView`, API level 2):** a hidden `WebviewWindow` loads the page and
  returns the requested data. It is only allowed for sources that declare it, and it shows the
  window if it hits a challenge.
- **`shiori-proxy` (loopback header proxy):** `127.0.0.1:<random port>`, with per-stream tokens in
  the path (`/s/<token>/…`) so nothing else can use it. It adds each stream's headers
  (Referer/Origin/UA/cookies) to the playlist, segments, keys and subtitles, and rewrites playlist
  URIs to itself. This is the iOS `LoopbackProxy` design. It is used by hls.js always, and by mpv
  only when needed: mpv can take `http-header-fields` + `user-agent` + `referrer` directly, so it
  usually goes straight to the CDN. It is bound to loopback only, and the token expires when
  playback ends.

### 2.5 Database

- **SQLite at** `<app data>/shiori.db` (`%APPDATA%\app.shiori.desktop`, `~/Library/Application
  Support/app.shiori.desktop`, `~/.local/share/app.shiori.desktop`), in WAL mode.
- **Schema = iOS schema**, so queries, backups and future shared fixtures line up:
  - J2K v20 manga tables (`mangas`, `chapters`, `categories`, `mangas_categories`, `history`,
    `manga_sync`), the same names and columns as `Schema.swift` (`v1-j2k-20`);
  - `sources`, `manga_custom_info` (v2/v3);
  - sync tables `sync_changes`, `sync_flags` and per-field change times (v4–v7);
  - habits `chapter_finishes`, `reading_days`;
  - media tables `media`, `media_external_id`, `media_episode`, `media_history`,
    `media_category`, `media_categories`, `media_track`, `stremio_addon`, `media_source_repo`,
    `media_mapping` (`v100-media-core`, `v101-media-sources`).
  - Desktop-only additions get a **`v900+`** namespace (`v900-desktop-downloads`,
    `v901-notifications`, `v902-books`), so iOS migrations (v1–v8xx) never collide.
- **Migration names mirror GRDB's identifiers.** The SQL is copied from Swift by a script
  (`scripts/export-schema.swift` → `shared/schema/*.sql`), so the schema has one source until the
  monorepo can own it.
- **Repository layer** (`shiori-db`) uses typed queries per domain (`library`, `chapters`,
  `media`, `episodes`, `history`, `tracks`, `downloads`). Recents and Updates merge manga and media
  in code with two queries, as on iOS.
- **Change feed:** after each write transaction, the repo emits `DbChanged { tables }` to the
  frontend. Query keys invalidate by table, which keeps every window consistent.

### 2.6 Backups (`.tachibk`)

- **Read:** stock Mihon, Tachiyomi, J2K and Shiori iOS/Android backups. Aniyomi current layout
  (500 = false → 501–503) and old layout (3/4/103 when 500 is absent or true). Unknown fields are
  ignored.
- **Write**, exactly per `docs/media-backup-format.md`:
  - fields 1/2/101 are byte-identical to the existing encoder, so a media-free backup equals the
    iOS output;
  - `500 = false` only when 501–503 are present;
  - **never** write 3/4/103/504/506;
  - `BackupAnime` 7700–7703 (kind, external ids sorted by provider, year, Stremio ref);
    `BackupEpisode` 7700 season;
  - top-level 7700 `ShioriExtras` with `formatVersion=1`, **`appId = "shiori-desktop"`** (a new
    value; both mobile apps must accept any string), Stremio add-ons, media repos and settings;
  - lean episodes by default (only those with state), with the `fullEpisodeLists` option;
  - position fields 6/16 in **milliseconds**;
  - tracker ids 1/2/3/101 and Trakt **7701**.
- **Restore rules:** identical to mobile (match on (source, url); seen OR; higher position unless
  seen; latest history; tracks upsert; add-ons and repos union; seasons remapped).
- **Streaming:** `flate2` streaming plus an entry-at-a-time protobuf reader/writer. A 400-entry ×
  24-episode backup must stay under 50 MB RSS.
- **Golden tests:** decode `docs/media-fixtures/backup/media_compat_{small,large}.tachibk` and
  compare against `media_compat_expected.json` (uncompressed sha256, `mangaOnlySha256`, counts,
  full entries). Re-encode and compare bytes. Desktop-made fixtures go to
  `shared/fixtures/backup/desktop_*.tachibk` for iOS/Android to decode.
- **Auto backups:** daily to `<data>/backups`, keeping 7 (setting). "Back up now" is in the
  palette.

### 2.7 Sync with phones

| Path | When | How |
|---|---|---|
| **Backups** | M1 | Import/export `.tachibk`, with drag-and-drop import. Works with every app (Shiori iOS/Android, Mihon, Aniyomi). |
| **Shiori Sync folder** | M4 | Implements `MangaSync` format **3**: `<folder>/Shiori Sync/devices/<installID>.json(.gz)` and `covers/<name>.jpg`. Each device writes only its own file; `minReader` is honoured; per-field change times and merge rules follow `SyncMerge.swift`/`SyncPosition.swift`; "Continue at 12:31 · iPhone" device attribution. The user picks the folder: macOS iCloud Drive (`~/Library/Mobile Documents/com~apple~CloudDocs`), iCloud for Windows (`%USERPROFILE%\iCloudDrive`), Dropbox, OneDrive or Syncthing. A `notify` watcher triggers a sync. Placeholders (`.<name>.icloud`) are skipped and counted as pending, as on iOS. |
| **Media sync** | M4, after iOS batch 5 lands | The planned `Shiori Sync/media/<install>.json.gz` and `media_sync_changes`. Desktop implements the same spec as soon as iOS defines it. Until then, media moves by backup. |
| **Supabase sync** | Later (with social) | An opt-in account. Not needed for the core app; folder sync stays the default and is private by design. |

The format is folder-agnostic, so the desktop app needs no iCloud APIs, which matters because
there is no paid Apple account. Android has no folder sync today; adding it to Android would close
the loop for Windows + Android users (out of scope here, noted as a follow-up).

### 2.8 Trackers

| Tracker | Media | Auth on desktop | Notes |
|---|---|---|---|
| AniList | manga + anime | OAuth (implicit/code) → redirect `shiori://anilist-auth` | GraphQL; Discover, schedule, recs, cast, relations |
| MyAnimeList | manga + anime | OAuth2 **PKCE** (`plain` challenge, as MAL requires) → `shiori://mal-auth` | |
| Kitsu | manga + anime | Password grant (as mobile) | |
| MangaUpdates | manga | Username/password session | |
| Trakt | TV + movies | **PKCE** (the user's Trakt app issues no client secret) → `shiori://trakt-auth` deep link, loopback fallback; register that redirect on the Trakt app | Scrobble start/pause/stop, history, watchlist, ratings, progress |
| Simkl | anime + TV + movies | **PIN flow** (made for devices) | |
| Later | Shikimori, Bangumi, Komga/Kavita/Suwayomi (Mihon parity) | | Mihon's tracker list is the parity target |

- **Redirects:** `tauri-plugin-deep-link` registers `shiori://`. On Windows and Linux this happens
  at install or at runtime (the NSIS/MSI and the `.desktop` file). On macOS it uses
  `CFBundleURLTypes`, which works unsigned. `tauri-plugin-single-instance` forwards the URL to the
  running app. **M3 uses the loopback for every browser login** (see M3 status). **Fallback:** a loopback redirect `http://127.0.0.1:<fixed port>/callback`
  (`tauri-plugin-oauth`) for trackers that refuse custom schemes or when scheme registration
  failed.
- **Client ids:** each tracker needs a client registered with the desktop redirect. Whether we
  reuse the mobile client ids (add a redirect) or register "Shiori Desktop" clients is decision D6.
  Tokens go in the keyring and never reach the webview.
- **Behaviour = mobile:** only forward, retry queue offline, chips "[AL] Watching · 5/28 · ★8 ✓"
  with synced/syncing/queued/failed states, a toast with Undo, two-way pull on opening a detail
  page, the "tracker is ahead" prompt, and status rules (first episode → Watching + start date,
  last → Completed + finish date, rewatch → Rewatching). Watched = 90% or the AniSkip ED start
  (75/85/90 setting).

### 2.9 Downloads engine

- **Queue:** a persistent `download_queue` table (v900), priorities, drag reorder, per-source
  concurrency (default 2 per source, 4 global), pause/resume all, auto-retry with backoff, and
  "only on unmetered" (Windows metered connection API; otherwise ignored).
- **Chapters → CBZ:** fetch pages through the source (headers, `getImageRequest`,
  `getImageTransform` descramble applied in Rust), write `NNN.ext` into a `.tmp` zip, add a Mihon
  `ComicInfo.xml`, then rename atomically. The layout mirrors Mihon:
  `<root>/<source name>/<manga title>/<chapter name>.cbz`, so a downloads folder can move between
  Shiori Desktop and Mihon/Shiori Android. Resume works per page (the `.tmp` dir is kept until the
  zip is final).
- **Episodes → MP4:**
  - **HLS:** resolve the chosen variant (`m3u8-rs`), fetch segments in Rust with the stream
    headers (resumable: segment index in DB, segment files in `.parts/`), decrypt AES-128 segments
    as needed, then **remux with ffmpeg** (`-c copy`, concat demuxer) to `.mp4`. Use `.mkv` when the
    codecs or subtitles need it. Soft subtitles are downloaded alongside as `.vtt`/`.ass` and also
    muxed into MKV when chosen.
  - **MP4/MKV direct:** HTTP range download with resume.
  - **Why not mpv `stream-record`?** It cannot resume, it needs playback running, and its output is
    less predictable. ffmpeg runs as a **sidecar binary** (`tauri-plugin-shell` `externalBin`), an
    LGPL build, not linked.
  - Layout: `<root>/Anime/<title>/S01E05 - <name>.mp4`, plus a `shiori.json` sidecar for re-import.
- **Offline playback:** the player prefers a downloaded file. Positions and tracking still update
  (the tracker queue syncs later).
- **Storage:** per-title size, "delete after watched/read" rules, and a cap with
  oldest-watched-first cleanup.

### 2.10 Updates and notifications pipeline

- **Library update job** (manga): the iOS `LibraryUpdater` rules ported (skip completed,
  release-rhythm-aware intervals, per-source throttling). It runs in Rust on a schedule and from
  `⌘R`, with progress on a Channel.
- **Episode job:** per mapped source plus AniList airing schedule plus Trakt progress (TV)
  (MEDIA_PLAN batch 4 rules: "Upcoming: E12 in 2d 4h").
- Results go to the `updates` views and to notifications (§1.7). Per-title notification mutes
  live in the context menu.

### 2.11 Frontend

**Svelte 5 + SvelteKit 2 (SPA) is recommended over React + TanStack Router.**

| Criterion | Svelte 5 | React 19 + TanStack |
|---|---|---|
| Runtime size and speed | Compiled with fine-grained runes, so there is no VDOM diffing for large grids or 1 Hz player ticks | Needs memoisation discipline; heavier |
| Motion | Built-in `transition:`/`animate:`/`svelte/motion` springs, which is exactly the premium-motion need | A library (Framer Motion) |
| Boilerplate | Low; scoped CSS by default, so the design system stays plain CSS variables | Higher; CSS-in-JS or Tailwind decisions |
| Ecosystem | Smaller but enough: bits-ui, TanStack Query/Virtual adapters, svelte-sonner, Paraglide | Largest (Radix, cmdk, react-aria) |
| Tauri fit | Official template; SvelteKit static SPA documented by Tauri | Equally good |
| Risk | Svelte 5 is mature (stable since Oct 2024) | None |

The deciding factors are a smoother feel at a lower cost and less code for one developer. React
remains the right choice only if a large, React-only component library is needed, and none is.

- **Routing:** SvelteKit file routes, all client-side (`export const ssr = false; prerender =
  false` with `fallback: 'index.html'`). Each pop-out window loads the same SPA at a route
  (`/player?session=…`, `/reader?chapter=…`).
- **State:**
  - *Server state* (anything from Rust) uses TanStack Query keyed by command and args, invalidated
    by `DbChanged` events and mutations.
  - *Live state* (player position, download progress) comes from Channel subscriptions into rune
    stores (`$state` in `*.svelte.ts` modules).
  - *UI state* (sidebar width, density, last tab per view) is persisted through a `prefs`
    command, not `localStorage`, so it survives reinstall and syncs with Settings.
- **Design system** (`desktop/ui/src/lib/ds/`): tokens (`--color-*` from palettes, `--space-1..10`
  on a 4 px grid, `--radius-sm/md/lg` 6/10/14, `--elev-1..3`, `--dur-fast/base/slow` 120/180/240 ms,
  `--ease-out`, `--ease-spring`), then primitives on bits-ui (Button, IconButton, Segmented, Tabs,
  Menu, ContextMenu, Dialog, Sheet/Panel, Tooltip, Slider, Switch, Select, Toast, Chip, Badge,
  Skeleton), then domain components (Cover, CoverCard, HoverCard, EpisodeRow, ChapterRow,
  TrackerChip, ShelfRow, HeroCarousel, SeekBar, GlassPanel). A `/dev/ds` route (debug builds only)
  shows every component in every theme, the desktop analogue of the iOS debug showcase pages.
- **Images:** `<img src="shiori://cover/<mediaKind>/<id>?w=300">`, served by a Rust async URI
  scheme handler (`register_asynchronous_uri_scheme_protocol`). It fetches with source headers and
  cookies, caches resized WebP/AVIF on disk (`<cache>/covers`, LRU 1 GB) and sets
  `Cache-Control`. The webview never needs source headers or CORS.
- **i18n:** Paraglide messages in `desktop/ui/messages/en.json`; plural/ICU through Paraglide;
  dates and numbers through `Intl`. Only English ships until strings settle (after M3).

### 2.12 IPC design and typed bindings

- **Commands** are grouped by domain module: `library::*`, `title::*`, `chapters::*`,
  `media::*`, `episodes::*`, `sources::*`, `repos::*`, `stremio::*`, `player::*`, `reader::*`,
  `tracking::*`, `discover::*`, `downloads::*`, `backup::*`, `sync::*`, `settings::*`,
  `system::*`. Each is a `#[tauri::command] #[specta::specta] async fn` returning
  `Result<T, AppError>`. `AppError` is a tagged enum (`Challenge{host,url}`, `Source{method,message}`,
  `Timeout`, `Network`, `NotFound`, `Integrity`, `Auth{tracker}`, …) so the UI can show the right
  affordance (for example the challenge banner).
- **Events** (`tauri_specta::Event`): `DbChanged`, `LibraryUpdateProgress`, `DownloadsChanged`,
  `TrackerSyncState`, `NotificationClicked`, `DeepLink`, `UpdateAvailable`.
- **Channels** for high-rate streams: `player::subscribe(channel)` sends `PlayerTick` at 4 Hz and
  `PlayerState` on change; the seek bar interpolates between ticks with `requestAnimationFrame`
  (the mobile rule: publish slow, only the seek bar watches fast). `downloads::subscribe` sends
  per-item progress at most every 250 ms.
- **Bindings** come from `tauri_specta::Builder` and are exported to `desktop/ui/src/lib/bindings.ts`
  in debug builds. A CI job runs `cargo test -p shiori-app export_bindings` and fails on a diff.
- **Big payloads** (page images, covers, subtitle files) never go through IPC JSON. They use the
  `shiori://` protocol.

### 2.13 Performance budgets

| Metric | Budget |
|---|---|
| Cold start to interactive library | < 1.2 s (M-series Mac / mid Windows laptop), library of 2,000 titles |
| Library scroll | 60 fps (120 on ProMotion), virtualised, covers from the disk cache |
| Search-as-you-type (library) | < 30 ms per keystroke (FTS5) |
| Page turn in paged reader | < 50 ms with 3-page prefetch |
| Player first frame (HLS, warm source) | < 2.5 s from click |
| Idle memory | < 250 MB (webview + core), excluding the player |
| Installer size | ~15 MB app + libmpv/ffmpeg (~35–60 MB total) |

### 2.14 Security and plugin model

- **Tauri capabilities** (`src-tauri/capabilities/*.json`): the main window gets only our commands
  plus specific plugin permissions. The challenge and `runWebView` windows get **no IPC at all**
  (a remote origin, a capability with zero permissions). Pop-out windows get the subset they need.
  `fs` is scoped to the app data, downloads root and user-picked folders.
- **CSP:** `default-src 'self'; img-src 'self' shiori: data: blob:; media-src 'self' shiori: blob:
  http://127.0.0.1:*; connect-src ipc: http://ipc.localhost http://127.0.0.1:*; script-src 'self';
  style-src 'self' 'unsafe-inline'; frame-src 'none'`. Remote images are never loaded directly;
  they always go through `shiori://`. `freezePrototype: true`, and Tauri's isolation pattern for
  the main window.
- **Sandboxed sources:** a JS source can only call its bridge. It has no filesystem, no process
  access, no other source's prefs and no LAN, with memory and time limits. Secrets are visible only
  to their own source (`__settings` built at load from the keyring). Integrity: sha256 for our
  repos, TOFU plus the "Unverified" badge for Zangetsu repos, and a warning dialog when adding any
  third-party repo (`MEDIA_PLAN` "Not seeded" rules: no piracy movie sites or TorBox are seeded).
- **Stremio:** torrent (`infoHash`) streams are hidden ("3 torrent streams hidden") unless the user turns on
  torrent streaming (opt-in, see "Torrent streaming status" under §9). Add-on URLs that embed keys are stored in the
  keyring and encrypted in backups (the 7700 blob).
- **Proxy and protocol** accept only tokens minted by the core. `shiori://` refuses path traversal.
- **Updates** are signed with minisign (Tauri updater keys), independent of OS code signing.
- **Crash and telemetry:** none by default. Optional local crash logs (`tauri-plugin-log`), shared
  only through "Copy diagnostics".

---

## 3. Player

### 3.1 Integration options

| Option | How | Pros | Cons |
|---|---|---|---|
| **A. Native video layer under a transparent webview (same window)** | libmpv renders into a native view placed *behind* a transparent webview in the player window: macOS `NSView`/`CAMetalLayer` or OpenGL via the render API under a non-opaque `WKWebView`; Linux a `GtkGLArea` (render API) under a transparent WebKitGTK view in a `GtkOverlay` | One window; controls are our Svelte UI, pixel-identical to the design; compositing by the OS (Core Animation / GTK) | Platform code per OS; Windows has the **airspace** problem (WebView2 in windowed hosting cannot blend over a sibling HWND swapchain) |
| **B. mpv `wid` child + transparent overlay window** | mpv renders into a child HWND/X11 window via `wid`; the controls are a second borderless, transparent, owned webview window kept glued to the player window (move/resize/minimise/fullscreen hooks) | Works on Windows and X11 today, with mpv's best output (`vo=gpu-next`, d3d11) | Two windows to keep in sync (edge cases with snapping, multi-monitor DPI, fullscreen transitions); not possible on Wayland (no client positioning) |
| **C. Separate mpv process** (`mpv --input-ipc-server`, JSON IPC) | Spawn mpv, drive it over IPC | Fastest to build, crash-isolated, no linking | mpv's own window and OSC: cannot match the approved design; poor integration |
| **D. hls.js/MSE in the webview + header proxy** | `<video>` with hls.js; streams via `shiori-proxy` | No native code; perfect UI integration | No MKV in general, weaker codec support (HEVC depends on OS/WebView, no AC3/DTS on some), ASS only through JS libass (`JASSUB`), worse frame pacing |

**Recommendation: a hybrid, in `shiori-player`.**

| Platform | Primary | Why |
|---|---|---|
| macOS | **A** (render API → CAOpenGLLayer, or `wid` NSView with `vo=gpu-next`, decided in the spike) | Core Animation composites a transparent WKWebView over it cleanly |
| Linux (Wayland + X11) | **A** with GtkGLArea + render API | Wayland allows no overlay window; GTK composites in-process |
| Windows | **B, simplified** (`wid` = the transparent main window; mpv's child HWND under the transparent WebView2, no second window) | Built 2026-12-02 (`desktop/windows-mpv`), see the note under "Spike result"; fallback if airspace bites on real hardware: the owned transparent overlay window |
| All (fallback) | **D** | Previews, trailers, and a safety net if libmpv fails to load. The player switches engine automatically and says so in the stats overlay |

The `PlaybackEngine` abstraction from iOS (`App/Player/PlaybackEngine.swift`: an AVPlayer
engine now, MPV later) is mirrored as a Rust trait `PlaybackEngine { load, play, pause, seek,
set_track, set_rate, … , events() }` with `MpvEngine` and the webview-side `HlsJsEngine`. The
Svelte controls talk only to a `PlayerModel` with the same names as the iOS `PlayerModel`: phase,
streams/activeStream/triedStreams, qualities, audio, subtitle tracks + delay, skip segments,
up-next, resume prompt, rate/fit/zoom.

**Player spike (1 week, before M2; go/no-go):**

1. A on macOS: a transparent webview over mpv. Check frame pacing at 60 fps, controls at 60 fps
   over 4K HEVC, fullscreen transitions, Retina scaling.
2. A on Linux: GNOME/Wayland and KDE/X11.
3. B on Windows 11 and 10: overlay sync during drag, snap, monitor move with different DPI,
   fullscreen and minimise; no flicker.
4. Measure: CPU/GPU use versus mpv standalone, and input latency.

Exit criteria: each platform reaches "feels native" on all four checks, or that platform falls back
to D for v1 with mpv as a follow-up.

#### Spike result (2026-11-30, branch `desktop/m0-finish`)

**Windows (2026-12-02, branch `desktop/windows-mpv`, untested on hardware):** the Windows main window is already
transparent (Mica, `tauri.windows.conf.json`), so mpv starts with `vo=gpu` and `wid` = that window's HWND
(`Player::start_embedded`) and draws into its own child window under the transparent WebView2, the way
tauri-plugin-libmpv does it. The mini player is `video-margin-ratio-*` (`Player::set_video_rect`) instead of a moved
surface; the page goes opaque (`html.video-behind`) while mpv's window is up but nothing should show. The bundled DLL is
media-kit's LGPL `libmpv-2.dll` (`scripts/fetch-libmpv.sh windows-x64`, `tauri.libmpv-windows.conf.json`).

Built: `crates/yorin-player` (libmpv opened with dlopen, client API + render API, events at 4 Hz), the macOS
surface (a `CAOpenGLLayer` subclass in a layer-hosting `NSView` inserted **below** the `WKWebView`; the webview's
`drawsBackground` is turned off while playing and the page goes transparent; the window itself stays opaque), the
hls.js engine, and `/dev/player` with the iOS controls (scrims, back + title, tools capsule, 76 pt glass play button,
±10 s, seek bar with elapsed / remaining and hover time, speed, Audio & Subtitles panel with delay, volume to 200 %,
full screen, stats, keyboard). Test streams go through `scripts/dev-stream-server.py`, which answers 403 to any
request without the test header.

Measured on the M2 MacBook (16 GB, macOS 27), debug build, 1320×860 window at 2×, libmpv 0.41 from IINA 1.5.2
(VideoToolbox decode), CPU in % of one core over 5 s with the controls hidden:

| Case | App (mpv decode + GL render) | WebKit content | WebKit GPU | Notes |
|---|---|---|---|---|
| mpv · Mux HLS 1080p60 H.264 | 3.4–5 % | 0.6–1.3 % | 0.1–0.9 % | 0 decoder drops, 3 frames dropped at start; seek to 5:00 lands in < 3 s |
| mpv · Sintel MP4 720p + SRT (libass) | 5.1 % | 0.9–1.1 % | ~0 % | Range requests through the proxy |
| mpv · Apple bipbop (8 video variants, 3 audio, 2 subs) | similar | | | audio aac → ac3 → eac3 and subtitle switches work; first frame took 20–40 s |
| hls.js · Mux HLS (WKWebView) | 0.2 % | 1.5 % | 1.2 % | decode in WebKit's GPU process |

Memory: the app process reports ~70 MB resident early in playback; `top` counts 380–460 MB with GPU surfaces and the
150 MiB demuxer cache. One finding fixed during the spike: the seek bar's per-frame animation kept running with the
controls hidden and cost 12–14 % in each WebKit process; it now runs only while the bar is visible and time moves.

Proven: frames composite under the Svelte controls with no tiling or flicker in any capture (opaque window,
non-opaque webview, no `backdrop-filter`); custom headers, User-Agent and Referer reach **every** request mpv makes
(master and media playlists, segments, in-stream WebVTT segments, external `.vtt`/`.srt`), per the proxy log;
external subtitles render through libass; audio and subtitle switching, seek, pause, speed, volume and subtitle
delay all work from the page. Screenshots: `player-hls-mpv.png`, `player-tracks-sheet.png`,
`player-mp4-srt-mpv.png` (window snapshots taken by the debug-only `dev_snapshot` command).

**Verdict per OS**

| OS | Engine for v1 | Status | Risks / next |
|---|---|---|---|
| **macOS** | **mpv, option A** (render API → `CAOpenGLLayer` under the webview) | **Go.** Works end to end | OpenGL is deprecated (still fine on macOS 27; libmpv has no Metal render API yet, and IINA ships the same path). Still to check by eye: fullscreen transitions, 4K HEVC / HDR, ProMotion pacing, a long session for flicker. Big HLS masters start slowly in FFmpeg's demuxer (it probes every variant): pick the variant ourselves with the `HLSMasterParser` port and hand mpv a media playlist, or set `hls-bitrate`. |
| **Windows** | **mpv, option B** (`wid` child HWND + owned transparent overlay window), hls.js until it lands | Not built (no Windows machine in this spike). `yorin-player` compiles for Windows; `support()` reports no surface there, so the page uses hls.js | Overlay sync on drag/snap/DPI change/fullscreen/minimise is the work. WebView2 visual hosting (which would allow A) is still not exposed by wry. Needs a Windows 10 + 11 session. |
| **Linux** | **mpv, option A** with `GtkGLArea` + render API under a transparent WebKitGTK view | Not built | GNOME/Wayland and KDE/X11 checks; AppImage bundling of libmpv. |
| All | **hls.js fallback** | Works for HLS (verified rendering in Chromium; in WKWebView playback runs and hls.js picks 1080p, but window snapshots don't include WebKit's video layer, so check it by eye) | The webview can't send `User-Agent`/`Referer` (forbidden headers) and a plain `<video src>` sends no custom headers at all (the MP4 got 403): real sources need the loopback `yorin-proxy` (M2) for this path. SRT must be converted to VTT for it. |

**Licensing.** libmpv and FFmpeg stay **dynamically loaded at runtime** (dlopen; the app looks in
`Contents/Frameworks`, next to the exe, `lib/`, then `YORIN_LIBMPV` and the dev folder), so users can swap them (LGPL
§6) and the app runs without them. Release builds need **LGPL builds** from `deps.yml` (mpv `-Dgpl=false`, FFmpeg
without `--enable-gpl`/`--enable-nonfree`) for macOS (universal; each dylib signed with the Developer ID for
notarization), Windows (`mpv-winbuild-cmake`, GPL off) and the AppImage, plus the licence texts and a source offer.
The development copy (IINA's Frameworks folder, a GPL build) is never committed or bundled. This moves `deps.yml`
from M4 to **before the M2 player ships**.

### 3.2 mpv configuration

- `vo=gpu-next` (libplacebo), `hwdec=auto-safe`, `profile=fast` on weak GPUs (auto by a quick
  benchmark), `cache=yes`, `demuxer-max-bytes=150MiB`, `demuxer-readahead-secs=60`.
- Per-stream `http-header-fields`, `user-agent`, `referrer` (no proxy needed in most cases), and
  `tls-verify=yes`.
- Subtitles: **ASS rendered natively by mpv (libass)**, including the source's VTT/SRT and
  OpenSubtitles results. `sub-ass-override=no` by default, with a "Force style" toggle that applies
  the user's style. `sub-delay` drives the delay. Secondary subtitles (`secondary-sid`) serve
  language learners.
- Audio: `volume-max=200` (the mobile 200% rule), audio normalisation toggle (`af=dynaudnorm`),
  and output device selection.
- Observed properties (`time-pos`, `duration`, `pause`, `track-list`, `demuxer-cache-state`,
  `paused-for-cache`, `eof-reached`, `video-params`) feed `PlayerModel` events. The 4 Hz tick goes
  to the UI.

### 3.3 Controls (the approved iOS design adapted for desktop)

The iOS layout and naming stay. Desktop adds hover, keyboard and a right-side panel. These are
the reader-glass chrome (`ReaderGlass`, `PlayerControls.swift`): top-to-bottom scrims, glass
buttons.

**Windowed (in the main window or a pop-out):**

```
┌──────────────────────────────────────────────────────────────────────────────────┐
│ ‹  Frieren: Beyond Journey's End                                  ⧉  ▭  ⚙  ✕     │ ← top: back, title (marquee),
│    S2 · E5 · "The Hero's Statue"                    PiP/pop-out  mini  settings  │   episode subtitle
│                                                                                  │
│                                                                                  │
│                                                                                  │
│                         ⏮          ▶︎ / ❚❚          ⏭                            │ ← centre transport
│                                                     (fades with chrome)          │
│                                                                                  │
│                                                         ┌─────────────────────┐  │
│                                                         │  Skip intro  ›      │  │ ← skip pill (AniSkip/source)
│                                                         └─────────────────────┘  │
│  12:31 ━━━━━━━━━━━━━━━━━━━━━●━━━━━━━━━━━━━━━━━━━━━━━━━━━━┃━━━━━━━━━━━━━━  24:02  │ ← seek bar: OP/ED notches,
│        ▲OP                  hover: thumbnail + 13:05       ▲ED                   │   buffered range, hover preview
│  1.0×   Audio & Subs   Quality   Sources  │  Episodes   Fit   ⋯        🔊 ━━━━   │ ← action row (same order as iOS)
└──────────────────────────────────────────────────────────────────────────────────┘
```

**Fullscreen, with the episode panel open (right-side glass panel, as in iOS landscape):**

```
┌──────────────────────────────────────────────────────────────┬───────────────────────────┐
│ ‹ Frieren · S2 E5                                       ⚙ ✕  │ Episodes        28  ⌕  ⇅  │
│                                                              │ ┌──────┐ 4 · Departure    │
│                                                              │ │still │ 24 min · ★8.6 ✓  │
│                                                              │ └──────┘                  │
│                                                              │ ┌──────┐ 5 · The Hero's…  │
│                    (video)                                   │ │still │ ━━━━━━──── ▶ now │
│                                                              │ └──────┘                  │
│                                                              │ ┌──────┐ 6 · Phantoms     │
│                                                              │ │still │ 24 min · filler  │
│                                                              │ └──────┘                  │
│   ┌──────────────────────────┐                               │                           │
│   │ Up next in 5 · E6 ▶  ✕   │                               │  Sub ● Dub ○              │
│   └──────────────────────────┘                               │  Source: ExampleAnime · change │
│ 23:40 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━●━ 24:02  │                           │
│ 1.0×  Audio & Subs  Quality  Sources │ Episodes  Fit  ⋯  🔊  │                           │
└──────────────────────────────────────────────────────────────┴───────────────────────────┘
```

**Mini player (always-on-top window, or docked in the sidebar):**

```
┌────────────────────────────────┐        sidebar dock:
│                                │        ┌───────────────────────┐
│            (video)             │        │ ▶ Frieren · E5        │
│      ⏪10    ❚❚    10⏩   ⏭     │        │ ━━━━━━━━──── 12:31 ❚❚ │
│ ━━━━━━━━━━━━━━━━──────── ⤢  ✕  │        └───────────────────────┘
└────────────────────────────────┘
 (controls appear on hover only)
```

Behaviour:

- **Pointer:** move to show the chrome, idle for 2.5 s to hide chrome and cursor. Click toggles
  play. Double-click toggles fullscreen (desktop convention, unlike the mobile double-tap seek).
  Wheel over the video changes volume; wheel over the seek bar scrubs. Hovering the seek bar shows
  a **thumbnail preview**: mpv `screenshot-raw` from a second, low-res, decode-only mpv instance on
  the same stream with keyframe seeking, cached every 10 s; a time bubble is the fallback.
- **Panels:** Speed, Audio & Subs (track lists, delay ±, "two-tap sync", style), Quality
  (per-title and default), Sources (server/mirror list with health and failover), Episodes, Fit
  (fit/fill/stretch/zoom 1–4×), More (sleep timer, stats, screenshot `⌘⇧S`, open in external
  player, copy stream URL in debug builds). All open as a right-side glass panel and close with
  `Esc`.
- **Features carried over:**
  - automatic failover (next mirror, then next source; a dead-end dialog only when nothing ever
    played);
  - sub/dub switch at the current position;
  - per-title subtitle/audio memory;
  - auto-skip OP/ED/recap toggles;
  - autoplay with filler skip;
  - prefetching the next episode's streams at 85%;
  - the resume prompt (floor 30 s);
  - the watched rule (90% / AniSkip ED);
  - progress writes every 10 s plus on pause, seek, close, episode change and the threshold
    (`ProgressWriteThrottle`), with incognito skipping writes.
- **AniSkip** (`AniSkipClient` port) plus source `skips`: seek-bar notches, the skip pill, and
  auto-skip.
- **OpenSubtitles v3** (Stremio add-on, built in): search by IMDb id/season/episode or hash, shown
  in Audio & Subs as "More subtitles…".
- **Up next:** the "Next episode" pill at the ED start or the last 90 s, and the "Up next in 5"
  card. Movies show "More like this" instead.
- **Media keys / Now Playing:** `souvlaki` publishes title, episode, artwork (cover via a file URL
  in the cache), position and duration. Play/pause/next/previous/seek come from SMTC on Windows,
  `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` on macOS, and MPRIS over D-Bus on Linux.
  macOS needs the app's own event loop handle, which souvlaki takes through the window handle.
- **Picture in picture:** "PiP" means the pop-out window (always-on-top) or the in-window corner
  player. OS-level PiP is not available for mpv surfaces. The hls.js fallback can use the webview's
  `requestPictureInPicture()` where supported.
- **Sleep and screen saver:** inhibit idle while playing (`IOPMAssertion` on macOS,
  `SetThreadExecutionState` on Windows, `org.freedesktop.ScreenSaver.Inhibit` on Linux), in a
  small `keep-awake` module.

### 3.4 Pure logic ported from MediaCore

`shiori-media-core` mirrors `Packages/MangaKit/Sources/MediaCore` (`HLSMasterParser`, `SkipLogic`,
`WatchProgressPolicy`, `StreamRanker`, `EpisodeMapper`, `AniSkipClient`, `OpenSubtitlesAddon`,
`SubtitleParser`/`CueIndex` for the hls.js path). It is tested with the **same shared fixtures**:
`docs/media-fixtures/{logic-cases.json,hls,subtitles,aniskip,anizip,opensubtitles}`, copied into
`shared/fixtures/media`. Three apps passing the same cases is how their behaviour stays aligned.

---

## 4. Reader

### 4.1 Manga reader

The modes, settings names and behaviour follow the iOS reader (`App/Reader`), adapted for mouse,
trackpad and keyboard.

| Mode | Desktop behaviour |
|---|---|
| **Paged** (LTR / RTL / vertical) | Pages fit to height (default), width or original. Click left/right halves (direction-aware) or use the keys. 3-page prefetch each way. Preloads the next chapter at the last page and shows a "Next chapter" transition page (title, scanlator, a gap warning if chapters are missing). |
| **Spreads** (double page) | Auto pairs pages using `ReaderSpreads` rules (wide pages stand alone, offset toggle for covers, RTL order). The default on landscape windows wider than 1.4× height. |
| **Long strip** (webtoon) | A virtualised vertical strip (`@tanstack/svelte-virtual`, dynamic heights from image dimensions read early in Rust). **Smooth scrolling:** native trackpad momentum; for mouse wheels, eased wheel scrolling (lerp per frame, honours reduced motion). Width 40–100% (default 60% on wide screens), page gap 0–24 px. Auto-scroll at a set speed (`ReaderAutoScroll`), Space = scroll 90% of the viewport. Tall pages are sliced (`StripSlicing`) in Rust to tiles under 4,096 px to avoid GPU texture limits. |
| **Zoom** | Pinch/`⌘`+wheel/`⌘+`/`⌘−` zoom 1–4× around the pointer, drag to pan, double-click toggles fit/2×. Reset on page change (setting). |
| **Filters** | Brightness, contrast, saturation, grayscale, invert, sepia, colour temperature, sharpen (CSS filters on the GPU), and `PageEnhance`-style upscale (later: an optional waifu2x/Real-ESRGAN pass in Rust, off by default). Per-series overrides. |
| **Extras** | Page bookmarks (`ReaderPageBookmarks`), "Go to page", thumbnails strip (`T`), panel-by-panel later (`PanelDetection`), sleep timer, incognito, chapter list panel, comments link where the source offers it. |

- **Page loading:** `shiori://page/<sourceId>/<chapterId>/<index>` is served by Rust. It
  resolves `getPageList`/`getImageUrl`, applies headers and `getImageTransform`, decodes, and
  caches to disk (LRU 2 GB). Downloaded chapters read straight from the CBZ.
- **Progress:** the last page, read state and history time are written throttled (the iOS
  `ProgressThrottle`). Trackers update when a chapter completes. The habits tables
  (`chapter_finishes`, `reading_days`) are updated, so stats and recaps stay compatible.

```
┌──────────────────────────────────────────────────────────────────────────────────┐
│ ‹  Chainsaw Man · Ch. 152 "Bath"                       ▭ Paged ▾  ☼  ⋯   ✕       │ ← top bar (fades)
├──────────────────────────────────────────────────────────────────────────────────┤
│                                                                                  │
│              ┌──────────────────────┐┌──────────────────────┐                    │
│              │                      ││                      │                    │
│              │                      ││                      │                    │
│              │       page 13        ││       page 12        │   (RTL spread)     │
│              │                      ││                      │                    │
│              │                      ││                      │                    │
│              │                      ││                      │                    │
│              └──────────────────────┘└──────────────────────┘                    │
│                                                                                  │
├──────────────────────────────────────────────────────────────────────────────────┤
│  ‹ Ch.151     ━━━━━━━━━━━━━━━━━━━━━━━━●━━━━━━━━━━━━━━━━━━━  12–13 / 21    Ch.153 › │ ← page slider (hover: thumbnail)
└──────────────────────────────────────────────────────────────────────────────────┘
   Right panel (⋯): Mode · Direction · Fit · Spread offset · Strip width · Filters
```

### 4.2 Books (M5)

- **EPUB:** **foliate-js** (MIT; a modern, modular renderer with paginated + scrolled modes, CFI,
  TTS hooks and search; used by the Foliate app). Chosen over **epub.js**, which is older, less
  maintained and weaker on fixed-layout. The book is served from Rust through `shiori://book/…`
  (unzipped lazily). The renderer runs in a sandboxed `<iframe>` with `srcdoc`/blob documents, and
  book content gets **no IPC** (a separate capability-less origin).
- **PDF:** **pdf.js** (`pdfjs-dist` 5.x), with its worker in a Web Worker; text layer for
  selection and search; continuous or paged.
- **Reader features:** themes (paper/sepia/dark, matched to app palettes), font, size, line
  height, margins, justification; TOC; bookmarks and highlights; search; reading time estimate;
  keyboard paging; two-column on wide windows.
- **Progress:** an EPUB CFI or PDF page plus a 0–1 fraction, stored in `book_progress` (v902).
  **Sync:** in the Shiori Sync folder as a desktop-defined extension (a `books` block in the device
  file, ignored by older readers through `minReader`), and in backups at a new `ShioriExtras`
  field (proposed **7701 books** inside the top-level 7700 message, reserved now in
  `BackupFieldPlan` across apps).
- **Library:** a Books mode with shelves, "Continue reading", and local import (drag and drop,
  watch folders). Calibre library import and OPDS catalogues come later (OPDS gives online
  sources legally).

---

## 5. Recommendations, discovery and the tracking dashboard

- **Anime discovery:** AniList `Page.media` (trending, popular this season, upcoming), the
  `airingSchedules` week strip with "Remind me", `recommendations` per title, and user lists for
  "Because you watched". Data is cached in Rust (`discover_cache`, 6 h TTL).
- **TV/movies discovery:** Cinemeta catalogs (top, popular by genre) built in. **Trakt** (with the
  user's login) for `/recommendations/shows|movies`, trending and anticipated. **TMDB** is optional
  with the user's own API key (Settings › Anime, Movies & TV › Metadata): stills, "where to watch"
  (JustWatch data via TMDB, with attribution), similar titles.
- **Manga discovery:** AniList manga (trending, by genre, recommendations) plus MangaUpdates, and
  source "Popular/Latest" rows. Library titles are matched to sources with the ported
  `TitleSimilarity`/`TitleMatcher` and "Matched on X · change".
- **"Because you read/watched X":** seeds from recently completed or high-scored items. Results
  are merged across AniList recs, Trakt recs and genre overlap, with titles already in the library
  removed. Each card says why it is there ("Because you watched Dandadan").
- **Cross-media links:** AniList relations connect anime ↔ manga source material, so the show
  page's Relations tab offers "Read the manga" (opens a source search) and the manga page offers
  "Watch the anime".
- **Unified tracking dashboard** (Home › Tracking, or the Library "Tracking" view):
  - one list across trackers and media types, filterable by status, tracker and mode;
  - "Behind": titles where the tracker is ahead or behind the local state (one click to reconcile);
  - "Up next": the next episode or chapter per in-progress title, merged by recency;
  - the sync queue state, failures with Retry / Log in again;
  - stats: episodes watched and chapters read per week, time spent (from `media_history` and
    `reading_days`), mean scores, genre mix. This uses the dataviz conventions and stays quiet:
    two small charts, not a wall.
- **"Continue" across media types:** Home's first row in **All** mode interleaves the last
  watched/read items by recency (16:9 stills for video, page thumbnails for manga, covers for
  books), each with a progress bar and a one-click resume. Device attribution from sync appears
  as "Continue at 12:31 · iPhone".

**Show page** (anime/TV; the Zangetsu-style layout approved for mobile, adapted):

```
┌──────────────────────────────────────────────────────────────────────────────────┐
│░░░░░░░░░░░░░░ blurred, colour-sampled banner fills the whole page bg ░░░░░░░░░░░│
│ ‹ Back                                                         Open on web ↗  ⋯  │
│ ┌──────────┐                                                                     │
│ │          │  Frieren: Beyond Journey's End                                      │
│ │  cover   │  2023 · TV · 28 eps · Madhouse · ★ 9.1                              │
│ │          │  [▶ Resume S1·E5]  [＋ Library ▾]  [AL Watching · 5/28 · ★8 ✓]      │
│ │          │  Adventure · Drama · Fantasy                                        │
│ └──────────┘  An elf mage outlives her party and sets out to… more               │
│                                                                                  │
│  Episodes     Cast     Relations     Details                                     │
│  ━━━━━━━━                                                                        │
│  28 episodes        ⌕ Search episodes          Season 1 ▾   Sub ● Dub ○   ⚙      │
│  ┌──────────┐ 1 · The Journey's End          24 min · Sep 29, 2023 · ★8.4  ✓  ⤓  │
│  │  still   │ ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━   │
│  └──────────┘                                                                    │
│  ┌──────────┐ 5 · Phantoms of the Dead       24 min · Oct 27, 2023 · ★8.9     ⤓  │
│  │  still   │ ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━──────────────── 12:31 left     │
│  └──────────┘                                                                    │
│  ┌──────────┐ 6 · A Real Hero                24 min · Nov 3, 2023  filler     ⤓  │
│  │  still   │                                                                    │
│  └──────────┘                                         Source: ExampleAnime · 3 more   │
└──────────────────────────────────────────────────────────────────────────────────┘
  ⚙ display options: sort ↑↓ · list/grid · air dates · hide watched · hide filler
  Cast: characters + voice actors grid · Relations: prequel/sequel cards (open page)
  Details: studios, season, format, status, scores, genres/tags, external links
```

- Wide windows (≥ 1600 px) show a right rail with **More like this** and the tracking panel
  instead of hiding them behind tabs. Narrower windows keep the rail content in Details.
- The episode row download button is active from M4.
- Movies get a single Play with versions/sources in a split button. Manga pages use the same
  frame: the Chapters tab replaces Episodes, plus Details and Relations.

---

## 6. Social roadmap (future, opt-in, designed to open up)

**Today:** the Friends League is private to the `friends` branches (iOS `friends`, Android
`friends`), with a Supabase backend in `backend/supabase` (anonymous auth, profiles, leagues,
reads upload, board/daily/hours/feed RPCs, arena, suggestions, cards, Discord) under the contract
in `backend/README.md`. Public builds ship with social off. Desktop follows the same split.

**Desktop phase 1 (M6a): parity, still private.**
- The Rust feature `social` and the frontend route group `(social)` are compiled out of public
  builds (`cargo build --no-default-features`; a `PUBLIC_SOCIAL` Vite define). A "Shiori Desktop
  Friends" build enables them and reads the Supabase URL and the publishable key from build config,
  **never** the service role.
- It implements the existing contract as-is: anonymous sign-in, profile, league
  create/join/leave, reads upload (series_key/client_id hashing, the same backfill rules), board,
  daily, hours, feed, medals and titles computed client-side by the shared rules. Desktop reading
  counts like any other device.

**Phase 2 (M6b): open social, designed now so phase 1 doesn't paint us into a corner.**

| Area | Design |
|---|---|
| Accounts | Move from anonymous-only to **linked identities**: email magic link, plus OAuth via Discord and AniList (Supabase Auth supports both). The existing anonymous users get "Claim your profile" (link an identity to the same `auth.users` id), so no data is lost. |
| Profiles | `@handle`, avatar, banner, bio, favourite titles (manga/anime/TV), stats cards (reuse the cards work). **Visibility per profile:** private (default) / followers / public. |
| Follows | Asymmetric follows; approval required for private profiles; block and mute. |
| Activity | Events (`watched E5`, `finished`, `rated 9`, `started reading`, `added to list`) written by the client **only for items the user allows**: per-mode switches (share manga / anime / TV), NSFW sources **never** shared, incognito never shared, and a "pause sharing" toggle. Batched (one event per title per session, no per-chapter spam). |
| Lists | Public/private custom lists ("Best of 2026"), shareable links rendered by a tiny edge function with OG images (reuse `card_renders`). |
| Reactions/comments | On activity items, extending the existing `feed_reactions`/`feed_comments`, with rate limits and report/hide. |
| Recommendations | "Friends are watching", "Popular among people you follow" (aggregate RPCs, no raw history exposure). |
| Privacy and safety | **Private by default**, explicit opt-in per category, data export and account deletion (GDPR, Edge Function plus cascades), RLS on every table, rate limits through Postgres functions, moderation queue, minimum age statement, no public exposure of source names or URLs (only canonical ids such as AniList/TMDB/IMDb, so activity never advertises piracy sites). |
| Schema evolution | New migrations `015_identities.sql`, `016_follows.sql`, `017_activity.sql`, `018_lists.sql`, `019_privacy.sql` in `backend/supabase`, keeping the existing tables and RPCs working for older clients. **League stays** as a feature on top of follows. |
| Notifications | Follows and reactions as in-app notifications. Desktop native notifications are opt-in. Push for mobile is a separate track (APNs needs a paid account; Android FCM is fine). |

The shared contract doc (`backend/README.md`) becomes `shared/contracts/social/README.md` in the
monorepo, and all three clients implement it.

---

## 7. Distribution

### 7.1 Platforms and formats

| OS | Formats | Signing | Notes |
|---|---|---|---|
| **Windows 10/11** (x64, arm64 later) | **NSIS** `-setup.exe` (default; per-user install, no admin) and **MSI** (WiX, for managed installs) | Unsigned at first, so SmartScreen shows "Windows protected your PC → More info → Run anyway" until reputation builds. Options below. | WebView2: the bootstrapper is embedded (`webviewInstallMode: embedBootstrapper`); Windows 11 already has it. Registers `shiori://`. |
| **macOS 12+** (universal: arm64 + x86_64) | **DMG** (+ `.app.tar.gz` for the updater) | **Ad-hoc signed, not notarized** (no paid Apple Developer account). | Gatekeeper blocks first launch. On macOS 15+ the right-click → Open bypass is gone, so users go to **System Settings › Privacy & Security › Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/Shiori.app`. The installer page and the release notes show both, with screenshots. |
| **Linux** (x64, arm64 later) | **AppImage** (updater-capable), **.deb**, **.rpm** | n/a (AppImage signed with the updater key) | Depends on WebKitGTK 4.1 and libmpv (bundled into the AppImage; deb/rpm depend on the distro's `libmpv2`). **Flatpak/Flathub** later (Flathub builds from source; mpv/ffmpeg from the runtime's `ffmpeg-full` extension). |

**macOS without a paid account, the options:**
1. *Unsigned/ad-hoc DMG plus clear instructions* (recommended now; free; fine for a personal
   audience). Tauri updater installs don't add the quarantine attribute, so only the first install
   needs the bypass. Verify this in M0.
2. *Homebrew tap* (`brew install --cask yorinapp/tap/yorin`): a nicer install, but Homebrew is
   removing the `--no-quarantine` escape hatch, so the Gatekeeper prompt still appears. A
   convenience, not a fix.
3. *Apple Developer Program* ($99/yr): Developer ID signing plus notarization (`APPLE_ID`,
   `APPLE_PASSWORD`, `APPLE_TEAM_ID` in tauri-action), with no prompts. It also unlocks a proper
   iOS distribution path later. **Recommended once the desktop app has users beyond friends.**

**Windows signing options:**
1. *Unsigned* (now): SmartScreen warnings, which fade as downloads gain reputation per file hash
   (resetting every release, so they never fully go away).
2. *Azure Trusted Signing / Artifact Signing* (~US$10/month): cheapest real signing and supported
   by Tauri's `signCommand`. Individual-developer eligibility has been limited by region
   (US/Canada first). **Check eligibility** (D9).
3. *SignPath Foundation*: free code signing for qualifying **open-source** projects, which
   requires a public source repo and an approval process.
4. *OV certificate* (~US$200–400/yr, hardware/cloud key required since 2023): works, but no longer
   buys instant SmartScreen trust (neither does EV since 2024).

### 7.2 Auto-update

- `tauri-plugin-updater` 2 with a minisign key pair (`tauri signer generate`). The private key
  and password live in GitHub Actions secrets (`TAURI_SIGNING_PRIVATE_KEY`, `…_PASSWORD`). The
  public key is in `tauri.conf.json`.
- The endpoint is `https://github.com/yorinapp/yorin-desktop/releases/latest/download/latest.json`
  (static JSON generated by tauri-action with per-platform URLs and signatures).
- **Release repo:** **yorinapp/yorin-desktop** (public, releases + README + install help only).
  The source stays private or is published as squashed commits on a `shiori-public` branch with
  a GitHub noreply author, following the Android
  `yorin-android` pattern so no personal email goes public. Pushes and releases are
  **user-run commands**, as for the other apps.
- Channels: `stable` (latest.json) and `beta` (`beta.json`, opt-in in Settings). UX: check at
  launch and every 6 h, download in the background, then show a quiet "Restart to update" pill.
  Release notes come from the release body.
- Windows: NSIS passive install mode. macOS: replaces the `.app` bundle. Linux: AppImage only
  (deb/rpm users update through their package manager or a manual download).

### 7.3 CI (GitHub Actions)

```
.github/workflows/
  ci.yml        on PR/push: matrix [ubuntu-22.04, windows-latest, macos-14]
                - pnpm i, svelte-check, eslint, vitest
                - cargo fmt --check, clippy -D warnings, cargo test (incl. tests.json conformance,
                  backup golden tests, media-core fixtures, prelude pin)
                - bindings drift check (tauri-specta export → git diff --exit-code)
  release.yml   on tag v*: tauri-apps/tauri-action@v0 matrix
                - macos-14: --target universal-apple-darwin (ad-hoc sign)
                - windows-latest: NSIS + MSI (+ signCommand when signing is set up)
                - ubuntu-22.04: AppImage + deb + rpm
                - fetch pinned libmpv/ffmpeg artifacts (from deps.yml cache)
                - upload to yorinapp/yorin-desktop release (token with contents:write on that repo)
                - generates latest.json
  deps.yml      manual/monthly: build LGPL libmpv + ffmpeg per OS, publish as internal artifacts
                with sha256 manifest (so release builds are reproducible and fast)
```

Caching uses `Swatinem/rust-cache` and the pnpm store. Builds use ubuntu-22.04 for the glibc
baseline (AppImage compatibility).

### 7.4 Licensing of libmpv and ffmpeg

- **mpv** is GPLv2+ by default and **LGPLv2.1+ when built with `-Dgpl=false`**. **FFmpeg** is
  LGPLv2.1+ unless built with `--enable-gpl` (x264/x265 and some filters) or `--enable-nonfree`.
- **The plan:** ship **LGPL builds**, **dynamically linked** (`libmpv-2.dll`/`libmpv.2.dylib`/
  `libmpv.so.2`), and ffmpeg as a separate sidecar executable. Include the licence texts and an
  offer or link to the exact sources and build scripts (the `deps.yml` recipes), and let users
  replace the libraries. We only decode, so no GPL encoders are needed. Remuxing uses `-c copy`.
- **Pre-built options:** common Windows libmpv builds (for example shinchiro's mpv-winbuild) and
  Homebrew bottles are **GPL** builds. Use them only for development; release builds come from our
  LGPL `deps.yml` (Windows: `mpv-winbuild-cmake` with GPL off; macOS: meson universal build;
  Linux AppImage: build in the container).
- **Alternative:** if the desktop app itself is published as open source under a GPL-compatible
  licence (Apache-2.0 → GPLv3 combined work), GPL builds would be acceptable and simplify `deps.yml`.
  That is decision D4.
- **Other licences:** Tauri (MIT/Apache-2.0), rquickjs/QuickJS-NG (MIT), foliate-js (MIT), pdf.js
  (Apache-2.0), hls.js (Apache-2.0), bits-ui (MIT). Zangetsu app code (GPL-3.0) is **study only**,
  and its ported providers keep the Spyou credit and NOTICE, as in the extension repo.
- **Codecs:** H.264/HEVC decoding through OS hardware decoders. Patent licensing for distribution
  of decoders is a known grey area for free software. LGPL FFmpeg decoders are the norm (VLC, mpv
  and IINA ship them); note it in NOTICE.

---

## 8. Repo placement

**Today:** iOS (`tachiyomi-ios`), Android (`mihon`), extensions (`tachiyomi-ios-extensions`), and
the backend inside iOS `friends`. **Target (user's idea):** a monorepo
`ios/ android/ desktop/ backend/ shared/`.

**Recommendation:** start desktop in a **new private repo `shiori-desktop-src`** whose layout is
already the monorepo's `desktop/` + `shared/` slice, so it can move with `git subtree add` /
`git filter-repo --to-subdirectory-filter` later without restructuring.

```
shiori-desktop-src/                 (later: monorepo root)
  desktop/
    src-tauri/                      app crate: commands, windows, tray, menu, updater
      capabilities/  icons/  tauri.conf.json  Cargo.toml
    crates/
      shiori-core/ shiori-db/ shiori-net/ shiori-js/ shiori-manga-src/ shiori-media-src/
      shiori-stremio/ shiori-media-core/ shiori-metadata/ shiori-trackers/ shiori-backup/
      shiori-sync/ shiori-downloads/ shiori-player/ shiori-proxy/ shiori-local/ shiori-social/
    ui/                             SvelteKit SPA
      src/routes/ src/lib/{ds,components,stores,bindings.ts} messages/
    Cargo.toml (workspace)  package.json  pnpm-workspace.yaml
  shared/
    contracts/
      manga-host/host.ts            copy of sdk/src/host.ts (API level 2), pinned
      media/media-prelude.js(.sha256), MEDIA-HOST.md
      backup/field-plan.json        generated from BackupFieldPlan.swift: one table for all apps
      sync/sync-format-3.md         from MangaSync
      social/README.md              (later) from backend/README.md
    schema/*.sql                    exported from GRDB migrations (manga, media, sync, habits)
    fixtures/
      backup/                       media_compat_*.tachibk + expected.json (+ desktop_*.tachibk)
      media/                        logic-cases.json, hls, subtitles, aniskip, anizip, opensubtitles
      sources/                      tests.json + fixtures snapshot for conformance
    design/palettes.json            generated from AppTheme.swift
  scripts/
    sync-shared.sh                  pulls the above from sibling checkouts; CI checks the pins
  .github/workflows/
```

- **Shared contracts are copies with pins** until the monorepo exists, the pattern
  `sync-media-prelude.sh` already uses. In the monorepo, `shared/` becomes the single source and
  iOS/Android/extensions read from it.
- `field-plan.json` and `palettes.json` are generated from Swift once, then become the source.
  iOS/Android check against them in tests (a small follow-up for each app).
- The extensions repo stays separate: it is published to `repo` branches and consumed at runtime,
  not at build time.

---

## 9. Milestones

The estimates assume one developer working with Claude, full-time-equivalent weeks, with tests run
at the end of each milestone (the lean-execution rule). Each milestone ends with an installable
build for all three OSes.

| # | Scope | Exit criteria | Effort |
|---|---|---|---|
| **M0. Skeleton and design system** | Repo layout; Tauri app with the main window, custom title bar, sidebar shell and routing; tauri-specta pipeline; `shiori-db` with the full iOS schema migrations (empty); theming with all 12 palettes, light/dark/black; design system primitives plus the `/dev/ds` showcase; command palette shell; keyboard scope system; settings framework; CI (lint/test/build matrix); release workflow producing unsigned artifacts to a test release; updater wired with a test channel; app icon and brand. **Player spike (1 week) runs here in parallel** (§3.1). | Three installers that auto-update from test release 0.0.1 → 0.0.2; the DS page reviewed against the clean-design rule; spike verdict per OS | **3–4 wk** |
| **M1. Manga: library, sources, reader** | `shiori-net` (cookies, guard, rate limit, challenge window); `shiori-js` + manga host API 2 with HTML/Jsoup layer; repo manager (manga `index.json`), install/update/integrity; browse/search/popular/latest; manga page (Chapters/Details/Relations); library with categories, filters, sort, display, multi-select, FTS search; reader (paged, spreads, long strip, zoom, filters, bookmarks); history; library update job + Updates; **backup import/export (manga + media pass-through)**; local CBZ/folder source; drag-and-drop import; onboarding v1. | All extension `tests.json` manga cases pass in Rust; a real iOS backup restores with identical library counts; re-export equals the iOS bytes for fields 1/2/101; reader at 60 fps on a 200-page strip | **7–9 wk** |
| **M2. Anime, movies & TV + player** | `shiori-media-src` (mediaApi 1, prelude pinned, Zangetsu format, settings/secrets); Stremio add-ons (Cinemeta, OpenSubtitles); media library (modes, Continue watching, categories); show page (dynamic background, Episodes/Cast/Relations/Details, display options); source picker and "Where to watch E5"; matching + `EpisodeMapper`; **player** per the spike (mpv engine + hls.js fallback, controls, panels, failover, sub/dub, subtitles, AniSkip, up next, autoplay, resume, watched rule, progress writes, media keys, mini player, pop-out); media backups 500–503/7700 write + golden tests. | Media `tests.json` + compat suite pass; golden backup fixtures decode and re-encode identically; ExampleAnime/OtherAnime episodes play on all three OSes; failover tested with a dead mirror fixture | **8–10 wk** |
| **M3. Tracking, discovery, recommendations** | Trackers (AniList, MAL, Kitsu, MangaUpdates, Trakt, Simkl) with deep-link/loopback OAuth, chips, toasts with Undo, retry queue, two-way pull, "tracker is ahead"; "Track your library" import; Discover per mode (AniList, Cinemeta, Trakt, TMDB key); schedule and reminders; "Because you…"; unified tracking dashboard; Home (All) cross-media Continue; hover previews/trailers; i18n extraction pass. | Watch/read flows update trackers forward-only; a scripted OAuth test per tracker on each OS; Discover loads in < 1 s from cache | **5–6 wk** |
| **M4. Downloads, notifications, sync** | Download queue (CBZ chapters, HLS → MP4 via ffmpeg sidecar, resume, storage rules, offline playback/reading); notifications (chapters, episodes, airing, downloads); tray/menu bar; **Shiori Sync folder (format 3)** with phones; media sync once iOS batch 5 defines it; auto backups; LGPL libmpv/ffmpeg `deps.yml`. | A chapter and an episode download, resume after a kill, and play offline; a phone and desktop sync through iCloud Drive in both directions with device attribution | **5–7 wk** |
| **M5. Books** | Books mode; EPUB (foliate-js) and PDF (pdf.js) readers; local import and watch folders; progress, bookmarks and highlights; sync block plus the backup 7700→7701 books field (reserved across apps). OPDS later. | 3 reference EPUBs (reflowable, fixed-layout, RTL) and 2 PDFs render; progress survives a sync round trip | **3–4 wk** |
| **M6. Social** | (a) private Friends parity behind the `social` feature; (b) open social: identities, profiles, follows, activity with privacy controls, lists, reactions, moderation, export/delete, new Supabase migrations. | (a) League numbers equal the mobile apps for the same account; (b) security review of RLS + an abuse test checklist | **(a) 2–3 wk, (b) 6–8 wk** |

### M0 status (2026-11-29, branch `desktop/m0`)

First pass done in `apps/desktop` (see its README). **Done:** Tauri 2 app crate with per-OS window chrome
(macOS overlay title bar with inset traffic lights, Windows frameless with our caption buttons, Linux native),
window effects (sidebar vibrancy / Mica), single instance, window state; Rust workspace with stub crates
`yorin-core`, `yorin-db` (migration list + `v900+` rule), `yorin-net` (guard host rules), `yorin-js` (limits);
tauri-specta typed IPC (`app_info`, `settings_load`, `settings_save` → `src/lib/ipc/bindings.ts`, regenerated in
debug runs and by `cargo test`); SvelteKit **3** SPA (the current major; config lives in `vite.config.ts`, `$lib`
kept through a Vite alias + tsconfig paths) with Svelte 5 runes, strict TS, ESLint, Prettier, Vitest; design
tokens from one TS source → `tokens.css` + DTCG `tokens.json`; all 12 iOS palettes ported 1:1 plus a Yorin
palette (Moonlit / Night ring) as default, light/dark/pure black, per-mode accents; the primitives and the
`/dev/ds` page; shell (sidebar, mode switcher, title bar, routing), keyboard scope stack and global shortcuts,
⌘K palette, typed persisted settings; updater wired to a test channel with a mock flow in dev; onboarding,
What's new showcase, update sheets, and Home / Library / manga page / show page / movie page / Discover /
Search / Updates / Downloads / Settings on mock data.

**Deviations:** own primitives instead of bits-ui for now (full control of motion; swap in bits-ui where
accessibility needs it, e.g. Select and a real Popover); Outfit is the UI face instead of the system font
(brand decision); release repo name follows D3 (`yorinapp/yorin-desktop`).

### M0 status (2026-11-30, branch `desktop/m0-finish`)

**Done:** `yorin-db` with the real iOS schema: the 10 GRDB migrations (`v1-j2k-20` … `v101-media-sources`, sync
triggers included) exported statement by statement from `Schema.migrator()` by `tools/export-schema`, recorded in
GRDB's `grdb_migrations` table, with tests (fresh → latest equals the iOS `sqlite_master` snapshot, re-running is a
no-op, a half-migrated file continues, a newer file is refused, sync triggers and cascades work). iOS has no FTS
tables, so none are ported; library FTS5 comes as a `v900+` migration with M1 search. CI:
`.github/workflows/desktop-ci.yml` (UI checks; fmt, clippy `-D warnings` and tests on Linux/macOS/Windows; bindings
drift) and `desktop-release.yml` (tauri-action: macOS arm64 + x64, Windows x64, Linux x64; unsigned; draft release on
`yorinapp/yorin-desktop` with updater bundles and `latest.json`), both validated with actionlint, not yet run on
GitHub. Updater: minisign key pair (private key at `~/.yorin/desktop-updater.key`, outside the repo, no password
yet), public key in `tauri.conf.json`, `createUpdaterArtifacts: true`, endpoint `releases/latest/download/latest.json`;
**0.0.1 → 0.0.2 proven locally on macOS** (a debug-only endpoint override + self-test: the 0.0.1 `.app` found 0.0.2
in a local `latest.json`, downloaded it, verified the signature and replaced itself, then reported 0.0.2 and "no
update"; a bundle with one flipped byte failed with "signature verification failed"; no quarantine attribute was
added). Player spike: see §3.1 "Spike result".

**Still open for M0 exit:** the first real CI run and test release (needs the repo secrets, user-run); Windows and
Linux installers from that run and their 0.0.1 → 0.0.2 check; the Windows (B) and Linux (A) player spikes on real
machines; Developer ID signing + notarization in the release workflow (D7); review of the DS page against the
clean-design rule.

**Release pipeline (2026-11-30, branch `desktop/release`):** the first CI runs on GitHub failed on Linux and Windows
in `tauri-build` (the `macos-private-api` feature with `macOSPrivateApi` only in the macOS config; it now sits in
`tauri.conf.json`) and never started on macOS (`macos-14` runners are gone; now `macos-15`). CI also keeps line endings
on Windows and pins actions to SHAs. `desktop-release.yml` now drafts the release itself, builds macOS arm64 + x64
(Developer ID signing and notarization when the Apple secrets exist, ad-hoc otherwise; D7 is decided: the paid account
exists), Windows NSIS + MSI and Linux AppImage/deb/rpm with `pnpm tauri build`, uploads with stable names and writes
`latest.json` in a final job (no race between matrix jobs). **libmpv:** macOS bundles media-kit's prebuilt LGPL build
(mpv 0.36.0 `-Dgpl=false`, FFmpeg 6.0 LGPL-3.0; pinned, sha256-checked, `scripts/fetch-libmpv.sh`, NOTICE + licence
texts in the bundle) instead of a `deps.yml` build; Windows and Linux ship hls.js only until their surfaces exist.
User steps: `docs/RELEASING-DESKTOP.md`.

### M1 status (2026-11-30, branch `desktop/m1`)

**Done** (see `apps/desktop/README.md`, "Manga (M1)"): `yorin-net` (guarded reqwest client: URL check, a resolver that
drops non-public addresses, a check on every redirect hop; one persisted cookie jar; rate limits; fetch metadata;
Cloudflare detection → the visible challenge window, whose cookies and User-Agent are copied back when the user closes
it); `yorin-html` (Jsoup/SwiftSoup selectors and text rules, checked against SwiftSoup 2.14.3's source); `yorin-js`
(rquickjs/QuickJS-NG, one runtime and thread per extension, `__host` level 2 incl. `evaluate` in a fresh runtime,
prefs in the DB, `webview` reported as unavailable for now); `yorin-backup` (`.tachibk` read/write, restore/export over
the iOS schema); `yorin-db` manga repository + `v900-desktop-manga` (repos, extensions, source prefs, page bookmarks,
library FTS5; desktop objects are `desktop_*`, so the iOS snapshot test still compares); chapter recognition ported
to `yorin-core`; repo manager with sha256 checks and launch re-hashing; browse/search/filters, manga page, library
(categories, filters, sort, display, multi-select, FTS), reader (paged, spreads, virtualised strip, zoom, filters,
bookmarks, prefetch), history, library update job + Updates, backup restore/create (Settings, onboarding, drag and
drop), Local source (CBZ/ZIP/folders), `yorin://` covers/pages/icons with a disk cache.

**Exit criteria:**
- Extension `tests.json` manga cases in Rust: **100/100 fixture cases pass** (18 extensions). Live cases: 28/32
  pass; the 4 others hit a Cloudflare check (kagane ×2, manhuahot, readcomicsonline) and fail as designed.
- iOS backup restore with identical counts: proven on the golden fixtures (`media_compat_{small,large}`): restore of
  the large fixture matches every count in `media_compat_expected.json`; no real user backup was used.
- Re-export equals iOS bytes for fields 1/2/101: **yes** for both fixtures (restore → export, and decode → encode,
  byte for byte; media parts are decode-equal, which is also what iOS guarantees).
- Reader 60 fps on a 200-page strip: measured 60.0 fps with no frame over 17 ms in headless Chrome (browser mode);
  not yet measured inside WKWebView/WebView2.

**Left for M1 follow-ups:** `__host.webview` (runWebView) windows; `getImageTransform` (descrambling tiles) and
`StripSlicing` of very tall pages in Rust; page sizes read early in Rust for the strip; LRU limits on the cover/page
caches; the cookie jar encrypted at rest (keyring); custom manga info edits and the scanlator filter UI; per-series
reader settings; `/title/manga/<id>` (Home/Discover mocks) still on the M0 page; Windows/Linux runs of all of it.

### M2 status (2026-11-30, branch `desktop/m2`)

**Done** (see `apps/desktop/README.md`, "Anime, movies & TV (M2)"): `yorin-media-src` (mediaApi 1 on QuickJS-NG, the
pinned prelude, `__mediaHost` http/timers/AES/log, `media.json` + Zangetsu repos with sha256 / trust on first use, launch
re-hashing, settings with secrets in the keychain); `yorin-media-core` (HLS, skips, watched rule, resume, next episode,
ranking, subtitles + WebVTT, ani.zip mapping, AniSkip, OpenSubtitles, title matching); `yorin-stremio` (manifests,
routes, selection, streams with torrents hidden and counted, secrets as `stremio-secret://` placeholders, Cinemeta and
OpenSubtitles v3 defaults, disk cache, the debug "Test Streams" fixture); the loopback header proxy in `yorin-net`
(tokens per stream, playlist rewriting, `?as=vtt`, CORS for hls.js); the media repository over the iOS media tables +
`v901-desktop-media` (remembered stream per title, show meta, plain source settings); the media commands and
`src/lib/media/tauri.ts`; the media library (Continue watching, categories, Shows/Movies), the v2 show and movie pages,
the source picker ("Where to watch", provider → stream, remembered), Sources (media extensions, add-ons, repos), media
search, and the `/watch` player on the existing mpv/hls.js engines (iOS-style controls and panels, skips, resume, up next
and autoplay for episodes only, failover, progress writes, mediaSession keys; movies without episode UI). Debug builds
are "Yorin Dev" (`app.yorin.desktop.dev`).

**Exit criteria:**
- Media `tests.json` + compat suite in Rust: **16/16 media cases and 16/16 Zangetsu compat cases pass** (ExampleAnime,
  OtherAnime, ThirdAnime; offline fixtures).
- Golden backup fixtures decode and re-encode identically: **yes** (M1 goldens, plus media written by the M2 repository:
  export → decode → re-encode byte-identical, restore → export equal, configured add-ons only as placeholders).
- ExampleAnime/OtherAnime episodes play on all three OSes: **not verified** in this run (no live playback against the sites;
  Windows and Linux not run). The macOS mpv path and the hls.js path are the spike's, now fed by media sessions.
- Failover with a dead mirror fixture: implemented in the player (next alternative when nothing played yet); no
  dedicated dead-mirror fixture test yet.

**Left for M2 follow-ups:** live playback checks on ExampleAnime/OtherAnime on macOS, Windows (overlay window B) and Linux; a
dead-mirror fixture test; native media keys / Now Playing for the mpv path (`souvlaki`), mini player and pop-out; the
hover thumbnail preview; AniList metadata (banner, cast, relations) for anime and TMDB for More like this; the ani.zip
`EpisodeMapper` wired into episode numbering; matching UI beyond the candidate list; Linux keyring needs a session
keyring (kernel keyutils) — check on real distros; the `deps.yml` LGPL libmpv builds before the player ships.

### M3 status (2026-11-30, branch `desktop/m3`)

**Done** (see `apps/desktop/README.md`, "Tracking, Discover and Home (M3)"): `yorin-track`, a pure crate over an `Http`
trait with a scripted mock: the model (iOS/Android/backup tracker ids, scope by kind, J2K manga statuses, 1–6 watch
statuses, score units), the rules ported from iOS (`progressed`, `MediaTrackRules`, `TVTrackRules`, the two-way merge,
"tracker is ahead", the retry backoff), PKCE/state and a loopback catcher, and six trackers: AniList (GraphQL, implicit
grant), MyAnimeList (PKCE plain), Kitsu (password grant, Algolia search), MangaUpdates (session), Trakt (PKCE S256,
history diffs, watchlist, ratings) and Simkl (PIN, sync lists, history). Discovery: AniList browse/season/upcoming/top,
the airing schedule and recommendations; Trakt trending/popular/anticipated/recommendations/related and IMDb lookup;
TMDB with the user's key; the "Because you" merge. `v902-desktop-tracking` (sync state + retry queue, Discover cache)
and the link repository over `manga_sync` / `media_track`. In the app: sessions in the keychain, loopback / PIN / password
logins with a paste fallback, forward-only updates from the reader and the player (toast with Undo), the retry loop,
the two-way pull on opening a page with the "tracker is ahead" catch-up, chips and the simple tracking sheet on manga,
show and movie pages, Settings › Tracking (accounts, Track your library, TMDB key), Discover per mode on real data, the
Tracking dashboard (Home › Tracking) and Home with Continue across all modes.

**Decisions taken here:** browser logins use a **loopback redirect** (`http://127.0.0.1:47811/callback/<t>`) instead of a
`yorin://` deep link: it needs no installer or OS registration, works in dev builds and on every OS, and every tracker
accepts it. A pasted code/address covers out-of-band pages. `tauri-plugin-deep-link` stays possible later. Client ids
(D6): AniList and MyAnimeList need the user's "Yorin Desktop" clients (env vars, the gitignored
`apps/desktop/trackers.local.json`, or `trackers.json` in the app config folder); Trakt and Simkl default to the mobile
apps' public ids (Trakt needs the loopback redirect added to that app). New bindings on MAL/Kitsu start as plan to read
(iOS starts them as reading).

**Exit criteria:**
- Watch/read flows update trackers forward-only: **yes** in code and unit tests (rules + every tracker's push body on
  mocked HTTP; 51 `yorin-track` tests). Not yet exercised against the live services.
- A scripted OAuth test per tracker on each OS: **mocked only** (authorize URL, code/token exchange, PIN polling,
  password grants, 401 → refresh → `LoginExpired`; the loopback catcher is tested on a real socket). Live logins need
  the user (below); Windows and Linux not run.
- Discover loads in < 1 s from cache: rows are cached 6 h in SQLite and served from it (stale rows when offline);
  not measured.

**Needs the user (by hand):** register the AniList and MyAnimeList desktop clients and the Trakt loopback redirect
(README, "Tracker clients"); then log in to each tracker once (AniList, MAL, Trakt in the browser; Kitsu and
MangaUpdates with a password; Simkl with the PIN), read a chapter and watch an episode/movie past the watched mark, try
Undo, go offline and check the retry, change progress on the website and reopen the page (two-way pull and "tracker is
ahead"), and run "Track your library". Kitsu's and MangaUpdates' whole-list calls (Track your library) were written from
the API docs, not from iOS, and need a live check.

**M3 polish (branch `desktop/m3-polish`):** browser logins now use the iOS app's public clients (AniList 56585,
MyAnimeList, Trakt) and their URL-scheme redirects (`tachiyomi://trakt-auth`, `tachiyomi://myanimelist-auth`,
`tachiyomi-ios://`), registered with `tauri-plugin-deep-link` and forwarded by single-instance; custom client ids keep
the loopback, the paste fallback stays, and Trakt also offers its out-of-band code page. This replaces the D6 "register
desktop clients" step. Every image goes through the shared `Poster` placeholder (broken covers were 404s and missing
posters with no fallback in the `<img>` tags); sheets portal to `<body>` (the tracking sheet was trapped inside the
title header's `overflow: hidden` / `isolation`); the tracking sheet, chips, Settings › Tracking and the dashboard were
redesigned after the iOS sheet.

**Left for M3 follow-ups / M4:** Trakt scrobble start/pause/stop and replays of rewatched movies; MangaUpdates/Kitsu
list import confirmed live; auto-binding by external ids (IMDb → Trakt/Simkl, AniList/MAL ids from ani.zip) instead of
search; "Remind me" for airing (needs M4 notifications); hover previews/trailers (D12 keeps them off); the i18n
extraction pass; a per-tracker "update after reading" switch (always on now, as the iOS default); score formats per
AniList user setting (shown 0–10); stats beyond the two dashboard charts; Windows/Linux runs.

### M4 status (2026-11-30, branch `desktop/m4`)

**Done** (see `apps/desktop/README.md`, "Downloads, notifications and sync (M4)"):
- `yorin-downloads`: the queue rules (downloads at once, per source, pause all, resume after a restart), Mihon CBZ +
  `ComicInfo.xml` with per-page staging, resumable single files (`.part` + `Range`), and an **HLS segment downloader
  in Rust** (the iOS approach): one variant at the Download quality plus its audio/subtitle renditions, local
  playlists with relative names, clear AES-128 keys saved, byte ranges split into files, DRM and live refused.
  **No ffmpeg sidecar and no remux** (deviation from §2.9): mpv and hls.js play the local HLS folder, so there is
  nothing to keep LGPL-clean and `deps.yml` does not need an ffmpeg build for downloads.
- `yorin-net`: `Net::open` streams bodies of any size; the loopback proxy serves download folders
  (`/f/<token>/<path>`, ranges, no path escapes, converters such as `?as=vtt` for local subtitles).
- `yorin-db`: `v102-media-sync` exported from iOS (`media_sync_changes` + triggers; the schema snapshot matches iOS
  again) and `v903-desktop-downloads` (queue, airing reminders).
- `yorin-sync`: the Shiori Sync folder, MangaSync format 3 and media sync 1, ported from `MangaData/Sync` and
  `MangaSync` (models and short keys, per-field merge with iOS tie-breaks, local state and apply with the triggers
  suppressed, stubs, categories by `sync_uuid`, tracker tombstones, position devices and hints, placeholders as
  pending, `minReader`, the 6 h heartbeat, no media file before there is media). 48 tests, including golden files
  written from the Swift encoders (re-encoded byte for byte) and two/three-device round trips. Desktop publishes no
  settings/covers extras (as an iOS device without an extras store); other devices' covers are read and reported.
- In the app: the scheduler and Downloads screen, download buttons on episode rows (enabled), chapter rows and the
  movie page, the offline-first reader and player (with one online retry when a copy fails), delete after
  watching/reading, a storage limit, Clear cache; notifications (new chapters, new episodes, airing reminders with
  "Remind me" on the schedule, downloads) and background checks every 6 h; the tray/menu bar (Continue, Downloads,
  Check for Updates…, Quit); folder sync (picker, watcher, periodic and nudged passes, device list, "Continue at …
  · iPhone" on manga and show pages); automatic backups with the iOS defaults (12 h, keep 2); media keys and Now
  Playing for mpv (`souvlaki`, an M2 leftover). Background settings are Rust-owned (`core-prefs.json`).

**Exit criteria:**
- A chapter and an episode download, resume after a kill, and play offline: **the engine yes** — the public Big Buck
  Bunny HLS stream was downloaded live (64 files, 39 MB at 288p; stopped after 10 files, resumed with the 10 kept),
  and a CC0 MP4 stopped at 200 KB and resumed by `Range`; offline paths are wired in the reader and the player. **Not
  run inside the app** in this pass (another Yorin Dev instance was running, and the single-instance plugin hands
  launches to it), and no live source chapter was downloaded; no ffprobe/mpv on the machine to probe the folder.
- A phone and desktop sync through iCloud Drive in both directions with device attribution: **format and merge
  tested against iOS-shaped golden files and multi-device round trips only**; the real phone ↔ Mac round trip needs
  the user (below).

**Needs the user (by hand):** pick the iCloud Drive folder that holds `Shiori Sync` in Settings › Sync & Backup;
read a chapter / watch an episode on the iPhone and check the Mac shows it with "Continue at … · iPhone", then the
other way round; check `Shiori Sync/devices/<mac id>.json` and `media/<mac id>.json.gz` are accepted by the phones
(a real phone file as a golden fixture would harden the tests). In the app: download a chapter, an anime episode and
a movie, quit mid-download and relaunch, turn Wi-Fi off and read/play them; allow notifications in the OS prompt
(Settings › Notifications › Send a test notification); try the tray menu and media keys during mpv playback.

**Left for M4 follow-ups:** the mini player and pop-out (M2 leftover, not done); auto-downloads of new chapters /
rolling episodes (iOS `AutoDownloads`); "Remind me" refreshes the next airing only when the schedule is opened again;
notification clicks don't route yet (desktop plugin limits); a sync "forget device"; desktop custom covers in the sync
extras; per-source concurrency (2) is not in the UI; free-space display; Windows/Linux runs (SMTC needs the window handle,
MPRIS uses zbus); `block 0.1.6` (via souvlaki on macOS) has a future-incompatibility warning.

### Leftovers status (2026-11-30, branch `desktop/leftovers`)

**Done** (see `apps/desktop/README.md`):
- **Mini player and pop-out** (§1.5, §3.3, the M2/M4 leftover). Playback left the `/watch` page: one playback per window
  (`lib/player/playback.svelte.ts`) keeps the media flow (resume, skips, watched rule, progress writes, failover,
  sub/dub, up next, media keys) and `PlaybackHost` in the root layout owns the hls.js `<video>`, so playback outlives
  navigation. The corner player (M, or the button in the player's top bar) has play/pause, a seek bar, next episode,
  expand, pop out and close, and can be dragged to any corner. With mpv the core moves the native surface into the card
  (`player_surface`, a frame in the webview's coordinates) and the app gets a rounded transparent hole there (a clip
  path on the shell and a backdrop behind `body`), so the card's controls draw over the video. The pop-out (⇧⌘P) is an
  always-on-top `player` window on `/watch` with the episode, stream and position handed over; Expand hands it back.
  Only one window plays: the mpv session moves to the window that opens it, `player_close` acts only for the window
  that plays, the main window closes the pop-out before playing, and closing the pop-out lets its page write progress
  first. The corner player stays off the reader and the welcome flow (playback continues, with no card).
- **Automatic downloads** (§2.9, iOS `AutoDownloads`): new chapters of the chosen categories after the library update
  (J2K's include/exclude rule, unread only, not for series that had no chapters yet) and the rolling episode window
  (the next N unwatched episodes after the last watched one; N = 2 by default and per show). Automatic rows
  (`v904-desktop-auto-downloads`) wait while the OS reports battery power (macOS `pmset`, Windows
  `GetSystemPowerStatus`, Linux `power_supply`) or a metered connection (Linux NetworkManager only), stop at 95 % of the
  storage limit and finish without a notification.
- **Notification clicks** (§1.7): every notification carries a route (Updates or the series, the show page or the
  library, the show page or a source search for airing reminders, Downloads). `tauri-plugin-notification` 2.8 reports
  clicks on desktop (`on_action`: macOS while the app runs; Windows only while the toast is on screen; Linux through
  the `default` action), and the main window opens the route. Where a click isn't reported, focusing the window within
  two minutes of a notification shows a toast with Open.
- **Airing reminder rollover:** after a reminded episode airs, the reminder moves to AniList's next airing episode
  (`nextAiringEpisode`), or is removed when nothing more is scheduled.
- **Sync:** "Forget…" on other devices in Settings › Sync & Backup (confirmed first) removes that device's files only.
- **Small:** `yorin-net` lists cookies in a stable order (the flaky `jar_overrides_and_import`; 25/25 runs pass).
- **Phantom downloads fix (branch `desktop/fix-phantom-downloads`):** the title bar's download ring read the design
  mock (always "2 downloading", half full); it and the sidebar badge now count only real transfers (preparing or
  downloading). The scheduler's running items are RAII slots (released however a task ends; a cancelled task keeps
  its slot until it has stopped and is raced against the cancel flag), rows stored as running without a task go back
  to the queue on every pass (not only at launch), a late step never overrides Pause, and automatic items held on
  battery / a metered connection show "Waiting (on battery)" with **Download now** in Downloads.

**Not done:** the `block 0.1.6` future-incompatibility warning ("static of uninhabited type") stays: souvlaki 0.9.3
still depends on `block 0.1.6`, which has no newer release; fixing it means replacing souvlaki's macOS backend with
`objc2-media-player` (a small port, not a cheap patch). Metered connections aren't detected on macOS (`NWPathMonitor`
needs Swift/blocks) or Windows (WinRT connection cost).

**Needs the user (by hand):** with libmpv, play an episode, press M (corner player), browse, drag the card to each
corner, pause/seek/next from it, expand, then pop out (⇧⌘P), use media keys while it plays, Expand back and close the
pop-out with its window button (progress must be kept); the same with `?engine=hls.js`. In the installed app (clicks
don't reach `just desktop-dev` runs on macOS): Settings › Notifications › Send a test notification and click it
(opens Downloads), then a library update with new chapters and an airing reminder. Turn on "Download new chapters"
and "Keep the next episodes downloaded", unplug the power cable and check automatic rows wait. Forget a stale device in
Settings › Sync & Backup.

### Torrent streaming status (2026-11-30, branch `desktop/torrent-streaming`)

Asked for by the user after the trade-offs were explained (BitTorrent uploads and shows the IP address to the swarm;
debrid is the safer route). Opt-in, desktop only, like Stremio's streaming server.

**Done** (see `apps/desktop/README.md`, "Torrent streaming"):
- `yorin-torrent` on **librqbit 9.1.0** (Apache-2.0, pinned): magnets from the add-on's `infoHash` + `sources` +
  public trackers; file choice (`fileIdx`, the add-on's file name, `SxxEyy`/`1x05` in season packs, the largest
  video); a session that never listens (no port, no UPnP, no LSD, DHT without persistence), uploads nothing by default
  (rqbit `disable-upload`) or at most 20 KB/s, adds only the chosen file, streams with rqbit's position-based piece
  priority, and deletes the torrent with its data when the player closes (or pauses it with "keep until quit"); the
  cache (`<app cache>/torrents`, cap 2 GB by default) is emptied at launch and at quit.
- The loopback proxy's `/t/<token>/<name>` route (`RangeSource`): mpv and hls.js play a plain HTTP file with ranges.
- `yorin-stremio` keeps torrents (`fileIdx`, `sources`, seeders and size from the add-on's text) next to the hidden
  count; the app lists them only with the setting on, after HTTP/debrid streams (only a stream clearly in another
  language ranks lower, the stream picker's language rule), with the "P2P" chip (`tags.source = p2p`).
- Safeguards: off by default; a one-time explanation sheet; "Only when a VPN is connected" (on by default; best-effort
  detection, `yorin_torrent::vpn`) that marks torrent streams "Needs a VPN" and pauses a playing torrent when the VPN
  drops; upload off by default; no seeding after playback; a torrent whose player stopped polling is closed after
  45 s; downloads never use torrents; no torrent search.
- Player (`lib/player/playback.svelte.ts`, so it also runs in the corner player and the pop-out): a P2P chip (peers,
  speed, downloaded %), and the batch 5 rule for torrents: 20 s without playing or while stalled with no new data →
  the next stream that can start (blocked "Needs a VPN" rows are skipped and greyed out in the stream list).

**Left:** the VPN check is heuristic (split tunnels on macOS/Windows count as connected); rqbit can't evict pieces of
the file being played, so a file larger than the cache cap is still kept whole while it plays; Windows and Linux runs
of the engine and the VPN check; a per-add-on "returns torrents" flag is learnt from answers (plus the manifest text).

**Total to a complete v1 (M0–M4):** about **28–36 weeks**. Books and social follow. A usable
manga-first beta lands at the end of M1 (about 10–13 weeks), and a "watch + read" beta at the end
of M2.

---

## 10. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| **Player compositing** (Windows airspace, Wayland overlay limits) | High: the premium player is the core feature | The spike in M0 with go/no-go per OS; hybrid A/B strategy; hls.js fallback always available; track Tauri/wry WebView2 composition hosting as the upgrade path |
| **Jsoup/SwiftSoup parity in the Rust HTML layer** | Medium: subtle source breakage | Run every extension's `tests.json` in CI; port the known-difference table; case-insensitive classes; a shared fixture snapshot |
| **QuickJS behaviour vs JavaScriptCore** | Low–medium | Android already runs these scripts on QuickJS; conformance suite; per-source engine flags are not needed |
| **Sites break, keys rotate** | Ongoing | Scripts update without an app update (same repos as mobile); source health UI; base URL override |
| **macOS Gatekeeper friction** (no notarization) | Medium for adoption | Clear install page; updater avoids repeat prompts; recommend the $99 account once there are users |
| **Windows SmartScreen** | Medium | Signing options D9; keep the installer name and publisher stable |
| **libmpv/ffmpeg LGPL builds in CI** | Medium (build engineering) | `deps.yml` cached artifacts; GPL dev builds locally; D4 could remove the need |
| **Schema drift vs iOS** | Medium | Exported `shared/schema` plus migration-name parity tests; the `v900+` namespace for desktop additions |
| **Backup compatibility** (new `appId`, books field) | Medium | Golden fixtures both ways; mobile apps already ignore unknown 7700 subfields; reserve 7701 across apps first |
| **Scope** (this is three apps in one) | High | Strict milestones; manga beta first; Books and social are separable; the clean-UI rule cuts feature creep |
| **Tracker OAuth redirect registration** | Low–medium | Deep link plus loopback fallback; PIN (Simkl) avoids redirects; Trakt uses PKCE with a registered redirect |
| **WebView differences** (WebKitGTK lags in CSS/View Transitions, codec support) | Medium on Linux | Feature-detect; crossfade fallback; mpv handles video so codecs matter only for previews |
| **Legal exposure of streaming sources** | Policy | Same house rules as mobile: no seeded piracy movie sites, no TorBox, torrents hidden by default (desktop torrent streaming is opt-in behind an explanation sheet and a VPN gate, plays only what add-ons return), no challenge bypass, unverified badges, nothing source-specific in social activity |

---

## 11. Feature parity checklist (vs mobile)

These are carried from iOS/Android unless noted. Each is mapped to a milestone.

- Library: categories (create/rename/reorder/delete/set), smart categories and shelves,
  duplicate detection, filters (unread, downloaded, tracked, started, completed), sort, display
  modes, update rules and release rhythm, "Surprise me", library insights → M1 (insights M3).
- Manga page: custom info edits (`manga_custom_info`), scanlator filter, chapter list ops (mark
  read below, download range, bookmarks), migrate source → M1 (migrate M3).
- Reader: everything in §4.1; Live Text equivalent (OCR) later.
- Media: everything in MEDIA_PLAN batches 1–5, with MKV/ASS for free through mpv (on iOS this is
  the optional batch 6).
- Tracking: Mihon's tracker set as the long-term target; enhanced trackers (Komga/Kavita/Suwayomi)
  later.
- Stats, recaps, habits: M3+ (port `AppDatabase+Stats`, `Recaps`, `Habits`).
- Backups and sync: M1/M4.
- What's new: a showcase sheet per milestone, as on mobile.

---

## 12. Next steps after approval

1. Answer the open decisions below (especially D1, D4, D6, D9).
2. Create the repo (D2) with the §8 layout; run `scripts/sync-shared.sh` to vendor the contracts
   and fixtures.
3. M0, week 1: skeleton plus the **player spike** in parallel, with a spike report and a decision
   per OS.
4. Generate `shared/design/palettes.json` and `shared/backup/field-plan.json` from Swift; reserve
   backup field 7701 (books) in `BackupFieldPlan.swift` and in Android's table.
5. Register tracker clients or redirects for desktop (D6).

---

## 13. Open decisions

| # | Decision | Options | Recommendation |
|---|---|---|---|
| **D1** | Frontend framework | Svelte 5 + SvelteKit SPA / React 19 + TanStack Router | **Svelte 5** (§2.11) |
| **D2** | Repo | New `shiori-desktop-src` laid out as a monorepo slice / start the monorepo now / `desktop/` inside the iOS repo | **New repo, monorepo-shaped**; move when the monorepo happens |
| **D3** | Release repo and naming | `yorinapp/yorin-desktop` releases; app name "Shiori" (same as mobile), bundle id `app.shiori.desktop` | As stated; a "Shiori Friends" desktop build only with M6a |
| **D4** | Open-source the desktop app? | Private source + LGPL libmpv/ffmpeg builds / public source (GPL-compatible) enabling GPL builds and SignPath free signing | Private for now with LGPL builds; revisit at M4 (open source would unlock free Windows signing) |
| **D5** | Player per platform | §3.1 hybrid, confirmed by the spike | Approve the spike plan; accept hls.js fallback where a platform fails |
| **D6** | Tracker clients | Reuse mobile client ids (add desktop redirects) / register "Shiori Desktop" clients | **Separate desktop clients** (isolates rate limits and redirect lists) |
| **D7** | Paid Apple Developer account | Stay unsigned / buy ($99/yr) | Stay unsigned through M2 betas; buy before a wider release |
| **D8** | Linux packaging | AppImage + deb + rpm / also Flathub | AppImage + deb + rpm now; Flathub after M4 |
| **D9** | Windows signing | Unsigned / Azure Trusted Signing (check eligibility) / SignPath (needs OSS) / OV cert | Unsigned for betas; Azure Trusted Signing if eligible, otherwise revisit with D4 |
| **D10** | Social scope on desktop | Skip / private parity (M6a) / open social (M6b) | M6a only after M4; M6b is its own approved plan |
| **D11** | Books sync field | Reserve top-level 7700→7701 `books` in ShioriExtras now / defer | Reserve now (cheap, avoids collisions) |
| **D12** | Hover trailers | Off by default / on | **Off** by default (clean, quiet, saves bandwidth) |
| **D13** | Aidoku (`.aix`) sources on desktop | Later via `wasmtime` / never | Later (post-M4), only if the user relies on Aidoku sources on iOS |
| **D14** | Android folder sync | Add `Shiori Sync` support to Android so Windows + Android users can sync / backups only | Worth doing after desktop M4; it is a separate Android task |

## Decisions taken (2026-11-29)

The user asked me to decide using the recommendations, after the rename to **Yorin** and the move to a monorepo. Any of these can be changed later.

| # | Decision |
|---|---|
| D1 | **Svelte 5 + SvelteKit** (SPA build in Tauri). |
| — | Platforms: **Windows + Mac together** first (Linux AppImage/deb/rpm from the same CI). Sync: the existing folder sync + backups (any synced folder); Android folder sync later. |
| D2 | Desktop lives in the **Yorin monorepo** at `apps/desktop` (not a separate repo). It starts right after the monorepo move. |
| D3 | App name **Yorin** (bundle id `app.yorin.desktop`); releases in a public `yorinapp/yorin-desktop` repo. A "Yorin Friends" desktop build comes only with M6a. |
| D4 | **Private source** with LGPL libmpv/ffmpeg builds; revisit at M4. |
| D5 | Spike plan approved: mpv hybrid per OS, hls.js fallback where a platform fails. |
| D6 | **Separate desktop tracker clients** (register "Yorin Desktop" on AniList/MAL/Trakt/Simkl when M3 starts). |
| D7 | The user **already has a paid Apple Developer account**: Mac builds are signed + notarized from the first beta (Developer ID). The same account is used for iOS (see below). |
| D8 | AppImage + deb + rpm now; Flathub after M4. |
| D9 | Unsigned Windows betas; check Azure Trusted Signing eligibility before M4. |
| D10 | Social on desktop: M6a (private Friends parity) only after M4. |
| D11 | **Reserve** ShioriExtras 7700→7701 for books now. |
| D12 | Hover trailers **off** by default. |
| D13 | Aidoku `.aix` on desktop: later, only if needed. |
| D14 | Android folder sync: after desktop M4, as a separate Android task. |

Order (see PLATFORM_ARCHITECTURE.md): finish media batch 3 (iOS) and batch 4 (both) → monorepo move (repo renamed `shiori` → `yorin`) → batch 5 in the monorepo, with desktop M0 and website phase 1 running in parallel.

Confirmed by the user on 2026-11-29 through questions: Svelte 5; Windows + Mac first; private source; Apple account already bought (use it for Mac AND iOS); unsigned Windows betas; separate "Yorin Desktop" tracker apps; social after the core app; AppImage + deb + rpm; hover trailers off; Aidoku later if needed; folder sync + backups.
