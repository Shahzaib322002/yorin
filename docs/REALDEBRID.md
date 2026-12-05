# Real-Debrid (debrid)

Real-Debrid (real-debrid.com) is a debrid service: given a torrent's info hash it serves the files over HTTPS from
its own servers. With a Real-Debrid API key, the torrent streams the user's Stremio add-ons already return play as
fast web streams when Real-Debrid has them cached: no peer to peer, the user's IP is not in any swarm. Users asked
for it (Sher has Real-Debrid, not TorBox). Written 2026-12-05. Fixtures: `contracts/fixtures/realdebrid/`
(synthetic data only; `expected.json` is the answer key every platform tests against). Nothing here was tried
against a real Real-Debrid account yet. Mirrors `docs/TORBOX.md`; the two services behave the same everywhere they
appear.

## Principles

- **Only the add-ons' torrents.** Real-Debrid is asked about the `infoHash` streams the add-ons returned for this
  episode (the lists torrent streaming uses), never searched. Nothing is added to the user's Real-Debrid unless they
  play a stream that Real-Debrid has cached (or, later, ask for it).
- **Real-Debrid is the only host contacted**, at `https://api.real-debrid.com/rest/1.0`. No analytics.
- **The API key is a secret.** Secure storage only (iOS Keychain), never logged, never in the database, a backup,
  sync or an error message. It travels in the `Authorization: Bearer` header on every call. Transport errors are
  reported without the URL.
- **Cached first, lazily resolved.** A cached torrent becomes a debrid stream ("RD ⚡") ranked with web and debrid
  streams, before every P2P torrent (after TorBox streams: TorBox first, then Real-Debrid). Its link is only
  fetched when it plays. Uncached torrents stay as they are (P2P when torrent streaming is on, else counted as
  hidden). A torrent both services have cached is listed once, as TorBox.
- **Failures never cost a stream list.** When Real-Debrid is slow, down or rejects the key, the list is the one
  without Real-Debrid; a Real-Debrid stream that fails to resolve fails over to the next stream like any other.
- **A restricted instant-availability endpoint is "unknown", not "not cached".** Real-Debrid restricts
  `instantAvailability` for some accounts (error 37, or HTTP 403): those torrents stay P2P instead of being
  dropped from the debrid list.

## Settings

Settings › Watching › **Real-Debrid**, next to TorBox and Torrent streaming.

- Paste the API key (real-debrid.com › API tokens). Save validates it with `GET /user`; on success the key is
  stored and the row shows the plan ("Premium", until the date `expiration` gives). The e-mail address the endpoint
  returns is not shown or kept.
- A rejected key is not stored ("Real-Debrid didn't accept this API key").
- Remove deletes the key. There is no other Real-Debrid setting: with a key, Real-Debrid is on.

Storage: iOS Keychain account `realdebrid.apiKey` (the app's `Keychain` helper, as tracker and Jellyfin tokens).
Not in backups or sync.

## API calls

Base `https://api.real-debrid.com/rest/1.0`. Exact requests are in `expected.json › requests`. Errors are HTTP
4xx/5xx with `{"error": "message", "error_code": int}`. Real-Debrid torrent ids are strings.

| Use | Call |
| --- | --- |
| Validate the key, the plan | `GET /user` → `type` ("premium" or "free"), `premium` (seconds left), `expiration` (date) |
| Which torrents are cached | `GET /torrents/instantAvailability/<hash1>/<hash2>/…` (up to 1000 hashes per call; the client asks in chunks of 100) → `{hash: {rd: [{fileID: {filename, filesize}}]}}`; cached iff `rd` is a non-empty array with at least one variant having at least one file. An empty `rd` or a missing key means not cached. |
| Add it | `POST /torrents/addMagnet`, form `magnet=magnet:?xt=urn:btih:<hash>` → `{id: "string", uri}` (the existing torrent's id when it is already in the account) |
| Its files after adding | `GET /torrents/info/<id>` → `{id, filename, hash, bytes, status, files: [{id, path, bytes, selected}], links: [host URLs]}`; `status` is `downloaded` when ready, `waiting_files_selection` before files are chosen |
| Choose the file | `POST /torrents/selectFiles/<id>`, form `files=<fileID>` — only the picked file, so `links[0]` after it downloads is that file |
| Wait for it | `GET /torrents/info/<id>` again until `status` is `downloaded` (a cached one, a few polls 1.5 s apart) |
| The link | `POST /unrestrict/link`, form `link=<host link>` → `{download}` is the direct URL |
| Clean up | `DELETE /torrents/delete/<id>` (a dead torrent, before adding it again) |

Hashes are normalised before every call: 40 hex characters lower-cased, or 32 base32 characters decoded to hex;
anything else is not asked about. The cached list is matched against the torrents' (already lower-case) info
hashes.
minute.

## Playing a Real-Debrid stream

1. The stream list asks the add-ons as today. When a key is set and they returned torrents, `instantAvailability`
   calls (8 s timeout) ask about all of them.
2. Each cached torrent becomes a Real-Debrid stream: label `Real-Debrid · <add-on name>`, the add-on's text,
   `debrid: RD`, `cached: true` (the "RD ⚡" chip), source `debrid`, not P2P. It replaces that torrent's P2P row,
   and is listed whether torrent streaming is on or off. Its URL is a placeholder that nothing but the player's
   offer path opens (`yorin-realdebrid://<hash>:<fileIdx>`).
3. When it plays (Play, the list, failover): `addMagnet`, then `info` for its files; pick the file; `selectFiles`
   with only that file; poll `info` until `downloaded`; `unrestrict` on `links[0]`; play the direct URL as a
   normal HTTPS stream. Torrents are remembered for the app session, so the next episode of a season pack needs
   only `info` and `unrestrict`. A remembered torrent that died is deleted and added once more.
4. The file: the add-on's `filename` when a video file has that name; else the video whose Real-Debrid `id` is the
   add-on's `fileIdx`; else the episode in a season pack (`S01E05`, `1x05`, the largest such file); else the largest
   video. Videos are the players' extensions, never samples (the shared `TorBoxFilePicker`;
   `expected.json › pickFile`).

This is the torrent "offer started on play" path the players already have, generalised: an offer is either a P2P
torrent (the explanation and the gate first, then the engine) or a debrid torrent (resolved over HTTPS, no gate:
nothing is peer to peer).

Errors (`expected.json › errors`): 401 → "Real-Debrid didn't accept your API key"; 403 with error 37 →
"Real-Debrid doesn't allow instant-availability checks on this account"; 429 → "Real-Debrid is busy, try again in
a minute"; error 35 → "Real-Debrid refused this file"; not cached → "No longer cached on Real-Debrid"; no video
file → "Real-Debrid has no video file for this stream"; other statuses → "Real-Debrid answered HTTP <n>".

Downloads use Real-Debrid links like web streams (a placeholder resolves when the download starts). "Download in
Real-Debrid" (add an uncached torrent to the account) is not built: it spends the user's quota and needs a status
UI.

## Tests

Every platform reads `contracts/fixtures/realdebrid/` against `expected.json`: hash normalisation, request URLs
and bodies (the key only in the header), the cached set, the account line, adding a magnet, the file picks, the
direct link and the error kinds. Nothing calls the live API.

Code: iOS `Packages/MangaKit/Sources/MediaCore/RealDebrid/*` + `App/Media/RealDebrid/*`.
