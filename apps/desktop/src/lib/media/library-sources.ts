import type { MediaServer } from './servers';
import type { MediaShare } from './shares';

/**
 * Your servers in Library (`docs/MEDIA_SERVERS.md` › Library): the "Your servers" strip, the source filter and the
 * poster badges. iOS and Android follow the same rules. Everything here is quiet for people without servers: no
 * strip, no filter, no badges.
 */

/** Jellyfin and Emby servers, WebDAV and SMB shared folders (desktop has no SMB). */
export type ServerType = 'jellyfin' | 'emby' | 'webdav' | 'smb';

/** A server or shared folder as the Library shows it. */
export interface LibraryServer {
  sourceId: string;
  type: ServerType;
  name: string;
  signedIn: boolean;
  /** A shared folder (opens its folder view) rather than a media server (opens its Home). */
  share: boolean;
}

/** What the last request to a server said; unknown until something asked. */
export interface ServerHealth {
  reachable: boolean;
  movies?: number | null;
  shows?: number | null;
}

/** Every title. */
export const ALL_SOURCES = 'all';
/** Everything not from a server: sources, Stremio add-ons, plugins. */
export const ADDON_SOURCES = 'addons';

const typeOf = (kind: string, share: boolean): ServerType =>
  share ? (kind === 'smb' ? 'smb' : 'webdav') : kind === 'emby' ? 'emby' : 'jellyfin';

/** Servers first, then shared folders, each in the order they were added. */
export function librarySources(servers: MediaServer[], shares: MediaShare[]): LibraryServer[] {
  return [
    ...servers.map((s) => ({
      sourceId: s.sourceId,
      type: typeOf(s.kind, false),
      name: s.name,
      signedIn: s.signedIn,
      share: false,
    })),
    ...shares.map((s) => ({
      sourceId: s.sourceId,
      type: typeOf(s.kind, true),
      name: s.name,
      signedIn: s.signedIn,
      share: true,
    })),
  ];
}

/** The filter's entries: All, Sources & add-ons, then one per server by name. Empty without servers. */
export function sourceFilterOptions(
  list: LibraryServer[],
): { value: string; label: string; type?: ServerType }[] {
  if (!list.length) return [];
  return [
    { value: ALL_SOURCES, label: 'All' },
    { value: ADDON_SOURCES, label: 'Sources & add-ons' },
    ...list.map((s) => ({ value: s.sourceId, label: s.name, type: s.type })),
  ];
}

/** The stored choice if it still means something: a removed server (or none left) falls back to All. */
export function effectiveSourceFilter(choice: string | null | undefined, list: LibraryServer[]): string {
  if (!list.length || !choice) return ALL_SOURCES;
  if (choice === ALL_SOURCES || choice === ADDON_SOURCES) return choice;
  return list.some((s) => s.sourceId === choice) ? choice : ALL_SOURCES;
}

/**
 * The server a chip stands for, when the filter is one. The Library then shows that server's own library for the
 * section (`librariesForSection`, `itemsForSection`) instead of filtering the saved titles.
 */
export function chipServer(filter: string, list: LibraryServer[]): LibraryServer | undefined {
  const f = effectiveSourceFilter(filter, list);
  return f === ALL_SOURCES || f === ADDON_SOURCES ? undefined : list.find((s) => s.sourceId === f);
}

/**
 * The titles the filter keeps. A title is "from a server" when its source is one of the servers or shares. (A
 * server chip shows the server's own library instead, `chipServer`; this still answers "saved from this server".)
 */
export function filterBySource<T extends { sourceId: string }>(
  entries: T[],
  filter: string,
  list: LibraryServer[],
): T[] {
  const f = effectiveSourceFilter(filter, list);
  if (f === ALL_SOURCES) return entries;
  if (f === ADDON_SOURCES) {
    const ids = new Set(list.map((s) => s.sourceId));
    return entries.filter((e) => !ids.has(e.sourceId));
  }
  return entries.filter((e) => e.sourceId === f);
}

/** The server a library title comes from (its poster badge), if any. */
export function serverOf(entry: { sourceId: string }, list: LibraryServer[]): LibraryServer | undefined {
  return list.find((s) => s.sourceId === entry.sourceId);
}

const count = (n: number, one: string, many: string) =>
  `${n.toLocaleString('en-US')} ${n === 1 ? one : many}`;

/**
 * The status line on a server card: "Signed in · 1,240 movies · 86 shows" (counts when the server told them),
 * "Signed in", "Signed out — sign in again", or "Can't reach" when the last request failed.
 */
export function serverStatus(
  s: Pick<LibraryServer, 'signedIn'>,
  health?: ServerHealth | null,
): { text: string; tone: 'ok' | 'warn' | 'error' } {
  if (!s.signedIn) return { text: 'Signed out — sign in again', tone: 'warn' };
  if (health && !health.reachable) return { text: "Can't reach", tone: 'error' };
  const parts = ['Signed in'];
  if (health?.movies) parts.push(count(health.movies, 'movie', 'movies'));
  if (health?.shows) parts.push(count(health.shows, 'show', 'shows'));
  return { text: parts.join(' · '), tone: 'ok' };
}

/** Each type's name, icon and tile colour (the strip's cards, the filter chips, the poster badges). */
export const serverLook: Record<ServerType, { name: string; icon: string; color: string }> = {
  jellyfin: { name: 'Jellyfin', icon: 'server', color: 'purple' },
  emby: { name: 'Emby', icon: 'server', color: 'green' },
  webdav: { name: 'WebDAV', icon: 'folder-tree', color: 'blue' },
  smb: { name: 'SMB', icon: 'network', color: 'teal' },
};

// ── A server chip: the server's own library for the section ──────────────────────────────────────────────────

/** The Library section the chip is in: Anime, or Movies & TV with its Shows / Movies segment. */
export type LibrarySection = { mode: 'anime' } | { mode: 'movies'; kind: 'all' | 'tv' | 'movie' };

/** What a server library holds, read from its first page: movies, shows (series), both, or nothing yet. */
export type ServerLibraryKind = 'movie' | 'tv' | 'mixed' | 'empty';

export interface ServerLibraryInfo {
  id: string;
  name: string;
  kind: ServerLibraryKind;
}

export function libraryKindOf(items: { kind: string }[]): ServerLibraryKind {
  if (!items.length) return 'empty';
  const movies = items.filter((i) => i.kind === 'movie').length;
  return movies === items.length ? 'movie' : movies === 0 ? 'tv' : 'mixed';
}

/** A library named for anime ("Anime", "Anime Movies", "アニメ"). */
export const isAnimeLibrary = (name: string) => /anime|アニメ|动画|動畫/i.test(name);

/**
 * The libraries a server chip shows for the section, in the server's order; empty ones never. Anime: the libraries
 * named for anime, else every library with shows. Movies & TV: the libraries not named for anime (all of them when
 * every one is), narrowed by the Shows / Movies segment.
 */
export function librariesForSection<T extends ServerLibraryInfo>(libs: T[], section: LibrarySection): T[] {
  const full = libs.filter((l) => l.kind !== 'empty');
  if (section.mode === 'anime') {
    const named = full.filter((l) => isAnimeLibrary(l.name));
    return named.length ? named : full.filter((l) => l.kind !== 'movie');
  }
  const plain = full.filter((l) => !isAnimeLibrary(l.name));
  const pool = plain.length ? plain : full;
  if (section.kind === 'movie') return pool.filter((l) => l.kind !== 'tv');
  if (section.kind === 'tv') return pool.filter((l) => l.kind !== 'movie');
  return pool;
}

/**
 * The items of a library the section shows: Movies & TV › Movies only movies, › Shows only shows, › All both;
 * Anime shows only, except in a library named for anime (its movies are anime too).
 */
export function itemsForSection<T extends { kind: string }>(
  items: T[],
  section: LibrarySection,
  libraryName = '',
): T[] {
  if (section.mode === 'anime')
    return isAnimeLibrary(libraryName) ? items : items.filter((i) => i.kind !== 'movie');
  if (section.kind === 'movie') return items.filter((i) => i.kind === 'movie');
  if (section.kind === 'tv') return items.filter((i) => i.kind !== 'movie');
  return items;
}

/** Marks the server's titles already saved in Yorin ("In library"): the server row says so, or its title is saved. */
export function markSaved<T extends { mediaId: number | null; inLibrary: boolean }>(
  cards: T[],
  saved: Iterable<number>,
): T[] {
  const ids = new Set(saved);
  return cards.map((c) =>
    !c.inLibrary && c.mediaId != null && ids.has(c.mediaId) ? { ...c, inLibrary: true } : c,
  );
}
