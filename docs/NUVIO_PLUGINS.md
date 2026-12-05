# Nuvio-format plugins

Yorin can run stream plugins written for the Nuvio app ("providers", formerly "local scrapers"). A plugin
repository is a `manifest.json` that lists JavaScript providers. A provider turns a movie or an episode, given by
TMDB id, into stream links. This document is the format Yorin supports, the host every provider runs in, the
limits, and how results become Yorin streams. Every app implements it against the shared fixtures in
`contracts/fixtures/nuvio/` (see "Per platform" at the end):

- Desktop: `apps/desktop/crates/yorin-nuvio`, `src-tauri/src/media/nuvio.rs`, Sources › Plugins.
- iOS: `MediaCore/Nuvio` (manifest, streams), `MediaRuntime/Nuvio` (the JavaScriptCore host), `App/Media/Nuvio`
  (storage, Extensions & Add-ons › Add-ons › Plugins).
- Android: `mihon/feature/media/nuvio` (manifest, streams, the QuickJS host, storage) and its `ui/` (Extensions ›
  Plugins).

Plugins are third-party code the user chooses to install. Yorin ships none, names none, and links to none.

## Where the format comes from

The format was read from the Nuvio app's public source code (December 2026):

- `NuvioMedia/NuvioMobile` (formerly `tapframe/NuvioStreaming`), branch `cmp-rewrite`, the Kotlin Multiplatform app:
  - `PluginModels.kt` and `PluginManifestParser.kt`: the manifest.
  - `PluginRepository.kt`: repositories, URLs, refresh.
  - `runtime/PluginRuntime.kt`, `JsBindings.kt` and `HostFunctions.kt`: the QuickJS host.
  - `streams/StreamFetchSupport.kt`: results.
- The older React Native app's `src/services/pluginService.ts`.
- The provider template `yoruix/nuvio-providers` (formerly `tapframe/nuvio-providers`): `DOCUMENTATION.md` and `build.js`.
- Several community repositories' manifests (fields only).

Where Nuvio's two apps differ, Yorin follows the current (QuickJS) app and accepts the older forms too.

## Repositories

The user pastes a link:

- With no scheme, `https://` is added.
- The `#fragment` is dropped.
- `/manifest.json` is appended unless the path already ends in `.json`. The query string is kept.
- A `github.com/<owner>/<repo>/blob/<ref>/<path>` link becomes its `raw.githubusercontent.com` file (Yorin only).
- A GitHub repository page, `github.com/<owner>/<repo>` (or `/tree/<ref>`), is looked into: `repo.json`, then
  `manifest.json`, then `mega_repo.json` on `raw.githubusercontent.com/<owner>/<repo>/HEAD/` (or that ref); the first
  that answers JSON is used. None: "This GitHub repository has no repo.json, manifest.json or mega_repo.json…".
- A **bundle**, `{"repos": ["<repo.json or manifest.json URL>", …]}` (SkyStream's `mega_repo.json`; relative links
  resolve against the bundle, at most 30), adds every repository it lists. One that can't be read is listed as
  skipped with why; when none can be read, the first error is shown.
  Adding a link therefore gives a list of repositories (desktop's add command returns one).

The manifest:

```json
{
  "name": "Repository name",
  "version": "1.0.0",
  "description": "optional",
  "author": "optional",
  "scrapers": [
    {
      "id": "provider-a",
      "name": "Provider A",
      "description": "optional",
      "version": "1.0.0",
      "author": "optional",
      "supportedTypes": ["movie", "tv"],
      "filename": "providers/provider-a.js",
      "enabled": true,
      "logo": "https://…/logo.png",
      "contentLanguage": ["en"],
      "formats": ["mp4", "m3u8"],
      "supportedPlatforms": ["android", "ios"],
      "disabledPlatforms": ["ios"],
      "hasSettings": false,
      "limited": false,
      "supportsExternalPlayer": true
    }
  ]
}
```

| Field | Meaning in Yorin |
| --- | --- |
| `name`, `version`, `description`, `author` | Shown in Sources › Plugins. Nuvio requires `name`, `version` and a non-empty `scrapers`; Yorin requires only `scrapers` and also accepts a bare array of scrapers (an old template). |
| `scrapers[].id` | The provider's id: `[A-Za-z0-9._-]`, at most 100 characters. Other ids are skipped, and a repeated id keeps the first. Yorin's key is `<manifest URL>#<id>`. |
| `name`, `description`, `version`, `author`, `logo` | Shown in the list. `name` defaults to the id; a `logo` must be http(s). |
| `supportedTypes` | `movie`, `tv`. `series` (also `show`) counts as `tv`. Missing or empty means both. A provider that lists `series` gets `mediaType = "series"` for episodes (Nuvio does the same). |
| `filename` | The script. An absolute http(s) URL is used as is. Otherwise it goes under the manifest's folder, which is the manifest URL without its query and without `/manifest.json`; leading slashes are dropped. `..` segments and other schemes are refused. Default `<id>.js`. |
| `enabled` | `false` keeps the provider off: it is listed, and the user can't turn it on. Otherwise new providers start on. |
| `supportedPlatforms`, `disabledPlatforms` | Platform names `android`, `ios`, `desktop`. Desktop skips a provider whose `disabledPlatforms` contains `desktop`, or whose `supportedPlatforms` is non-empty without `desktop`. It shows as "Not available on desktop". |
| `contentLanguage` | Shown (language names). |
| `formats` (or `supportedFormats`), `limited`, `supportsExternalPlayer` | Read, not used. |
| `hasSettings` | The provider exports `onSettings()`. Yorin doesn't render plugin settings yet: such providers run with `SCRAPER_SETTINGS = {}` and show "Default settings". |
| anything else | Ignored. |

**Installing** downloads the manifest (at most 1 MB) and every provider script (at most 4 MB each, six at a time),
through the guarded network client. Each script is stored with its SHA-256 (desktop: `v908-desktop-nuvio`). The
hash is checked again before every run, and a mismatch is an error on the provider's row. A provider whose
download fails keeps its previous script and shows why. **Update** downloads the manifest and the scripts again.
Providers the manifest no longer lists are dropped, and the user's switches are kept. Nuvio refreshes
automatically after 6 h; Yorin refreshes when the user taps Update.

## Running a provider

Each run gets a fresh QuickJS context (QuickJS-NG through rquickjs on desktop; Nuvio also runs providers in
QuickJS). Nothing is kept between runs or shared between providers. Load order:

1. The native bridge. It is hidden again in step 2, so providers can't reach it.
2. The prelude (`yorin-nuvio/src/prelude.js`), which builds the globals below.
3. crypto-js 4.2.0, unmodified (MIT, `src/vendor/crypto-js.js`, SHA-256 pinned by a test). Nuvio's QuickJS app
   has a native subset with the same API; the real library is a superset.
4. The provider, as a CommonJS module:
   `(function (module, exports, require, __filename, __dirname) { <code> })`.
5. The entry point, `module.exports.getStreams`, else `module.exports.default.getStreams`, else a top-level or global
   `getStreams`, else `module.exports` when it is a function. Yorin calls it as
   `getStreams(tmdbId, mediaType, season, episode)`:
   - `tmdbId` is the TMDB id, a string of digits.
   - `mediaType` is `"movie"`, `"tv"`, or `"series"` (see `supportedTypes`).
   - `season` and `episode` are numbers for TV and `undefined` for movies (Nuvio passes `undefined`, not `null`).

   The function may return an array or a promise of one. `null` or `undefined` means no streams. Any other value,
   a throw or a rejection is the provider's error, shown on its row. Nuvio shows nothing for these; Yorin shows
   why.

ES modules (`import`/`export`) are not supported, which matches Nuvio. Repositories bundle providers to a single
CommonJS file.

### Globals

| Global | Notes |
| --- | --- |
| `fetch(url, init)` | `init.method`, `headers` (object, array of pairs, `Headers`), `body` (string, `URLSearchParams`, typed array, or an object sent as JSON), `redirect: "manual"`, `signal`, and `timeout` in ms (Yorin's extra). The response has `ok`, `status`, `statusText`, `url` (the final URL), `redirected`, `headers` (`get`, `has`, `forEach`, `entries`…), `text()`, `json()`, `arrayBuffer()` and `clone()`. As in Nuvio, **a request that gets no answer resolves with `status: 0`** instead of rejecting, and `json()` on a body that isn't JSON resolves to `null`. An aborted signal rejects with an `AbortError`. Bodies cross as text, so `arrayBuffer()` is the UTF-8 encoding of the text, not raw bytes. |
| `Headers`, `Response`, `AbortController`, `AbortSignal` (`timeout()` too) | Fetch helpers. |
| `URL`, `URLSearchParams` | WHATWG-style. Parsing uses the host's URL parser. |
| `atob`, `btoa`, `TextEncoder`, `TextDecoder` | UTF-8 only. |
| `crypto.getRandomValues`, `crypto.randomUUID` | From the OS random source. `crypto.subtle` is **not** provided (Nuvio has it). |
| `CryptoJS` | crypto-js 4.2.0 (all algorithms, modes and encodings). |
| `cheerio` | `cheerio.load(html)` returns `$`, a subset over the host's HTML parser (html5ever on desktop). Selections support `find`, `children`, `parent`, `parents`, `closest`, `next`, `prev`, `nextAll`, `prevAll`, `nextUntil`, `prevUntil`, `siblings`, `first`, `last`, `eq`, `slice`, `get`, `toArray`, `each`, `map`, `filter`, `not`, `is`, `has`, `text`, `html`, `attr`, `data`, `val`, `hasClass`, `length` and `toString`. Elements in callbacks have `name`, `tagName`, `attribs`, `children` and `parent`. `$.root()`, `$.html()` and `$.text()` also work. Selectors are Jsoup/CSS selectors. There is no DOM editing (`append`, `remove`…). |
| `axios` | A small shim over `fetch` for older providers: `axios(config)`, `get`, `post`, `put`, `patch`, `delete`, `head`, `request` and `create`, with `params`, `headers`, `data`, `responseType` and `validateStatus`. A 4xx/5xx status rejects with `error.response`. The current Nuvio app no longer has it; the older one did. |
| `require(name)` | `crypto-js`, `cheerio`, `cheerio-without-node-native`, `react-native-cheerio` and `axios`. Anything else throws "Cannot find module". |
| `console.log/info/warn/error/debug` | Go to the app log, tagged with the provider (lines are cut at 2,000 characters). |
| `setTimeout`, `clearTimeout`, `setInterval`, `clearInterval`, `queueMicrotask` | Timers on the run's own event loop. |
| `SCRAPER_ID` | The provider's key (`<manifest URL>#<id>` on desktop). Nuvio uses `<manifest URL>:<id>`, so providers should only log it. |
| `SCRAPER_SETTINGS` | `{}` for now (see `hasSettings`). |
| `TMDB_API_KEY` | The user's own TMDB key when they saved one (Sources › Plugins, or Settings › Tracking › Discover); otherwise undefined. Nuvio passes its app key here. Yorin has no app key, so most providers use their own. |
| `global`, `globalThis`, `window`, `self` | The global object. |
| `process` | `{ env: {} }` only. |

There is no `fs`, `child_process`, `path`, `Buffer`, QuickJS `std`/`os`, WebAssembly or DOM.

## Sandbox and limits

| Limit | Desktop value | Notes |
| --- | --- | --- |
| Run time per provider | 15 s | This covers loading and synchronous code. The interrupt handler stops endless loops, and pending promises are dropped. Nuvio allows 60 s; Yorin keeps the stream list as fast as add-ons (15 s). |
| All providers of one list | 16 s | All providers run in parallel, at most 6 at once. A provider still running at the deadline is stopped and shows "took longer than…". |
| Memory | 64 MB QuickJS heap per run | Over the limit, the run fails with an error and the app is unaffected. iOS: JavaScriptCore has no heap limit, so this one isn't enforced there. |
| Requests | 50 `fetch` calls per run, 10 s each | A request also never runs past the run's deadline. |
| Response size | 8 MB per response | A larger body fails that fetch with status 0. |
| Streams | First 100 per provider | |
| HTML documents | 64 per run | |

- **Network:** every request goes through the app's guarded client (`yorin_net::Net`). Only http and https are
  allowed. It refuses `localhost`, `.local`/`.lan`/`.internal` names, and private, loopback, link-local and other
  non-public addresses, including names that resolve to them. A refused request answers `status: 0`. Providers
  get the app's cookie jar and default User-Agent unless they set their own headers.
- **No files, no processes, no host objects** beyond the globals above. The run's thread ends with the run.
- **A failure stays on its row.** A crash, a hang, junk output or a bad script adds an error to that provider's
  row in the stream list and nothing else. Errors are remembered for a minute and results for 10 minutes, per
  provider and title/episode. So Play right after the list (and opening the list again) doesn't run the
  providers again.

## Which titles run plugins

Plugins run for **movies, TV episodes and anime** (anime: `docs/stremio-anime.md`, "Plugins on an anime title").
For movies and TV the TMDB id comes from the title's external ids, in this order:

1. The title's `tmdb` id. Cinemeta titles carry it as `moviedb_id`.
2. Otherwise, the IMDb id (the title's `imdb` id or its `tt…` Stremio id) looked up with TMDB's `/find` and the
   user's own TMDB key. The answer is stored as the title's `tmdb` id.
3. Otherwise no plugin runs, and each plugin's row explains how to add a TMDB key.

For TV, the season and episode come from the Stremio video id (`tt…:S:E`), else the episode row (season defaults
to 1).

Each plugin is its own row in the live stream list (`docs/LIVE_STREAMS.md`), and Play uses plugin streams like
add-on streams.

## Streams

A provider returns an array of objects. Yorin reads them leniently. A string containing `[object` is a provider
bug and reads as missing, as in Nuvio.

| Field | Read as |
| --- | --- |
| `url` | Required: an `http(s)://` URL, a `magnet:` link, or `{ url }`. Other schemes (`javascript:`, `file:`…) drop the stream. A `link` key is accepted too. |
| `infoHash`, `fileIdx`, `sources` | Torrent fields, as in Stremio. A bare `infoHash` (40 hex or 32 base32 characters) is a torrent stream. |
| `name` | The first line of the stream's text (Nuvio shows `name`, else `title`). |
| `title` (else `description`) | The rest of the text. Its own lines are kept. |
| `quality` | `"1080p"`, `"1080"`, `"4K"`, `"2160p HDR"`, `"Auto"`… becomes a height for the chips and ranking; `4K`/`UHD` is 2160p. |
| `size` | `"1.4 GB"`, `"700MB"`, or a byte count. It is shown with the text (and used as the torrent's size). |
| `headers` | Request headers for playback: on every request, through the proxy and mpv alike. Without `headers`, Stremio-style `behaviorHints.proxyHeaders.request` is read (else `behaviorHints.headers`). A `Range` header and blank values are dropped. |
| `language` | Read; the audio language comes from the text, as with add-ons. |
| `seeders` | Torrent seeders for the P2P chip. |
| `subtitles` | `[{ url, lang or language, label or name }]`: external subtitle tracks (http(s) only). |
| `filename`, `behaviorHints.filename` | Used for the container and release text, and passed to subtitle add-ons. |
| others (`provider`, `type`, `peers`, `behaviorHints.clearKeys`…) | Ignored. DRM-protected streams can't play. |

**Into the stream list.** Each plugin stream becomes a Stremio stream and goes through the add-on path
(`yorin_stremio::streams::map`):

- **Grouping and chips.** Streams are grouped under the provider's name, with the provider's logo, like an
  add-on. The chips (resolution, HDR, size, codec, audio and subtitle languages, debrid, seeders) come from the
  text. The explicit `quality` wins over the text.
- **Ranking and ordering.** Ranking is the same as for every other stream. The remembered provider and quality are
  per title (`plugin:<manifest URL>#<id>`). Web and debrid streams come before P2P.
- **Torrents.** Magnet and info-hash streams are P2P. Like add-on torrents, they stay hidden and counted ("N
  torrent streams hidden") unless torrent streaming is on. They need the VPN check when it's set, start through
  the read-once sheet, and play only through `yorin-torrent`. Downloads never use them.

## Fixtures

`contracts/fixtures/nuvio/` is what every platform tests against:

- `repo/manifest.json`: the "Yorin Test Plugins" repository, with ten providers covering every manifest rule:
  - a provider turned off by the repository, and a mobile-only one;
  - a `series` provider;
  - a leading-slash `filename` and `supportedFormats`.
- `repo/providers/*.js`: the synthetic providers. Every host is `*.example.test`.
  - `example-json`: a JSON API with headers (`Range` dropped), `TMDB_API_KEY` and `SCRAPER_ID`.
  - `example-html`: cheerio, `CryptoJS` (MD5, HMAC-SHA1, AES with a passphrase, AES-CBC with key and IV), `atob`,
    `URL` and a timer, written in the bundled ES2016 style.
  - `example-torrent`: a magnet link with a tracker, and a bare info hash with `fileIdx`.
  - `example-throws`: a 404, then a throw.
  - `example-slow`: never settles.
  - `example-loop`: an endless synchronous loop.
  - `example-junk`: one good stream among junk.
  - `example-sandbox`: reports what the sandbox exposes (Node modules, QuickJS `std`/`os`, the bridge, loopback,
    private and `file:` fetches, globals).
- `server/routes.json` plus the files it names: what the test server answers. Routes match on method and full URL
  (query included), and some require request headers (403 otherwise). Anything else gets 404.
- `cases.json`: the repository link, what the manifest must read as (ids, provider URLs, which are off, not on
  desktop, `series`, movies only), and the cases. Each case is a provider, a request, optional globals, and either
  the expected normalised streams or the expected error (`script` with a message, or `timeout`). Only the fields
  given are compared, and `null` means missing. The timeout cases use `providerTimeoutMs` (1.5 s).

Desktop runs them with `cargo test -p yorin-nuvio`:

- A local test server serves `routes.json`. The test transport applies the app's URL guard first, then sends each
  request to that server over a real socket.
- Other tests cover:
  - parallel runs under the overall deadline (failures stay on their rows);
  - the memory limit;
  - syntax errors;
  - a missing `getStreams`;
  - non-array results;
  - global `getStreams`.

## What iOS and Android need

1. **Manifest parsing and URLs** as in "Repositories": `manifest_url`, `provider_url` and the platform rules
   (`ios` / `android`).
2. **Storage** of repositories, scripts with SHA-256, and per-provider switches. Update downloads everything
   again and keeps the switches.
3. **The host:**
   - A fresh JS context per run with the globals above. Android can use QuickJS; iOS can use JavaScriptCore or
     QuickJS. JavaScriptCore needs the same interrupt behaviour, for example a watchdog with
     `JSContextGroupSetExecutionTimeLimit`.
   - Bundle crypto-js 4.2.0 itself (same SHA-256 as `CRYPTO_JS_SHA256` in `yorin-nuvio/src/lib.rs`) and port
     the prelude's cheerio subset over SwiftSoup/Jsoup. The prelude is plain JavaScript over a small bridge
     (`fetch`, timers, `log`, `randomBytes`, `atob`/`btoa`, `parseUrl`, and the HTML calls `parseHtml`, `select`,
     `text`, `html`, `outerHtml`, `attr`, `attributes`, `tagName`, `data`, `val`, `parent`, `children`, `next`,
     `prev`, `root`), so a platform can reuse `prelude.js` as it is and implement only the bridge.
4. **The limits and the network guard** from "Sandbox and limits". A blocked or failed request resolves
   `status: 0`.
5. **Mapping:**
   - Turn streams into the platform's add-on stream type, the same way as desktop's `to_stremio` in
     `src-tauri/src/media/nuvio.rs`.
   - Group them under the provider and apply the same ranking.
   - Keep torrents behind the platform's torrent rules, the same as add-on torrents.
6. **TMDB ids:**
   - Use the title's `tmdb` id.
   - Otherwise look the IMDb id up with the user's TMDB key and store the result.
   - Pass the key as `TMDB_API_KEY` only when the user saved one.
7. **The UI:**
   - A Plugins list with repositories and per-provider switches, Add, Update and Remove.
   - The third-party note when adding a repository: plugins are code the user chooses to install, not checked by
     Yorin, sandboxed, with network access only.
8. **Tests:** pass every case in `contracts/fixtures/nuvio/cases.json`.

## Per platform

**iOS.** `NuvioManifest` and `NuvioStreams` (MediaCore) are the manifest, URL and stream rules. `NuvioHost`
(MediaRuntime) runs each provider in a fresh `JSContext` in its own `JSVirtualMachine`, on a serial queue, with the
desktop's `prelude.js` and crypto-js copied byte for byte into `Resources/` (a test compares them). The bridge is
`NuvioHost.swift` and `NuvioBridge.swift` (HTML over SwiftSoup). Endless synchronous code is stopped by
JavaScriptCore's execution time limit (`JSContextGroupSetExecutionTimeLimit`, looked up at runtime: it is exported
but declared in a private header). Requests go through `URLSessionMediaTransport` with `MediaNetworkGuard`.
`NuvioPlugins` (app) stores repositories in `Application Support/Plugins/plugins.json` and scripts next to it, with
their SHA-256. Plugin streams are merged after the add-ons' in the Stremio stream picker ("Where to watch"),
grouped under the provider; their torrents follow the add-on torrent rules (`TorrentPickerState`), and a provider's
failure is a line under the list. Play (autoplay) still uses the add-ons only. The TMDB id comes from the title's
stored `tmdb` id, Cinemeta's `moviedb_id`, else the IMDb id through `/find` (the build's TMDB token when it has
one, else the user's key from the Plugins page), stored on the title. Tests: `NuvioTests` (MediaCoreTests) and
`NuvioFixtureTests` (MediaRuntimeTests).

**Android.** `NuvioManifest.kt` and `NuvioStreams.kt` are the manifest, URL and stream rules. `NuvioRuntime.kt`
runs each provider on the QuickJS engine the app already ships (quickjs-kt), with the desktop's `prelude.js` and
crypto-js in `assets/nuvio/` (a test compares them) and the bridge over Jsoup; a watchdog stops endless loops with
`interruptEvaluation()`. Requests go through `MediaBridgeHttp` with `MediaNetworkGuard`. `NuvioPlugins.kt` stores
repositories in `filesDir/nuvio-plugins/` (`state.json` and `scripts/`, with their SHA-256); the user's TMDB key is
encrypted with the Android Keystore. Movies and TV episodes get the plugins' streams in the source picker and in
the player's "every stream failed" fallback, through the add-on path (`StremioStreams.offer`), so plugin torrents
follow the add-on torrent rules. The picker has no error rows: a failing provider adds nothing there, and its last
error shows on its row in Extensions › Plugins. Tests: `NuvioFixturesTest` and `NuvioRulesTest`.

Not supported yet, on any platform:

- plugin settings (`onSettings()`);
- `crypto.subtle`;
- exports beyond `getStreams` (a subtitles function some community providers add);
- raw binary response bodies;
- automatic repository refresh;
- syncing repositories through the account.
