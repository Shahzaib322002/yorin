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
