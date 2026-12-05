## Yorin 0.22.9 (69)

The biggest update yet: torrent streaming, your own servers, plugins, a new search, a smarter Play button and a polished Android TV.

### New

- **Torrent streaming:** torrent and magnet streams from your add-ons now play right in Yorin, on phones and Android TV. They show after the normal streams, play while they download and are deleted when you stop. Nothing is ever uploaded. The first one explains what P2P means before it starts.
  - **VPN rule, if you want it:** turn on *Only when a VPN is connected* in Settings › Anime, Movies & TV to play torrents only with a VPN.
  - **Patient with peers:** a torrent gets time to find peers. One with no peers is tried again, then the add-on's next torrent, before any other source. The next episode stays on the same add-on and kind of stream.
- **A new loading screen:** while a stream starts you see the title's logo over its backdrop, the episode, the source and what's happening: finding streams, finding peers, buffering.
- **TorBox:** paste your TorBox API key in Settings › Anime, Movies & TV › Debrid, and torrents TorBox has cached play from its servers as fast "TB ⚡" streams, no peer to peer.
- **Your own servers and folders:** add your Jellyfin or Emby server, or a WebDAV or SMB shared folder, in Sources › Your servers & folders and watch your own movies and shows. Jellyfin and Emby keep your progress in sync.
  - Your servers show in Browse › Sources for Anime and Movies & TV and open straight to their library.
  - They also sit above your library. Filter by a server to see its whole library, with the titles you saved marked *In library*.
- **Suwayomi servers:** connect your own Suwayomi server and use its sources like any other. Manga › Browse › Sources lists each server's sources under its name and has *Connect a Suwayomi server*. Setup guide: [yorin.app/guides/suwayomi](https://yorin.app/guides/suwayomi).
- **Plugins:** add Nuvio or SkyStream plugin repositories in Sources › Plugins for more movie, show and anime streams. A GitHub repository page or a list of repositories works too. Plugins are code you choose to install; they run sandboxed with network access only.
- **Play continues where you left off:** Play now starts from the source you last watched that title on, straight away (Continue watching too). If that source doesn't have the episode or can't play it, *Where to watch* opens and says why, with *Play best match* and *Continue with* on top. A long press on Play always opens *Where to watch*. Prefer *Always ask* or *Play the best stream*? Set *When I press Play* in Settings › Watching.
- **Search like Stremio:** before you type, Search shows Popular movies, TV shows and anime. Results are split into Movies, TV shows, Anime and Manga with your library first, recent searches, and *See all* on every row. Searching from a section keeps to it, and Search opens on the section you were last in. *Everything* searches it all.
- **Seasons as cards:** a show's seasons are a row of cards with each season's poster and episode count, Specials last. The button beside Seasons switches to plain tabs. The player's Episodes list goes season by season too.
- **Smart categories:** categories that fill themselves by rules, like 10+ unread or finished on a tracker, shown as ✨ tabs after your categories. Set them up in Settings › Library › Edit categories, where Default can also hide while smart categories cover it.
- **Bulk downloads:** *Download…* on a show page saves the next 5 or 10, all unwatched or every episode, or the ones you pick with *Select*. Download asks which source to save from once and remembers it.
- **Subtitles your way:** load your own subtitle file or find one on SubtitleCat in the player. Pick your subtitle languages in Settings › Watching to list only those, with *Show all languages* one tap away.

### Android TV

- **Title pages:** the title's logo over a big backdrop, with Play, Where to watch, Library, Track and Trailer, seasons, episodes and the cast.
- **Remote fixes:** Back always returns you to the card you came from. Focus no longer gets lost in Settings, Sources or the side menu. Play is focused when a title opens. The Episodes panel opens on the playing episode with season chips you can reach.
- **Search:** works with the remote, with Popular rows and section chips.

### Improved

- **Where to watch opens at once** and lists each source's streams the moment it answers, with *Retry* for one that times out. Plugin streams come after your add-ons' when Yorin picks.
- **Anime everywhere:** anime gets your add-ons and plugins too. Anime that Stremio lists as a TV show or movie now says Anime, goes to your Anime library and gets your anime sources as well.
- **Sources in one place:** a page of cards for anime and manga sources, Stremio add-ons, plugins, your servers and folders, and streaming setup.
- **Tablets:** *Where to watch* opens as a roomy centred window.
- **Player:** full screen on a big phone is video only, with the episodes one tap away.
- **Continue watching:** remove a title with its ✕.

### Fixed

- **Up next** is the next episode of the same season, instead of jumping to episode 1 of the next season.
- **Servers:** opening a server no longer freezes for a moment, and Back from it no longer stalls.
- **Crashes:** Browse no longer crashes when a source's language is set to all, and Settings on tablets no longer crashes after signing in.
- **Android TV QR sign-in:** works on networks whose DNS can't find the server.
- **Plugins:** repositories that answer compressed load again.
- **Stability:** fixed a rare crash when several plugins ran at once.

Coming from a version before 0.22.6? That one installs once as a new app; see the [0.22.6 notes](https://github.com/yorinapp/yorin-android/releases/tag/v0.22.6-66).
