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

Rust (stable, from [rustup.rs](https://rustup.rs)) with the iOS targets, for the torrent library (see *Torrent
streaming*): `rustup target add aarch64-apple-ios aarch64-apple-ios-sim`.

## Layout

```
Packages/MangaKit/     local Swift package
  MangaCore            models, the `Source` protocol, source-ID generation, settings model
  SourceRuntime        HTTP (cookies, rate limits, browser headers), HTML, JavaScript evaluator
  ExtensionRuntime     JavaScriptCore host for extensions, the `Source` adapter, install/update/remove
  AixRuntime           Aidoku sources: WebAssembly host for `.aix` packages, `Source` adapter, source lists
  MangaData            GRDB schema, migrations, repositories (Cloud/: Yorin account sync rows, keys, merge)
  YorinAccount         optional Yorin account: sign-in, QR sign-in, profile, devices, cloud sync engine, friends
                       (contracts/fixtures/sync/README.md; UI in App/Account, both builds); Continue on: now-playing
                       record, `ContinueOn.pick`, Realtime client (docs/continue-on.md; app side in App/Account/ContinueOn)
  TestSupport          URLProtocol stub shared by the tests
App/                   SwiftUI app target
AppTests/              app-level tests
TorrentCore/           Rust static library: torrent streaming (the desktop's yorin-torrent) behind a C API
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

# the torrent library (once per checkout, and after Rust changes): TorrentCore/build/YorinTorrent.xcframework
scripts/build-torrent-core.sh            # device + simulator; `ios` or `sim` for one slice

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

## Torrent streaming

Playback of the torrent and magnet streams Stremio add-ons return, with the desktop app's safeguards
(`apps/desktop/README.md`, "Torrent streaming"). Settings › Watching › Torrent streaming; Settings search finds it
("torrent", "P2P", "magnet", "VPN", …; `SettingsView.pageSearchEntries`).

- **On by default, behind the VPN rule.** Unlike the desktop, the setting starts on, but "Only with a VPN" starts on
  too, so without a VPN nothing changes: the picker keeps its quiet hidden line. The first time a viewer picks a
  torrent stream a one-time sheet explains it (the video comes from other people, your IP address is visible to the
  swarm, what that can mean); "Play" accepts and plays, and `TorrentStreaming.start` refuses until it has been
  accepted. No torrent search; torrents are never downloaded, never autoplay and never used for failover
  (`StremioStreamResult.streams` holds web/debrid streams only).
- **Only with a VPN** (on by default): torrent rows are listed and started only while a VPN is detected.
  `VPNDetector` (MediaCore) reads the interface names under `__SCOPED__` in `CFNetworkCopySystemProxySettings()`
  (`utun`, `ipsec`, `ppp`, `tun`, `tap`); `getifaddrs` can't be used because iOS always has idle `utun` interfaces.
  Best effort: a split tunnel or a proxy-only "VPN" can't be told apart. While a torrent plays the VPN is checked
  every 4 s; losing it pauses the torrent (the player's chip says "VPN lost"), getting it back resumes it.
- **Picker:** web/debrid streams first, then torrents (best quality, most seeders) with a P2P chip
  (`StremioStreamGroups`). Off or blocked, the picker keeps the quiet "N torrent streams hidden" line
  (`TorrentPickerState`). A picked torrent plays on its own; the player gives it 100 s to start and 60 s to stall.
- **Free space** (`TorrentSpace`, MediaCore): the engine downloads the whole file while it plays, so it needs the
  video's size plus 1 GiB free (`yorin_torrent::cache::fits`); its error names both ("Not enough free space for this
  video (18.2 GB, 8.1 GB free)…", the same on every platform). The picker knows the size first (`videoSize`, else
  Seeder's "💾 18.24 GB") and free space (`volumeAvailableCapacityForImportantUsage`): a row that can't fit is
  dimmed with "Too big · needs …, … free", and picking it shows that reason without starting anything.
- **In the player:** while a torrent opens, a line under the spinner says what it does ("Getting torrent info…",
  "Finding peers (3)…", "Buffering 4% of 1.9 GB · 12 peers"); a torrent the engine gave up on fails at once with its
  reason. Failover's notice ("P2P failed: … · trying Castle…") stays at least 4 s and until the next stream starts.
  P2P from one episode to the next (docs/MEDIA_PLAN.md, "P2P: next episode, start deadline, retries";
  `MediaCore/Stremio/P2PContinuity.swift`, `App/Player/PlayerModel+P2P.swift`): the next episode (Up next, Next,
  Continue with last source) starts on the add-on and kind the last one played on, closest in quality and size
  (`SameSourceRule`); every P2P start gets the 100 s deadline (`P2PStartRule`); a torrent without peers starts again
  once ("No peers yet · retrying…"), then the add-on's next torrent ("Trying the next Seeder stream…"), 3 per
  add-on at most (`P2PRetryRule`). Only then does failover leave P2P (other P2P torrents stay in Sources), and P2P
  rows that can't fit are never tried. With nothing left the dead end shows the last reason, "Try again" and "Choose
  another source", never an endless spinner. Logs: subsystem `app.yorin`, categories `player` and `torrent`.
- **Engine:** `TorrentCore/` is a Rust static library that path-depends on `apps/desktop/crates/yorin-torrent`
  (librqbit 9.1.0 with `disable-upload`): no listening port, no UPnP, no LSD, DHT without persistence, one file
  selected (`fileIdx`, the add-on's file name, the episode in a season pack, the largest video). It serves the file
  on `http://127.0.0.1:<port>/t/<token>/<name>` with `Range` (AVPlayer for MP4, mpv for the rest, mpv without the
  loopback proxy). Upload is off unless a cap is chosen (1–20 KB/s while playing). Closing the player (or moving to
  another stream) removes the torrent and its data; the engine stops a minute later.
- **Cache:** `<Caches>/torrents/<info hash>/`, emptied at every launch, capped at 2 GB (1–10 GB; older torrents go
  first, never the playing one), "Clear torrent cache" in Settings.
- **Swift side:** `App/Media/Torrent/` (settings, the `TorrentStreaming` service over the C API, the player chip),
  `MediaCore/Stremio/StremioTorrents.swift` (parsing, ranking, gate, picker state, VPN rules).
- **Build:** `scripts/build-torrent-core.sh [ios] [sim]` runs `cargo build --release` for `aarch64-apple-ios` and
  `aarch64-apple-ios-sim` (`CARGO_BUILD_JOBS=4`, `IPHONEOS_DEPLOYMENT_TARGET=17.0`) and wraps the static libraries
  and `TorrentCore/include/YorinTorrentFFI` (header + module map, `import YorinTorrentFFI`) into
  `TorrentCore/build/YorinTorrent.xcframework`, which `project.yml` links into both targets. `build-ipas.sh` and
  `just test-ios` run it first. `vendor/librqbit-dualstack-sockets` is rqbit's socket crate with a one-line iOS fix
  (`[patch.crates-io]` in `TorrentCore/Cargo.toml`).
- **Tests:** `cargo test` in `TorrentCore` (loopback server, ranges, FFI); `cargo test --test live -- --ignored
  --nocapture` streams Sintel (Blender, CC BY) through the loopback server, seeks, and checks the cache is empty
  after close. Swift: `StremioTorrentTests` (MediaCore), `TorrentStreamingTests` (AppTests). Debug builds' "Test
  Streams" add-on lists Sintel as a torrent and a dead torrent.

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
