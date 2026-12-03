# tachiyomi-ios

A personal iOS manga reader aiming for feature parity with [TachiyomiJ2K](https://github.com/Jays2Kings/tachiyomiJ2K).
Sources are downloadable JavaScript extensions from an extension repository the user adds by URL; the app
ships with no repository built in.

Not affiliated with Tachiyomi or Keiyoushi. Personal sideload only — see *Distribution* below.

## Requirements

| | |
|---|---|
| Xcode | 27.0 (beta) |
| Swift | 6.4, Swift 6 language mode |
| Deployment target | iOS 17.0 |
| Simulator runtime | iOS 27.0 |

Command-line tools, all from Homebrew:
`xcodegen` (generates the Xcode project), `swiftlint`, `swiftformat`, `gh`.

```sh
brew install xcodegen swiftlint swiftformat gh
```

## Layout

```
Packages/MangaKit/     local Swift package
  MangaCore            models, the `Source` protocol, source-ID generation, settings model
  SourceRuntime        HTTP (cookies, rate limits, browser headers), HTML, JavaScript evaluator
  ExtensionRuntime     JavaScriptCore host for extensions, the `Source` adapter, install/update/remove
  AixRuntime           Aidoku sources: WebAssembly host for `.aix` packages, `Source` adapter, source lists
  MangaData            GRDB schema, migrations, repositories (Cloud/: Yorin account sync rows, keys, merge)
  YorinAccount         optional Yorin account: sign-in, QR sign-in, profile, devices, cloud sync engine, friends
                       (contracts/fixtures/sync/README.md; UI in App/Account, both builds)
  TestSupport          URLProtocol stub shared by the tests
App/                   SwiftUI app target
AppTests/              app-level tests
project.yml            XcodeGen definition of the app target
```

### Extensions

iOS does not allow downloaded native code, so an extension is one JavaScript file, built from
TypeScript in the extension repo, which the app runs in JavaScriptCore. The app installs
extensions from a repository's `index.json` (checking each file's SHA-256), keeps them in
`Application Support/Extensions/<pkg>/`, and updates them when the index has a newer
`versionCode`, like Tachiyomi does with APKs.

Scripts reach the outside world only through the host API (`ExtensionContext`): HTTP through
`HTTPClient`, Jsoup-compatible HTML through SwiftSoup, per-source settings, hashing and Base64,
and an isolated `evaluate` for sites' packed scripts. The contract is host API level 1
(`extensionHostAPILevel`); the SDK in the extension repo implements the script side.

Real extensions are tested in the extension repo. Here, `ExtensionConformanceTests` run a bundled
synthetic extension (`manga.example.test` fixtures plus a `tests.json`) against the real host;
`TACHIYOMI_EXTENSIONS_DIR` points the same harness at a built extension repo:

```sh
swift test --package-path Packages/MangaKit --filter ExtensionConformanceTests
```

### Aidoku sources

The app also runs [Aidoku](https://aidoku.app) sources: `.aix` packages from Aidoku source lists
the user adds by URL. An `.aix`
is a ZIP with `Payload/source.json`, `Payload/main.wasm`, and optionally `filters.json`,
`settings.json` and `icon.png`. `AixRuntime` runs the WebAssembly in
[WasmKit](https://github.com/swiftwasm/WasmKit) (pure Swift interpreter) and implements the host
functions sources import. The interface it implements is the one declared by the MIT-licensed
[aidoku-rs](https://github.com/Aidoku/aidoku-rs) bindings (`crates/lib/src/imports`, the
`register_source!` exports and the postcard-encoded structs), i.e. the 0.7+ ABI the community
sources build against. No code from the Aidoku app (GPL-3.0) or AidokuRunner is used.

- `AixSourceManager` fetches lists, installs/updates/removes packages in
  `Application Support/AidokuSources/<id>/` (the `.aix`, its icon, and a manifest), and loads them.
- `AixSource` adapts a package to `Source`: Popular/Latest map to the source's listings (by name),
  search sends Aidoku `FilterValue`s mapped from the app's filters, settings become
  `SourcePreference`s stored under the same `source_<id>_<key>` keys the source reads through
  `defaults`. Manga keys are `SManga.url`; `SChapter.url` is `"<manga key>\t<chapter key>"`.
- Each source runs on its own serial queue; `net.send` blocks that queue (never a Swift
  concurrency thread) while `HTTPClient` performs the request, so cookies, User-Agent, Cloudflare
  clearance and the browser transport are shared with JavaScript extensions.

| Import module | Status |
|---|---|
| `env` (`print`, `abort`, `sleep`, `send_partial_result`) | implemented; partial results ignored |
| `std` (descriptors, buffers, dates) | implemented (`parse_date` via `DateFormatter`) |
| `defaults` (`get`, `set`) | implemented, typed by the source's settings |
| `net` (requests, `send_all`, headers, status, HTML, images, rate limit) | implemented |
| `html` (parse, select, navigation, text/attr/html, mutation) | implemented on SwiftSoup |
| `js` contexts (`context_*`) | implemented on JavaScriptCore |
| `js` WebView (`webview_*`) | not supported: returns an error |
| `canvas` (contexts, transforms, images, fill, stroke) | implemented on CoreGraphics; `draw_text` is a no-op |

Exports used: `start`, `get_search_manga_list`, `get_manga_list`, `get_listings`,
`get_manga_update`, `get_page_list`, `get_filters`, `get_settings`, `get_image_request`,
`process_page_image`. Not used: home layouts (`get_home`), deep links, logins (basic/OAuth/web),
migrations, alternate covers, cover processing, page descriptions; text pages are skipped, and
button/link/login settings are not shown. Unknown imports load as stubs that return an error.

```sh
swift test --package-path Packages/MangaKit --filter Aix        # offline, a synthetic Fixtures/*.aix
```

### Source runtime

What the host is built on, and the upstream piece each replaces:

| Here | Upstream | Notes |
|---|---|---|
| `Source` protocol (`MangaCore`) | `CatalogueSource` + `HttpSource` | `popular`, `latest`, `search`, `details`, `chapters`, `pages`, `imageRequest`, `transformImage` |
| `SManga`, `SChapter`, `Page`, `MangaPage`, `Filter` | `source/model/` | `SManga.status` and `Filter.TriState` keep upstream's raw values |
| `SourceID.generate(name:lang:versionId:)` | `HttpSource.generateId` | tested against IDs hard-coded upstream |
| `HTTPClient` (`SourceRuntime`) | OkHttp + keiyoushi `get`/`post` | one per source; shared session and cookie store |
| `Fetch` | keiyoushi `Fetch` | Safari's browser headers for document, XHR and image requests |
| `RateLimitRule` | `rateLimit(permits, period, interval)` | first matching rule wins, as upstream |
| `CookieRule` | `addCookie` | applies to the domain and its subdomains |
| `JavaScriptEvaluator` | QuickJS | isolated context for sites' scripts; `unpack(_:)` handles `eval(function(p,a,c,k,e,d)…)` |
| `SourcePreferences` | `SharedPreferences` | stored as `source_<id>_<key>` in `UserDefaults` |
| `SourceRuntime.parse(html:baseURI:)`, `HTTPResponse.document()` | Jsoup, `asJsoup()` | `absUrl` resolves against the response URL |

`HTTPClient` handles cookies itself instead of leaving them to URLSession, including
`Set-Cookie` on redirects, so that the WebView solver (Phase 7) has one cookie store to sync.

`Tachiyomi.xcodeproj` is generated, not committed. After pulling, or after adding or
removing a file under `App/`, run `xcodegen generate`.

Dependencies are resolved by Swift Package Manager: [SwiftSoup](https://github.com/scinfu/SwiftSoup)
for HTML parsing, [GRDB](https://github.com/groue/GRDB.swift) for the database, and
[WasmKit](https://github.com/swiftwasm/WasmKit) 0.2.x for Aidoku sources (0.2 is the last line
supporting iOS 17; swift-system is held below 1.6 because WasmKit 0.2 does not build with it).
Third-party licences are listed in `NOTICE`.

## Reference checkouts

These live outside this repo and are read-only references, not dependencies:

| Path | What it is |
|---|---|
| a local TachiyomiJ2K checkout | TachiyomiJ2K — source API, DB schema, backup format, AniList queries |
| `~/code/extensions-source` | Keiyoushi sources to port (shallow clone) |

## Build and test

```sh
# fast loop — builds for macOS, runs the parser and unit tests
swift test --package-path Packages/MangaKit

# the real target — app and library, on the simulator
xcodegen generate
xcodebuild test -scheme YorinFriends \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=27.0'

# lint and format
swiftlint lint --strict
swiftformat --lint .
```

Live tests that hit real sites are kept in a separate test plan and run by hand, so the
automated suite never depends on a site being up.

## Yorin account backend

The optional Yorin account (cloud sync, friends) has no backend built in. `Config/Account.xcconfig` includes the
git-ignored `Config/Account.local.xcconfig`; copy `Config/Account.local.example.xcconfig` there and set
`YORIN_ACCOUNT_URL` and `YORIN_ACCOUNT_KEY` (the Supabase project URL and its publishable key, never a service-role
key). Without them the account row in Settings is hidden and nothing is synced. Run your own backend with
`backend/yorin/README.md`, "Run your own backend"; forks must not use the official project.

## Distribution

Personal sideload through Xcode or AltStore. A free Apple ID signature lasts 7 days; a paid
developer account lasts a year. An app that scrapes unlicensed sites is not expected to pass
App Store review, and submitting it is not the plan.

## Plan

The v1 plan, its phases and the per-source porting recipe live in NEXUS.
