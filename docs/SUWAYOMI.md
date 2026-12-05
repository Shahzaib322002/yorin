# Suwayomi servers (Android extensions everywhere)

Android (Keiyoushi/Tachiyomi) extensions can't run on iPhone or on the desktop app. Suwayomi-Server (formerly
Tachidesk) runs them on a machine the user owns and serves the results over HTTP. Yorin connects to that server, and
each source installed there becomes a normal manga source on every platform: Browse, search, the library, library
updates, the reader and downloads work as for any other source. Written 2026-12-04. Fixtures:
`contracts/fixtures/suwayomi/` (synthetic data only; `expected.json` is the answer key every platform tests
against). The setup guide for users is `https://yorin.app/guides/suwayomi` (`apps/web/src/routes/guides/suwayomi`).

## Principles

- **The user's server is the only host contacted.** Covers, pages and icons come from it too.
- **Manga only** for now. Suwayomi has no anime support worth using.
- **Basic auth or none.** Suwayomi's `AUTH_MODE=basic_auth` sends `Authorization: Basic …` on every request, images
  included. `simple_login` (a browser cookie) and `ui_login` (JWT, multi-user on master) are not supported in this
  pass; the guide says to use `basic_auth` or keep the server private on Tailscale with `none`.
- **The password is a secret**: platform secure storage only (iOS Keychain, Android Keystore-encrypted prefs, the
  desktop OS keychain), never logged, never in a URL, the database, a backup or sync.

## Data model

| Thing | Shape |
| --- | --- |
| Server record (not secret) | `{ serverId, name, url, userName, addedAt, sources: [{ id, name, lang, displayName, iconUrl, isNsfw, supportsLatest }] }` |
| Server id | `md5("suwayomi/<url>/<user>")`, first 8 bytes big-endian, sign bit cleared (the Stremio rule) |
| Yorin source id | `md5("suwayomi/<serverId>/<remote source id>")`, same rule. Remote ids are strings (GraphQL `LongString`) |
| Password | secure storage key `suwayomi.password.<serverId>` (desktop keychain account `suwayomi/<serverId>`); none stored without a user name |
| Where records live | iOS `UserDefaults` `manga.suwayomi.servers`; Android app-state pref `pref_suwayomi_servers` (backups never carry it); desktop settings |
| Manga | `SManga.url` = the server's manga id as text (`"412"`) |
| Chapter | `SChapter.url` = the server's chapter id as text (`"9002"`) |

The source list is stored with the record, so library titles keep their source while the server is offline. It is
re-read when the user opens the server's page and after extension installs. Removing a server keeps library titles
(they show as a missing source until it is added again).

## API (verified against Suwayomi-Server stable v2.4.2373 and master, 2026-11)

Everything is `POST <base>/api/graphql` with `Content-Type: application/json` and `{"query", "variables"}`. Source
paths under `server/src/main/kotlin/suwayomi/tachidesk/graphql/`. Every Kotlin `Long` is the `LongString` scalar: a
JSON string in answers **and in variables**.

| Use | Document |
| --- | --- |
| Test connection | `query { aboutServer { name version buildType } }` (`queries/InfoQuery.kt`) |
| Sources | `query { sources { nodes { id name lang displayName iconUrl isNsfw supportsLatest } } }`; drop id `"0"` (the server's Local source) |
| Popular / latest / search | `mutation($source: LongString!, $type: FetchSourceMangaType!, $page: Int!, $query: String) { fetchSourceManga(input: {source: $source, type: $type, page: $page, query: $query}) { hasNextPage mangas { <manga fields> } } }`; type `POPULAR`, `LATEST`, `SEARCH`; page from 1 |
| Details | `mutation($id: Int!) { fetchManga(input: {id: $id}) { manga { <manga fields> } } }` |
| Chapters | `mutation($mangaId: Int!) { fetchChapters(input: {mangaId: $mangaId}) { chapters { id name chapterNumber scanlator uploadDate sourceOrder } } }` |
| Pages | `mutation($chapterId: Int!) { fetchChapterPages(input: {chapterId: $chapterId}) { pages } }` → paths `/api/v1/manga/{id}/chapter/{sourceOrder}/page/{n}` |
| Extensions | `query { extensions { nodes { <ext fields> } } }`; refresh from the repositories: `mutation { fetchExtensions(input: {}) { extensions { <ext fields> } } }` |
| Install / update / remove | `mutation($id: String!, $install: Boolean, $update: Boolean, $uninstall: Boolean) { updateExtension(input: {id: $id, patch: {install: $install, update: $update, uninstall: $uninstall}}) { extension { pkgName isInstalled hasUpdate } } }` (`id` = pkgName) |

Manga fields: `id title thumbnailUrl author artist description genre status url realUrl initialized`. Extension
fields: `pkgName name lang versionName iconUrl isInstalled hasUpdate isObsolete isNsfw`. `fetchManga` and
`fetchChapters` are deprecated in favour of `fetchMangaAndChapters` but exist on current stable and master and on
older servers, so they are used. Flat manga and chapter fields only: master moved per-user read state under `user`.

## Shared rules (`expected.json` checks them)

- **Address** (`normalizeUrl`): trimmed; no scheme → `http://` for localhost, private IPv4 (10/8, 172.16/12,
  192.168/16, 127/8), Tailscale IPv4 (100.64/10), `*.local`, `*.lan` and port 4567, else `https://`; http(s) only;
  scheme and host lower-cased; `user:password@`, query and fragment dropped; a pasted `/api/…` path cut off; no
  trailing slash; a base path is kept.
- **Auth**: `Basic base64(user:password)` (UTF-8); no header without a user name.
- **Answers**: HTTP 401/403 → "Wrong username or password"; non-JSON → "No Suwayomi server at this address";
  `errors` with no non-null `data` → the first error's message.
- **Sources**: the Local source dropped; sorted by lower-cased name, then lang.
- **Manga**: `url` = id as text; thumbnail made absolute on the base; genres joined with `", "` (empties dropped,
  none → null); status `UNKNOWN 0, ONGOING 1, COMPLETED 2, LICENSED 3, PUBLISHING_FINISHED 4, CANCELLED 5, ON_HIATUS 6`.
- **Chapters**: newest first, i.e. `sourceOrder` descending (the server numbers 1 = oldest); `uploadDate` (epoch ms
  as text) → date upload; empty scanlator → null.
- **Pages, icons, covers**: server paths made absolute on the base, requested with the auth header.

## Screens (same on every platform)

- **Sources › Your servers & folders**: a "Suwayomi" kind in Add server with Name (optional), Server address,
  Username and Password (both optional), **Test connection** (shows "Connected to Suwayomi-Server v…") and **Add
  server**; above the fields one sentence: "Android extensions can't run on <iPhone / this computer> directly, so they
  run on a Suwayomi server you host." and a **How to set it up** link to the guide. The Sources hub card's purpose
  line names Suwayomi and shows the same sentence and link.
- **Server page**: its sources (each opens the normal source page), **Extensions** (install, update, remove on the
  server; then the source list is re-read) and **Open the server's web page**.
- The sources also appear in Browse like any installed source, labelled "Suwayomi · <server name>".
- The Library servers strip (Movies & TV, Anime) is for media servers and stays unchanged: Suwayomi titles live in
  the manga library.
