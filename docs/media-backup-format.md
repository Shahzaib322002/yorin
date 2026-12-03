# Media backup format

How Shiori writes anime, TV and movies into a `.tachibk`, shared by the iOS app and the Android app
(the `mihon` fork). The numbers are pinned in code in
`Packages/MangaKit/Sources/MangaData/Backup/BackupFieldPlan.swift`; Android keeps the same table.
The plan behind it is `docs/MEDIA_PLAN.md` (Data, Backups).

A `.tachibk` is gzipped protobuf, written the way kotlinx.serialization's `ProtoBuf` writes it:
varints for integers and booleans, fixed32 for `Float`, fixed64 for `Double`, length-delimited
strings and messages, repeated fields one entry per tag.

## Goals

- **Manga bytes don't change.** Fields 1, 2 and 101 are written exactly as before media existed.
  A backup with no media is byte-identical to the old encoder's output. Stock Tachiyomi, J2K and
  Mihon restore the manga and skip everything else (kotlinx ignores unknown fields).
- **Aniyomi reads the media.** Anime go in Aniyomi's own fields, so Aniyomi restores them.
- **Our extras stay out of the way.** Everything Aniyomi has no field for sits at 7700 and up.
- **Both apps import** stock Mihon backups and Aniyomi backups (current and old layout).

## Top level (`Backup`)

| Field | Content | Written | Notes |
|---|---|---|---|
| 1 | `BackupManga` (repeated) | yes | Unchanged. |
| 2 | `BackupCategory` (repeated) | yes | Manga categories. Unchanged; field 3 (id) is never written for them. |
| 100 | old source list | read only | Name in field 0, id in field 1. |
| 101 | `BackupSource` (repeated) | yes | Unchanged. |
| 500 | `isLegacy` (bool) | `false`, only when 501–503 are written | Aniyomi defaults it to true. |
| 501 | `BackupAnime` (repeated) | yes | |
| 502 | `BackupCategory` (repeated) | yes | Anime categories; written with field 3 = local id. |
| 503 | `BackupAnimeSource` (repeated) | yes | 1 name, 2 source id (always written). |
| 3 / 4 / 103 | Aniyomi's old layout: anime, anime categories, anime sources | **never** | Read on import. |
| 504 / 506 | Aniyomi's extensions / custom buttons | **never** | We don't produce these types. |
| 7700 | `ShioriExtras` | when it has content | Ours. |

**Why 3/4/103 are never written.** Aniyomi's `BackupDetector.isLegacyBackup` treats a backup as its
old layout when `isLegacy` (500, default true) is true *and* field 103 has entries; it then decodes
fields 3/4/103/104–109 with the old meanings. Writing `500 = false` and never 3/4/103 keeps Aniyomi
on the current model.

**Reading.** If 500 is `false`, only 501–503 count. Otherwise (absent or true) 3/4/103 are read as
the old layout and added in front of anything at 501–503.

## `BackupAnime` (Aniyomi)

| Field | Name | Type | We write |
|---|---|---|---|
| 1 | source | int64 | always |
| 2 | url | string | always |
| 3 | title | string | when not empty |
| 4 | artist | string | only if a decoded backup carried it (we keep no artist) |
| 5 | author | string | same as 4 |
| 6 | description | string | |
| 7 | genre | repeated string | |
| 8 | status | int | |
| 9 | thumbnailUrl | string | |
| 13 | dateAdded | int64 ms | |
| 16 | episodes | repeated `BackupEpisode` | see "Which episodes" |
| 17 | categories | repeated int64 | category **order** values (like manga) |
| 18 | tracking | repeated `BackupAnimeTracking` | |
| 100 | favorite | bool | always (Aniyomi's default is true) |
| 101 | episodeFlags | int | |
| 103 | viewer_flags | int | when not 0 |
| 104 | history | repeated `BackupAnimeHistory` | |
| 105 | updateStrategy | int (enum ordinal) | |
| 106 | lastModifiedAt | int64 | pass-through only |
| 107 | favoriteModifiedAt | int64 | pass-through only |
| 109 | version | int64 | pass-through only |
| 112 | memo | bytes | not written, not read |
| 500 | backgroundUrl | string | |
| 501 | — | — | **never** ("broken, do not use" in Aniyomi) |
| 502 | parentId | int64 | the parent season's 503 id, only if the parent is in the backup |
| 503 | id | int64 | the local row id, so 502 can point at it |
| 504 | seasonFlags | int64 | never (we hold none) |
| 505 | seasonNumber | double | when not -1 (Aniyomi's default) |
| 506 | seasonSourceOrder | int64 | never (we hold none) |
| 507 | fetchType | int (enum ordinal) | |
| **7700** | kind | int | 0 anime, 1 TV, 2 movie, 3 other; absent = anime |
| **7701** | externalIds | repeated `ExternalId { 1 provider, 2 value }` | sorted by provider |
| **7702** | year | int | when known |
| **7703** | stremioRef | `StremioRef { 1 type, 2 id }` | for Stremio items |

The "never" rule for 3/4/103/504/506 is about the **top level**. Inside `BackupAnime`, field 3 is
the title and must be written; 4, 504 and 506 are left out because we have no data for them.

`ExternalId.provider` values: `mal`, `anilist`, `kitsu`, `simkl`, `trakt`, `tmdb`, `imdb`, `tvdb`,
`anidb`. Values are strings (`"tt0944947"`, `"21"`).

Stremio items use the fixed source id `md5("stremio/all/1")` (computed like any Tachiyomi source id)
and keep `type/id` as their url (`series/tt0944947`); 7703 repeats that pair.

## `BackupEpisode` (Aniyomi)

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
| 9 | episodeNumber | float (fixed32) | |
| 10 | sourceOrder | int64 | |
| 11 | lastModifiedAt | int64 | pass-through only |
| 12 | version | int64 | pass-through only |
| 13 | memo | bytes | not written |
| 16 | totalSeconds | int64 | **milliseconds** |
| 501 | fillermark | bool | |
| 502 | summary | string | |
| 503 | previewUrl | string | |
| **7700** | season_number | double | when not -1 (unknown) |

### Position units

Despite the names, Aniyomi stores milliseconds in `lastSecondSeen` and `totalSeconds`. In
`ui/player/PlayerViewModel.kt` (aniyomiorg/aniyomi `main`, read 2026-11-29) the player computes
`val seconds = position * 1000L` and `val totalSeconds = duration * 1000L` from mpv's position
and duration in seconds, and assigns them to `last_second_seen` / `total_seconds`; the backup
mapper copies those columns unchanged. Our `position_ms` / `duration_ms` therefore map 1:1.

## `BackupAnimeHistory`, `BackupAnimeTracking`, `BackupCategory`, `BackupAnimeSource`

- **History:** 1 url, 2 lastRead (ms; last watched), 3 readDuration (ms watched in total).
- **Tracking:** 1 syncId (always), 2 libraryId (always, even 0: kotlinx declares it without a
  default), 3 mediaIdInt (read only, never written), 4 trackingUrl, 5 title, 6 lastEpisodeSeen
  (float), 7 totalEpisodes, 8 score (float), 9 status, 10 startedWatchingDate, 11
  finishedWatchingDate, 12 private, 100 mediaId (int64).
- **Category:** 1 name, 2 order, 3 id, 100 flags.
- **Source:** 1 name, 2 sourceId.

### Tracker ids (`syncId`, `media_track.tracker_id`)

| Tracker | id | Origin |
|---|---|---|
| MyAnimeList | 1 | Aniyomi |
| AniList | 2 | Aniyomi |
| Kitsu | 3 | Aniyomi |
| Simkl | 101 | Aniyomi |
| Trakt | **7701** | ours (Aniyomi has no Trakt; taken from our 77xx range) |

## `ShioriExtras` (top-level 7700)

| Field | Name | Type |
|---|---|---|
| 1 | formatVersion | int, always written; currently 1 |
| 2 | appId | string: `shiori-ios` or `shiori-android` |
| 3 | stremioAddons | repeated `StremioAddon { 1 transportUrl, 2 manifestJson, 3 position, 4 enabled, 5 addedAt }` |
| 4 | mediaSourceRepos | repeated `MediaSourceRepo { 1 url, 2 name, 3 kind, 4 signingKey }` |
| 5 | settings | repeated `Setting { 1 key, then exactly one of: 2 bool, 3 sint64 (zigzag), 4 double, 5 string, 6 repeated string }` |

- `StremioAddon.enabled` is always written, so a reader that defaults it to true or to false gets
  the same answer.
- `MediaSourceRepo.kind` is the string `shiori` (our signed `kind:"media"` index) or `zangetsu`.
- A `Setting` value field is always written, even when false, 0 or empty: its field number is the
  type. An empty string list can't be told apart from no value and reads as an empty list.
- Settings are media (watching) preferences only. The app passes them in when it makes a backup and
  applies them after a restore (`RestoreResult.settings`); they aren't stored in the database.

## Which episodes

By default only episodes with state are written: seen, bookmarked, filler, a position above 0, or a
history row. The `fullEpisodeLists` option writes every episode. Restoring a lean backup is fine: the
next refresh from the source fills the list in.

## Writing large backups

The format has no top-level length, so a backup can be written one top-level field at a time. iOS
(`AppDatabase.writeBackup(to:)`, batch 5) reads the library 100 titles a page (manga by id, then
media by id), encodes each entry as soon as it is read and feeds it to a streaming gzip that writes
to the file; only one page, the set of media ids (for the season-parent check) and a 64 KB
compression buffer are held. The bytes are exactly those of building the whole backup first
(`createBackup().encoded()`, kept as the reference): same field order, and zlib's output does not
depend on how its input is split. `BackupStreamWriterTests` checks this on a 1,280-title library at
several page sizes. Android reads the library in pages of 100 the same way (`docs/media-offline.md`
in the Android tree). Reading is unchanged: restore still decodes the whole file.

## Restore rules (both apps)

- Entries match on (source, url). A new or never-refreshed entry takes the backup's details;
  favorite is OR-ed; date added, flags, update strategy, fetch type and season number come from the
  backup.
- Categories match by name, case-insensitively; missing ones are created at the end.
- Episodes match on url. `seen`, `bookmark` and `filler` are OR-ed. The higher position wins unless
  the episode is (now) seen; the longer duration wins. New episodes are inserted with the backup's
  fetch time (or now).
- History: the latest `last_seen` and the longest watch time win.
- Tracks upsert per (entry, tracker).
- Seasons: 502/503 ids from the writing app are mapped to local ids after all entries are in.
- Stremio add-ons and media repos are a union: an add-on or repo already installed stays as it is.
- Aniyomi backups (current or old layout) restore into the same tables; with no 7700 their entries
  are anime.

## Golden fixtures

`contracts/fixtures/backup/` holds synthetic backups made by iOS (`MediaFixtureExportTests`, rerun
with `WRITE_MEDIA_FIXTURES=1 swift test --package-path Packages/MangaKit --filter MediaFixtureExport`):

- `media_compat_small.tachibk`: one manga plus two anime (one a season of the other), a TV show and
  a Stremio movie, two anime categories, three sources and every kind of extra and setting.
- `media_compat_large.tachibk`: 40 manga and 400 media entries with 24 episodes each.
- `media_compat_expected.json`: per fixture, the sha256 of the **uncompressed** protobuf (gzip
  bytes vary between zlib builds), the sha256 of fields 1/2/101 re-encoded on their own
  (`mangaOnlySha256`, what stock Mihon sees), counts and totals, the top-level field numbers, and for
  the small fixture every entry in full. Int64 ids are strings, since source ids exceed 2^53.

Android should decode both with stock Mihon's `Backup.serializer()` (manga equal to the iOS
summary) and with Aniyomi's models (anime, episodes, positions, categories and tracks equal), and
the reverse with fixtures it makes.
