# Personal media servers (Jellyfin, Emby) and shared folders (WebDAV, SMB)

Users connect their own server and watch their own movies and shows in Yorin, the way Nuvio does. Jellyfin comes
first on all three apps. Emby speaks almost the same API and comes along. WebDAV and SMB shared folders are part 2 (see the
end). Written 2026-12-03. Fixtures: `contracts/fixtures/jellyfin/` (synthetic data only; `expected.json` is the
answer key every platform tests against).

## Principles

- **A server is a source, like the Stremio add-ons.** Each signed-in server account becomes one synthetic media
  source. Its titles open the normal show page, play in the normal player (the iOS player is the reference) and
  land in the normal Movies & TV library, Continue watching, history and trackers.
- **The user's server is the only host contacted.** No analytics, no relay, no third party. Artwork comes from the
  server too.
- **The token is a secret.** It lives in the platform's secure storage (iOS Keychain, Android Keystore-encrypted
  prefs, the desktop OS keychain) and is never logged, never put in the database, never in a backup and never in a
  URL. The password is used once for sign-in and never stored.
- **Jellyfin keeps the watch state.** Resume positions and watched marks are read from the server when a show
  page loads and reported back while playing, so the Jellyfin web app and Yorin agree.

## Data model

| Thing | Shape |
| --- | --- |
| Server record (not secret) | `{ sourceId, kind: "jellyfin" \| "emby", serverId, name, url, userId, userName, addedAt }` |
| Source id | `md5("jellyfin/<serverId>/<userId>")`, first 8 bytes big-endian, sign bit cleared (the Stremio rule). Emby uses the same key prefix. |
| Token | secure storage, key `jellyfin.token.<sourceId>` (desktop keychain account `jellyfin/<sourceId>`) |
| Device id | one random id per install, kept in plain prefs (it isn't secret; Jellyfin ties a token to it) |
| Library entry | `media` row: source = the server's source id, `url` = the Jellyfin item id of the Movie or Series, kind `movie` / `tv` |
| Episode | `media_episode` row: `url` = the Episode item id; a movie has one episode whose `url` is the movie's id, number 1, no season |
| External ids | `ProviderIds` → `imdb`, `tmdb`, `tvdb` (so OpenSubtitles, Trakt and Simkl work as for Stremio titles) |

Where the server records live: desktop `desktop_media_setting` (source id `md5("jellyfin/servers")`, key
`servers`, a JSON array); iOS `UserDefaults` key `media.servers`; Android the app-state preference
`appStateKey("pref_media_servers")` (app state, so preference backups never carry it). Backups carry the library rows (they restore as a missing source until the server is added
again) but never the server list or tokens.

Specials (season 0) and missing episodes (`LocationType: "Virtual"`) are left out, as Stremio leaves out season 0.

## API calls

All paths are relative to the normalised server URL (`base`). Exact strings are in `expected.json › paths`.

| Use | Call |
| --- | --- |
| Check the server, detect Emby | `GET /System/Info/Public` → `ServerName`, `Id`, `Version`; `ProductName` containing "Jellyfin" means Jellyfin, anything else Emby |
| Sign in | `POST /Users/AuthenticateByName` `{"Username","Pw"}` → `AccessToken`, `User.Id`, `User.Name`, `ServerId` |
| Sign out | `POST /Sessions/Logout` (best effort), then the token is deleted |
| Libraries | `GET /Users/{u}/Views`, keeping collection types `movies`, `tvshows`, `homevideos`, `mixed` and folders without one |
| Library grid | `GET /Users/{u}/Items?ParentId=…&IncludeItemTypes=Movie,Series,Video&Recursive=true&SortBy=SortName&SortOrder=Ascending&Fields=ProductionYear&StartIndex=…&Limit=60` |
| Recently added row | the same with `SortBy=DateCreated&SortOrder=Descending&…&Limit=20` |
| Continue watching | `GET /Users/{u}/Items/Resume?MediaTypes=Video&Fields=ProductionYear&Limit=20` |
| Next up | `GET /Shows/NextUp?UserId={u}&Fields=ProductionYear&Limit=20` |
| Search | `GET /Users/{u}/Items?SearchTerm=…&IncludeItemTypes=Movie,Series,Video&Recursive=true&Fields=ProductionYear&Limit=40` (space → `%20`) |
| Title | `GET /Users/{u}/Items/{id}` (movies also carry `MediaSources` and `UserData`) |
| Episodes | `GET /Shows/{series}/Episodes?UserId={u}&Fields=Overview,PremiereDate` (all seasons in one call) |
| Streams | `GET /Items/{id}/PlaybackInfo?UserId={u}` → `MediaSources[]`, `PlaySessionId` |
| Play | `GET /Videos/{item}/stream.{container}?static=true&mediaSourceId={source}` (direct, the original file) |
| Subtitles | external text tracks: `GET /Videos/{item}/{source}/Subtitles/{index}/Stream.vtt` (the server converts) |
| Report | `POST /Sessions/Playing`, `/Sessions/Playing/Progress`, `/Sessions/Playing/Stopped` (bodies in `expected.json › reports`) |
| Watched by hand | `POST` / `DELETE /Users/{u}/PlayedItems/{id}` |

**Auth header.** Jellyfin: `Authorization: MediaBrowser Client="Yorin", Device="Yorin Desktop", DeviceId="…",
Version="…", Token="…"` (no `Token` part before sign-in). Emby: the same value without `Token` in
`X-Emby-Authorization`, plus `X-Emby-Token: <token>`. `Device` is a fixed string per platform ("Yorin Desktop",
"Yorin iOS", "Yorin Android"), so no device name leaves the machine. The player gets the same header as a request
header, so the token never appears in a stream URL. (Jellyfin 10.11 turns the legacy `api_key` query parameter
off by default, another reason to keep it out of URLs.)

**Server URL.** `normalizeServerUrl`: trimmed; no scheme → `http://` for `localhost`, private and loopback IPv4
(10/8, 172.16/12, 192.168/16, 127/8), `*.local`, `*.lan` and port 8096, else `https://`; only http(s); scheme and host
lower-cased; query and fragment dropped; a pasted web-app URL (`…/web/index.html#!/home`) is cut at `/web`; no
trailing slash. A base path (`/jellyfin`) is kept.

**Units.** Jellyfin time is in ticks (100 ns): `ms = ticks / 10_000` (floor).

## Shared rules (every platform implements them; `expected.json` checks them)

- **Cards** (`cards`): Movie and Video → kind `movie`, Series → `tv`, Episode → its series (`url` = `SeriesId`,
  title `SeriesName`, caption `S1 · E2`, `episodeId` kept so Continue watching can start that episode). Other types
  are dropped. A list is de-duplicated by `url`, first wins. Poster:
  `/Items/{id}/Images/Primary?tag={tag}&maxHeight=600&quality=90`, only when a tag exists (an episode card uses
  `SeriesPrimaryImageTag`).
- **Title details** (`details`): name, year, overview, genres, `CommunityRating`, `OfficialRating`, `Status`
  (series), poster, backdrop (`/Images/Backdrop/0?tag=…&maxWidth=1280&quality=85`), external ids, actors with
  roles, first director, first studio, runtime in minutes (rounded) from `RunTimeTicks`.
- **Episodes** (`episodes`): season = `ParentIndexNumber`, number = `IndexNumber` (else the position + 1), title,
  still (`/Images/Primary?tag=…&maxWidth=640&quality=85`), overview, air date (`PremiereDate`, UTC, read from the
  first 19 characters), duration from `RunTimeTicks`, position and played from `UserData`. Ordered as the server
  sends them (season, then number). A movie is one episode.
- **Watch state merge** (`userDataMerge`) when a show page loads: `seen = local.seen || server.played`;
  `position = seen ? 0 : (server.position > 0 ? server.position : local.position)`. Forward only, like trackers.
- **Streams** (`streams`): one stream per media source (alternate versions show as separate streams).
  Container: the first entry of the server's list, except that a list naming `mp4` means `mp4`. Quality from the
  video track: width ≥ 3800 or height ≥ 2000 → 2160p; ≥ 1900 / 1000 → 1080p; ≥ 1260 / 700 → 720p; else
  `<height>p`. Label = the media source's `Name`; size = `Size`; audio languages from the audio tracks in order;
  subtitles = external text tracks only (embedded ones are in the file; image subtitles can't be converted).
  Headers = the auth header. Stream kind `raw`. No transcoding in v1: desktop (mpv) and Android (ExoPlayer) play
  MKV directly and iOS sends MKV/WebM to its MPVKit engine.
- **Reports** (`reports`): `PlayMethod` `DirectStream`; `CanSeek` true; `EventName` `TimeUpdate`, or `Pause` with
  `IsPaused` true; `PlaySessionId` omitted when the server gave none. Start when playback starts, progress on the
  player's normal progress writes (every 10 s, pause, seek), stopped on close or episode change with the last
  position. The server marks an item played itself past its resume limit; when Yorin's watched rule fires it also
  posts `PlayedItems`, and marking episodes watched or unwatched by hand does the same. Incognito sends nothing.
  Every report is best effort: a failure never interrupts playback and is never shown.

## Screens

The same three places on every platform, in the existing design language.

| | Desktop | iOS | Android |
| --- | --- | --- | --- |
| Manage servers | Sources › **Servers** tab (next to Sources, Add-ons, Repos): rows with the server name, "Jellyfin · host · user", Browse, Remove; **Add server** sheet | Extensions & Add-ons › **Servers** segment (`MediaExtensionsView`) | Extensions & Add-ons › **Servers** segment (`MediaExtensionsScreen`) |
| Add server | sheet: Server address, Username, Password, **Sign in**; the server's name and kind shown once it answers; errors in plain words ("Wrong username or password", "No Jellyfin server at this address") | same, as a sheet | same, as a bottom sheet |
| Browse a server | `/server/<sourceId>`: search field, a segment Home · each library; Home = Continue watching, Next up, Recently added per library; a library = poster grid with Load more | `MediaServerView` (route `.mediaServer(sourceID:)`) | `MediaServerScreen(sourceId)` |
| Reach it | Sources › Servers; Search (Movies & TV) gets one row per server | Browse › Sources (Movies & TV) lists servers above the add-ons | Browse › Sources (Movies & TV) lists servers above the add-ons |
| Show page, player | the normal ones (provider `jellyfin:<sourceId>`); Play starts the first direct stream; the source picker lists the versions | the normal ones; a Jellyfin branch next to the Stremio one (`isJellyfin`) | the normal ones; `MediaProviders.get` returns a `JellyfinProvider` |

### Your servers in Library

Added 2026-12-04 (branch `media/library-servers`), the same on iPhone, Android (phone and TV) and desktop. Quiet
without servers: nothing below appears until a server or shared folder exists.

- **"Your servers" strip** above the Movies & TV and Anime library grid: one compact card per server and share
  (type icon: Jellyfin, Emby, WebDAV folder, SMB network drive; the name; a status line) and "+ Add server" last,
  which opens the normal add-server sheet. A card opens the server's page (a share its folder view). Status:
  "Signed in · 1,240 movies · 86 shows" when the server gave counts (`GET /Items/Counts?UserId={u}` →
  `MovieCount`, `SeriesCount`; at most one request per server every few minutes), else "Signed in"; "Signed out —
  sign in again" without a token or password; "Can't reach" when the last request to it failed with a network
  error or a timeout (the strip's own request, the server page or the share's folder view).
- **Source filter:** All · Sources & add-ons (every title not from a server or share) · one entry per server or
  share by name. Persisted per mode like the other library filters; a removed server reads as All.
- **A server chip shows the server's own library** (changed 2026-12-04, branch `servers/ux-*`; before, it kept only
  the titles saved to Yorin from that server, so a fresh server showed nothing). Picking a server shows what the
  server holds for the section, in place of the saved-title grid and its category tabs:
  - Which libraries: each server library's kind is read from its first page (all movies → movies, no movies →
    shows, both → mixed, none → skipped). **Anime** shows the libraries whose name says anime ("Anime",
    "アニメ"), else every library with shows. **Movies & TV** shows the libraries not named for anime (all of them
    when every one is), narrowed by the Shows / Movies segment. Within a library the section keeps its items: only
    movies, only shows, or both; Anime keeps only shows except in a library named for anime.
  - More than one library: a chip per library, server order, the first picked.
  - The grid pages like the server page (60 at a time) and loads the next page as the end scrolls into view
    (a Load more button stays as a fallback).
  - Titles already saved in Yorin are marked **In library** (the server's card says so, or its `media` row id is in
    the section's library); right-click adds or removes one.
  - A shared folder shows its top folder (folders open the folder view, videos open their title page).
  - Can't load (network, auth) or nothing fits the section: an error / empty state with **Open <server>**, which
    opens the server's page. A signed-out server asks to sign in again.
- **Badge:** a library poster from a server or share carries the type icon in a small corner badge.
- The rules (filter, chip → server, library choice per section, item kinds, In library marking, fallback) are
  pure code with unit tests on each platform (desktop: `src/lib/media/library-sources.ts`); desktop library rows
  carry `sourceId` for them.

### Servers where the sources are

- **Manga › Sources:** each Suwayomi server's sources are listed like installed sources, grouped under the server's
  name, and open, browse, show Latest and take part in Search like any source. Below them, the Suwayomi servers and
  a **Connect a Suwayomi server** entry that opens the add-server sheet. Extensions lists each Suwayomi server
  (its extensions are managed on the server page).
- **Anime and Movies & TV › Sources:** a **Your servers** section (Jellyfin, Emby, shared folders) above the
  source cards and above the installed sources; an entry opens the server's library (a share its folder view)
  directly, a signed-out one opens the sign-in sheet. Suwayomi servers are manga-only and are not listed there.
- Navigation: opening any of these is a normal step in the current view; Back returns one step (each section of
  Sources is its own history entry on desktop).

## Code per platform

- **Desktop:** crate `crates/yorin-jellyfin` (pure: URLs, headers, parsing, mapping, merge, report bodies; an async
  client over an abstract HTTP trait) with fixture tests; `src-tauri/src/media/jellyfin.rs` (server store, keychain,
  IPC commands, hooks into `refresh_media`, `collect_streams`, `media_play`, `media_report_progress`,
  `media_end_session`, `media_set_seen`); Svelte: `src/lib/media/servers.ts`, the Servers tab and
  `routes/(app)/server/[id]`.
- **iOS:** `MediaCore/Jellyfin/` (pure models, mapping, client over `MediaHTTP`, which gains a POST) tested by
  `JellyfinTests` against the fixtures; the app side in `App/Media/Jellyfin/` (server store + Keychain, hub,
  screens, detail/loader branch, progress hooks via `PlaybackCallbacks`).
- **Android:** `mihon/feature/media/jellyfin/` (models, mapping, client over `MediaHttp`, `JellyfinProvider`,
  server store with `AndroidKeystoreSecretCipher`, screens), tests in `app/src/test/.../jellyfin` reading
  `contracts/fixtures/jellyfin` (copied to `app/src/test/resources/jellyfin`, as the Stremio fixtures are).

## Tests

Each platform parses every fixture and compares with `expected.json`: URL normalisation, server kind, auth
headers, sign-in, request paths, libraries, cards, details, episodes, streams, ticks, report bodies and the watch
state merge. A stubbed HTTP layer checks that sign-in sends the header without a token and stores the token, and
that a report failure is swallowed.

## Part 2: WebDAV and SMB shares

Built 2026-12-04 (branch `media/shares`). Users add a shared folder from their NAS or PC and watch the video files in
it. Fixtures: `contracts/fixtures/webdav/` (three `PROPFIND` answers in the styles servers write them: Apache `D:`,
Nextcloud `d:` with a 404 propstat and full-URL hrefs, a default namespace behind a proxy that rewrote the prefix;
`expected.json` is the answer key all three platforms test against). Synthetic data only.

| Platform | WebDAV | SMB |
| --- | --- | --- |
| Desktop | yes | no: mount the share in the OS. There is no local-folder source to add it to yet, so desktop SMB is left out and the Add server sheet says so |
| iOS | yes | yes, SMBClient 0.3.1 (kishikawakatsumi/SMBClient, MIT, pure Swift SMB 2/3) |
| Android | yes | yes, smbj 0.15.0 (hierynomus/smbj, Apache-2.0) |

Licences checked 2026-12-04: SMBClient MIT (`apps/ios/NOTICE`), last commit 2026-04; smbj Apache-2.0 (POM and file
headers; the Android licences screen picks it up from Gradle through AboutLibraries), last commit 2026-10. smbj pulls
in bcprov-jdk18on (MIT-style), mbassador (MIT), asn-one (Apache-2.0) and slf4j-api (MIT).

### Data model

| Thing | Shape |
| --- | --- |
| Share record (not secret) | `{ sourceId, kind: "webdav" \| "smb", name, url, userName, addedAt }`; `name` = the host without a port |
| Source id | `md5("<kind>/<url>/<user>")`, first 8 bytes big-endian, sign bit cleared (the Stremio rule) |
| Password | secure storage, key `share.password.<sourceId>` (iOS Keychain; Android Keystore-encrypted prefs `share_passwords`; desktop keychain account `share/<sourceId>`). Needed for every request, so it is stored; never logged, never in a URL, the database, a backup or sync. A share without an account stores nothing |
| Where records live | desktop `desktop_media_setting` (source id `md5("shares/list")`, key `shares`); iOS `UserDefaults` `media.shares`; Android app-state pref `pref_media_shares` (backups never carry it) |
| Library entry | `media` row: source = the share's id, `url` = the file's decoded path in the share (`/Movies/Alien.mkv`), kind `movie`, title from the file name |
| Episode | one, `url` = the same path, number 1, name = the file name |

A folder could become a show later; for now each video file is its own movie-like title, so it lands in Continue
watching and history like a Jellyfin movie.

### Shared rules (`expected.json` checks them)

- **WebDAV address** (`normalizeShareUrl`): trimmed; `dav(s)://` and `webdav(s)://` read as http(s); no scheme →
  `http://` for localhost, private IPv4, `*.local`, `*.lan`, else `https://`; http(s) only; scheme and host
  lower-cased; a `user:password@` part, the query and the fragment dropped; each path segment decoded and encoded
  once; no trailing slash.
- **SMB address** (`normalizeSmbUrl`): `smb://host[:port]/share[/folder]`, `host/share` or `\\host\share\folder`;
  host lower-cased; `user@` dropped; a share name is required.
- **Auth**: `Authorization: Basic base64(user:password)` (UTF-8), none when both are empty.
- **Request**: `PROPFIND <folder>/` with `Depth: 1`, `Content-Type: application/xml; charset=utf-8` and the body in
  `expected.json › propfind`.
- **URLs**: base + each path segment percent-encoded (everything but `A-Z a-z 0-9 - . _ ~`, as UTF-8); folders end
  with `/`.
- **Parsing**: elements by local name (any prefix or the default namespace); props only from a propstat whose status
  is 200 (or has none); folder = `resourcetype/collection`; size = `getcontentlength` as an integer, else none; hrefs
  may be full URLs or paths, are percent-decoded as UTF-8 (`+` stays `+`), trailing `/` ignored. The folder itself is
  the response at the requested path (case-insensitive), or the first response when it is a collection (a proxy
  rewrote the prefix); only its direct children are entries.
- **Listing**: dot files and NAS folders (`@eaDir`, `#recycle`, `#snapshot`, `$RECYCLE.BIN`, `System Volume
  Information`, `lost+found`) left out; folders, then videos (`mkv mp4 webm avi m4v mov ts`, any case), each sorted
  naturally: lower-cased, digit runs as numbers, other runs by Unicode scalar, ties by the raw name. Other files are
  dropped.
- **Subtitles**: `srt ass ssa vtt` files whose base name equals the video's or starts with it plus `.` ride along with
  it; `lang` = the next dot-part (`Movie.pt-BR.forced.ass` → `pt-BR`).
- **Search**: the current folder's entries whose name contains the query, case-insensitive; blank keeps all.
- **Title** (`titles`): extension off; `[…]` and `{…}` removed; words split on space, `.`, `_`; from the second word
  on, a year 1900–2099 (bare or in parentheses) ends the title and is kept as `(1979)`, an `S01E02` tag ends it and is
  kept, a release word (`1080p`, `bluray`, `x264`, `web-dl`, …) ends it and is dropped; separators trimmed; empty →
  the raw name.

### Playback

- **WebDAV**: the file's URL with the Basic header. Desktop: mpv gets URL and header, the proxy token for the share's
  origin only (`register_trusted`), as for Jellyfin; iOS and Android players take the header. Subtitles next to the
  file are attached (one listing of its folder when the stream is asked for).
- **SMB**: a loopback HTTP bridge serves `GET`/`HEAD` with `Range` (200 / 206 / 416, `Content-Range`, `Accept-Ranges`)
  from the SMB file, 1 MiB reads, one connection per share account, reconnecting once on failure. Each played file
  (and each subtitle) gets an unguessable token in its URL. iOS (`App/Media/Shares/SMBShares.swift`, `NWListener` on
  127.0.0.1) pings the bridge before every play and restarts it when iOS closed the socket while the app was
  suspended; Android (`SmbShares.kt`, a `ServerSocket` on loopback) reopens it when it is closed.
- No transcoding: the same engines as Jellyfin direct play (mpv on desktop, MPVKit for MKV/WebM on iOS, ExoPlayer on
  Android).

### Screens

| | Desktop | iOS | Android |
| --- | --- | --- | --- |
| Add | Sources › Servers › **Add server**: Jellyfin / Emby · WebDAV · SMB (SMB explains the OS mount) | Extensions & Add-ons › Servers › Add server, a Jellyfin / Emby · WebDAV · SMB picker | same, in the bottom sheet |
| List | the share rows under the servers (Browse, remove) | **Shared folders** section under the servers (swipe to remove); Browse › Sources lists them too | **Shared folders** section; Browse › Sources too |
| Folder | `/share/<sourceId>?path=…`: breadcrumb, search this folder, folders then videos (title, file name, size, subtitle count); a video plays at once, ⓘ opens its page | `ShareFolderView` (route `.mediaShare(sourceID:path:)`): the same, tap plays, ⓘ opens the page | `ShareFolderScreen`: the same; a video opens its page (Play from there) |

### Code

- **Desktop:** `crates/yorin-shares` (URLs, auth, PROPFIND parsing with quick-xml, listing rules, titles, client over
  an abstract HTTP trait; fixture tests); `src-tauri/src/media/shares.rs` (records, keychain, IPC `media_shares`,
  `media_share_add`, `media_share_remove`, `media_share_folder`; hooks in `refresh_media`, `collect_streams`,
  `media_play`); Svelte `src/lib/media/shares.ts`, the Servers tab, `routes/(app)/share/[id]`.
- **iOS:** `MediaCore/Shares/` (`ShareURL`, `ShareListing`, `WebDAVPropfind` over `XMLParser`, `WebDAVClient` over
  `MediaHTTP`, which gained `PROPFIND`), tested by `SharesTests`; the app side in `App/Media/Shares/` (`ShareHub`,
  `SMBShares` with the bridge, `ShareDetail`, `SharesUI`).
- **Android:** `mihon/feature/media/shares/` (`ShareRules` with the DOM-based PROPFIND parser, `Shares` with
  `WebDavClient`, `ShareProvider`, `SmbShares` with the bridge, bindings, `ui/SharesUi.kt`); tests in
  `app/src/test/.../shares` reading the fixtures copied to `app/src/test/resources/webdav`.

### Not done yet

- Nothing has been tried against a real NAS: WebDAV and SMB are checked against the fixtures and stubs only.
- Downloads of share files: iOS resolves them through the same loader; desktop's download queue uses the guarded
  client, so LAN shares fail there (as for Jellyfin); Android untested.
- Folders as shows, artwork, metadata matching (TMDB) for share titles.
- Desktop SMB (needs a mature Rust client, or a local-folder source for OS mounts).

## Desktop notes

- Requests to a server go through `yorin_net::user::UserNet`, not the source guard's client: servers usually live
  on the home network. It reaches only the URL the user typed (redirects only on the same origin) and keeps no
  cookies. Artwork from an added server's origin loads through it too, and a stream's proxy token
  (`Proxy::register_trusted`) reaches that one origin only, so subtitles work on a LAN server while every other
  private address stays refused.
- mpv gets the server URL directly with the auth header (`MpvTarget.headers`).
- Downloads of server titles are not wired yet (the download queue uses the guarded client, so LAN servers fail).
