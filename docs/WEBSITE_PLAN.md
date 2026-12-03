# Shiori website: plan

The public website for Shiori. **Phase 1** presents the product and hands out downloads.
**Phase 2** adds accounts and a sync/tracking dashboard. **Phase 3** grows it into a web app for the
things a browser does well. It is written to be decision-ready: **Decided** rows are what we'd do,
**Open** rows need the user's call, each with a recommendation.

Written 2026-11-29. It builds on `docs/PLATFORM_ARCHITECTURE.md` (the site is `apps/web` in the
monorepo and shares `packages/ui` with desktop), `docs/DESKTOP_PLAN.md` (stack, design rules),
`docs/MEDIA_PLAN.md` (modes, "not seeded" rule) and the release docs (`RELEASING-IOS.md`, mihon's
`RELEASING-SHIORI.md`). Planning only; no site code exists yet.

**Hard rule:** clean, uncluttered, premium, the same as the apps. Few accents, generous spacing,
one idea per section, no ad-style clutter, motion that is quiet and purposeful.

## Status (2026-11-30): phase 1 built, not deployed

The product is now **Yorin** and the domain is **yorin.app** (Q1 answered). `apps/web` holds the phase 1 site:
`/`, `/download`, `/changelog`, `/privacy`, `/legal`, `404.html`, sitemap, robots, web manifest, OG image and
icons. How to develop and the exact, user-run Cloudflare Pages steps (Git integration or `wrangler pages
deploy`, `yorin.app` + `www` → apex redirect, SSL settings) are in **`apps/web/README.md`**.

Differences from the plan below, on purpose for a first version:

| Plan | Built | Why |
| --- | --- | --- |
| `packages/ui` shared with desktop | Tokens, Crescent O, wordmark and poster art **copied** from `apps/desktop` | `packages/ui` doesn't exist yet; no cross-app imports |
| Paraglide i18n | English only, no i18n library | Q6 recommendation; add with the second language |
| Per-platform pages `/download/ios` … and `/sources`, `/faq`, `/press` | One `/download` page; FAQ on `/`; no sources or press page | Phase 1 scope as approved; later milestones |
| Client-side release refresh | Build-time data only, stable `releases/latest` fallbacks | No runtime third-party requests; strict CSP (`connect-src 'self'`) |
| satori/resvg OG images per page | One OG image rendered by `pnpm images` (Playwright) and committed | Fewer build dependencies |
| Deploy via GitHub Actions only | README documents both Git integration and local `wrangler pages deploy` | User's choice; `web.yml` not written yet |
| Cloudflare Web Analytics (Q3) | None; the privacy page says so | Q3 left open; turning it on means editing `/privacy` |

Open: the SideStore source URL (`sidestore/yorin.json` on `yorin-ios` main) returned 404 on 2026-11-30, so
"Add source" works only once that file is published.

---

## 0. Summary

| # | Topic | Status | Recommendation |
|---|---|---|---|
| W1 | Framework | Decided | **SvelteKit 2 + Svelte 5**, `adapter-static`, everything prerendered. Same stack as desktop, so `packages/ui` is shared directly. |
| W2 | Hosting | Decided (recommendation) | **Cloudflare Pages**: free, unlimited bandwidth, preview deploys per branch, free cookieless analytics, and Workers on the same platform when phase 2 needs a tiny backend. Deployed from GitHub Actions (direct upload), so Cloudflare never needs access to the private repo. |
| W3 | Release data | Decided | Fetched from the GitHub Releases API **at build time**; the release workflow triggers a rebuild. A small client-side refresh catches anything newer. |
| W4 | Design | Decided | `packages/ui` tokens and primitives (DTCG tokens from `contracts/design`); light/dark following the OS. |
| W5 | i18n | Decided | **Paraglide JS** (same as desktop), English at launch, prerendered per locale (`/`, `/de/` …). |
| W6 | Analytics | **Open** (Q3) | **Cloudflare Web Analytics** (free, cookieless, no banner), or none. |
| W7 | Domain | **Open** (Q1) | User picks and buys; options in §6. |
| W8 | Web app scope | Decided (recommendation) | Library, tracking, discovery, social and backups in the browser. **Sources stay on-device**: no hosted scraping proxy. |

---

## 1. Phase 1: presentation and downloads

### Pages

| Route | Content | Data |
|---|---|---|
| `/` | Hero, mode tour (Manga · Anime · Movies & TV), platform strip, highlights, download CTA | Static + latest version from releases |
| `/download` | Auto-detected platform first, all platforms below, install guides | GitHub Releases (build time + refresh) |
| `/download/ios` | SideStore / AltStore install, IPA, step-by-step SideStore setup with screenshots, "free Apple ID: re-sign every 7 days" note | `yorin-ios` releases |
| `/download/android` | APK, Obtainium, update info, "Play Protect warning" note | `yorin-android` releases |
| `/download/desktop` | Windows / macOS / Linux installers, Gatekeeper and SmartScreen help (from DESKTOP_PLAN §7.1) | `yorin-desktop` releases |
| `/sources` | How sources work, the official repos, searchable list of manga sources, media repo summary, "add a repo" help | `shiori-extensions` `repo/index.json`, `repo/media.json` (build time, nightly rebuild) |
| `/changelog` | Release notes per version, filter by platform | Release bodies (Markdown) |
| `/faq` | Install, updates, backups between apps (Mihon/Aniyomi compatible), sync, sources, trackers | Static |
| `/privacy` | No account needed, no tracking in the apps, what the optional services (trackers, social) receive | Static |
| `/legal` | Disclaimer: Shiori ships **no content**; sources are third-party and user-added; DMCA/contact; licences (Mihon Apache-2.0, libmpv LGPL, attributions) | Static |
| `/press` | Logo pack, app icon, screenshots, one-paragraph description, colours | Static assets |
| `/404`, OG images, `sitemap.xml`, `robots.txt` | | Build time |

### Download mechanics

| Platform | Primary action | Secondary | Notes |
|---|---|---|---|
| iOS | **Install with SideStore**: `sidestore://install?url=<Shiori.ipa download URL>` | `altstore://install?url=…`, direct IPA download, setup guide | Same deep links the in-app updater uses. Also publish an **AltStore/SideStore source** (`/altstore/source.json`, generated at build) so users can add Shiori as a source and get updates in SideStore. |
| Android | **Download APK** (`Shiori-arm64.apk`) | **Add to Obtainium** (`obtainium://add/https://github.com/yorinapp/yorin-android`, with the APK filter `^Shiori-arm64\.apk$` shown, since releases carry two APKs), QR code on desktop browsers | The app's own updater keeps it current. |
| Desktop | OS auto-detected (`navigator.userAgentData.platform`, falling back to the UA): `-setup.exe`, `.dmg`, `.AppImage` | MSI, `.deb`, `.rpm`, all assets list | The Tauri updater handles updates. |

- **Only plain builds are linked.** Asset names are matched exactly: `Shiori.ipa`,
  `Shiori-arm64.apk` and desktop installers. `Shiori-Friends*` and `Tachiyomi*` assets are never
  shown.
- A release is used only when it's not a draft or pre-release (the same rule as the updaters). Tags
  are parsed the same way: `v<version>-<build>` (mobile), `v<version>` (desktop).
- GitHub's unauthenticated API allows 60 requests an hour per IP, so the browser never depends on
  it: the build bakes the data in, and the client refresh is best-effort with a 10-minute
  `sessionStorage` cache.

### Content rules

- **Screenshots never show copyrighted covers or pages.** Use public-domain or CC-licensed works
  and our own placeholder art (the app's debug showcase pages, `MEDIA_PLAN`'s placeholder colours).
- The sources page lists the manga index by name and language; NSFW entries are hidden. Media
  sources are summarised (count, repo URL, how to add a repo) rather than promoted one by one, and
  no source links out to the sites it reads (Q5). Nothing from the "not seeded" list appears.
- Tone: confident and plain. The tagline is about reading and watching in one place, never about
  free content.

### Tech

| Area | Choice |
|---|---|
| Framework | SvelteKit 2, Svelte 5 runes, TypeScript, `adapter-static`, `prerender = true` everywhere |
| Styling | `packages/ui` (CSS custom properties from tokens, bits-ui primitives, Lucide icons); no Tailwind |
| Images | `@sveltejs/enhanced-img` (AVIF/WebP, responsive sizes); short autoplay clips as muted, `preload="none"` MP4/WebM with a poster |
| i18n | Paraglide JS; `hreflang` alternates; English first, more languages when the app's own translations exist |
| SEO | Prerendered HTML, per-page title/description, JSON-LD `SoftwareApplication` per platform, sitemap |
| OG images | Generated at build with satori + resvg (one per page and per release) |
| Performance budget | LCP < 1.5 s on 4G, < 100 KB JS on `/`, Lighthouse ≥ 95 in all four categories (enforced in `web.yml`) |
| Accessibility | WCAG 2.2 AA, keyboard paths, `prefers-reduced-motion` respected |

### Wireframe: home (`/`)

```
┌────────────────────────────────────────────────────────────────────────────┐
│  ◐ Shiori            Features   Sources   Changelog   FAQ      [Download]  │
├────────────────────────────────────────────────────────────────────────────┤
│                                                                            │
│              Read and watch, beautifully. In one place.                    │
│      Manga, anime, movies and TV with your trackers, on every device.      │
│                                                                            │
│           [ Download for iPhone ]     All platforms →                      │
│                 v0.21.3 · free · no account needed                         │
│                                                                            │
│        ┌──────────┐   ┌──────────────────────────────┐   ┌──────────┐      │
│        │  phone   │   │      desktop window          │   │  phone   │      │
│        │  reader  │   │      (anime show page)       │   │  player  │      │
│        └──────────┘   └──────────────────────────────┘   └──────────┘      │
├────────────────────────────────────────────────────────────────────────────┤
│             (  Manga  ·  Anime  ·  Movies & TV  )   ← mode tour tabs       │
│                                                                            │
│   ┌────────────────────────────┐    Library that stays out of the way      │
│   │   screenshot / 6 s clip    │    Categories, updates, downloads.        │
│   │   for the selected mode    │    ─────────────────────────────          │
│   └────────────────────────────┘    A reader / player that disappears      │
│                                     Gestures, skip intro, resume.          │
├────────────────────────────────────────────────────────────────────────────┤
│   Trackers            Backups that travel       Sources you choose         │
│   AniList · MAL ·     Mihon & Aniyomi           Add a repo; Shiori         │
│   Kitsu · Trakt       compatible                ships no content           │
├────────────────────────────────────────────────────────────────────────────┤
│        iOS        Android        macOS        Windows        Linux         │
│                         [ Get Shiori ]                                     │
├────────────────────────────────────────────────────────────────────────────┤
│  Download · Sources · Changelog · FAQ · Privacy · Legal · Press · GitHub   │
└────────────────────────────────────────────────────────────────────────────┘
```

### Wireframe: download (`/download`)

```
┌────────────────────────────────────────────────────────────────────────────┐
│  ◐ Shiori            Features   Sources   Changelog   FAQ      [Download]  │
├────────────────────────────────────────────────────────────────────────────┤
│   Get Shiori                                    Latest: v0.21.3 · Nov 29   │
│                                                                            │
│   ┌── Detected: iPhone ───────────────────────────────────────────────┐    │
│   │  [ Install with SideStore ]   AltStore · Download IPA (48 MB)      │    │
│   │  First time? SideStore setup guide (5 min) →                       │    │
│   │  Updates arrive inside the app.                                    │    │
│   └────────────────────────────────────────────────────────────────────┘    │
│                                                                            │
│   ┌─ iOS ────────────┐  ┌─ Android ─────────┐  ┌─ Desktop ─────────────┐   │
│   │ SideStore        │  │ [ Download APK ]  │  │ Windows  .exe · .msi  │   │
│   │ AltStore         │  │ Add to Obtainium  │  │ macOS    .dmg         │   │
│   │ IPA              │  │ ▢ QR code         │  │ Linux    AppImage ·   │   │
│   │ Guide →          │  │ Guide →           │  │          .deb · .rpm  │   │
│   └──────────────────┘  └───────────────────┘  │ Guide (Gatekeeper,    │   │
│                                                │ SmartScreen) →        │   │
│                                                └───────────────────────┘   │
│   What's new in 0.21.3                                                     │
│   • …release notes, first 5 lines…                    Full changelog →     │
│                                                                            │
│   All releases on GitHub →     Verify downloads (SHA-256) ▸                │
└────────────────────────────────────────────────────────────────────────────┘
```

---

## 2. Phase 2: accounts and dashboard

The apps have no accounts today: sync is the private **Shiori Sync folder** and backups. Phase 2
must not make an account necessary for anything the apps already do. It's split so the first half
needs no server.

### 2a. No-server features (client-only)

| Feature | How |
|---|---|
| **Backup viewer** | Drop a `.tachibk` (Shiori, Mihon, Aniyomi) into the page; it's decoded **in the browser** by `core/shiori-backup` compiled to WASM. Library, categories, reading/watching stats; export CSV; nothing is uploaded. It shows off the shared core and has no privacy cost. |
| **Tracker overview** | Connect AniList (OAuth implicit grant works in the browser) and see lists, airing schedule and progress across manga and anime. Trakt needs a client secret, so it waits for 2b's Worker. Tokens stay in the browser. |

### 2b. Accounts (opt-in)

| Feature | How |
|---|---|
| Sign-in | Supabase Auth (email magic link, GitHub, Apple, Google), PKCE |
| Profile | Display name, avatar, connected trackers, devices |
| Connections | AniList, MAL, Kitsu, Trakt, Simkl via OAuth; secrets held by a Cloudflare Worker / Supabase edge function, never in the page |
| Sync dashboard | Devices and last sync, library counts, "continue" list |
| **Continue across devices** | Apps opt in to upload a small **progress snapshot** (title, source id, chapter/episode, position, timestamp) per device. The web shows "Continue at E5 12:31 · iPhone" and deep-links `shiori://` into the right app. Full libraries stay on devices and in the sync folder. |

**Decided (recommendation): a separate Supabase project for public accounts**, not the Friends
project. The Friends project holds private social data and card tooling; mixing a public sign-up
surface into it widens its attack surface and its RLS rules. Contracts for the snapshot go in
`contracts/sync/` like the folder format.

**Open (Q4):** whether cloud progress sync is wanted at all, given that the folder sync is private
by design. Recommendation: build 2a first; decide on 2b once desktop M4 (folder sync) shows how far
the folder approach goes.

---

## 3. Phase 3: the web app

### What fits in a browser

| Feature | Web? | Why |
|---|---|---|
| Library browse, categories, stats | ✅ | From the snapshot (2b) or a dropped backup (2a) |
| Tracking (lists, progress edits, scores) | ✅ | Tracker APIs are web APIs |
| Discovery and recommendations | ✅ | AniList (CORS-enabled GraphQL), Cinemeta (Stremio add-ons must send CORS headers), trending/season/airing |
| Social (profiles, activity, League) | ✅ | Supabase realtime; follows DESKTOP_PLAN §6 when social opens up |
| Backups (view, convert, merge) | ✅ | WASM core, no upload |
| **Reading manga from sources** | ❌ in the browser alone | See CORS below |
| **Watching from sources** | ❌ mostly | See video below |
| Remote control / handoff | ✅ later | "Open on desktop" via `shiori://`, or the desktop app as a local companion |

### Why sources stay on-device

- **CORS.** A page can only read cross-origin responses the site allows. Manga and anime sites
  don't send `Access-Control-Allow-Origin`, and source scripts need to set `Referer`, `Origin`,
  `User-Agent` and cookies, which browsers forbid. The extension runtimes can't run usefully in a
  plain browser tab.
- **A hosted proxy would fix CORS and create worse problems:**
  - *Legal:* our server would be fetching and relaying third-party content. That turns
    "the app ships no content" into "Shiori's server serves it", invites DMCA notices against the
    domain and the host, and breaks Cloudflare's terms for proxying media.
  - *Abuse:* an open fetch proxy gets used for scraping, spam and attacks; sites ban its IPs, which
    then breaks sources for everyone.
  - *Cost:* video through a proxy is the expensive kind of bandwidth.
- **Client-side alternatives, for later only:** a browser extension (host permissions allow
  cross-origin fetches from the user's own browser and IP) or the desktop app acting as a local
  companion the web app talks to. Both keep traffic on the user's device. Neither is planned yet.

**Recommendation:** the web app is about **library, tracking, social, discovery and backups**.
Reading and watching happen in the apps, reached through "Open in Shiori" deep links.

### Video constraints

- Browsers play HLS through MSE (hls.js) or natively in Safari, but **can't set the `Referer` and
  other headers** that header-strict hosts require, and the media is cross-origin without CORS.
- Stremio add-ons that return CORS-friendly direct HTTP streams could play; torrents can't (and are
  hidden anyway, per MEDIA_PLAN).
- Result: at most trailers and an "experimental" player for add-on streams that happen to work.
  Not a phase 3 goal.

---

## 4. Hosting, costs, CI, security

### Hosting options

| Option | For | Against |
|---|---|---|
| **Cloudflare Pages** (recommended) | Free with unlimited bandwidth; preview URLs per branch; Workers/KV for phase 2; free cookieless analytics; DNS and domain at cost in one place | Another account to manage |
| GitHub Pages | Zero setup, free | Public repo or paid plan for private sources; no previews; no server side for phase 2 |
| Vercel | Best SvelteKit DX | Hobby tier is non-commercial; bandwidth limits; costs grow fastest |

### Costs

| Item | Phase | Cost |
|---|---|---|
| Domain | 1 | ~$10–40 a year (`.app`/`.com`), more for `.moe` or premium names |
| Cloudflare Pages + Web Analytics | 1 | $0 |
| Cloudflare Workers (OAuth secrets, release cache) | 2 | $0 within 100k requests a day |
| Supabase (public accounts project) | 2b | $0 on free (it pauses after a week idle); **$25/month Pro** once real users depend on it |
| Email (magic links) | 2b | Supabase's built-in sender for testing; a provider like Resend (free tier) for production |

### CI deploy

- `web.yml` (path filter `apps/web/**`, `packages/ui/**`, `contracts/design/**`): build, check,
  Lighthouse budget, deploy a **preview** for branches, production for `main`.
- Rebuild triggers: the `release.yml` web job after any release; a nightly schedule (refreshes the
  sources list from `shiori-extensions`); manual dispatch.
- Deploy with `wrangler pages deploy` using `CLOUDFLARE_API_TOKEN` (Pages edit only) and
  `CLOUDFLARE_ACCOUNT_ID`, both GitHub Actions secrets.

### Security

- Static site: no secrets in the bundle; a strict **CSP** (`default-src 'self'`, `connect-src`
  limited to `api.github.com`, `raw.githubusercontent.com` and, in phase 2, the Supabase and tracker
  hosts), HSTS, `X-Content-Type-Options`, `Referrer-Policy: strict-origin-when-cross-origin` via
  Cloudflare `_headers`.
- Download integrity: show SHA-256 per asset (computed in the release workflow and attached as
  `SHA256SUMS`).
- Phase 2: Supabase **anon key + RLS** on every table, PKCE OAuth, tracker secrets only in a
  Worker/edge function, Turnstile on sign-up, rate limits on the Worker.
- Dependencies: Dependabot / `pnpm audit` in CI; no third-party scripts besides the optional
  analytics beacon.

---

## 5. Milestones

Effort is for one developer with AI agents, full-time-equivalent, tests at the end of each
milestone.

| # | Scope | Exit criteria | Effort |
|---|---|---|---|
| **W0** | `apps/web` skeleton, `packages/ui` tokens and primitives (shared with desktop M0), Cloudflare project, `web.yml` with previews | Preview URL deploys from a branch; tokens match the apps' palettes | 2–3 days |
| **W1** | Home, mode tour, download pages with live release data, install guides, AltStore source JSON | Download buttons point at the right asset for each OS; SideStore deep link installs on a device | 1–1.5 weeks |
| **W2** | Sources, changelog, FAQ, privacy, legal, press, OG images, sitemap, i18n scaffolding, analytics (if Q3 = yes) | Lighthouse ≥ 95; legal text reviewed by the user | 1 week |
| **W3** | Domain, launch, release workflow triggers rebuilds | A real release shows up on the site without manual steps | 1–2 days |
| **P2a** | Backup viewer (WASM core), AniList overview | A Mihon and an Aniyomi backup decode in the browser with the same counts as the apps | 1.5–2 weeks (after UniFFI/WASM step 1) |
| **P2b** | Accounts, connections, sync dashboard, continue across devices (needs app changes on both mobiles) | Progress from a phone appears on the web and deep-links back | 3–4 weeks + app work |
| **P3** | Web app: library, tracking edits, discovery, social | Parity matrix rows marked ✅ for web | Its own plan, after P2b |

Phase 1 (W0–W3) is about **3–4 weeks**.

---

## 6. Open questions for the user

| # | Question | Recommendation |
|---|---|---|
| Q1 | Domain | Check and buy one of: `shiori.app`, `getshiori.app`, `shioriapp.com`, `shiori.watch`, `shiori.moe`, `useshiori.com` (availability not checked). Prefer a short `.app` (HTTPS-only TLD). Note: "Shiori" is also the name of an open-source bookmarks manager, so a qualified name (`getshiori`, `shioriapp`) helps search. |
| Q2 | Hosting | Cloudflare Pages |
| Q3 | Analytics | Cloudflare Web Analytics (cookieless, no banner), or none |
| Q4 | Cloud progress sync (2b) | Build 2a first; decide after desktop M4 |
| Q5 | How much of the sources list to show | Manga index by name and language, media as a summary, no outbound links to source sites |
| Q6 | Languages at launch | English only; add the apps' strongest translations later |
| Q7 | Start before or after the monorepo migration? | After: it depends on `packages/ui` and the release workflow (`PLATFORM_ARCHITECTURE.md` phase 5) |
| Q8 | Brand assets | A short screen-recorded clip per mode, made with public-domain titles; the user approves them before launch |
