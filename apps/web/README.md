# Yorin website (yorin.app)

Phase 1 of `docs/WEBSITE_PLAN.md`: the presentation site and downloads. SvelteKit 3 + Svelte 5, TypeScript
strict, `adapter-static`; every page is prerendered to plain HTML. No analytics, no cookies, no third-party
requests at runtime (fonts and images are self-hosted).

| Route | Content |
| --- | --- |
| `/` | Hero, the three modes, features, Yorin account, platforms, open source, FAQ |
| `/download` | "Reinstall once" note, iPhone (SideStore), Android phone/TV APKs and Obtainium, Mac/Windows/Linux, latest notes |
| `/changelog` | Release notes from the iOS, Android and desktop repos in one timeline, filterable by platform |
| `/guides/suwayomi` | Setting up a Suwayomi server for Android extensions (linked from the apps' Add server screens) |
| `/privacy`, `/legal` | Privacy and disclaimer |
| `/credits` | Authors and licences of every work shown in the screenshots |
| `/404` | Becomes `404.html`, which the Worker serves for unknown paths (`not_found_handling`) |
| `/sitemap.xml` | Generated from the route files (every page but `/404`); `robots.txt`, `site.webmanifest`, `_headers` live in `static/` |

## Develop

```sh
just web-dev      # http://localhost:5180
just web-check    # typecheck, lint, unit tests, production build
just web-build    # production build into apps/web/build
```

or inside `apps/web`: `corepack pnpm install`, then `pnpm dev | check | lint | test | build`.

- `pnpm smoke [dir]` serves `build/` like the Worker and checks every page at 1440 and 390 px in dark and
  light (console errors, third-party requests, overflow, titles, no links to social builds); with `dir` it
  also writes screenshots. Needs Playwright's Chromium (`CHROMIUM_PATH` to override).
- `pnpm shots <captures dir>` rebuilds the app screenshots (see "Screenshots").
- `pnpm images` re-renders `static/og.png` and the PNG icons from `scripts/brand/` (the brand pack's
  Crescent O). The outputs are committed; normal builds need no browser.

## Release data

`src/lib/server/github.ts` reads the GitHub Releases API for `yorinapp/yorin-ios`, `yorinapp/yorin-android` and
`yorinapp/yorin-desktop` **at build time only**. Rules (in `src/lib/releases.ts`, tested in `src/lib/releases.test.ts`):

- Only published, non-pre-release releases that carry the plain asset, matched by `assetPatterns` in
  `src/lib/site.ts`: `Yorin.ipa` or `Shiori.ipa`; `Yorin-arm64.apk` or `Shiori-arm64.apk` (Android up to 0.22.5
  uses the old names) plus the `armeabi-v7a` TV APK. Releases named for the social build are skipped;
  `*-Friends*` assets are never linked. The Obtainium filters accept both names too.
- Desktop releases need at least one installer (`_macos_arm64.dmg`, `_macos_x64.dmg`, `_windows_x64-setup.exe`,
  `.msi`, `_linux_x64.AppImage`/`.deb`/`.rpm`). The newest one feeds the download buttons; when it has no Linux
  packages, the page says Linux comes with the next release. Their notes lose the "Install" section.
- Release-note lines about the social builds (Friends, League, Arena, cards, "which file") are removed.
- Any failure (offline, rate limit) gives empty data; pages fall back to the stable `releases/latest` links.
  `YORIN_OFFLINE=1` skips the fetch. An optional `GITHUB_TOKEN` in the build environment only raises the
  rate limit; it never reaches the client.

The site only changes when it is rebuilt: `.github/workflows/deploy-website.yml` rebuilds and deploys it after each app release (see "Rebuild on release").

## Design

Tokens in `src/lib/styles/tokens.css` are copied from the desktop app (`apps/desktop/src/lib/ds/tokens`, the
"yorin" palette: Moonlit light / Night ring dark, per-mode accents). The Crescent O and wordmark
(`src/lib/brand`) are copies of the desktop components. Nothing is imported across
app folders; when `packages/ui` exists, both apps should move to it. The site is dark-first; the theme button
stores its choice in `localStorage` (`static/theme-init.js` applies it before first paint). Motion respects
`prefers-reduced-motion`.

## Screenshots

The images on `/` and `/download` are real captures of the apps, framed by `PhoneFrame` / `WindowFrame` (plain
CSS devices, no maker's frames or logos) and rendered by `Shot` (AVIF + WebP + JPEG, `srcset`, explicit size, lazy
below the fold). **Only public-domain or CC-licensed works may appear in a capture** (Pepper&Carrot, PD newspaper
comics, Blender open movies); every work shown must be listed in `src/lib/credits.ts` (the `/credits` page).
No real account names, emails or tracker usernames.

`pnpm shots <dir>` reads raw PNGs from `<dir>` and writes `static/shots/<name>-<width>.{avif,webp,jpg}` plus
`src/lib/shots.json` (natural size, widths, alt text). The list of shots, their crops and alt texts is in
`scripts/gen-shots.mjs`. Raw captures used so far:

| File in `<dir>` | Size | How it was made |
| --- | --- | --- |
| `android/*.png` | 1080×2400 (player 2400×1080) | Plain debug build (`-Pshiori.social=false`) on a Pixel 7 AVD, demo-mode status bar at 9:30. Pepper&Carrot (peppercarrot.com, low-res pages) and Little Nemo (Commons) in `/sdcard/Mihon/local`; Blender films seeded into `media.db` as Cinemeta entries (`movie/tt…`) and played through the debug fixture add-on. |
| `desktop/*.png` | 2880×1800 (1440×900 @2x) | `apps/desktop` in the browser on its mock data, with covers swapped in for the capture only (not committed); `/dev/player?src=hls&engine=hls.js` for the player. |

### iPhone screenshots (not taken yet)

Slots are ready: the Download page's iPhone card shows `ios-library` and `ios-reader` as soon as they exist in
`src/lib/shots.json`. To add them:

1. Capture on an iPhone simulator with a 6.1" screen (1179×2556 PNG, e.g. iPhone 15/16) with the same content
   (Pepper&Carrot / Little Nemo as local manga, Blender films), light or dark, status bar overridden
   (`xcrun simctl status_bar booted override --time 9:30 --batteryLevel 100 --cellularBars 4`).
2. Save as `<dir>/ios/library.png` (manga library) and `<dir>/ios/reader.png` (a Pepper&Carrot page); optional
   extras: `ios/player.png` (2556×1179 landscape, Big Buck Bunny with subtitles), `ios/movie.png`.
3. Add entries to `shots` in `scripts/gen-shots.mjs`, e.g.
   `'ios-library': { file: 'ios/library.png', widths: [360, 720], alt: '…' }` (and `ios-reader`), then run
   `pnpm shots <dir>`. `PhoneFrame` uses a 9:20 screen; iPhone captures are ~9:19.5 and are cropped from the top
   by `object-fit: cover`, which only trims a few pixels off the bottom.
4. To feature them more widely, swap an `android-*` name for the `ios-*` one in `src/routes/+page.svelte`.

## Deploy (CI, or by hand)

yorin.app is a **Cloudflare Worker named `yorin`** that serves the prerendered `./build` as static assets
(`wrangler.jsonc`). It is not a Pages project: `wrangler pages deploy` uploads somewhere yorin.app never reads.

```sh
cd apps/web
PATH=/opt/homebrew/bin:$PATH npx -y pnpm@12.23.0 build
PATH=/opt/homebrew/bin:$PATH npx -y wrangler@4 deploy      # publishes ./build to the yorin Worker
```

`wrangler login` once if wrangler asks. Normally CI does this (below); the lines above are for a manual deploy.

### Custom domains

The domain is easiest when `yorin.app` uses Cloudflare DNS (add the site to Cloudflare and switch the
registrar's nameservers to the two Cloudflare gives you, unless it is registered at Cloudflare already).

1. Pages project `yorin` → **Custom domains** → **Set up a custom domain** → `yorin.app`. Cloudflare creates
   the proxied `CNAME yorin.app → yorin.pages.dev` (CNAME flattening at the apex) and the certificate.
2. Add `www.yorin.app` the same way.
3. Redirect www → apex: zone `yorin.app` → **Rules** → **Redirect Rules** → **Create rule** → template
   "Redirect from WWW to root" (or custom: hostname equals `www.yorin.app` → dynamic
   `concat("https://yorin.app", http.request.uri.path)`, status **301**, preserve query string).
4. Optional: keep `yorin.pages.dev` out of search results with a second Redirect Rule (hostname equals
   `yorin.pages.dev` → `https://yorin.app` + path, 301). Skip it if you want previews reachable there.

### Recommended zone settings

- SSL/TLS mode **Full (strict)**; **Always Use HTTPS** on; minimum TLS **1.2**; TLS 1.3 on.
- HSTS is already sent by `static/_headers` (`.app` is HSTS-preloaded anyway).
- Leave Rocket Loader and Auto Minify (HTML/JS) **off**: they rewrite scripts and would break the CSP hashes.
- Cloudflare Web Analytics: leave **off** (the privacy page says the site has no analytics; plan Q3).
- `.app` needs no extra DNS records for the site. Add email records (MX/SPF/DMARC) only if you set up mail; to
  stop spoofing meanwhile add `TXT yorin.app "v=spf1 -all"` and `TXT _dmarc.yorin.app "v=DMARC1; p=reject"`.

### Rebuild on release

`.github/workflows/deploy-website.yml` (public `yorinapp/yorin`) builds and deploys the site after every successful
Release iOS / Android / desktop run, on pushes to `main` that touch `apps/web`, and from the Actions tab. It needs the
`website` environment with two secrets: `CLOUDFLARE_API_TOKEN` (Cloudflare › My Profile › API Tokens › Create Token ›
template **Edit Cloudflare Workers**, limited to this account) and `CLOUDFLARE_ACCOUNT_ID`.

Node is pinned to 24 by `.node-version` (Cloudflare reads it); a `NODE_VERSION` build variable would override it.
