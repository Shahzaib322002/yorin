# Real-Debrid (debrid)

Yorin can send a torrent returned by a user's add-ons to Real-Debrid and play its file over an RD HTTPS link. The
API key is stored in iOS Keychain and sent only in `Authorization: Bearer` headers. Fixtures in
`contracts/fixtures/realdebrid/` are synthetic; no live account is used in tests.

## Availability limitation

Real-Debrid disabled its global `instantAvailability` API endpoint. Yorin cannot ask RD whether an arbitrary add-on
hash is present in the shared cache before adding it. Its supported fallback is `GET /torrents`, which lists the
user's own account transfers. Yorin marks a hash `RD ⚡` only after that list reports it as `downloaded`.

When the user taps `RD +`, Yorin explicitly sends that hash to the user's account with `POST /torrents/addMagnet`,
reads the resulting torrent's files, and selects the matching video file. If RD already has the data, it may become
ready quickly; otherwise RD downloads it and account/active-download limits apply. Until RD reports `downloaded`,
reopening the picker will show it as an RD add/queue action, not a playable RD stream. There is no supported way
to list every shared-cache hit without adding each torrent to the user's account.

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
| Find downloaded account hashes | `GET /torrents?limit=5000&offset=<n>`; continue while a page has 5000 entries; only `status: downloaded` is ready |
| Add selected hash | `POST /torrents/addMagnet` with form `magnet=magnet:?xt=urn:btih:<hash>` |
| Inspect torrent/files | `GET /torrents/info/<id>` |
| Select the video | `POST /torrents/selectFiles/<id>` with `files=<fileID>` |
| Resolve a ready file | `GET /torrents/info/<id>`, then `POST /unrestrict/link` with `link=<host link>` |
| Remove a failed/dead entry | `DELETE /torrents/delete/<id>` |

Torrent IDs are strings. Hashes are normalized to lower-case hex before matching. For season packs, the shared file
picker selects the add-on's file index or filename, then the requested episode, then the largest video as fallback.

## Tests

The iOS MediaCore tests use only synthetic fixtures and verify account-list matching, pagination URL shape, explicit
add and file selection, auth headers, playback resolution, and error handling. No live API calls are made.
