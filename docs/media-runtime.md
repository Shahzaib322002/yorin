# Media runtime (`MediaRuntime`)

The Swift side of media (anime) sources: one JavaScriptCore context per source running the
extension repo's media prelude, the `__mediaHost` bridge, and the repository client. The contract
it implements is the extension repo's `docs/MEDIA-HOST.md` (mediaApi 1). The manga runtime
(`ExtensionRuntime`, host API level 2) is untouched; media contexts never share anything with it.

```swift
import MediaRuntime
```

## Loading sources: `MediaSourceManager` (actor)

Create one at launch and keep it (like the manga `ExtensionManager`):

```swift
let manager = MediaSourceManager(
    directory: try MediaSourceManager.defaultDirectory(), // Application Support/MediaSources
    store: database                                       // AppDatabase: the media_source_repo table
)
try await manager.addDefaultRepositoryIfNeeded()          // once per install; removing it sticks
await manager.loadInstalled()                             // loads every installed source
```

| Call | Use |
|---|---|
| `repositories()` | Rows of `media_source_repo` (`url`, `name`, `kind` = `shiori` / `zangetsu`) |
| `addRepository(url)` | Fetches and detects the format, saves the row; throws `MediaRuntimeError.repository` for anything else (a manga `index.json` included) |
| `removeRepository(url)` | Forgets the repo; its installed sources stay |
| `fetchIndex(url, reload:)` | One repo's `MediaRepoIndex` (`format`, `name`, `entries`) |
| `catalog(reload:)` | Everything all repos offer: `available: [Available]` (entry + installed entry, `hasUpdate`), `updates`, and `failures` per repo. `reload: true` for pull-to-refresh: cache-busted like the manga manager |
| `install(entry)` | Downloads (cache-busted by hash), verifies, loads, saves. Also used for updates |
| `uninstall(id)` | Removes the files and the source's settings, secrets included |
| `installedSources()` / `brokenSources()` | `Installed` (entry, `sha256`, `host`, `isVerified`, `description`) / `Broken` (id, name, reason) |
| `host(for: id)` | The `MediaSourceHost` to call |
| `settingDefinitions(for:)`, `settingValues(for:)`, `setSetting(value, key:, for:)` | Settings screen: definitions from the script, values persisted per source (secrets in the Keychain), the script gets the new `__settings` immediately |

`MediaRepoEntry` (what a list row shows): `name`, `lang`, `types`, `version`, `iconURL`, `nsfw`,
`isVerified` (false → show an **Unverified** badge), `isSupported` (false → needs a newer app),
`id` (the source id).

**Source ids** are `MediaSourceID.generate(repository:scriptID:)`: the first 8 bytes of
`md5("<repo URL>|<id>")` as a positive `Int64`, stable across versions; library rows (`media`,
`media_mapping`) key on it.

**Integrity.** Our `media.json` (an array of `kind: "media"` entries): the script's SHA-256 must
equal the entry's, updates when `versionCode` grows. Zangetsu `{sources: […]}`: `file`/`logo`
resolve against the manifest URL, versions compare as semver, a listed `sha256` is enforced, and
otherwise the first script seen for a version is trusted; a different script under the same
version is refused. Installed scripts are re-hashed at every launch; a changed file lands in
`brokenSources()`.

## Calling a source: `MediaSourceHost` (actor)

```swift
let host = await manager.host(for: id)!
let results  = try await host.search(query: "frieren", page: 1)              // [MediaItem]
let detail   = try await host.getDetail(url: results[0].url)                 // MediaDetail (malId, episodes…)
let episodes = try await host.getEpisodes(url: results[0].url)               // [MediaEpisode]
let streams  = try await host.getVideoSources(episodeUrl: episodes[0].url)   // [MediaCore.MediaStream]
```

| Call | Result |
|---|---|
| `getInfo()` | `MediaSourceInfo` |
| `getHome(options:)` | `[MediaHomeSection]`; a section with `id` pages through `getHomePage` |
| `getHomePage(rowId:page:options:)` | `[MediaItem]` |
| `search(query:page:options:)` | `[MediaItem]` |
| `getDetail(url:options:)` | `MediaDetail` (`item`, `description`, `status`, `studios`, `episodes`, `malId`, `anilistId`, `tmdbId`, `tmdbIsTv`) |
| `getEpisodes(url:options:)` | `[MediaEpisode]` (`number` is the source's; map it with `EpisodeMapper`) |
| `getVideoSources(episodeUrl:options:)` | `[MediaStream]`: `url`, `quality` (`auto`, `1080p`…), `container`, `headers`, `kind` (`.sub`/`.dub`/`.raw`), `audioLang`, `label`, `subtitles` (`lang`, `label`, `format`, `isDefault`), `skips` (ms) |
| `getSettings()` | `[MediaSettingDef]` (also in `host.description.settings`) |
| `description` | `format` (`sdk` / `zangetsu`), `info`, `settings`, `methods`, without a call |
| `invoke(method, [JSONValue])` | The raw JSON, for debugging tools |

`options` is `MediaCallOptions(category: "sub" | "dub")`; `.none` by default. Every model keeps
fields it does not know in `extra: [String: JSONValue]` (OtherAnime's subtitle skew, for example).

**Stream headers** must go with *every* request for that stream: playlist, segments, keys and
subtitles (AVPlayer: `AVURLAssetHTTPHeaderFieldsKey` or the loopback proxy). ExampleAnime and OtherAnime
CDNs answer 403 without them.

**Errors**

| Error | UI |
|---|---|
| `ChallengeRequired(host:url:)` | A Cloudflare/captcha page. Offer "Open in WebView" at `url` (the existing challenge WebView). Never solved automatically. After the user passes it, the WebView's cookies (copied to `HTTPCookieStorage.shared`) and User-Agent (`WebViewUserAgents.shared`) are sent with that host's media requests |
| `SourceError(method:message:details:)` | The script failed; show `message` |
| `MediaRuntimeError.timeout` | The call exceeded `MediaSourceHost.Configuration` (60 s; 90 s for `getVideoSources`) |
| `CancellationError` | The calling task was cancelled (leaving a screen cancels its call) |
| `MediaRuntimeError.load` / `.unsupportedAPI` / `.integrity` / `.repository` / `.notInstalled` | Install and repo problems |

## Network rules

`URLSessionMediaTransport` (the default transport) sends the bridge's requests:

- `timeoutMs` default 20 s, capped at 60 s, for the whole request; `followRedirects`;
  `responseType: "base64"`; response headers lower-cased, `Set-Cookie` values in `setCookie[]`;
  bodies capped at 20 MB.
- Cookies use `HTTPCookieStorage.shared`, the store the manga `HTTPClient` and the challenge
  WebView use. (MEDIA-HOST.md describes a per-source jar; the shared store is what lets a
  clearance from the existing WebView flow apply. Inject another `HTTPCookieStorage` to isolate.)
- No `User-Agent` from the source → the app's Safari UA; a WebView UA recorded for the host wins.
- `MediaNetworkGuard` refuses loopback, private, link-local, CGNAT, multicast, `localhost` and
  `.local`/`.lan`/`.internal` targets, on the URL and again on every resolved address and every
  redirect hop.

## The prelude

`Sources/MediaRuntime/Resources/media-prelude.js` is a copy of the extension repo's
`sdk/media/media-prelude.js`, with its `.sha256` pin; `MediaPreludeTests` checks the copy against
the pin (and against the sibling extension-repo checkout when there is one). After the prelude
changes there: `apps/ios/scripts/sync-media-prelude.sh [path/to/tachiyomi-ios-extensions]`, then commit both
files. The optional `__mediaHost.parseHtml` is not provided: the current sources do not use it, and
an SDK source that calls `parseHtml` gets "this host has no HTML parser".

## Tests

`MediaRuntimeTests` runs the extension repo's `media` cases for ExampleAnime and OtherAnime (copied
`tests.json`, fixtures and built `dist/` scripts in `Tests/MediaRuntimeTests/Fixtures`) through
JavaScriptCore with the same expectations as the Node harness, plus the unmodified Zangetsu
ExampleAnime script as `npm run test:compat` runs it. Refresh the copies when the extension repo's
media sources change.
