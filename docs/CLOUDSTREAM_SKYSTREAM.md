# CloudStream and SkyStream plugins

Users asked for two more kinds of third-party stream plugins: **CloudStream** extensions and **SkyStream**
plugins. This document is what each format is (read from the public sources in December 2026), the licence
situation, what each platform can do, and what Yorin does:

- **SkyStream plugins run in Yorin** on desktop, iOS and Android. They are JavaScript, and they run in the same
  sandboxed host as Nuvio plugins (`docs/NUVIO_PLUGINS.md`), behind a small adapter.
- **CloudStream extensions don't run in Yorin.** They are compiled Android code linked against CloudStream's
  GPL-3.0 library. Adding a CloudStream repository says so clearly, and nothing is installed.

Plugins are third-party code the user chooses to install. Yorin ships none, names none and links to none.

## Sources

- CloudStream: `recloudstream/cloudstream` (the app and its `library` module, GPL-3.0), `recloudstream/extensions`
  (`repo.json` on `master`, `plugins.json` and the `.cs3` files on `builds`), the developer docs at
  `recloudstream.github.io/csdocs`.
- SkyStream: `akashdh11/skystream` (the Flutter app, GPL-3.0), `akashdh11/skystream-tools` (`DEVELOPER.md`, the CLI
  `cli/src/index.ts`, the SDK types `sdk/types.d.ts` and the CLI's test runtime, GPL-3.0),
  `akashdh11/skystream-plugins` (the author's own repository: `repo.json`, `dist/plugins.json`, `dist/*.sky`), and
  the field names of a few community repositories.

Only formats and behaviour were taken from these. No code from either project is in Yorin: the adapter, the
fixtures and every parser are written for Yorin.

## CloudStream

**What it is.** CloudStream is an Android app (Kotlin) with "providers" for sites. A repository is a `repo.json`:

```json
{ "name": "…", "description": "…", "manifestVersion": 1, "pluginLists": ["https://…/plugins.json"] }
```

Each plugin list is an array of entries such as `{ "name", "internalName", "url": "https://…/X.cs3", "version",
"apiVersion", "status", "authors", "description", "tvTypes", "language", "iconUrl", "fileSize", "repositoryUrl" }`
(newer lists add `jarUrl`, `jarFileSize`, `fileHash`, `jarHash`). Apps also accept `cloudstreamrepo://` links and
short codes.

A `.cs3` file is a ZIP with `classes.dex` (compiled Kotlin) and a `manifest.json` naming the plugin class. The app
loads the dex with a class loader and calls the plugin's `load()`, which registers subclasses of CloudStream's
`MainAPI` (`getMainPage`, `search`, `load`, `loadLinks`) and `ExtractorApi`. The code calls straight into
CloudStream's library (`com.lagradost.cloudstream3.*`: `app` (its OkHttp wrapper), `newMovieLoadResponse`,
`ExtractorLink`, `loadExtractor`, `AppUtils`, Jsoup, Jackson, coroutines), and often into the app itself (settings
screens with Android views, `CloudflareKiller`, `WebViewResolver`).

**Licence.** CloudStream (app and library) is GPL-3.0. The `recloudstream/extensions` repository states no licence.
Yorin's Android app is Apache-2.0 (Mihon-based) and public.

**What would it take.**

| Platform | Possible? | How |
| --- | --- | --- |
| Android | Technically yes | Load the dex with `DexClassLoader`, and supply every class and method the extensions link against, with the same names and signatures. |
| iOS | Not in practice | iOS can't load dex. SkyStream does it by embedding an OpenJDK Zero VM (an interpreter-only JVM), converting dex to JVM classes, and running CloudStream's library plus hand-written stand-ins for Android's classes. |
| Desktop | Not in practice | The same converted classes on a Java runtime shipped with the app (SkyStream's `cs3_engine` bundles one). |

Both routes need CloudStream's library, or a clone of its API:

- **Bundling the library** (as SkyStream does) puts GPL-3.0 code in Yorin. The Android app, and anything linked with
  it, would have to be GPL-3.0. That changes Yorin's licence, so it's not something to do quietly.
- **An API-compatible shim written from scratch** is a legal grey area. Extensions only link if every class, method
  and signature matches CloudStream's, so the shim would copy the structure of a GPL library's API. Whether that is
  a derivative work is unsettled. It is also a large, moving target: the library changes, extensions use far more
  than `MainAPI`, and many use the app's own classes.
- **Security.** Dex code is unsandboxed native-level code in the app's process: it can read the app's files and
  tokens. Yorin's plugin model (sandboxed JS, guarded network only) can't hold for it.

**Effort.** Months for a working Android subset that would break with library updates; much more for iOS and
desktop (a JVM per platform, about what SkyStream's `cs3_engine` is).

**Decision.** Not built. If the owner wants to go further, these are the questions:

1. Is a GPL-3.0 Android build acceptable? If so, a separate, opt-in GPL build or companion app could bundle the
   library. Otherwise nothing ships.
2. Is a from-scratch API shim acceptable? It needs a legal opinion first.

**What Yorin does with CloudStream links.** CloudStream and SkyStream repositories have the same `repo.json` shape,
so users will paste both into Plugins › Add. When a repository has only CloudStream extensions (`.cs3` entries),
or the link is `cloudstreamrepo://`, adding it fails with:

> This is a CloudStream repository. CloudStream extensions are Android code made for the CloudStream app, and Yorin
> can't run them. Yorin runs Nuvio and SkyStream plugins.

A repository with both kinds is added with its SkyStream plugins only.

## SkyStream

**What it is.** SkyStream is a cross-platform (Flutter: Android, iOS, macOS, Windows, Linux) streaming client
"inspired by CloudStream". It runs four kinds of extensions: its own JavaScript plugins, CloudStream `.cs3` files
(through the JVM engine described above), Nuvio plugins and Stremio add-ons. Its own plugin format is the subject
here.

**Repositories.** The same `repo.json` as CloudStream, with a `packageName`:

```json
{
  "name": "Repository name",
  "packageName": "com.example.repo",
  "description": "…",
  "manifestVersion": 1,
  "pluginLists": ["https://…/dist/plugins.json"]
}
```

Each plugin list is an array of the plugins' `plugin.json` files, each with the URL of its `.sky` file:

```json
[
  {
    "packageName": "com.example.site",
    "name": "Site",
    "version": 3,
    "baseUrl": "https://site.example",
    "description": "…",
    "authors": ["…"],
    "languages": ["en"],
    "categories": ["Movie", "TvSeries"],
    "iconUrl": "https://…/icon.png",
    "domains": [{ "name": "mirror", "url": "https://mirror.example" }],
    "providers": [{ "id": "feed1", "name": "Feed one", "baseUrl": "https://…" }],
    "url": "https://…/dist/com.example.site.sky"
  }
]
```

A `.sky` file is a ZIP with two files: `plugin.json` (the same object without `url`) and `plugin.js` (one script,
usually bundled by esbuild from TypeScript). The app also accepts short codes (a `cutt.ly/sky-<name>` redirect).

**The plugin.** A plain script (not a module) that defines up to four functions, as top-level declarations or on
`globalThis`. Each takes its arguments and a callback last, and answers with `cb({ success: true, data })` or
`cb({ success: false, errorCode, message })`:

- `getHome(cb)`: rows for the home screen: `{ "Row name": [MultimediaItem…] }`.
- `search(query, cb)`: `[MultimediaItem…]`.
- `load(url, cb)`: one `MultimediaItem` with `episodes` (movies too: usually one episode).
- `loadStreams(url, cb)`: `[StreamResult…]` for an episode's (or a movie's) URL.

The data: `MultimediaItem { title, url, posterUrl, type (movie, series, anime, livestream, other), year,
description, episodes, syncData ({ tmdb, imdb, mal… }), streams, … }`, `Episode { name, url, season, episode,
streams, … }` and `StreamResult { url, source, quality (1080, "1080p", "4K", "Auto"), headers, subtitles
[{ url, label, lang }], drmKid, drmKey, licenseUrl }`. URLs can be http(s), magnet links, `MAGIC_PROXY_v1<base64
URL>` (the app's proxy) or `magic_m3u8:<base64 playlist>`.

The app provides globals: the plugin's `manifest` (its `plugin.json`, `baseUrl` set to the chosen mirror,
`providerId` for a sub-provider), `http_get(url, headers, cb?)`, `http_post(url, headers, body, cb?)` and
`http_parallel(requests)` (all resolving `{ status, statusCode, body, headers }`), `parse_html(html, selector,
attr)`, a small DOM (`new JSDOM(html)`, `parseHtml(html)`: `querySelector`, `querySelectorAll`, `textContent`,
`innerHTML`, `getAttribute`…), `crypto.decryptAES` and `crypto.pbkdf2`, `getAndUnpack` (P.A.C.K.E.R.),
`solveCaptcha`, `getPreference`/`setPreference`, `nativeRegex`, `nativeJsonExtract` and more native helpers,
the data classes, timers, `atob`/`btoa` and `URL`. Each call may take 90 s.

**Licence.** The app and the tools are GPL-3.0. Plugins are third-party scripts, each under its own terms (most
state none). A host that offers the same globals, written from scratch, copies no code: it is the same position as
Yorin's Nuvio host (Nuvio's app is GPL-3.0 too). The plugin API is used as an interface, like a file format.

**What it takes in Yorin.** SkyStream plugins are site scrapers with their own catalog (search a site, open a
title, list its episodes, get links), not "streams for TMDB id X" like Nuvio's. Yorin has its own catalog and
asks plugins for a title it already knows, so the adapter does the search:

1. **Search** the plugin for the title (and its original title when it differs).
2. **Pick the match** (below): the same TMDB or IMDb id in `syncData` wins; otherwise the same title, type and
   year.
3. **Load** it, and pick the episode by season and episode number (a movie's first episode, or the item itself).
4. **Get the streams** (`loadStreams`, or the episode's own `streams`).

The adapter is JavaScript, so it is the same on every platform, and the result is a Nuvio provider's
`getStreams(tmdbId, mediaType, season, episode)`. Everything after that (limits, the guarded network, grouping,
ranking, torrents behind the torrent rules, errors on the provider's row) is the Nuvio path unchanged.

| Platform | Runs SkyStream plugins | Engine |
| --- | --- | --- |
| Desktop | Yes | QuickJS-NG (`yorin-nuvio`) |
| iOS | Yes | JavaScriptCore (`MediaRuntime/Nuvio`) |
| Android | Yes | QuickJS (`mihon/feature/media/nuvio`) |

**Risks.**

- **Wrong matches.** A site's title can be ambiguous (remakes, same-name shows). The adapter needs the same type
  and, when both sides have one, a year within one; ids beat titles. A wrong match would still show the
  plugin's name and the matched title on each stream, so it can be seen.
- **Speed.** Three steps (search, load, streams) on a scraped site under the 15 s provider limit. Slow sites time
  out on their row and nothing else waits.
- **Missing app features.** Captchas (`solveCaptcha`), the app's proxy for header-bound hosts
  (`MAGIC_PROXY_v1` is unwrapped and played with the stream's headers instead), `magic_m3u8` playlists, DRM
  streams, plugin settings, mirror choice (`domains`: the default `baseUrl` is used) and dynamic sub-providers
  (`getProviders()`) aren't supported. Plugins that rely on them fail or return fewer streams.
- **Content.** Like Nuvio's, most public SkyStream plugins scrape piracy sites. Yorin ships and names none.

**Effort.** About the size of the Nuvio work's repository and fixture parts per platform: the host and stream
mapping are reused. The adapter and the fixtures are shared.

## Recommendation

1. **SkyStream: build it** the Nuvio way (done on this branch, see below). It fits the existing sandbox, needs no
   new native engine, and has no licence problem.
2. **CloudStream: don't build** loading `.cs3`. Show the clear message (done). Revisit only if the owner accepts a
   GPL build, or after legal advice on an API shim.

## How Yorin runs SkyStream plugins

### Adding a repository

The Plugins page takes Nuvio and SkyStream links in the same field:

1. A `cloudstreamrepo://` link fails with the CloudStream message.
2. The link becomes a URL as for Nuvio (`manifest_url`: `https://` added, fragment dropped, `/manifest.json`
   appended unless the path ends in `.json`, GitHub `blob` links made raw).
3. The file is downloaded (at most 1 MB) and read:
   - An object with a `pluginLists` array is a **repository**. Its lists (http(s), at most 10, relative links
     resolved against the repository URL) are downloaded (at most 1 MB each). A list that fails or isn't an array
     is skipped; when every list fails, adding fails with the first error.
   - An array whose entries have a `packageName`, an `internalName`, or a `url` ending in `.sky` or `.cs3` is a
     **plugin list** on its own (a `plugins.json` link).
   - Anything else is a Nuvio manifest.
4. The entries become the **Yorin form** of the repository, a Nuvio manifest (below), which is what Yorin stores
   as the repository's manifest. From then on, the repository is a Nuvio repository whose providers are `.sky`
   files: the same switches, Update and Remove, and the same storage.

Entries, in list order:

- **CloudStream entries** (a `url` ending in `.cs3`, or an `internalName` or `apiVersion`) are skipped. When the
  lists have no SkyStream entry but at least one CloudStream entry, adding fails with the CloudStream message.
- **SkyStream entries** need a `packageName` and an http(s) `url`.
- **Types** come from `categories` (case and `-`, `_`, spaces ignored):
  - `movie`, `movies`, `film`: movies;
  - `tvseries`, `tv`, `series`, `tvshow`, `tvshows`, `show`, `asiandrama`, `drama`, `kdrama`, `cartoon`,
    `documentary`: TV.
  - Missing or empty `categories` means both. Entries whose categories name neither (anime, live TV, others) are
    left out: Yorin runs plugins for movies and TV episodes only. When that leaves nothing, adding fails with
    "This repository has no plugins for movies or TV shows".
- **Sub-providers** (`providers`): each entry with an `id` is its own Yorin provider, named by its `name`, with
  `manifest.baseUrl` set to its `baseUrl` when it has one, else `manifest.providerId` set to its `id`.

The Yorin form:

```json
{
  "name": "<repository name, else the host>",
  "description": "<repository description>",
  "format": "skystream",
  "scrapers": [
    {
      "id": "<packageName>, or <packageName>.<sub-provider id>",
      "name": "<name>, or the sub-provider's name",
      "description": "…",
      "version": "<version as text>",
      "author": "<authors joined with ', '>",
      "supportedTypes": ["movie", "tv"],
      "filename": "<the .sky URL, absolute>",
      "logo": "<iconUrl>",
      "contentLanguage": ["en"],
      "skystream": { "…": "the manifest the plugin gets" }
    }
  ]
}
```

- `id` keeps only `[A-Za-z0-9._-]` of the package name and sub-provider id (at most 100 characters), and a
  repeated id keeps the first, as for Nuvio.
- `skystream` is the plugin's entry without `url`, with `baseUrl` and `providerId` as above. The plugin gets it as
  `manifest`.

**Installing** downloads each `.sky` (at most 4 MB), opens the ZIP and keeps `plugin.js` (at most 4 MB, UTF-8),
stored and hashed like a Nuvio script. A `.sky` that isn't a ZIP or has no `plugin.js` is that provider's error.
**Update** reads the repository and its lists again.

### Running

The stored `plugin.js` runs as a Nuvio provider whose code is:

```text
<skystream.js>
;(function (manifest) {
<plugin.js>
;module.exports = __yorinSky.provider(manifest, function () { return { search: typeof search === 'function' ? search : undefined, load: typeof load === 'function' ? load : undefined, loadStreams: typeof loadStreams === 'function' ? loadStreams : undefined }; });
})(<the scraper's "skystream" object as JSON>);
```

Each line break is `\n`. `skystream.js` is the adapter, in `yorin-nuvio/src/skystream.js`; iOS and Android carry
byte-for-byte copies, and a test on each compares them. It defines the SkyStream globals over the Nuvio prelude
and `__yorinSky.provider`, which returns `{ getStreams }`.

The title comes in the run global `YORIN_TITLE`, set only for SkyStream providers:

```json
{ "title": "Example Movie", "originalTitle": "Exemple", "year": 2020, "tmdbId": "1001", "imdbId": "tt0001001" }
```

`title` is required (the provider fails with "Yorin needs the title's name to search this plugin" without it); the
rest are optional.

**The search.** `search(query, cb)` for the title, then for the original title when it differs (normalised), at
most two searches. A `search` declared with three parameters gets `(query, 1, cb)`. Results are read leniently:
the callback's `data`, or the function's resolved value, either `{ success, data }` or the list itself.
`success: false` is the plugin's error (`message`, else `errorCode`).

**The match.** Titles are normalised: Unicode NFKD without combining marks, lower case, `&` as `and`, everything
but letters and digits as one space, a leading `the`, `a` or `an` dropped. A trailing `(2020)` or ` 2020` in a
result's title is its year when `year` is missing, and a trailing `season 2`, `s2` or `s02` its season. Each
result scores:

| Rule | Score |
| --- | --- |
| `syncData.tmdb` equals the TMDB id, or `syncData.imdb` the IMDb id | 100 |
| Its title equals the title or the original title | 50 |
| Its year equals the year | +20 |
| Its year is one off | +10 |
| Its year is further off (both known) | not a match |
| Its `type` is the other kind (`movie` against `series`/`anime`), or `livestream`/`other` | not a match |
| Its title is different and its ids don't match | not a match |

A result with a season marker matches only that season. Up to three best results are tried in score order (the
earlier one in the list on a tie), until one gives streams.

**The episode.** For a movie: the item's `streams`, else its first episode's `streams`, else `loadStreams` with
its first episode's URL (else the item's URL). For an episode: the episode whose `season` and `episode` match.
When no episode has a season (0 or missing), or the result had a season marker, `episode` alone decides. Then its
`streams`, else `loadStreams(url)`.

**The streams.** Each `StreamResult` becomes a Nuvio stream:

| SkyStream | Nuvio stream |
| --- | --- |
| `url` | `url`. `MAGIC_PROXY_v1<base64>` is decoded to its URL. `magic_m3u8:` and other schemes drop the stream. |
| the plugin's `name` | `name` (the provider's label) |
| `source` (unless `Auto`), and the matched title with its year | `title`, one line each |
| `quality` | a number `n` (not 0) becomes `"<n>p"`; text is kept |
| `headers` | `headers` |
| `subtitles` | `subtitles` (`url`, `lang`, `label`) |
| `drmKid`, `drmKey` or `licenseUrl` set | the stream is dropped (DRM can't play) |

Magnet links are torrents, handled like any plugin torrent.

### The globals the adapter adds

| Global | In Yorin |
| --- | --- |
| `manifest` | The scraper's `skystream` object. |
| `http_get(url, headers, cb)`, `http_post(url, headers, body, cb)` | Over `fetch`. Resolve (and call `cb` with) `{ status, statusCode, body, headers }`, header names in lower case. `http_post(url, { headers, body })` works too. A request with no answer is status 0. |
| `http_parallel(requests)` | `[{ url, headers, method, body }]`, all at once. |
| `parse_html(html, selector, attr)` | Resolves `[{ text, html, attr }]` over the cheerio subset. A `script` or `style` element's text is its source, on every platform. |
| `JSDOM`, `parseHtml(html)` | `new JSDOM(html).window.document` (and `await dom.waitForInit()`), or `await parseHtml(html)`: `querySelector`, `querySelectorAll`, `textContent`, `innerHTML`, `outerHTML`, `tagName`, `className`, `getAttribute`, `body`. |
| `crypto.decryptAES(data, key, iv, options)` | Base64 in, UTF-8 text out. AES-CBC with PKCS#7 (key length from the key). `mode: 'gcm'` throws. Returns the text (awaiting it works too). |
| `crypto.pbkdf2(password, salt, iterations, keyLength)` | PBKDF2-SHA256, base64 salt and result. |
| `getAndUnpack(code)` | P.A.C.K.E.R. unpacker; returns the input when it isn't packed. |
| `nativeRegex(text, pattern, group, caseSensitive)` | Every match's group. |
| `nativeJsonExtract(json, paths)` | `{ path: value }` for dotted paths with `[n]` indexes. |
| `getPreference(key)`, `setPreference(key, value)` | Kept for the run only. |
| `registerSettings(schema)` | Ignored. |
| `solveCaptcha(siteKey, url)` | Rejects: "Yorin can't show captchas". |
| `MultimediaItem`, `Episode`, `StreamResult`, `Actor`, `Trailer`, `NextAiring` | With SkyStream's defaults. |
| `CloudStream.getLanguage()`, `getRegion()` | `"en"`, `"US"`. |
| `log(…)`, `_fetch(url)` | `console.log`; `http_get(url)`. |

Not provided: `nativeExtract`, `nativeDomBatch`, `loadExtractor` and the app's other native helpers. The Nuvio
globals (`fetch`, `cheerio`, `CryptoJS`, `URL`, timers…) are there too.

### Fixtures

`contracts/fixtures/skystream/` is what every platform tests against:

- `repo/repo.json`, `repo/dist/plugins.json` and `repo/dist/*.sky`: the "Yorin Test SkyStream" repository. The
  `.sky` files are made from `repo/plugins/<name>/` by `pack.py` (`python3 -I pack.py`), and a test checks them.
  Every host is `*.example.test`.
  - `sky-json`: callbacks, `http_get` with headers, a JSON API, ids in `syncData`, episodes with seasons,
    a `MAGIC_PROXY_v1` URL, a DRM stream and a `magic_m3u8` stream (both dropped), subtitles.
  - `sky-html`: an esbuild-style bundle (`Object.assign(globalThis, PluginModule)`), promises instead of
    callbacks, `parse_html`, `JSDOM`, `getAndUnpack`, `crypto.decryptAES`, and title matching with decoys (a
    different year, the other type, a different title).
  - `sky-torrent`: magnet links.
  - `sky-fails`: `{ success: false }`.
  - `sky-captcha`: calls `solveCaptcha`.
  - `sky-slow`: never answers.
  - `sky-bundle`: two sub-providers (one with a `baseUrl`, one dynamic).
  - `sky-anime` (left out) and a CloudStream entry (skipped).
- `cloudstream/repo.json` and `cloudstream/plugins.json`: a CloudStream-only repository.
- `server/routes.json`: what the test server answers, as for Nuvio.
- `cases.json`: the links, what the Yorin form must contain, and the run cases (a provider, a request, the
  `YORIN_TITLE`, and the expected streams or error).

## Per platform

**Desktop.** `yorin-nuvio/src/skystream.rs` reads repositories (`load_repository` with the app's fetch,
`read_repository` for Update), builds the Yorin form, opens `.sky` files (the `zip` crate) and composes the code
(`Provider::from_entry`); `skystream.js` is the adapter. `RunGlobals.title` becomes `YORIN_TITLE`. In the app
(`src-tauri/src/media/nuvio.rs`), Sources › Plugins adds both formats through the same field, stores the Yorin
form as the repository's manifest, and downloads each `.sky` into the provider's stored script (its `plugin.js`,
with its SHA-256). Where to watch passes the title's name, year, TMDB and IMDb ids (`title_hint`) to SkyStream
providers only. The repository row says "SkyStream". Tests: `cargo test -p yorin-nuvio` (`tests/skystream.rs`
runs every case in `cases.json` against the local test server, and checks the `.sky` files against their
sources).

**Android.** `SkyStream.kt` (in `mihon/feature/media/nuvio`) reads links: `cloudstreamrepo://` and CloudStream-only
repositories fail with the CloudStream message, `repo.json` and `plugins.json` links become the Yorin form, and
anything else is a Nuvio manifest. `NuvioManifest` carries `format` and each provider's `skystream`. `NuvioPlugins`
stores the Yorin form as the repository's manifest (Update reads `repo.json` and its lists again), downloads each
`.sky` (at most 4 MB), keeps its `plugin.js` (`java.util.zip`, at most 4 MB, UTF-8) with its SHA-256 like a Nuvio
script, and composes the code at run time behind `assets/nuvio/skystream.js` (the desktop's file). The source picker
and the player's fallback pass SkyStream providers the title, year, TMDB id and IMDb id as `YORIN_TITLE`; other
providers don't get it. Extensions › Plugins shows "SkyStream" on such repositories, and the Add sheet names
SkyStream `repo.json` links and says CloudStream repositories can't be added. Tests: `SkyStreamFixturesTest` (every
repository and run case, the `.sky` files against their sources, the adapter against the desktop's, and installing,
updating and running through `NuvioPlugins`) and `SkyStreamRulesTest`.

**iOS.** `SkyStream` (MediaCore, `Nuvio/SkyStream.swift`) classifies what a link answers, refuses CloudStream
repositories and `cloudstreamrepo://` links, builds the Yorin form and loads a repository with an injected fetch
(`loadRepository`, `readRepository` for Update); `NuvioManifest` reads `format` and each provider's `skystream`
object. `SkyStreamPlugin` (MediaRuntime) opens `.sky` files with the shared `ZipArchive` (moved from AixRuntime to
SourceRuntime, with a size limit), and composes the provider code around `Resources/skystream.js`, a byte-for-byte copy
of the desktop adapter. `NuvioRunGlobals.title` becomes `YORIN_TITLE`. In the app, `NuvioPlugins` stores SkyStream
repositories in their Yorin form, keeps each `.sky` file's `plugin.js` (hashed like a Nuvio script), and passes the
title (name, Cinemeta's name when it differs, year, TMDB and IMDb ids) to SkyStream providers only, from Where to
watch. The Plugins page marks such repositories "SkyStream". Tests: `SkyStreamTests` (MediaCoreTests) for the rules,
and `SkyStreamFixtureTests` (MediaRuntimeTests) for every repository and run case of `cases.json`, the `.sky`
contents and the adapter copy.
