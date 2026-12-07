# Real-Debrid (debrid)

Yorin can play torrent streams over Real-Debrid HTTPS links. The API key is stored in iOS Keychain and sent only in
`Authorization: Bearer` headers. Fixtures in `contracts/fixtures/realdebrid/` are synthetic; no live account is
used in tests.

## Availability limitation

Real-Debrid disabled its global `instantAvailability` API endpoint. Yorin therefore cannot ask RD whether an
arbitrary add-on hash is cached in the shared RD cache. The supported fallback is `GET /torrents`, which lists the
user's own transfers. Yorin marks an add-on torrent as an RD stream only when the same hash is already in that
account with status `downloaded`. A torrent cached globally but not present in the user's account will not show as
`RD ⚡`; it remains a P2P row (or hidden if torrent streaming is off). This is an RD API limitation, not an add-on
metadata issue.

The account list is requested in pages of up to 5000 entries and cached in-memory for 90 seconds. Only hashes with
`status: downloaded` are treated as ready. The app does not add torrents during availability checks. On playback,
it adds/resolves the known hash, chooses the video file, waits for the selected file to be ready, unrestricts its
link, then plays the resulting HTTPS URL.

## Settings and privacy

Settings › Watching › **Real-Debrid** accepts the API token from real-debrid.com › API tokens and validates it with
`GET /user`. The plan/expiration may be shown; account e-mail is not kept or displayed. Removing the key deletes it
from Keychain. API keys are never logged, synced, backed up, or included in error messages. Network failures do not
block the stream list.

## API calls

Base URL: `https://api.real-debrid.com/rest/1.0`.

| Use | Call |
| --- | --- |
| Validate key | `GET /user` |
| Find account-owned completed torrents | `GET /torrents?limit=5000&offset=<n>`; continue while a page has 5000 entries |
| Add/resolve a selected hash | `POST /torrents/addMagnet` with form `magnet=magnet:?xt=urn:btih:<hash>` |
| Inspect files/status | `GET /torrents/info/<id>` |
| Select one file | `POST /torrents/selectFiles/<id>` with `files=<fileID>` |
| Get direct link | `POST /unrestrict/link` with `link=<host link>` |
| Remove a failed/dead entry | `DELETE /torrents/delete/<id>` |

Torrent IDs are strings. Hashes are normalized to lower-case hex before matching. Direct links are resolved lazily when
playback starts and are not persisted.

## Tests

The iOS MediaCore tests use only synthetic fixtures and verify account-list matching, pagination URL shape, auth
headers, file selection, link resolution, and error handling. No live API calls are made.
