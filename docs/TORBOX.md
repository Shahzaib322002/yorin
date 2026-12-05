# TorBox (debrid)

TorBox (torbox.app) is a debrid service: given a torrent's info hash it serves the files over HTTPS from its own
servers. With a TorBox API key, the torrent streams the user's Stremio add-ons already return play as fast web
streams when TorBox has them cached: no peer to peer, the user's IP is not in any swarm. Users asked for it.
Written 2026-12-03. Fixtures: `contracts/fixtures/torbox/` (synthetic data only; `expected.json` is the answer key
every platform tests against). Nothing here was tried against a real TorBox account yet.

## Principles

- **Only the add-ons' torrents.** TorBox is asked about the `infoHash` streams the add-ons returned for this
  episode (the lists torrent streaming uses), never searched. Nothing is added to the user's TorBox unless they play
  a stream that TorBox has cached (or, later, ask for it).
- **TorBox is the only host contacted**, at `https://api.torbox.app/v1/api`. No analytics.
- **The API key is a secret.** Secure storage only (iOS Keychain, Android Keystore-encrypted prefs, the desktop OS
  keychain), never logged, never in the database, a backup, sync or an error message. It travels in the
  `Authorization: Bearer` header, except for `requestdl`, which TorBox only accepts with `token=<key>` in the query:
  that one request goes straight to TorBox over HTTPS and its URL is never stored, logged, shown or given to the
  player (the player gets the CDN link TorBox answers with). Transport errors are reported without the URL.
- **Cached first, lazily resolved.** A cached torrent becomes a debrid stream ("TB ⚡") ranked with web and debrid
  streams, before every P2P torrent. Its link is only fetched when it plays. Uncached torrents stay as they are
  (P2P when torrent streaming is on, else counted as hidden).
- **Failures never cost a stream list.** When TorBox is slow, down or rejects the key, the list is the one without
  TorBox; a TorBox stream that fails to resolve fails over to the next stream like any other.

## Settings

Settings › Anime, Movies & TV › **Debrid › TorBox**, next to Torrent streaming (iOS: Settings › Watching).

- Paste the API key (torbox.app › Settings › API key). Save validates it with `GET /user/me`; on success the key is
  stored and the row shows the plan ("Pro", until the date `premium_expires_at` gives). The e-mail address the
  endpoint returns is not shown or kept.
- A rejected key is not stored ("TorBox didn't accept this API key"). A free plan answers
  `PLAN_RESTRICTED_FEATURE` on the calls below; that message is shown as is.
- Remove deletes the key. There is no other TorBox setting: with a key, TorBox is on.

Storage: desktop OS keychain account `torbox/api-key` (the media `Secrets`, as Jellyfin tokens); iOS Keychain
account `torbox.apiKey` (the app's `Keychain` helper, as tracker and Jellyfin tokens); Android private
`SharedPreferences` file `torbox_secure`, key `api_key`, encrypted with `AndroidKeystoreSecretCipher` (as Jellyfin
tokens). None of these are in backups or sync.

## API calls

Base `https://api.torbox.app/v1/api`. Exact requests are in `expected.json › requests`. Every answer is
`{ success, error, detail, data }`; `success: false` or a non-2xx status is an error, its `error` code says which.

| Use | Call |
| --- | --- |
| Validate the key, the plan | `GET /user/me` → `data.plan` (0 Free, 1 Essential, 2 Pro, 3 Standard), `data.premium_expires_at` |
| Which torrents are cached | `POST /torrents/checkcached?format=list&list_files=false`, JSON `{"hashes": [...]}` (POST takes any number; one call per stream lookup) → `data`: the cached ones only, `[{name, size, hash}]` (an object keyed by hash with `format=object`; both parse) |
| Find it in the account | `GET /torrents/mylist` → `data[]` with `id`, `hash`, `files[] {id, name, short_name, size}` |
| Add it | `POST /torrents/createtorrent`, multipart `magnet=magnet:?xt=urn:btih:<hash>`, `add_only_if_cached=true` → `data.torrent_id` (`404 DOWNLOAD_NOT_CACHED` when it is no longer cached; adding only when cached never counts against the 60 uncached torrents an hour) |
| Its files after adding | `GET /torrents/mylist?id=<torrent_id>&bypass_cache=true` → `data` is the torrent |
| The link | `GET /torrents/requestdl?token=<key>&torrent_id=<id>&file_id=<file>` → `data` is the CDN URL (open for 3 hours) |

Hashes are normalised before every call: 40 hex characters lower-cased, or 32 base32 characters decoded to hex;
anything else is not asked about. The cached list is matched back case-insensitively.

## Playing a TorBox stream

1. The stream list asks the add-ons as today. When a key is set and they returned torrents, one `checkcached` call
   (8 s timeout) asks about all of them.
2. Each cached torrent becomes a TorBox stream: label `TorBox · <add-on name>`, the add-on's text, `debrid: TB`,
   `cached: true` (the "TB ⚡" chip), source `debrid`, not P2P. It replaces that torrent's P2P row, and is listed
   whether torrent streaming is on or off. Its URL is a placeholder that nothing but the player's offer path opens
   (desktop: the `Resolved` carries the torrent as `Offer::TorBox`; iOS `yorin-torbox://<hash>:<fileIdx>`; Android
   `yorin-torbox://<hash>/<fileIdx>` with a `DebridRef`).
3. When it plays (Play, the list, failover): find the torrent in `mylist` by hash; else `createtorrent` with
   `add_only_if_cached`, then `mylist?id=` for its files; pick the file; `requestdl`; play the CDN URL as a normal
   HTTPS stream. Torrent ids and files are remembered for the app session, so the next episode of a season pack
   needs only `requestdl`.
4. The file: the add-on's `filename` when a video file has that name; else the video whose TorBox `id` is the
   add-on's `fileIdx`; else the episode in a season pack (`S01E05`, `1x05`, the largest such file); else the largest
   video. Videos are the players' extensions, never samples (`expected.json › pickFile`).

This is the torrent "offer started on play" path the players already have, generalised: an offer is either a P2P
torrent (the explanation and the gate first, then the engine) or a TorBox torrent (resolved over HTTPS, no gate:
nothing is peer to peer).

Errors (`expected.json › errors`): 401/`BAD_TOKEN`/`NO_AUTH` → "TorBox didn't accept your API key";
`PLAN_RESTRICTED_FEATURE` → "Your TorBox plan doesn't include the API"; `DOWNLOAD_NOT_CACHED` → "No longer cached
on TorBox"; 429 → "TorBox is busy, try again in a minute"; no video file → "TorBox has no video file for this
stream"; other statuses → "TorBox answered HTTP <n>".

Downloads keep not using torrents, TorBox included (a later step could download TorBox links like web streams).
"Download in TorBox" (add an uncached torrent to the account) is not built: it spends the user's uncached quota and
needs a status UI.

## Tests

Every platform reads `contracts/fixtures/torbox/` against `expected.json`: hash normalisation, request URLs and
bodies (the key only in the header, and in `requestdl`'s query), the cached set from the list, object and empty
answers, the account line, finding a torrent in `mylist`, `createtorrent`'s id, the file picks, the CDN link and
the error kinds. Nothing calls the live API.

Code: desktop `crates/yorin-torbox` + `src-tauri/src/media/torbox.rs`; iOS
`Packages/MangaKit/Sources/MediaCore/TorBox/*` + `App/Media/TorBox/*`; Android `mihon/feature/media/torbox/*`.
