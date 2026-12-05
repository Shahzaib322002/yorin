# Local video files

Written 2026-12-05. Videos on the device, in `Documents/local/videos`, play in the normal player — no server,
no download, no tracking. A video file is a movie-like title with one episode whose `url` is its path in the
folder (`/Movie.mkv`); the player opens the file itself. Mirrors the shares (`App/Media/Shares/`); the manga
local source (`App/Local/LocalSource.swift`, `Documents/local`) is untouched.

## Where the files live

`Documents/local/videos`, shown by the Files app as On My iPhone → Yorin → local → videos. The folder is
created the first time the list opens. Only the files directly in the folder are listed — subfolders are not
scanned. Extensions: mp4, mov, m4v, mkv, webm, avi.

## Finding them

Sources › Your servers & folders › **Local files** (`LocalVideosSection`, in
`App/Media/LocalVideos/LocalVideosView.swift`) lists the folder with a count, search, and Import. The list
reuses the shares' rules (`ShareListing.build`): hidden files left out, subtitles with the video's base name
attached (`Movie.en.srt`), natural sort, titles cleaned from the file name (`ShareListing.fileTitle`).

## Import

The picker's Import button takes movie files (`.fileImporter`, `LocalVideos.contentTypes`). Each picked file is
**moved** into the folder — a rename on the same volume, so no second copy — and copied only when a move isn't
possible. A name already in the folder gets " (2)", " (3)"… Security-scoped access is held while it runs, the
way the manga import does it (`LocalImport.withAccess`).

## Playing

Tapping a file stores it as a title once (`LocalVideoEntryStore`, like `ShareEntryStore`: kind `.movie`, one
episode, `url` = the path) and plays it from where it was left. Playback goes through the normal detail page
and resume path:

- `MediaDetailModel.isLocalVideo` / `loadLocalVideo` (branch in `load()`, next to `isShare`).
- `liveLoader` returns `LocalVideos.loader()`: the file's `file://` URL, its container sniffed from the name
  (`StreamContainer.sniff`), and the subtitles next to it. AVPlayer opens mp4/mov; `.mkv` goes to mpv, as for
  any stream; webm/avi sniff as `.unknown` and are tried the same way shares try them.
- `MediaPlaybackBuilder.resume` has a local-video branch, so Continue Watching resumes them too.
- "Add to library" (`ServerLibraryAdder`) stores the title the same way. The library's source chip reads
  "Local files" (`MediaHub.sourceName`).

## No downloads, no tracking

Local files are already on the device, so there is nothing to download: the movie page's download button is
hidden for them, and `MediaDetailModel.downloadItem(for:)` returns nil. Playback progress and watched state are
stored like any title's; nothing is sent anywhere.

## Limits

- No delete in the list yet: remove a file in the Files app (its library entry stays until the title is
  removed from the library).
- No subfolders, no cover art, no metadata lookup: the title comes from the file name.
- A file renamed or moved in the Files app is a different title the next time it plays (the stored `url` is
  the path); the old entry keeps the old path.

## Tests

`AppTests/LocalVideosTests.swift`: scanning (titles, subtitles, hidden/non-video/subfolder files left out),
folder creation, import (move + " (2)" uniquifying), the loader's file URL / container / subtitles, and the
path-to-file mapping. The view and the detail/resume branches have no tests: they need the app running.
