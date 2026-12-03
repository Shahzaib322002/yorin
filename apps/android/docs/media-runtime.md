# Media runtime (`mihon.feature.media.runtime`)

Runs media (anime) sources: our SDK bundles from `dist/media.json` and Zangetsu-format scripts, unchanged.
It implements mediaApi 1 of the extension repo's `docs/MEDIA-HOST.md`, the same contract the iOS app and
the Node harness implement. The manga host (`mihon.feature.jssources`, API level 2) is separate and unchanged.

No UI yet: screens come in a later wave and talk only to `MediaSourceManager` and `MediaSourceHost`.

## Load sequence

One QuickJS context per installed source (quickjs-kt, as the manga host uses it):

1. A shim installs `__mediaHost` on `__mnative` bindings, then `__SOURCE_ID` and `__settings`.
2. `assets/media/media-prelude.js` is evaluated. Its SHA-256 must equal `MediaPrelude.SHA256`
   (the extension repo's `sdk/media/media-prelude.sha256`).
3. The source script is evaluated.
4. `__mediaRuntime.describe()` is read once into `MediaDescription`.
5. Calls go through `__mediaRuntime.invoke(method, argsJSON, callback)`.

## The bridge

| Member | Android |
|---|---|
| `http` | The app's OkHttp client (one cookie store shared with the WebView and all sources, as on iOS) **without** `CloudflareInterceptor` (cookie jar shared with the WebView, cache, DoH, default User-Agent when the source sends none). Redirects are followed by the host so every hop is checked; `followRedirects: false` returns the 3xx. `timeoutMs` (default 20 s, capped at 60 s) covers the whole exchange and fails with `timeout after <n> ms`. Every status is a response. Headers lower case, repeats joined with `", "`, `Set-Cookie` in `setCookie[]`. `responseType: "base64"` returns raw bytes. Bodies over 20 MB fail with `response too large`. |
| Network guard | `MediaNetworkGuard`: other schemes, `localhost`, `.local`/`.lan`/`.internal`/`.home.arpa`, loopback, private, link-local, CGNAT, unique-local, multicast and unspecified addresses are refused, both as literals before each hop and after DNS resolution. |
| `setTimer` / `clearTimer` | Coroutines on the app scope; the callback runs in the context. |
| `aes` | `javax.crypto`: CBC, CTR (`AES/CTR/NoPadding`, 128-bit counter), ECB; PKCS#7 removed and checked by hand. Errors are `{"error": …}` replies. |
| `log` | logcat, tagged `[media.<id>]`. |
| `parseHtml` | Jsoup through the manga host's `JsHtmlHandles` (optional in the contract). |

Cloudflare and captcha pages are never solved: the prelude recognises them and the call fails with
`ChallengeRequired(url)`, which the UI turns into the existing "Open in WebView" flow. After the user passes it,
call `MediaSourceHost.challengePassed(host, webViewUserAgent)`: the WebView's cookies are already in the shared jar,
and its User-Agent is sent with this source's later requests to that host.

## `MediaSourceHost`

```kotlin
class MediaSourceHost : Closeable {
    val id: Long                       // md5(repoURL|key), stable
    val key: String                    // the repo's id, __SOURCE_ID
    val description: MediaDescription  // mediaApi, format (sdk | zangetsu), info, settings, methods
    val info: MediaSourceInfo
    val name: String

    suspend fun getInfo(): MediaSourceInfo
    suspend fun getHome(options: MediaOptions = MediaOptions()): List<MediaHomeRow>
    suspend fun getHomePage(rowId: String, page: Int, options: MediaOptions = MediaOptions()): List<MediaItem>
    suspend fun search(query: String, page: Int = 1, options: MediaOptions = MediaOptions()): List<MediaItem>
    suspend fun getDetail(url: String, options: MediaOptions = MediaOptions()): MediaDetail
    suspend fun getEpisodes(url: String, options: MediaOptions = MediaOptions()): List<MediaEpisode>
    suspend fun getVideoSources(episodeUrl: String, options: MediaOptions = MediaOptions()): List<MediaStream>
    suspend fun getSettings(): List<MediaSettingDef>

    fun settingValues(): Map<String, JsonElement>
    suspend fun setSetting(key: String, value: JsonElement?)   // null resets; replaces __settings
    fun challengePassed(host: String, userAgent: String?)
    suspend fun invoke(method: String, args: List<JsonElement>): JsonElement  // raw JSON, for tests and tools

    companion object {
        suspend fun load(prelude: String, script: String, key: String, id: Long,
                         settings: MediaSettingsStore, environment: MediaHostEnvironment): MediaSourceHost
    }
}
```

`MediaOptions(category = "sub" | "dub")` is sent as the `options` object. Models keep every unknown field in
`raw` (for example OtherAnime's `subtitleSkewSeconds`). `getVideoSources` returns MediaCore's `MediaStream`
(`url, quality, label, container, headers, kind, audioLang, subtitles, skips`); skips arrive in seconds with
`intro`/`outro` and are mapped to `SkipType.OP`/`ED` in milliseconds. The headers must go with every request for
the stream: playlists, segments, keys and subtitles.

Errors, all `MediaSourceException`:

| Exception | When |
|---|---|
| `ChallengeRequired(url, host)` | `challenge: <host> …` from the prelude |
| `SourceError(message, details)` | `<Source> <method> failed: <message>`; the JS stack in `details` |
| `MediaCallTimeout(method, timeoutMs)` | The call took longer than `MediaHostEnvironment.callTimeoutMs` (60 s; `getVideoSources` 90 s, as on iOS) |
| `MediaLoadException` | Syntax error, not a media source, newer mediaApi, prelude pin mismatch |
| `MediaChecksumException(expected, actual)` | A script that does not match its repo or its first-use pin |

Cancelling the coroutine abandons a call; the script's pending work finishes in the background and is dropped.

## `MediaSourceManager`

Provided by `MediaRuntimeBindings` (`@SingleIn(AppScope)`).

```kotlin
val repositories: StateFlow<List<MediaSourceRepo>>        // media.db media_source_repo
val repositoryErrors: StateFlow<Map<String, String>>      // repo URL -> last refresh error
val available: Flow<List<MediaRepoEntry>>                 // every entry of every repo
val installed: StateFlow<Map<Long, InstalledMediaSource>?> // null until loaded
val updates: Flow<List<MediaRepoEntry>>
val broken: StateFlow<Map<Long, MediaSourceManager.Broken>>

suspend fun addRepository(url: String): MediaRepoIndex    // detects the format, stores it
suspend fun removeRepository(url: String)                 // installed sources stay
suspend fun refresh()
suspend fun install(entry: MediaRepoEntry): InstalledMediaSource
suspend fun update(sourceId: Long, available: List<MediaRepoEntry>): InstalledMediaSource?
suspend fun uninstall(sourceId: Long)                     // also clears its settings
fun source(sourceId: Long): MediaSourceHost?
```

- No repository is built in: the user adds an extension repository by URL.
- Formats (`MediaRepoParser`): an array of `kind: "media"` entries is ours: `sha256` required and enforced,
  `versionCode` then `versionName` compared. `{sources: [...]}` is Zangetsu: `file`/`logo` relative to the index
  URL, semver `version`, no hashes. The script is trusted on first use: its SHA-256 is pinned at install, the source
  is `verified = false`, and a different script without a newer version is refused.
- Source id: `MediaSources.sourceId("$repoUrl|$id")` (first 8 bytes of the MD5, big-endian, sign bit cleared: the iOS `MediaSourceID`), so the same id in two repos is two sources.
- Files: `files/media-sources/sources/<sourceId>/source.js`, `manifest.json` (entry and SHA-256, re-checked at every
  load), `icon.png`.
- Fetches skip every cache: `CacheControl.FORCE_NETWORK` and a throwaway `_=<time>` query parameter.
- Settings: `SharedPreferences` `media_source_<id>`; `type: "secret"` values are encrypted with an AES-GCM key in
  the Android Keystore (`AndroidKeystoreSecretCipher`) and only decrypted into `__settings`.

## Keeping in step with the extension repo

```sh
(cd ../tachiyomi-ios-extensions && npm run build)
scripts/sync-media-prelude.sh            # prelude + pin into assets
```

If the prelude changed, update `MediaPrelude.SHA256` (the iOS app updates its copy at the same time). Tests:

```sh
./gradlew :app:testDebugUnitTest --tests 'mihon.feature.media.*'
```

`MediaSourceConformanceTest` runs the repo's `media` cases for ExampleAnime and OtherAnime through QuickJS with the Node
harness's expectations; `MediaRuntimeTest`, `MediaBridgeTest` and `MediaSourceManagerTest` cover registration,
timers, AES vectors, settings, the network guard, challenge mapping, timeouts, formats, checksums and updates.
