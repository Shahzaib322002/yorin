import { commands } from '$lib/ipc/bindings';
import { isTauri } from '$lib/platform';

/**
 * Shared folders (WebDAV; `docs/MEDIA_SERVERS.md`, Part 2): Sources › Servers and the folder page. A video file opens
 * as a movie-like title with one episode (provider `share:<sourceId>`, url = the file's path in the share). SMB isn't
 * built in on desktop: mount the share in the system's file manager instead.
 */
export interface MediaShare {
  sourceId: string;
  /** `share:<sourceId>`, the provider its titles carry. */
  provider: string;
  kind: 'webdav' | string;
  /** "WebDAV". */
  kindName: string;
  name: string;
  url: string;
  /** Host and path, for the quiet line under the name. */
  host: string;
  userName: string;
  /** False when the keychain lost the password: add the share again. */
  signedIn: boolean;
}

export interface MediaShareEntry {
  name: string;
  /** The decoded path inside the share (`/Movies/Alien.mkv`). */
  path: string;
  folder: boolean;
  size: number | null;
  /** A video's library title, cleaned up from its file name. */
  title: string;
  /** Subtitle files with the same base name next to it. */
  subtitles: number;
  mediaId: number | null;
}

export interface SharesApi {
  list(): Promise<MediaShare[]>;
  /** Checks the share with these credentials and adds it (the password goes to the system keychain). */
  add(address: string, username: string, password: string): Promise<MediaShare>;
  /** Forgets the share and its password; its titles stay in the library. */
  remove(sourceId: string): Promise<void>;
  /** A folder's folders and video files, folders first. */
  folder(sourceId: string, path: string): Promise<MediaShareEntry[]>;
}

const cast = <T>(p: Promise<unknown>) => p as Promise<T>;

const tauriSharesApi: SharesApi = {
  list: () => cast(commands.mediaShares()),
  add: (address, username, password) => cast(commands.mediaShareAdd(address, username, password)),
  remove: async (sourceId) => void (await commands.mediaShareRemove(sourceId)),
  folder: (sourceId, path) => cast(commands.mediaShareFolder(sourceId, path)),
};

/** The browser stand-in: one sample share with a few folders and files. */
export function createMockSharesApi(): SharesApi {
  let shares: MediaShare[] = [
    {
      sourceId: '6469461517636236088',
      provider: 'share:6469461517636236088',
      kind: 'webdav',
      kindName: 'WebDAV',
      name: 'nas.example.invalid',
      url: 'https://nas.example.invalid/dav',
      host: 'nas.example.invalid/dav',
      userName: 'sample-user',
      signedIn: true,
    },
  ];
  const file = (path: string, title: string, size: number, subtitles = 0): MediaShareEntry => ({
    name: path.split('/').pop() ?? path,
    path,
    folder: false,
    size,
    title,
    subtitles,
    mediaId: null,
  });
  const dir = (path: string): MediaShareEntry => ({
    name: path.split('/').pop() ?? path,
    path,
    folder: true,
    size: null,
    title: path.split('/').pop() ?? path,
    subtitles: 0,
    mediaId: null,
  });
  const tree: Record<string, MediaShareEntry[]> = {
    '/': [
      dir('/Movies'),
      dir('/TV Shows'),
      file('/Alien.1979.Directors.Cut.1080p.BluRay.x264-GROUP.mkv', 'Alien (1979)', 8_123_456_789, 2),
      file('/Clip.MP4', 'Clip', 1_048_576),
    ],
    '/Movies': [
      file('/Movies/Episode 2.mkv', 'Episode 2', 700_000_000, 2),
      file('/Movies/The Matrix (1999) [1080p].mp4', 'The Matrix (1999)', 2_147_483_648),
    ],
    '/TV Shows': [],
  };
  return {
    list: async () => shares.map((s) => ({ ...s })),
    add: async (address, username, password) => {
      const host = address.replace(/^\w+:\/\//, '').split(/[/:]/)[0] ?? '';
      if (!host.trim()) throw { kind: 'source', message: "That doesn't look like a WebDAV address" };
      if (username && !password) throw { kind: 'source', message: 'Wrong username or password' };
      const id = String(2000 + shares.length);
      const share: MediaShare = {
        sourceId: id,
        provider: `share:${id}`,
        kind: 'webdav',
        kindName: 'WebDAV',
        name: host,
        url: address,
        host,
        userName: username,
        signedIn: true,
      };
      shares = [...shares, share];
      return share;
    },
    remove: async (sourceId) => {
      shares = shares.filter((s) => s.sourceId !== sourceId);
    },
    folder: async (_sourceId, path) => {
      const list = tree[path];
      if (!list) throw { kind: 'notFound', message: "This folder isn't on the server any more" };
      return list.map((e) => ({ ...e }));
    },
  };
}

export const sharesApi: SharesApi = isTauri ? tauriSharesApi : createMockSharesApi();

/** The quiet line under a share's name: `WebDAV · host/path · user`. */
export const shareLine = (s: MediaShare) =>
  s.signedIn
    ? [s.kindName, s.host, s.userName].filter(Boolean).join(' · ')
    : 'Password missing: add it again';

/** The folder page of a share, at `path` (the root when left out). */
export const shareHref = (s: Pick<MediaShare, 'sourceId'>, path = '/') =>
  path === '/' ? `/share/${s.sourceId}` : `/share/${s.sourceId}?path=${encodeURIComponent(path)}`;

/** The folders from the root to `path`, for the breadcrumb: `/A/B` → `/`, `/A`, `/A/B`. */
export function crumbs(path: string): { name: string; path: string }[] {
  const parts = path.split('/').filter(Boolean);
  return [
    { name: 'Root', path: '/' },
    ...parts.map((name, i) => ({ name, path: '/' + parts.slice(0, i + 1).join('/') })),
  ];
}

/** Entries whose name contains the query, case-insensitively (the shared rule; a blank query keeps all). */
export function filterEntries(entries: MediaShareEntry[], query: string): MediaShareEntry[] {
  const q = query.trim().toLowerCase();
  return q ? entries.filter((e) => e.name.toLowerCase().includes(q)) : entries;
}
