import { describe, expect, it, vi } from 'vitest';
import {
  ADDON_SOURCES,
  ALL_SOURCES,
  chipServer,
  effectiveSourceFilter,
  filterBySource,
  itemsForSection,
  librariesForSection,
  libraryKindOf,
  librarySources,
  markSaved,
  serverOf,
  serverStatus,
  sourceFilterOptions,
} from './library-sources';
import { HEALTH_TTL_MS, ServerHealthStore, unreachable } from './server-health.svelte';
import type { MediaServer } from './servers';
import type { MediaShare } from './shares';

const server = (sourceId: string, name: string, kind = 'jellyfin', signedIn = true): MediaServer => ({
  sourceId,
  provider: `jellyfin:${sourceId}`,
  kind,
  kindName: kind === 'emby' ? 'Emby' : 'Jellyfin',
  name,
  url: 'http://server.example.invalid:8096',
  host: 'server.example.invalid',
  userName: 'sample-user',
  signedIn,
});
const share = (sourceId: string, name: string): MediaShare => ({
  sourceId,
  provider: `share:${sourceId}`,
  kind: 'webdav',
  kindName: 'WebDAV',
  name,
  url: 'https://nas.example.invalid/dav',
  host: 'nas.example.invalid/dav',
  userName: '',
  signedIn: true,
});

const list = librarySources(
  [server('2479302628819742098', 'Den Server'), server('11', 'Cabin', 'emby', false)],
  [share('6469461517636236088', 'NAS')],
);
const entries = [
  { id: 1, sourceId: '2479302628819742098' },
  { id: 2, sourceId: '0' },
  { id: 3, sourceId: '6469461517636236088' },
  { id: 4, sourceId: '7001' },
  { id: 5, sourceId: '11' },
];

describe('your servers in Library', () => {
  it('lists servers, then shared folders, with their type', () => {
    expect(list.map((s) => [s.name, s.type, s.share])).toEqual([
      ['Den Server', 'jellyfin', false],
      ['Cabin', 'emby', false],
      ['NAS', 'webdav', true],
    ]);
  });

  it('offers no filter without servers, else All, Sources & add-ons and each server by name', () => {
    expect(sourceFilterOptions([])).toEqual([]);
    expect(sourceFilterOptions(list).map((o) => o.label)).toEqual([
      'All',
      'Sources & add-ons',
      'Den Server',
      'Cabin',
      'NAS',
    ]);
  });

  it('filters titles by source', () => {
    const ids = (f: string) => filterBySource(entries, f, list).map((e) => e.id);
    expect(ids(ALL_SOURCES)).toEqual([1, 2, 3, 4, 5]);
    expect(ids(ADDON_SOURCES)).toEqual([2, 4]);
    expect(ids('2479302628819742098')).toEqual([1]);
    expect(ids('6469461517636236088')).toEqual([3]);
  });

  it('falls back to All for a removed server, an unknown value or no servers at all', () => {
    expect(effectiveSourceFilter('999', list)).toBe(ALL_SOURCES);
    expect(effectiveSourceFilter(undefined, list)).toBe(ALL_SOURCES);
    expect(effectiveSourceFilter(ADDON_SOURCES, [])).toBe(ALL_SOURCES);
    expect(filterBySource(entries, '2479302628819742098', []).length).toBe(5);
    expect(effectiveSourceFilter('11', list)).toBe('11');
  });

  it('badges only titles from a server or share', () => {
    expect(serverOf(entries[0]!, list)?.name).toBe('Den Server');
    expect(serverOf(entries[1]!, list)).toBeUndefined();
    expect(serverOf(entries[2]!, list)?.type).toBe('webdav');
  });

  it('words the status line', () => {
    const on = { signedIn: true };
    expect(serverStatus(on, { reachable: true, movies: 1240, shows: 86 }).text).toBe(
      'Signed in · 1,240 movies · 86 shows',
    );
    expect(serverStatus(on, { reachable: true, movies: 1, shows: 0 }).text).toBe('Signed in · 1 movie');
    expect(serverStatus(on, { reachable: true, movies: null, shows: null }).text).toBe('Signed in');
    expect(serverStatus(on).text).toBe('Signed in');
    expect(serverStatus(on, { reachable: false })).toEqual({ text: "Can't reach", tone: 'error' });
    expect(serverStatus({ signedIn: false }, { reachable: false })).toEqual({
      text: 'Signed out — sign in again',
      tone: 'warn',
    });
  });
});

describe('a server chip shows the server library', () => {
  it('stands for a server only when the filter is one that still exists', () => {
    expect(chipServer('2479302628819742098', list)?.name).toBe('Den Server');
    expect(chipServer('6469461517636236088', list)?.share).toBe(true);
    expect(chipServer(ALL_SOURCES, list)).toBeUndefined();
    expect(chipServer(ADDON_SOURCES, list)).toBeUndefined();
    expect(chipServer('999', list)).toBeUndefined();
  });

  it('reads a library kind from its first page', () => {
    expect(libraryKindOf([])).toBe('empty');
    expect(libraryKindOf([{ kind: 'movie' }, { kind: 'movie' }])).toBe('movie');
    expect(libraryKindOf([{ kind: 'tv' }])).toBe('tv');
    expect(libraryKindOf([{ kind: 'tv' }, { kind: 'movie' }])).toBe('mixed');
  });

  const libs = [
    { id: 'm', name: 'Movies', kind: 'movie' as const },
    { id: 's', name: 'Shows', kind: 'tv' as const },
    { id: 'a', name: 'Anime', kind: 'tv' as const },
    { id: 'h', name: 'Home videos', kind: 'mixed' as const },
    { id: 'e', name: 'Empty', kind: 'empty' as const },
  ];
  const ids = (l: { id: string }[]) => l.map((x) => x.id);

  it('picks the libraries for the section', () => {
    expect(ids(librariesForSection(libs, { mode: 'movies', kind: 'all' }))).toEqual(['m', 's', 'h']);
    expect(ids(librariesForSection(libs, { mode: 'movies', kind: 'movie' }))).toEqual(['m', 'h']);
    expect(ids(librariesForSection(libs, { mode: 'movies', kind: 'tv' }))).toEqual(['s', 'h']);
    expect(ids(librariesForSection(libs, { mode: 'anime' }))).toEqual(['a']);
    // No library named for anime: Anime shows every library with shows.
    const plain = libs.filter((l) => l.id !== 'a');
    expect(ids(librariesForSection(plain, { mode: 'anime' }))).toEqual(['s', 'h']);
    // Only anime libraries: Movies & TV still shows them.
    expect(ids(librariesForSection([libs[2]!], { mode: 'movies', kind: 'all' }))).toEqual(['a']);
    expect(librariesForSection([], { mode: 'anime' })).toEqual([]);
  });

  it('keeps the items the section shows', () => {
    const items = [
      { id: 1, kind: 'movie' },
      { id: 2, kind: 'tv' },
    ];
    const kept = (s: Parameters<typeof itemsForSection>[1], name?: string) =>
      itemsForSection(items, s, name).map((i) => i.id);
    expect(kept({ mode: 'movies', kind: 'all' })).toEqual([1, 2]);
    expect(kept({ mode: 'movies', kind: 'movie' })).toEqual([1]);
    expect(kept({ mode: 'movies', kind: 'tv' })).toEqual([2]);
    expect(kept({ mode: 'anime' }, 'Shows')).toEqual([2]);
    expect(kept({ mode: 'anime' }, 'Anime')).toEqual([1, 2]);
  });

  it('marks titles already saved in Yorin', () => {
    const cards = [
      { url: 'a', mediaId: 7, inLibrary: false },
      { url: 'b', mediaId: null, inLibrary: false },
      { url: 'c', mediaId: 9, inLibrary: true },
      { url: 'd', mediaId: 8, inLibrary: false },
    ];
    expect(markSaved(cards, [7, 9]).map((c) => c.inLibrary)).toEqual([true, false, true, false]);
  });
});

describe('server health', () => {
  const den = list[0]!;
  it('asks a server once for its counts while they are fresh, and again later', async () => {
    let now = 1_000;
    const status = vi.fn(async () => ({ reachable: true, movies: 3, shows: 2 }));
    const h = new ServerHealthStore({ status }, () => now);
    await h.refresh(den);
    await h.refresh(den);
    expect(status).toHaveBeenCalledTimes(1);
    expect(h.get(den.sourceId)).toMatchObject({ reachable: true, movies: 3, shows: 2 });
    now += HEALTH_TTL_MS + 1;
    await h.refresh(den);
    expect(status).toHaveBeenCalledTimes(2);
  });

  it('never asks signed-out servers or shares', async () => {
    const status = vi.fn(async () => ({ reachable: true, movies: 0, shows: 0 }));
    const h = new ServerHealthStore({ status });
    await h.refresh(list[1]!);
    await h.refresh(list[2]!);
    expect(status).not.toHaveBeenCalled();
  });

  it('marks a server unreachable only for network errors and timeouts, keeping its counts', async () => {
    const h = new ServerHealthStore({ status: async () => ({ reachable: true, movies: 5, shows: 1 }) });
    await h.refresh(den);
    h.failed(den.sourceId, { kind: 'Source', message: 'Sign in again' });
    expect(h.get(den.sourceId)?.reachable).toBe(true);
    h.failed(den.sourceId, { kind: 'Network', message: 'offline' });
    expect(h.get(den.sourceId)).toMatchObject({ reachable: false, movies: 5 });
    h.report(den.sourceId, true);
    expect(serverStatus(den, h.get(den.sourceId)).text).toBe('Signed in · 5 movies · 1 show');
    expect(unreachable({ kind: 'Timeout', message: '' })).toBe(true);
    expect(unreachable(new Error('x'))).toBe(false);
  });

  it('a status request that never reached the server reads as "Can\'t reach"', async () => {
    const h = new ServerHealthStore({
      status: () => Promise.reject({ kind: 'Timeout', message: 'timed out' }),
    });
    await h.refresh(den);
    expect(serverStatus(den, h.get(den.sourceId)).text).toBe("Can't reach");
  });
});
