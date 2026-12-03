# Media sync (iOS)

How the iOS app syncs watching (anime, TV, movies) between devices through the folder sync it already uses for
manga. iOS-only, as `MEDIA_PLAN.md` says (Android has no folder sync). Code: `MangaData/Sync/MediaSync*.swift`,
`MangaSync/MediaSyncFile.swift`, `SyncEngine.runMedia`.

## Where

```
<picked folder>/Shiori Sync/
  devices/<installID>.json        manga, settings, covers (unchanged, see SyncFile)
  covers/<hash>.jpg
  media/<installID>.json.gz       media, one file per install (this document)
```

The folder keeps the name `Shiori Sync` after the Yorin rename so existing installs keep finding each other.
Each install writes only its own media file and reads every other one. Builds without media sync never look in
`media/`, and the manga file is byte for byte what it was before. An install that has never had any media writes
no media file. An unchanged file is not rewritten, except as a heartbeat after 6 hours (the same as the manga file).

## Rules

- **Per field, the last writer wins**, using the time each field last changed on any device (milliseconds). Equal
  times break the same way on every device, so the result doesn't depend on the order files are read in, and
  merging again changes nothing.
- **Positions** are last-writer-wins too, so watching again from the start on one device lowers the position
  everywhere. Each position travels with the device that set it, which lets the detail page say
  "Continue at 12:31 · iPad" (`WatchPositionSync.hint`, from `AppDatabase.latestWatchPosition(mediaID:)`).
- **Seen** is last-writer-wins with seen beating unseen on a tie. A device that never touched an episode publishes
  time 0, so a seen mark from any device always lands (an OR in practice), and a "mark unseen" made later still
  travels.
- **History**: the latest `last_seen` wins, the largest watch time wins (per-device totals only grow), and clearing
  history leaves a tombstone time; history older than it is not brought back.
- **Duration**: the largest any device measured.
- **Library**: membership and date added, with removal as a newer `favorite = false` (the tombstone). An entry
  missing on this device is created only when another device has it in its library (a stub, not initialized: the
  source fills in the rest when it's opened). Episodes with state are created from their synced details.
- **External ids** (`mal`, `anilist`, `imdb`, `tmdb`, ...) are a union; ids this device already has are kept.
- **Categories**: media categories by `sync_uuid`; two made separately under the same name become one.
- **Media trackers** (`media_track`): per tracker, link / status / score / progress / dates merge separately; a
  removal is a tombstone. Tokens never leave the device.
- Changes taken from other devices land with the other devices' times (the triggers are suppressed while sync
  writes), so they are never published again as new local changes.

## Change tracking

`media_sync_changes(entity, key, field, updated_at)`, filled by triggers on the `media_*` tables (migration
`v102-media-sync`), so every write path is covered. Keys use cross-device identities, never row ids:

| Entity | Key | Fields |
|---|---|---|
| `media` | `source_id \n url` | `favorite`, `episodeFlags`, `viewerFlags`, `categories` |
| `episode` | `source_id \n media url \n episode url` | `seen`, `bookmark`, `position`, `historyCleared` |
| `track` | `source_id \n media url \n tracker_id` | `link`, `status`, `score`, `progress`, `dates`, `deleted` |
| `category` | `sync_uuid` | `name`, `order`, `flags`, `deleted` |

`media_sync_position_devices(key, device_id, device_name, updated_at)` remembers the other device behind an
episode position. Stremio items share one fixed synthetic source id (`md5("stremio/all/1")`), so they match across
devices like any other entry.

## File format

Gzipped JSON, keys sorted. Short keys; a field at its default that never changed is left out. A stamped value is
`[value, timeMs]`.

```jsonc
{
  "fv": 1,            // format that wrote the file
  "mr": 1,            // oldest reader that understands it; newer → the file is skipped with a message
  "at": 1764500000000, // written at (ms)
  "d": { "id": "<installID>", "n": "iPad", "b": "Yorin", "m": "iPad", "v": "1.57" },
  "s": {
    "c": [ { "id": "<sync_uuid>", "n": ["Airing", 1764], "o": [0, 0], "f": [0, 0], "x": [false, 0] } ],
    "m": [ {
      "s": 123,                    // source id
      "u": "/watch/frieren",       // url
      "k": 1,                      // kind: 0 anime (omitted), 1 TV, 2 movie, 3 other
      "t": "Frieren", "th": "https://…", "bg": "https://…", "y": 2023,
      "ids": { "mal": "52991", "imdb": "tt22248376" },
      "l": [ { "f": true, "a": 1764400000000 }, 1764400000000 ],  // library: favorite, date added
      "ef": [0, 0], "v": [0, 0],   // episode flags, viewer flags
      "c": [ ["<sync_uuid>"], 1764 ],
      "tr": [ {
        "id": 2,                   // tracker id (BackupFieldPlan.TrackerID)
        "l": [ { "r": 52991, "l": null, "t": "Frieren", "u": "https://…", "n": 28, "p": false }, 1764 ],
        "s": [1, 1764], "sc": [9, 1764], "p": [5, 1764], "d": [[1764, 0], 1764], "x": [false, 1764]
      } ],
      "ep": [ {
        "u": "/watch/frieren/ep-5",
        "i": { "n": "Episode 5", "e": 5, "s": 1, "o": 4, "d": 0 },  // name, number, season, source order, upload
        "w": [true, 1764],          // seen
        "b": [false, 0],            // bookmark
        "p": [751000, 1764],        // position (ms)
        "pd": { "i": "<installID>", "n": "iPad" },  // device behind the position
        "du": 1440000,              // duration (ms)
        "h": 1764, "ht": 600000, "hc": 0  // last seen, watch time, history cleared
      } ]
    } ]
  }
}
```

Which entries are written: library entries, entries with watch history, and entries whose library state changed
(tombstones). Which episodes: seen, bookmarked, started, in history, or changed. Episodes nobody touched are not
synced; each device lists those from the source.

Versioning: additions older readers can ignore keep `mr`; a change they would misread raises it.
