# Media backup format

How Shiori writes anime, TV and movies into a `.tachibk`. The iOS app writes the same format; its copy of this
document is `docs/media-backup-format.md` in `tachiyomi-ios`, and the two must agree. On Android the numbers are
pinned in `app/src/main/java/eu/kanade/tachiyomi/data/backup/models/MediaBackupFields.kt` and checked by
`MediaBackupFormatTest`. The plan behind it is `docs/MEDIA_PLAN.md` in `tachiyomi-ios` (Data, Backups).

## Goals

- **Manga bytes don't change.** With no media the backup is byte for byte what upstream Mihon writes. Stock
  Tachiyomi, J2K and Mihon restore the manga of a backup with media and skip the rest.
- **Aniyomi reads the media.** Anime go in Aniyomi's own fields, so Aniyomi restores them.
- **Our extras stay out of the way.** Everything Aniyomi has no field for sits at 7700 and up.

## Top level (`Backup`)

| Field | Content | Written |
|---|---|---|
| 1, 2, 101, 104, 105, 106 | Mihon's fields | unchanged |
| 500 | `isLegacy` (bool) | `false`, only when 501–503 are written |
| 501 | `BackupAnime` (repeated) | one per entry, streamed after the manga entries |
| 502 | `BackupCategory` (repeated) | anime categories, with field 3 = local id |
| 503 | `BackupAnimeSource` (repeated) | 1 name, 2 source id |
| 3 / 4 / 103 | Aniyomi's old layout | **never**; read on import |
| 504 / 506 | Aniyomi's extensions / custom buttons | **never** |
| 7700 | `ShioriExtras` | when there are add-ons or media repos |

Aniyomi's `BackupDetector` treats a backup as its old layout when 500 is absent or true *and* 103 has entries.
Writing `500 = false` and never 3/4/103 keeps Aniyomi on the current model. The "never" rule is about the top
level only: inside `BackupAnime`, 3 is the title and 103 the viewer flags.

**Reading Aniyomi's old layout.** Anime at field 3 stream as anime entries like those at 501 (nothing else writes
field 3). When 500 is not `false` and 103 has entries, as Aniyomi's own detector requires, the categories at 4 and
sources at 103 go in front of those at 502/503. iOS ignores field 3 when 500 is `false`; Android can't know 500 while
streaming, but no writer puts anime at 3 alongside `500 = false`.

## `BackupAnime` (Aniyomi's fields, then ours)

| Field | Name | Type | Notes |
|---|---|---|---|
| 1 | source | int64 | always |
| 2 | url | string | always |
| 3 | title | string | |
| 4, 5 | artist, author | string | not written (no data) |
| 6 | description | string | |
| 7 | genre | repeated string | |
| 8 | status | int | |
| 9 | thumbnailUrl | string | |
| 13 | dateAdded | int64 ms | |
| 16 | episodes | repeated `BackupEpisode` | see "Which episodes" |
| 17 | categories | repeated int64 | category **order** values, as for manga |
| 18 | tracking | repeated `BackupAnimeTracking` | |
| 100 | favorite | bool | always (Aniyomi reads absent as true) |
| 101 | episodeFlags | int | |
| 103 | viewer_flags | int | when not 0 |
| 104 | history | repeated `BackupAnimeHistory` | |
| 105 | updateStrategy | int | Aniyomi's enum ordinal: 0 always, 1 only fetch once |
| 106, 107, 109 | lastModifiedAt, favoriteModifiedAt, version | int64 | not written |
| 112 | memo | bytes | not written |
| 500 | backgroundUrl | string | |
| 501 | — | — | **never** (broken in Aniyomi) |
| 502 | parentId | int64 | the parent's 503, only when the parent is in the backup |
| 503 | id | int64 | the local row id, so 502 can point at it |
| 504, 506 | seasonFlags, seasonSourceOrder | int64 | not written (no data) |
| 505 | seasonNumber | double | when not -1 |
| 507 | fetchType | int | Aniyomi's enum ordinal: 0 seasons, 1 episodes (default) |
| **7700** | kind | int | 0 anime, 1 TV, 2 movie, 3 other; absent = anime |
| **7701** | externalIds | repeated `ExternalId { 1 provider, 2 value }` | sorted by provider |
| **7702** | year | int | when known |
| **7703** | stremioRef | `StremioRef { 1 type, 2 id }` | Stremio items |

`ExternalId.provider`: `mal`, `anilist`, `kitsu`, `simkl`, `trakt`, `tmdb`, `imdb`, `tvdb`, `anidb`; values are
strings. Android keeps the Stremio ref as a `media_external_id` row with provider `stremio:<type>` and writes it
as 7703, not 7701.

Stremio items use the source id of `stremio/all/1`, made like any extension's (first 8 bytes of the MD5,
big-endian, sign bit cleared; `MediaSources.STREMIO_ID`), and `type/id` as their url (`series/tt0903747`).

## `BackupEpisode`

| Field | Name | Type | Notes |
|---|---|---|---|
| 1 | url | string | always |
| 2 | name | string | always |
| 3 | scanlator | string | |
| 4 | seen | bool | |
| 5 | bookmark | bool | |
| 6 | lastSecondSeen | int64 | **milliseconds** |
| 7 | dateFetch | int64 ms | |
| 8 | dateUpload | int64 ms | |
| 9 | episodeNumber | float | |
| 10 | sourceOrder | int64 | |
| 11, 12, 13 | lastModifiedAt, version, memo | | not written |
| 16 | totalSeconds | int64 | **milliseconds** |
| 501 | fillermark | bool | |
| 502 | summary | string | |
| 503 | previewUrl | string | |
| **7700** | seasonNumber | double | when not -1 |

### Position units

Despite the names, Aniyomi stores milliseconds in `lastSecondSeen` and `totalSeconds`. In
`app/src/main/java/eu/kanade/tachiyomi/ui/player/PlayerViewModel.kt` (aniyomiorg/aniyomi `main`, read
2026-11-29) `onSecondReached` computes `val seconds = position * 1000L` and `val totalSeconds = duration * 1000L`
from mpv's whole seconds and stores them as `last_second_seen` / `total_seconds`; `PlayerActivity` resumes with
`resumePosition / 1000F`. Our `position_ms` / `duration_ms` map 1:1.

## History, tracking, category, source

- **History:** 1 url, 2 lastRead (epoch ms), 3 readDuration (ms watched).
- **Tracking:** 1 syncId and 2 libraryId always (Aniyomi declares both without a default, so it rejects a backup
  without them, even when 0), 3 mediaIdInt read only, 4 trackingUrl, 5 title, 6 lastEpisodeSeen (float),
  7 totalEpisodes, 8 score (float), 9 status, 10 started, 11 finished, 12 private, 100 mediaId (remote id).
- **Category:** 1 name, 2 order, 3 id, 100 flags.
- **Source:** 1 name (`Stremio` for the Stremio id, empty otherwise for now), 2 sourceId.

Tracker ids: MAL 1, AniList 2, Kitsu 3, Simkl 101 (Aniyomi's), Trakt 7701 (ours).

## `ShioriExtras` (top-level 7700)

| Field | Content |
|---|---|
| 1 | formatVersion, currently 1 |
| 2 | appId: `shiori-android` or `shiori-ios` |
| 3 | repeated `StremioAddon { 1 transportUrl, 2 manifestJson, 3 position, 4 enabled (always written), 5 addedAt }` |
| 4 | repeated `MediaSourceRepo { 1 url, 2 name, 3 kind (`shiori` or `zangetsu`), 4 signingKey }` |
| 5 | repeated `Setting { 1 key, then one of 2 bool, 3 sint64 (zigzag), 4 double, 5 string, 6 repeated string }` |

An absent field is its zero value, as in proto3. A setting's value field is always written, even when false or 0,
because its number is the type. Android has no media settings yet, so it writes none and ignores them on restore.

## Which episodes

By default only episodes with state: seen, bookmarked, filler, a position above 0, or a history row.
`BackupOptions.fullEpisodeLists` writes every episode. Nothing restores the list itself; the next refresh from the
source does.

## Not backed up

`media.notes`, `initialized`, `last_update` and `media_mapping` have no field. A restored entry is refreshed from
its source as if new.

## Restore rules (both apps)

- Entries match on (source, url). A new or never-refreshed entry takes the backup's details; favorite is ORed;
  date added, flags, update strategy, fetch type and season number come from the backup.
- Categories match by name, ignoring case; missing ones are created.
- Episodes match on url. `seen`, `bookmark` and `filler` are ORed. The higher position wins unless the episode is
  seen, which keeps the local one; the longer duration wins. New episodes get the backup's fetch time, or now.
- History: the latest time and the longest watch time win.
- Tracks are upserted per (entry, tracker), keeping the higher episode seen and a known library id.
- Seasons: 502 → 503 ids are mapped to local ids once every entry is in.
- Stremio add-ons and media repos are a union: one already installed stays as it is.
- An Aniyomi backup without 7700 restores its entries as anime.

## Streaming

`BackupWriter.writeAnimeEntry` writes each anime as field 501 after the manga entries, so neither app holds all
entries at once. `BackupReader.nextEntryKind()` returns `MANGA` (field 1) or `ANIME` (field 501); `nextEntry()`
still means manga and skips anime. Anime entries never land in `readMetadata()`.

## Stock schema behaviour

kotlinx-serialization's protobuf decoder reads an absent repeated field as empty, even when it has no default. So
stock Mihon decodes a media-only backup (no field 1) as an empty library instead of throwing; the backup restore
screen then has nothing to restore.

## Golden fixtures

`docs/media-fixtures/backup/`:

- `android_media_compat_manga_and_media.tachibk`, `android_media_compat_media_only.tachibk`,
  `android_media_compat_manga_only.tachibk`: synthetic backups made by `MediaBackupFormatTest`.
- `android_media_compat_expected.json`: their summary in the iOS format (sha256 of the uncompressed protobuf and of
  the bytes of fields 1/2/101 as written, counts, totals, top-level fields, every entry; int64 ids as strings).
- `media_compat_small.tachibk`, `media_compat_large.tachibk`, `media_compat_expected.json`: made by iOS and checked
  by `IosFixtureTest`.

A missing Android fixture is written by the test; delete them to regenerate after an intended change.

`mangaOnlySha256` hashes fields 1/2/101 exactly as written, not re-encoded: iOS writes some manga defaults that
kotlinx leaves out (`favorite = true` at 100, viewer flags at 103), so a kotlinx re-encode differs while decoding
the same values.
