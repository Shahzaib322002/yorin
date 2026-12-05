import type { SystemColor } from '$lib/ds/tokens/tokens.ts';

/**
 * Release notes for the What's new sheet, in the shape of the iOS `ReleaseNotes`: an id that is never reused
 * (what "seen" is stored against), a title, highlights with a coloured icon, and an optional showcase.
 */
export type Highlight = { icon: string; color: SystemColor; title: string; detail: string };
export type Release = {
  id: string;
  version: string;
  title: string;
  date: string;
  highlights: Highlight[];
  /** The first-install brand tour (logo, modes, keyboard) before the highlights. */
  showcase?: 'desktop';
  /** A big feature gets its own animated intro pages before the highlights (WhatsNewSheet). */
  intro?: 'accounts';
};

export const releases: Release[] = [
  {
    id: '2026-12-desktop-0.1.13',
    version: '0.1.13',
    title: 'Libraries your way',
    date: 'December 2026',
    highlights: [
      {
        icon: 'tag',
        color: 'pink',
        title: 'Categories for Anime and Movies & TV',
        detail:
          'Each video library has its own categories and smart categories (✨: unwatched episodes, airing, finished on a tracker, added or watched recently, downloaded). Watching, Plan to watch and the other statuses are filters above the grid. Change a title’s status and categories in one click with the tag beside In library on its page, or right-click › Move to… in the library; order or hide the status filters in Settings › Library › Categories.',
      },
      {
        icon: 'layers',
        color: 'blue',
        title: 'Lay out your categories',
        detail:
          'Settings › Library › Category layout: Tabs, Sections (every category one under the other, each folds) or Title only (just the name; switch with ← →, a two-finger swipe or the dropdown). Every category has a Show in library switch, and each library’s display menu sets the poster size, compact cards, badges (unwatched, downloaded, server, language) and sort per category.',
      },
      {
        icon: 'download',
        color: 'green',
        title: 'Import from trackers',
        detail:
          'Settings › Tracking › Import from trackers reads your lists on AniList, MyAnimeList, Kitsu, MangaUpdates, Trakt and Simkl, shows what’s there per status, and adds the titles you pick: manga from the first of your sources that has it, anime and movies & TV into their status, with your progress marked and the tracker linked. Titles already in your library are only linked, and anything not found gets a Search button.',
      },
      {
        icon: 'puzzle',
        color: 'orange',
        title: 'Aidoku sources',
        detail:
          'Add an Aidoku source list (index.min.json) in Manga › Sources › Repos, then install its sources under Extensions, the same ones Yorin runs on iPhone. They browse, search with their filters, update your library, read and download like any source, and run in a sandbox. Sources with settings get a settings button on their page.',
      },
      {
        icon: 'link',
        color: 'purple',
        title: 'Clearer repository links',
        detail:
          'Add repository now has a What can I add here? note, and a link Yorin can’t add gets a plain message saying why and what works instead, like Mihon repositories through a Suwayomi server.',
      },
    ],
  },
  {
    id: '2026-12-desktop-0.1.12',
    version: '0.1.12',
    title: 'Video plays again on Mac',
    date: 'December 2026',
    highlights: [
      {
        icon: 'play',
        color: 'green',
        title: 'Video plays again on Mac',
        detail:
          'On macOS, 0.1.11 couldn’t start any movie, show or anime (“Couldn’t play this · loading failed”). The built-in player now trusts your Mac’s certificates, so everything plays again.',
      },
    ],
  },
  {
    id: '2026-12-desktop-0.1.11',
    version: '0.1.11',
    title: 'Torrents on by default',
    date: 'December 2026',
    highlights: [
      {
        icon: 'film',
        color: 'indigo',
        title: 'A new title page',
        detail:
          'Movies and shows open on their big backdrop with the title’s logo, one row of actions (Play, Where to watch, Download, Library, Trailer) and the cast with photos and roles, plus directors and writers. Seasons are poster cards with their episode counts, Specials last; the button beside them switches to plain tabs. In the player, Episodes shows one season at a time with stills, runtimes and progress.',
      },
      {
        icon: 'play',
        color: 'pink',
        title: 'Play continues with your last source',
        detail:
          'Play now starts the episode from the source you last watched that title on, movies too, without asking. When that source doesn’t have the episode or can’t play it, Where to watch opens and says so; it never switches source behind your back. Settings › Anime, Movies & TV › When I press Play: Continue with last source, Always ask or Play the best stream. Right-click a Continue watching card for Where to watch.',
      },
      {
        icon: 'search',
        color: 'blue',
        title: 'Search like Stremio',
        detail:
          'Before you type, Search shows Popular movies, TV shows and anime, each with Show all. Results keep In your library first and every type has Show all. Searching from the Anime, Movies & TV or Manga library shows only that section’s titles. The Library results switch (on Search and in ⌘K) hides or shows your own titles.',
      },
      {
        icon: 'downloads',
        color: 'orange',
        title: 'A nicer Downloads screen',
        detail:
          'Every download shows its type (Movie, TV show, Anime, Manga) and you can filter by type. The queue shows progress, speed and time left; finished downloads are grouped per title with the cover, count and size, and open to their episodes or chapters.',
      },
      {
        icon: 'sparkles',
        color: 'purple',
        title: 'Smart categories',
        detail:
          'Manga categories that fill themselves from rules: unread count, genre, source, tracker status, publishing status, updates, last read, downloads or another category. They show as ✨ tabs after your categories; start from Binge-ready, Finished on tracker, Updated this week or Stalled. Settings › Library › Categories has them all in one place, a Show in library switch for each, and “Hide Default when smart categories cover it”.',
      },
      {
        icon: 'download',
        color: 'purple',
        title: 'Torrent streaming is on',
        detail:
          'Torrent and magnet streams from your add-ons now show for everyone, after the normal streams. The first one you pick explains what torrents mean before it starts, and nothing is ever uploaded. The next episode stays on the same add-on, and a torrent with no peers gets a retry, then the add-on’s next torrent.',
      },
      {
        icon: 'shield',
        color: 'green',
        title: 'VPN rule, if you want it',
        detail:
          'Turn on “Only when a VPN is connected” in Settings › Anime, Movies & TV › Torrent streaming, and torrents start only with a VPN and pause if it drops.',
      },
      {
        icon: 'cloud',
        color: 'teal',
        title: 'TorBox',
        detail:
          'Paste your TorBox API key in Settings › Anime, Movies & TV › Debrid, and torrents TorBox has cached play from its servers as fast “TB ⚡” streams, no peer to peer.',
      },
      {
        icon: 'layers',
        color: 'indigo',
        title: 'Your own servers and folders',
        detail:
          'Add your Jellyfin or Emby server, or a WebDAV shared folder, in Sources › Your servers & folders and watch your own movies and shows in Yorin. Jellyfin and Emby keep your progress in sync.',
      },
      {
        icon: 'server',
        color: 'purple',
        title: 'Your servers in Library',
        detail:
          'Your Jellyfin, Emby and WebDAV servers sit above your Movies & TV and Anime library, one tap from their shelves, with a filter for each server and a small badge on their posters. Picking a server in the filter shows that server’s own movies or shows for the section, loading more as you scroll, with the titles already in Yorin marked In library; if it can’t load, Open <server> takes you there.',
      },
      {
        icon: 'server',
        color: 'green',
        title: 'Suwayomi servers',
        detail:
          'Use Android extensions through your own Suwayomi server: Connect a Suwayomi server right in Manga › Sources. Its sources are listed there under the server’s name and work like any other source, in browse and in search, with your library, updates and reader; Extensions shows each server to install and update its extensions. Setup guide at yorin.app/guides/suwayomi.',
      },
      {
        icon: 'storage',
        color: 'indigo',
        title: 'Your servers next to your sources',
        detail:
          'In Anime and Movies & TV, Sources lists your Jellyfin, Emby and WebDAV servers under Your servers: one click opens the server’s library. Each part of Sources is its own step, so Back returns to the one before.',
      },
      {
        icon: 'puzzle',
        color: 'orange',
        title: 'Plugins',
        detail:
          'Add Nuvio or SkyStream plugin repositories in Sources › Plugins for more streams for movies, shows and anime. A bundle link or a GitHub repository page adds every repository it holds. Plugins are code you choose to install; they run sandboxed with network access only.',
      },
      {
        icon: 'grid',
        color: 'pink',
        title: 'A clearer Sources page',
        detail:
          'Sources opens on one card per kind of source, each saying what it is for and how it is set up: Sources, Stremio add-ons, Plugins, Your servers & folders, and Streaming setup.',
      },
      {
        icon: 'play',
        color: 'red',
        title: 'Streams as they come',
        detail:
          'Where to watch opens at once and fills in as each source, add-on and plugin answers. Play best match and Continue with your last source sit on top, and plugins are never picked for you while an add-on has a stream. A slow source can be retried. Anime gets your add-ons and plugins too, with no switch to turn on. Anime that Stremio lists under TV shows or movies now says Anime, in search too, goes to your Anime library when you add it and gets your anime sources too.',
      },
      {
        icon: 'search',
        color: 'blue',
        title: 'Find a setting finds more',
        detail: 'Search in Settings now looks inside each page: try "torrent", "subtitles" or "trackers".',
      },
      {
        icon: 'sparkles',
        color: 'pink',
        title: 'Search, downloads and subtitles, tidied up',
        detail:
          '⌘K searches your library and every source, split into Movies, TV shows, Anime and Manga, with recent searches. Download asks "Download from…" once per title, Download… on a show queues the next 5 or 10, every unwatched or every episode (or ⌘-click episodes to pick them), the subtitle panel has sections, SubtitleCat and "Load subtitle file…", and × removes a title from Continue watching. Pick your subtitle languages in Settings and the player lists only those, with the rest one click away.',
      },
    ],
  },
  {
    id: '2026-12-desktop-0.1.10',
    version: '0.1.10',
    title: 'Smarter updates, history everywhere',
    date: 'December 2026',
    highlights: [
      {
        icon: 'refresh',
        color: 'blue',
        title: 'Library updates like the phone',
        detail:
          'Updating your library now checks only the titles that are due: smart update predicts when each series releases and skips finished, unread or unstarted ones. Settings › Library has the rules, and "Update everything" still checks it all.',
      },
      {
        icon: 'user',
        color: 'indigo',
        title: 'History syncs both ways',
        detail:
          'With a Yorin account, what you read or watch on your phone shows up in History here, and the other way round.',
      },
      {
        icon: 'puzzle',
        color: 'orange',
        title: 'Find repositories',
        detail:
          'Sources › Repos links to a list of public repositories, so adding sources is one paste away.',
      },
      {
        icon: 'monitor',
        color: 'green',
        title: 'Now on Linux',
        detail: 'Yorin is out for Linux too: an AppImage that updates itself, or a .deb.',
      },
    ],
  },
  {
    id: '2026-12-desktop-0.1.9',
    version: '0.1.9',
    title: 'Your sources, your choice',
    date: 'December 2026',
    highlights: [
      {
        icon: 'puzzle',
        color: 'orange',
        title: 'Add your sources',
        detail:
          'Yorin now comes with no built-in sources. Open Sources › Repos and paste a repository URL to add one. Extensions you already have keep updating.',
      },
      {
        icon: 'users',
        color: 'indigo',
        title: 'Join the community',
        detail:
          'Settings › About has a new Community section with our Discord and GitHub. Yorin is open source, under the Apache 2.0 licence.',
      },
      {
        icon: 'monitor',
        color: 'green',
        title: 'Linux is on the way',
        detail: 'Linux builds (AppImage and .deb) are on the way, alongside Windows and macOS.',
      },
    ],
  },
  {
    id: '2026-12-desktop-0.1.8',
    version: '0.1.8',
    title: 'Your library, everywhere',
    date: 'December 2026',
    intro: 'accounts',
    highlights: [
      {
        icon: 'user',
        color: 'indigo',
        title: 'Yorin account (beta)',
        detail:
          'Settings › Yorin account: sign in with Google or Discord to back up your library and keep progress in sync with your phone, TV and other computers.',
      },
      {
        icon: 'refresh',
        color: 'green',
        title: 'Sign in with your phone',
        detail:
          'Show a QR code and approve it from Yorin on your phone. Friends: add them by code, recommend titles from any title page and see what they share.',
      },
      {
        icon: 'play',
        color: 'pink',
        title: 'Smoother watching',
        detail:
          'Windows streaming works again, opening an anime no longer freezes the app, Play goes straight to the source you picked, and you can choose the sound output.',
      },
      {
        icon: 'sparkles',
        color: 'orange',
        title: 'Tidier title pages',
        detail:
          'Anime and TV pages share the movie layout: Play, Sources and Download up top, with a clear Watching from row.',
      },
    ],
  },
  {
    id: '2026-12-desktop-0.1.2',
    version: '0.1.2',
    title: 'Pick a stream, press Play',
    date: 'December 2026',
    highlights: [
      {
        icon: 'layers',
        color: 'indigo',
        title: 'Streams like Stremio',
        detail:
          'Sources list every stream with quality, size, languages and peers, sorted by peers. The recommended one balances peers, your language and quality.',
      },
      {
        icon: 'play',
        color: 'pink',
        title: 'One-click play',
        detail:
          'Yorin remembers the release, subtitles and audio you picked for each show, and Settings has a preferred quality.',
      },
      {
        icon: 'download',
        color: 'green',
        title: 'Downloads, sync and torrents',
        detail:
          'Download chapters and episodes, sync with your phone through a folder, and opt in to torrent streaming (VPN by default).',
      },
      {
        icon: 'sparkles',
        color: 'orange',
        title: 'Nicer pages',
        detail:
          'Movie pages put Play, Sources and Download side by side, descriptions sit under the title, and More like this opens every title.',
      },
    ],
  },
  {
    id: '2026-11-desktop-m0',
    version: '0.0.1',
    title: 'Yorin, now on your desktop',
    date: 'November 2026',
    showcase: 'desktop',
    highlights: [
      {
        icon: 'layers',
        color: 'indigo',
        title: 'Three modes, one app',
        detail:
          'Manga, Anime and Movies & TV share one calm layout, each with its own colour. Switch with ⌥1–3.',
      },
      {
        icon: 'command',
        color: 'purple',
        title: 'Everything from the keyboard',
        detail: 'Press ⌘K to jump anywhere, open a title or run a command. Every list works with arrow keys.',
      },
      {
        icon: 'palette',
        color: 'pink',
        title: 'Your themes came along',
        detail:
          'All twelve palettes from the phone apps, plus Night ring, the new Yorin look. Light, dark or pure black.',
      },
      {
        icon: 'refresh',
        color: 'green',
        title: 'Updates that install themselves',
        detail: 'Yorin checks quietly in the background and asks before it restarts.',
      },
    ],
  },
];

export const latestRelease = releases[0]!;

/** Mock notes for the update sheet in dev (the real ones come from the release body). */
export const mockUpdate = {
  version: '0.0.2',
  date: '2026-12-01',
  notes: [
    'Library: drag titles onto a category in the sidebar.',
    'Command palette: recent items show first.',
    'Faster cold start on Windows.',
    'Fixes: the sidebar no longer flickers when resizing.',
  ],
  size: '14.2 MB',
};
