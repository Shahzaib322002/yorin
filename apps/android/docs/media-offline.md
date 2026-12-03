# Media offline: downloads, caches, failover (batch 5)

How the Android app handles episode downloads, offline playback, storage, caches and stream failover, written so
the iOS app can match the behaviour and the wording. Media sync is iOS-only in `MEDIA_PLAN.md` (its own
`media_sync_changes` table and sync file), and so is the loopback proxy (an AVPlayer workaround); neither is part of
the Android batch.

## Downloads

**What can be downloaded:** any stored episode or movie whose stream the player can already play. That means HLS
and single files (MP4, MKV, unknown containers ExoPlayer opens) over `http(s)`. Torrents, YouTube trailers and
external links are never offered. Nothing that needs DRM is downloaded, and no download takes a stream the player
couldn't open.

**Which stream:** the same order Play uses for the title (the remembered stream label, the sub/dub preference, then
the **Download quality** setting instead of the playback quality), with dead mirrors last. Before an item is queued
the app checks the candidate: an HLS stream must return its playlist, and a single file must answer a one-byte
range request. A candidate that fails is marked in mirror health and the next one is tried. "No stream that can be
downloaded" only shows when every candidate failed.

**HLS:** for a master playlist one video variant is saved, the one closest to the Download quality (the taller one
on a tie; the tallest for "Best available"). Every audio and subtitle rendition of the master is saved with it, so
sub/dub tracks inside the stream keep working offline. Playlist, segment and AES key requests all carry the
stream's own headers (Referer, Origin, User-Agent, cookies), the same as playback.

**Subtitles:** with **Save subtitles with downloads** on (default), the stream's external subtitle files (up to 12)
are saved next to the video and offered offline as the stream's subtitles. One missing subtitle file never fails
the episode.

**Storage:** Media3's download manager and cache in the app's external files folder (`media-downloads/`); the
download index is Media3's own database, with our metadata (title, episode, kind, stream label, quality, headers,
saved subtitles) in each request's data. Downloads are never evicted by any cache limit. Each attempt gets a new
download id (`media-episode-<episodeId>-<queuedAt>`): a retry never inherits the failed attempt's URL or variants.

### Queue

| Phase | Shown as | Actions |
|---|---|---|
| Preparing | spinner, "Preparing" | Cancel |
| Queued | spinner, "Queued" | Pause, Cancel |
| Downloading | progress ring with a stop square, "42%" | Pause, Cancel |
| Waiting for Wi-Fi / a connection | clock, "Waiting for Wi-Fi" | Pause, Cancel |
| Paused | dim ring with a pause glyph | Resume, Cancel |
| Failed | red error mark, the error | Retry, Cancel |
| Downloaded | filled check in the page's accent | Delete download |

- **Retry** starts over with fresh stream URLs (they expire), not the old request. Media3 itself retries a
  transient failure 3 times before an item fails.
- **Pause all / Resume all** pauses the whole queue (the Downloads screen's button); per-item pause keeps the rest
  going. Resuming one item while the queue is paused resumes the queue.
- **Downloads at once:** 1, 2 (default) or 3.
- **Download only on Wi-Fi** (default on): on mobile data items wait as "Waiting for Wi-Fi" and continue on their
  own; a system job restarts the queue when Wi-Fi comes back while the app isn't running.
- Downloads run in a foreground service with Media3's progress notification.

### Where downloads appear

- **Episode rows:** the button on the right of each row (the arrow is dim until something happens). Tapping a
  started download opens a small menu with the phase's actions.
- **Movie page:** an outlined button under Play: "Download", "Preparing", "Downloading · 42%", "Paused", "Waiting
  for Wi-Fi", "Download failed", "Downloaded · 1.4 GB". Tapping a started one opens the same menu.
- **Downloads screen** (Settings tab › Video downloads, and Settings › Anime, Movies & TV › Downloads and storage):
  laid out like the manga download queue. A count pill in the title, "Downloading" first (title, episode, status
  line, progress bar, menu), then "On this device" grouped by title, each with a dot in the kind's accent (anime
  pink, TV purple, movie gold), the space it takes and a delete-all-for-this-title button. Tapping a downloaded
  episode plays it. The overflow has **Remove all downloads** (with a confirmation).

## Offline playback

- **The downloaded copy plays first,** without asking the source for streams, so Play works in airplane mode and
  starts immediately. The player opens it from the download cache (HLS with the saved variant and renditions only).
- **The source's streams are the downloaded copy's fallback:** if the copy fails, the player asks the source (and,
  for anime, the Stremio add-ons that have the episode) and carries on online.
- **Progress, watched and history** are written to the local database as always, so nothing waits for the network.
- **Tracking** (AniList, MAL, Kitsu, Trakt, Simkl) goes through the existing retry queue: an update that fails
  offline is queued (chip state "queued") and sent by a network-constrained job once the device is online again.
- The remembered stream label is not overwritten by playing a downloaded copy.

### Delete after watching

Off by default. When on, an episode's download is removed once it reaches the watched threshold **and** the player
moves on to another episode or closes, never while the episode is still playing.

## Storage and caches

Settings › Anime, Movies & TV › **Downloads and storage**:

- **Downloads:** Downloads (opens the screen, shows "1.2 GB in use"), Download only on Wi-Fi, Downloads at once,
  Download quality (Best available, 1080p, 720p default, 480p, 360p), Save subtitles with downloads, Delete after
  watching.
- **Storage:** "Downloads use 1.2 GB", with the three biggest titles under it; Remove all downloads.
- **Caches:** limits for the image cache (100 / 250 default / 500 / 1000 MB; covers, banners and stills; applies
  after a restart), the show info cache (AniList and ani.zip answers; 25 / 50 default / 100 / 200 MB) and the
  Stremio cache (catalogs, meta, streams; 10 / 25 default / 50 / 100 MB). The answer caches are trimmed to their
  limits at every start, oldest files first. **Clear media cache** shows the current total and empties all three;
  downloads are kept.

## Failover

What the player does when a stream fails to start, errors mid-play or stalls:

1. **Order:** a downloaded copy first, then the stream the user last ended up on for the title (unless its mirror is
   dead), then the ranked order (binge group, sub/dub, audio language, quality, container), with streams on **dead
   mirrors** moved to the end (still tried, just last).
2. **Triggers:** an engine error (start or mid-play), no first frame within 20 s, or buffering for 20 s after
   playback started (a stall). Mid-play failover resumes at the position where the stream stopped.
3. **Next:** the next untried stream, with the quiet "Trying <label>" toast.
4. **Fallback, once per load:** when every stream failed (or the source's lookup failed or timed out after 45 s),
   the player asks once for more: other add-ons that have the episode (anime: Stremio add-ons by Kitsu, MAL or IMDb
   id) and, for a downloaded episode, the source's online streams. New streams join the end of the list.
5. **Dead end:** only when all of that failed; the existing card with "Try again".

**Mirror health:** a host with 2 failures within 10 minutes is a dead mirror until one of its streams plays or the
failures age out. It is kept in memory for the app's lifetime and shared by playback and downloads.

**Source health:** each stream lookup of a JS media source is recorded in source health (success, error, or "No
streams"), next to what Stremio add-ons already record.

The debug fixture add-on (`https://fixture.yorin.invalid/manifest.json`) lists a dead mirror first, so both
playback and downloads show the failover in debug builds.

## Backups

Unchanged format (golden tests pass). Android already wrote entries one at a time; now the library itself is read
a page of 100 titles at a time (library titles by title then id, then watched titles outside the library by id), so
only one page and the set of ids are held, whatever the library's size. The output is byte for byte what reading
the whole library at once produced (covered by a 1,280-title test).
