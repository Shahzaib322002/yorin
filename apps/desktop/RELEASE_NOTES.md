**Fixed on macOS:** in 0.1.11 every movie, show and anime failed to start on a Mac with "Couldn't play this · loading failed". The built-in player now trusts your Mac's certificates, so everything plays again. Windows and Linux were not affected.

### Everything new since 0.1.10

The biggest update yet: torrent streaming, your own servers, plugins, a new title page, search like Stremio and a smarter Play button.

### New

- **Torrent streaming is on:** torrent and magnet streams from your add-ons now show for everyone, after the normal streams. The first one you pick explains what torrents mean before it starts, and nothing is ever uploaded. A torrent gets time to find peers. One with no peers is retried, then the add-on's next torrent is tried, and the next episode stays on the same add-on.
- **VPN rule, if you want it:** turn on "Only when a VPN is connected" in Settings › Anime, Movies & TV › Torrent streaming, and torrents start only with a VPN and pause if it drops.
- **TorBox:** paste your TorBox API key in Settings › Anime, Movies & TV › Debrid, and torrents TorBox has cached play from its servers as fast "TB ⚡" streams, no peer to peer.
- **Your own servers and folders:** add your Jellyfin or Emby server, or a WebDAV shared folder, in Sources › Your servers & folders and watch your own movies and shows in Yorin. Jellyfin and Emby keep your progress in sync.
  - Your servers sit above your Movies & TV and Anime library and in Sources.
  - Pick a server in the library filter to see its whole library, with the titles you saved marked *In library*.
- **Suwayomi servers:** use Android extensions through your own Suwayomi server. *Connect a Suwayomi server* is right in Manga › Sources. Its sources work like any other source in browse, search, your library, updates and the reader. Setup guide: [yorin.app/guides/suwayomi](https://yorin.app/guides/suwayomi).
- **Plugins:** add Nuvio or SkyStream plugin repositories in Sources › Plugins for more streams for movies, shows and anime. A bundle link or a GitHub repository page adds every repository it holds. Plugins are code you choose to install; they run sandboxed with network access only.
- **A new title page:** movies and shows open on a big backdrop with the title's logo and one row of actions: Play, Where to watch, Download, Library, Track and Trailer. Below it are the cast with photos and roles, plus directors and writers. Seasons are poster cards with episode counts, Specials last, or plain tabs if you prefer.
- **Play continues with your last source:** Play starts the episode from the source you last watched that title on, without asking. When that source doesn't have the episode or can't play it, *Where to watch* opens and says so; it never switches source behind your back. Choose *Continue with last source*, *Always ask* or *Play the best stream* in Settings › Anime, Movies & TV › When I press Play.
- **Search like Stremio:** before you type, Search shows Popular movies, TV shows and anime, each with *Show all*. Results are split into your library, movies, TV shows, anime and manga. Search opens on the section you're in, with *Search everything* one click away. The *Library results* switch (on Search and in ⌘K) hides or shows your own titles.
- **Smart categories:** manga categories that fill themselves from rules: unread count, genre, source, tracker status, updates, last read and more. They show as ✨ tabs. Settings › Library › Categories has them all in one place, with *Hide Default when smart categories cover it*.
- **A nicer Downloads screen:** every download shows its type (Movie, TV show, Anime, Manga) with filters. The queue shows progress, speed and time left. Finished downloads are grouped per title and open to their episodes or chapters.
- **Bulk downloads:** *Download…* on a show queues the next 5 or 10, every unwatched or every episode. You can also ⌘-click episodes to pick them.
- **Subtitles your way:** load a subtitle file (or drop one on the player) or search SubtitleCat. Pick your subtitle languages in Settings and the player lists only those.

### Improved

- **Where to watch opens at once** and fills in as each source, add-on and plugin answers, with *Continue with* and *Play best match* on top and *Retry* for a slow source. Plugins are never picked for you while an add-on has a stream.
- **Anime gets your add-ons and plugins too.** Anime that Stremio lists under TV shows or movies now says Anime, goes to your Anime library when you add it and gets your anime sources.
- **A clearer Sources page:** one card per kind of source, each saying what it's for and how it's set up.
- **The player's Episodes panel** shows one season at a time, with stills, runtimes and progress.
- **Find a setting finds more:** search in Settings looks inside each page.
- **⌘K** searches your library and every source, with recent searches. × removes a title from Continue watching.

### Fixed

- **Hanging screens:** every screen could hang on loading placeholders once a server or shared folder was added. Fixed.
- **The download button** no longer squashes into a small purple ellipse once an episode is downloaded. It now opens *Play offline*, *Show in folder* and *Delete download*.
- **Anime with no IDs:** opening one from a source search (e.g. Overgeared) now finds it on AniList, Kitsu or Cinemeta and asks your add-ons.
- **Torrents no longer give up after 20 seconds** while they're still finding peers.
- **macOS:** Yorin asks for local network access, so servers on your network (Suwayomi, Jellyfin, shared folders) can be reached.
- **VPN rule:** "Only when a VPN is connected" is now off by default, as intended.
