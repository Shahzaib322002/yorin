import { commands } from '$lib/ipc/bindings';
import { isTauri } from '$lib/platform';
import { mockMediaApi } from './mock';
import type { MediaCard, MediaHomeRow } from './types';

/**
 * Personal media servers (Jellyfin, Emby; `docs/MEDIA_SERVERS.md`): Sources › Servers and the server page. Titles
 * from a server open the normal show page and player (provider `jellyfin:<sourceId>`).
 */
export interface MediaServer {
  sourceId: string;
  /** `jellyfin:<sourceId>`, the provider its cards carry. */
  provider: string;
  kind: 'jellyfin' | 'emby' | string;
  /** "Jellyfin" or "Emby". */
  kindName: string;
  name: string;
  url: string;
  host: string;
  userName: string;
  /** False when this device has no token any more: add the server again. */
  signedIn: boolean;
}

export interface MediaServerLibrary {
  id: string;
  name: string;
}

export interface MediaServerHome {
  libraries: MediaServerLibrary[];
  rows: MediaHomeRow[];
}

export interface MediaServerPage {
  items: MediaCard[];
  total: number;
}

/** The Library's server card: reachable, and its movie and show counts when the server says (`/Items/Counts`). */
export interface MediaServerStatus {
  reachable: boolean;
  movies: number | null;
  shows: number | null;
}

export interface ServersApi {
  list(): Promise<MediaServer[]>;
  /** One cheap request: can the server be reached, and how much it holds. */
  status(sourceId: string): Promise<MediaServerStatus>;
  /** Signs in (the password is sent once and never stored) and adds or refreshes the server. */
  add(address: string, username: string, password: string): Promise<MediaServer>;
  /** Signs out and forgets the server; its titles stay in the library. */
  remove(sourceId: string): Promise<void>;
  home(sourceId: string): Promise<MediaServerHome>;
  /** A page of a library by name; `start` = how many are already shown. */
  library(sourceId: string, libraryId: string, start: number): Promise<MediaServerPage>;
  search(provider: string, query: string): Promise<MediaCard[]>;
}

const cast = <T>(p: Promise<unknown>) => p as Promise<T>;

const tauriServersApi: ServersApi = {
  list: () => cast(commands.mediaServers()),
  status: (sourceId) => cast(commands.mediaServerStatus(sourceId)),
  add: (address, username, password) => cast(commands.mediaServerAdd(address, username, password)),
  remove: async (sourceId) => void (await commands.mediaServerRemove(sourceId)),
  home: (sourceId) => cast(commands.mediaServerHome(sourceId)),
  library: (sourceId, libraryId, start) => cast(commands.mediaServerLibrary(sourceId, libraryId, start)),
  search: (provider, query) => cast(commands.mediaSearch(provider, query, 1)),
};

/** The browser stand-in: one sample server whose shelves are the mock catalogue. */
export function createMockServersApi(): ServersApi {
  let servers: MediaServer[] = [
    {
      sourceId: '2479302628819742098',
      provider: 'jellyfin:2479302628819742098',
      kind: 'jellyfin',
      kindName: 'Jellyfin',
      name: 'Den Server',
      url: 'http://media.example.invalid:8096',
      host: 'media.example.invalid',
      userName: 'sample-user',
      signedIn: true,
    },
  ];
  const catalogue = async () => (await mockMediaApi.sourceHome('stremio')).flatMap((r) => r.items);
  return {
    list: async () => servers.map((s) => ({ ...s })),
    status: async () => ({ reachable: true, movies: 1240, shows: 86 }),
    add: async (address, username, password) => {
      if (!address.trim()) throw { kind: 'source', message: "That doesn't look like a server address" };
      if (!password) throw { kind: 'source', message: 'Wrong username or password' };
      const host = address.replace(/^\w+:\/\//, '').split(/[/:]/)[0] ?? address;
      const server: MediaServer = {
        sourceId: String(1000 + servers.length),
        provider: `jellyfin:${1000 + servers.length}`,
        kind: 'jellyfin',
        kindName: 'Jellyfin',
        name: host,
        url: address,
        host,
        userName: username,
        signedIn: true,
      };
      servers = [...servers, server];
      return server;
    },
    remove: async (sourceId) => {
      servers = servers.filter((s) => s.sourceId !== sourceId);
    },
    home: async () => {
      const items = await catalogue();
      return {
        libraries: [
          { id: 'movies', name: 'Movies' },
          { id: 'shows', name: 'Shows' },
        ],
        rows: [
          { id: 'resume', title: 'Continue watching', caption: null, items: items.slice(0, 4) },
          {
            id: 'latest:movies',
            title: 'Recently added in Movies',
            caption: null,
            items: items.slice(4, 14),
          },
        ],
      };
    },
    library: async (_sourceId, libraryId, start) => {
      const items = (await catalogue()).filter((c) => (libraryId === 'movies') === (c.kind === 'movie'));
      return { items: items.slice(start, start + 60), total: items.length };
    },
    search: async (_provider, query) => {
      const q = query.trim().toLowerCase();
      return (await catalogue()).filter((c) => q && c.title.toLowerCase().includes(q));
    },
  };
}

export const serversApi: ServersApi = isTauri ? tauriServersApi : createMockServersApi();

/** The quiet line under a server's name: `Jellyfin · host · user`. */
export const serverLine = (s: MediaServer) =>
  s.signedIn ? [s.kindName, s.host, s.userName].filter(Boolean).join(' · ') : 'Signed out: add it again';

export const serverHref = (s: Pick<MediaServer, 'sourceId'>) => `/server/${s.sourceId}`;
