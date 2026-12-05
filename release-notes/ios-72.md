## Yorin 0.22.10 (72)

The biggest update yet: torrent streaming, your own servers, plugins, a new search and a smarter Play button.

### New

- **Torrent streaming:** torrent and magnet streams from your add-ons now play right in Yorin. They show after the normal streams, play while they download and are deleted when you stop. Nothing is ever uploaded. The first one explains what P2P means before it starts.
  - **VPN rule, if you want it:** turn on *Only with a VPN* in Settings › Watching › Torrent streaming to play torrents only with a VPN.
  - **Smart about space:** a torrent that won't fit on your phone says *Too big · needs X, Y free* before it starts.
  - **Clear progress:** while it starts you see *Getting torrent info…*, *Finding peers (N)…*, then *Buffering x%*.
  - **Patient with peers:** a torrent gets time to find peers. One with no peers is tried again, then the add-on's next torrent, before any other source. The next episode stays on the same add-on and kind of stream.
- **TorBox:** paste your TorBox API key in Settings › Watching › TorBox, and torrents TorBox has cached play from its servers as fast "TB ⚡" streams, no peer to peer.
- **Your own servers and folders:** add your Jellyfin or Emby server, or a WebDAV or SMB shared folder, in Sources › Your servers & folders and watch your own movies and shows. Jellyfin and Emby keep your progress in sync.
  - Your servers sit at the top of the Movies & TV and Anime libraries and with your sources in Browse. Tap one to browse it.
  - A server's chip in the library shows that server's whole library, with what you've saved marked *In library*.
- **Suwayomi servers:** run Android (Keiyoushi) extensions on your own Suwayomi server and use them on your iPhone. *Connect a Suwayomi server* is in Manga › Browse › Sources. Its sources show under the server's name with your other sources, in search, your library, updates and the reader. Setup guide: [yorin.app/guides/suwayomi](https://yorin.app/guides/suwayomi).
- **Plugins:** add Nuvio or SkyStream plugin repositories in Sources › Plugins for more streams for movies, shows and anime. A bundle link or a GitHub repository page works too. Plugins are code you choose to install; they run sandboxed.
- **Play continues where you left off:** Play now starts from the source you last watched that title on (Continue watching too). If that source doesn't have the episode or can't play it, *Where to watch* opens and tells you why. It never switches source behind your back. Prefer *Always ask* or *Play the best stream*? Set it in Settings › Watching › When I press Play. A long press on Play always opens *Where to watch*.
- **Search like Stremio:** before you type, Search shows Popular movies, TV shows and anime. Results are split into your library, movies, TV shows, anime and manga, with recent searches, and every row has *Show all*. Searching from Movies & TV or Anime keeps to that section, your library included.
- **Seasons as cards:** a show's seasons are a row of cards with each season's poster and episode count, Specials last. The button next to Seasons switches to plain tabs.
- **Bulk downloads:** the download button on a show's Episodes saves the next 5 or 10, every unwatched or all episodes, or the ones you select. *Download* asks where to download from once per title and remembers it.
- **Subtitles your way:** load your own subtitle file or search SubtitleCat in the player. Pick your subtitle languages in Settings › Watching to list only those, with *Show all languages* one tap away.
- **Smart categories, one place:** Settings › Library › Categories holds your categories and smart categories together: add, rename, reorder, switch smart ones on or off. *Hide Default when smart categories cover it* hides the Default tab while smart categories already show everything in it.

### Improved

- **Where to watch opens at once** and shows each add-on's and plugin's streams the moment they answer, with *Retry* for a slow one. *Continue with …* and *Play best match* sit on top. Plugins' streams come after your add-ons' when Yorin picks for you.
- **Anime everywhere:** anime gets your Stremio add-ons and plugins too. Anime that Stremio lists as a TV show or movie now says Anime, goes into your Anime library and offers your anime sources (*Move to Anime* for ones already saved). AniList matching and a calmer stream list with *Best match* first.
- **A clearer Sources page:** sources, Stremio add-ons, plugins, your servers and streaming setup are big cards that say what each is for and how it's set up.
- **Player:**
  - Full screen turns to landscape even with the rotation lock on, and the video always fills the screen.
  - The episode list is smaller, grouped by season and opens on the one you're watching.
  - The buttons under the video are tidy tiles that all fit on screen.
- **Continue watching** cards have an ✕ to remove a title.

### Fixed

- **Your picks stick:** a stream you pick plays exactly that stream, instead of sometimes jumping to the 4K one.
- **Up next** is the next episode of the same season, then the next season, instead of jumping to episode 1 of the next season.
- **Full screen and Back:** leaving full screen re-fits the video, Back in full screen leaves full screen instead of closing the player, and the dark strip that appeared over the video when you tapped is gone.
- **Search** shows results again and no longer bounces up and down.
- **Navigation:** opening a source or a manga from Sources opens it in front, not behind the screen you were on. Server titles opened from Extensions open again.
- **Torrents:**
  - A failing torrent says why before the next stream is tried, and the player shows *None of the streams would play* with *Try again* instead of spinning forever.
  - A paused torrent no longer stops a new one from starting.
- **Cloudflare:** the check page no longer opens and closes in a loop on a site that's still blocked.
