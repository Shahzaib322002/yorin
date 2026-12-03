# Media offline on iOS: downloads, caches, failover (batch 5)

The iOS side of batch 5. Behaviour, settings names and wording match the Android spec (`docs/media-offline.md` in
the Android tree); this file records what iOS does and where it differs. Media sync is in `docs/media-sync.md`, the
streaming backup writer in `docs/media-backup-format.md`.

## Downloads

**What can be downloaded:** a stored episode or movie whose stream AVPlayer can open: HLS and single files (MP4 and
unknown containers that turn out to be MP4 or HLS) over `http(s)`, plus `file:` for the debug fixtures. MKV is not
offered (no engine for it yet), nor torrents, YouTube trailers or external links. A playlist with SAMPLE-AES, a
non-identity `KEYFORMAT` or an `skd://` key is refused ("This stream is protected and can't be downloaded"); clear
`AES-128` keys, which the player fetches anyway, are saved with the segments. Live playlists (no `#EXT-X-ENDLIST`)
are refused.

**Which stream:** the order Play uses (`DownloadStreamChoice` in MediaCore): the title's remembered stream label,
the sub/dub of the page, the **Download quality** setting, container, with dead mirrors last. Each candidate is
checked before it is queued (an HLS stream must return its playlist, a single file must answer `Range: bytes=0-0`;
unknown containers get `bytes=0-1023` and are sniffed for `#EXTM3U`). A failing candidate is marked in mirror health
and the next one is tried; "No stream that can be downloaded" only when all failed.

**HLS:** one video variant, the closest to the Download quality (the taller on a tie, the tallest for Best
available), plus every audio and subtitle rendition that variant refers to. Playlists are rewritten to relative
file names (`index.m3u8`, `v/index.m3u8`, `a0/…`, `s0/…`, segments `<n>.<ext>`); byte-range segments of one file
are saved once. A rendition that won't load is left out of the local master instead of failing the episode.

**How (iOS-specific):** the plan names `AVAssetDownloadURLSession`; iOS uses its own segment downloader instead:
- AVFoundation has no public way to put headers on segment requests (the reason the loopback proxy exists), and a
  background download can't go through the proxy while the app is suspended.
- `AVAssetDownloadTask` does not run in the Simulator, so it couldn't be tested there.
- Every playlist, key and segment is a task in a **background `URLSession`** (`<bundle id>.media-downloads.wifi` /
  `.any`), each request carrying the stream's headers. Downloads keep going while the app is suspended and the
  system relaunches the app when they finish (`handleEventsForBackgroundURLSession`). Each task is described as
  `<item id>\n<path>`, so nothing else has to survive a relaunch. A transient failure (network, 5xx, 429) is retried
  three times before the item fails.
- Offline HLS plays through the loopback proxy, which serves `file:` URLs from disk itself (with `Range`), so
  AVPlayer sees an ordinary HTTP stream. Single files play straight from disk.

**Subtitles:** with **Save subtitles with downloads** on (default) the stream's external subtitles (up to 12) go in
`subs/<n>.<ext>` and are offered offline as the stream's subtitles. A missing subtitle never fails the episode.

**Storage:** `Application Support/MediaDownloads/<item id>/` (excluded from iCloud backup), with the queue in
`index.json` there. Never evicted by any cache limit. Each attempt gets a new id
(`media-episode-<episodeId>-<queuedAt>`): Retry starts over with fresh stream URLs.

### Queue

Same phases, glyphs and actions as Android: Preparing (spinner, Cancel), Queued (spinner, Pause/Cancel),
Downloading (progress ring with a stop square, "42%", Pause/Cancel), Waiting for Wi-Fi / a connection (clock),
Paused (dim ring, Resume/Cancel), Failed (red mark and the error, Retry/Cancel), Downloaded (filled check in the
page's accent, Delete download). The rules live in `MediaDownloadQueue` (MediaCore, unit tested): Pause all / Resume
all, resuming one item while all are paused resumes the queue, **Downloads at once** 1 / 2 (default) / 3, **Download
only on Wi-Fi** (default on: on cellular, a hotspot or Low Data Mode items wait and continue on their own; the
Wi-Fi-only session also waits by itself while the app is suspended).

### Where downloads appear

- **Episode rows:** the button on the right (dim arrow until something happens); a started download opens a menu
  with the phase's actions. The row's swipe action downloads, or deletes a finished download.
- **Movie page:** an outlined button under Play: "Download", "Preparing", "Downloading · 42%", "Paused",
  "Waiting for Wi-Fi", "Download failed", "Downloaded · 1.4 GB".
- **Video downloads** (Settings tab, and Settings › Watching › Downloads and storage): a count pill in the title,
  "Downloading" first with Pause all / Resume all, then one section per title with a dot in the kind's accent
  (anime pink, TV purple, movie gold), the space and delete all. Tapping a downloaded episode plays it. The
  overflow has **Remove all downloads** (confirmed).

## Offline playback

- The downloaded copy plays first, without asking the source and without the cellular prompt, so Play works in
  airplane mode (also from Continue watching and the Downloads screen).
- If the copy fails, the source's streams (and for anime the Stremio add-ons) are asked once and playback carries
  on online.
- Progress, watched and history are written locally as always; folder sync is nudged when the player closes.
- Tracking failures wait in the existing retry queue (chip "queued"); the queue is also sent as soon as the device
  comes back online.
- Playing a downloaded copy never overwrites the title's remembered stream label.
- **Delete after watching** (off by default): removed once the episode reached the watched mark and the player moves
  to another episode or closes.

## Storage and caches

Settings › Watching › **Downloads and storage**: Downloads ("1.2 GB in use"), Download only on Wi-Fi, Downloads at
once, Download quality (Best available, 1080p, 720p default, 480p, 360p), Save subtitles with downloads, Delete
after watching; Storage ("Downloads use …", the three biggest titles, Remove all downloads); Caches: Image cache
(100 / 250 default / 500 / 1000 MB; the shared cover `URLCache`, applies after a restart), Show info cache (AniList
and ani.zip answers; 25 / 50 default / 100 / 200 MB), Stremio cache (10 / 25 default / 50 / 100 MB). The answer
caches are trimmed at every start, oldest files first. **Clear media cache** shows the total and empties all three.

## Failover

1. **Order:** downloaded copy, then the remembered stream label (unless its mirror is dead), then the ranker's keys,
   with streams on dead mirrors moved to the end (`FailoverOrder`).
2. **Triggers:** an AVPlayer error (start or mid-play), no first frame within 20 s, or buffering for 20 s after
   playback started. Mid-play failover resumes at the position.
3. **Next:** the next untried stream with the quiet "Trying <label>…" toast.
4. **Fallback, once per load:** when every stream failed, or the lookup failed / timed out after 45 s / found
   nothing: the source behind a downloaded copy, and for anime the Stremio add-ons by Kitsu, MAL or IMDb id. New
   streams join the end.
5. **Dead end:** only after all that; the existing card with Try again (or a toast once something played).

**Mirror health:** 2 failures of a host within 10 minutes make it a dead mirror until one of its streams plays or
the failures age out; in memory, shared by playback and downloads (`SharedMirrorHealth`).

**Source health:** each stream lookup of a JS media source is recorded under the new "Streams" operation (success,
the error, or "No streams").

**Loopback proxy hardening:** 20 s upstream timeouts, the route table capped at 64, idle connections dropped after
15 s, the old port asked for again when the listener restarts after a suspension (so URLs already in AVPlayer keep
working), and local files served with ranges.

The debug fixture add-on (`https://fixture.yorin.invalid/manifest.json`) lists a dead mirror first, so playback and
downloads show the failover in debug builds.
