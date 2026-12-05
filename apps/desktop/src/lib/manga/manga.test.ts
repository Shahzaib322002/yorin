import { describe, expect, it } from 'vitest';
import type { Category, Chapter, LibraryEntry } from '$lib/api/types';
import { sanitize } from '$lib/settings/schema';
import { filterChapters, nextToRead, progressLabel, scanlatorsOf, sortChapters } from './chapters';
import { groupByDay } from './days';
import { planDrop } from './drop';
import {
  changedCount,
  cycleTri,
  isFilter,
  nextSort,
  resetFilters,
  withState,
  type FilterJSON,
} from './filters';
import {
  activeFilterCount,
  filterEntries,
  inCategory,
  inSearchOrder,
  libraryDefaults,
  range,
  sanitizeLibraryPrefs,
  sortEntries,
  visibleCategories,
} from './library';

const entry = (id: number, over: Partial<LibraryEntry> = {}): LibraryEntry => ({
  id,
  sourceId: 's1',
  sourceName: 'Source One',
  title: `Title ${id}`,
  author: null,
  thumbnailUrl: null,
  status: 1,
  unread: 0,
  readCount: 0,
  bookmarks: 0,
  total: 10,
  lastRead: 0,
  latestFetch: 0,
  dateAdded: 0,
  lastUpdate: 0,
  categoryIds: [],
  genres: [],
  tracks: [],
  ...over,
});

describe('library filters', () => {
  const es = [
    entry(1, { unread: 3, readCount: 2 }),
    entry(2, { unread: 0, readCount: 10, status: 2 }),
    entry(3, { unread: 10, bookmarks: 1, sourceId: 's2' }),
    entry(4, { unread: 1, readCount: 9, status: 4 }),
  ];
  const f = libraryDefaults.filters;

  it('passes everything by default', () => {
    expect(filterEntries(es, f)).toHaveLength(4);
    expect(activeFilterCount(f)).toBe(0);
  });

  it('includes and excludes with tri-states', () => {
    expect(filterEntries(es, { ...f, unread: 1 }).map((e) => e.id)).toEqual([1, 3, 4]);
    expect(filterEntries(es, { ...f, unread: 2 }).map((e) => e.id)).toEqual([2]);
    expect(filterEntries(es, { ...f, started: 2 }).map((e) => e.id)).toEqual([3]);
    expect(filterEntries(es, { ...f, completed: 1 }).map((e) => e.id)).toEqual([2, 4]);
    expect(filterEntries(es, { ...f, bookmarked: 1 }).map((e) => e.id)).toEqual([3]);
    expect(activeFilterCount({ ...f, unread: 1, completed: 2 })).toBe(2);
  });

  it('hides sources', () => {
    const out = filterEntries(es, { ...f, hiddenSources: ['s2'] });
    expect(out.map((e) => e.id)).toEqual([1, 2, 4]);
    expect(activeFilterCount({ ...f, hiddenSources: ['s2', 's3'] })).toBe(1);
  });
});

describe('library sort', () => {
  const es = [
    entry(1, { title: 'banana', lastRead: 30, unread: 2, total: 5, dateAdded: 3 }),
    entry(2, { title: 'Apple', lastRead: 10, unread: 2, total: 50, dateAdded: 1 }),
    entry(3, { title: 'cherry 10', lastRead: 20, unread: 7, total: 20, dateAdded: 2 }),
    entry(4, { title: 'cherry 9', lastRead: 0, unread: 0, total: 1, dateAdded: 4, latestFetch: 99 }),
  ];
  const ids = (xs: LibraryEntry[]) => xs.map((e) => e.id);

  it('sorts titles naturally and case-insensitively', () => {
    expect(ids(sortEntries(es, 'title', true))).toEqual([2, 1, 4, 3]);
    expect(ids(sortEntries(es, 'title', false))).toEqual([3, 4, 1, 2]);
  });

  it('sorts by numbers with the title as tie-breaker', () => {
    expect(ids(sortEntries(es, 'lastRead', false))).toEqual([1, 3, 2, 4]);
    expect(ids(sortEntries(es, 'unread', false))).toEqual([3, 2, 1, 4]);
    expect(ids(sortEntries(es, 'unread', true))).toEqual([4, 2, 1, 3]);
    expect(ids(sortEntries(es, 'total', false))).toEqual([2, 3, 1, 4]);
    expect(ids(sortEntries(es, 'dateAdded', true))).toEqual([2, 3, 1, 4]);
    expect(ids(sortEntries(es, 'lastUpdated', false))[0]).toBe(4);
  });

  it('does not mutate the input', () => {
    const copy = [...es];
    sortEntries(es, 'title', true);
    expect(es).toEqual(copy);
  });
});

describe('categories and search order', () => {
  const cats: Category[] = [
    { id: 2, name: 'B', sort: 1, flags: 0 },
    { id: 1, name: 'A', sort: 0, flags: 0 },
  ];

  it('shows Default only when it holds titles or nothing else exists', () => {
    expect(visibleCategories(cats, [entry(1, { categoryIds: [1] })]).map((c) => c.id)).toEqual([1, 2]);
    expect(visibleCategories(cats, [entry(1)]).map((c) => c.id)).toEqual([0, 1, 2]);
    expect(visibleCategories([], []).map((c) => c.id)).toEqual([0]);
    // A system category 0 from the core folds into Default.
    expect(
      visibleCategories([{ id: 0, name: 'x', sort: 0, flags: 0 }, ...cats], []).map((c) => c.id),
    ).toEqual([1, 2]);
  });

  it('filters by category', () => {
    const es = [entry(1, { categoryIds: [1, 2] }), entry(2), entry(3, { categoryIds: [2] })];
    expect(inCategory(es, 0).map((e) => e.id)).toEqual([2]);
    expect(inCategory(es, 2).map((e) => e.id)).toEqual([1, 3]);
  });

  it('keeps the FTS order and drops unknown ids', () => {
    const es = [entry(1), entry(2), entry(3)];
    expect(inSearchOrder(es, [3, 99, 1]).map((e) => e.id)).toEqual([3, 1]);
  });

  it('builds ranges either way', () => {
    expect(range(2, 5)).toEqual([2, 3, 4, 5]);
    expect(range(5, 2)).toEqual([2, 3, 4, 5]);
  });
});

describe('library prefs', () => {
  it('sanitises field by field', () => {
    const p = sanitizeLibraryPrefs({
      display: 'list',
      coverSize: 9999,
      sort: 'unread',
      ascending: true,
      filters: { unread: 1, started: 7, hiddenSources: ['a', 3] },
      extra: true,
    });
    expect(p.display).toBe('list');
    expect(p.coverSize).toBe(libraryDefaults.coverSize);
    expect(p.sort).toBe('unread');
    expect(p.ascending).toBe(true);
    expect(p.filters.unread).toBe(1);
    expect(p.filters.started).toBe(0);
    expect(p.filters.hiddenSources).toEqual(['a']);
    expect('extra' in p).toBe(false);
  });

  it('lives in the settings store as the library group', () => {
    expect(sanitize({}).library).toEqual(libraryDefaults);
    expect(sanitize({ library: { sort: 'title' } }).library.sort).toBe('title');
    expect(sanitize({ library: 'nope' }).library).toEqual(libraryDefaults);
  });
});

describe('source filter JSON', () => {
  const list: unknown[] = [
    { type: 'header', name: 'Note' },
    { type: 'select', name: 'Type', values: ['Any', 'Manga'], state: 0 },
    { type: 'sort', name: 'Order', values: ['A', 'B'], state: { index: 0, ascending: false } },
    { type: 'text', name: 'Author', state: '' },
    { type: 'checkbox', name: 'Done', state: false },
    {
      type: 'group',
      name: 'Genres',
      state: [
        { type: 'tristate', name: 'Action', state: 0 },
        { type: 'tristate', name: 'Drama', state: 0 },
      ],
    },
    { type: 'mystery', name: 'Unknown to this app', state: 42 },
  ];

  it('recognises the SDK shapes and leaves unknown ones alone', () => {
    expect(list.map(isFilter)).toEqual([true, true, true, true, true, true, false]);
    expect(isFilter(null)).toBe(false);
  });

  it('cycles tri-states and toggles sort direction', () => {
    expect([0, 1, 2].map(cycleTri)).toEqual([1, 2, 0]);
    expect(nextSort({ index: 1, ascending: false }, 1)).toEqual({ index: 1, ascending: true });
    expect(nextSort({ index: 1, ascending: true }, 0)).toEqual({ index: 0, ascending: true });
    expect(nextSort(null, 2)).toEqual({ index: 2, ascending: false });
  });

  it('updates by path without reordering or touching the original', () => {
    const a = withState(list, [5, 1], 2);
    const b = withState(a, [3], 'Ren');
    expect(((b[5] as FilterJSON & { type: 'group' }).state[1] as { state: number }).state).toBe(2);
    expect((b[3] as { state: string }).state).toBe('Ren');
    expect(b).toHaveLength(list.length);
    expect(b[6]).toBe(list[6]);
    expect(((list[5] as FilterJSON & { type: 'group' }).state[1] as { state: number }).state).toBe(0);
  });

  it('counts changes against the defaults, per group child', () => {
    expect(changedCount(list, list)).toBe(0);
    let s = withState(list, [5, 0], 1);
    s = withState(s, [5, 1], 2);
    s = withState(s, [2], { index: 1, ascending: false });
    expect(changedCount(s, list)).toBe(3);
    expect(changedCount(resetFilters(list), list)).toBe(0);
  });
});

describe('history and updates grouping', () => {
  it('groups by local day, newest first', () => {
    const now = new Date(2026, 10, 30, 15, 0).getTime();
    const at = (d: number, h: number) => new Date(2026, 10, d, h, 0).getTime();
    const items = [at(30, 14), at(30, 9), at(29, 23), at(26, 10), at(2, 8)];
    const g = groupByDay(items, (t) => t, now);
    expect(g.map((x) => x.label)).toEqual(['Today', 'Yesterday', 'Thursday', '2 Nov']);
    expect(g[0]!.items).toEqual([at(30, 14), at(30, 9)]);
  });

  it('labels other years with the year', () => {
    const now = new Date(2026, 0, 2).getTime();
    const g = groupByDay([new Date(2025, 11, 1).getTime()], (t) => t, now);
    expect(g[0]!.label).toBe('1 Dec 2025');
  });
});

describe('chapters', () => {
  const ch = (n: number, over: Partial<Chapter> = {}): Chapter => ({
    id: n,
    mangaId: 1,
    url: `/c/${n}`,
    name: `Chapter ${n}`,
    scanlator: n > 3 ? 'B' : 'A',
    read: false,
    bookmark: false,
    lastPageRead: 0,
    pagesLeft: 0,
    chapterNumber: n,
    sourceOrder: 5 - n,
    dateUpload: n * 1000,
    dateFetch: 0,
    ...over,
  });

  it('picks start, continue and read again', () => {
    expect(nextToRead([])).toBeNull();
    const fresh = [ch(1), ch(2), ch(3)];
    expect(nextToRead(fresh)).toMatchObject({ kind: 'start', chapter: { id: 1 } });
    const some = [ch(1, { read: true }), ch(2), ch(3)];
    expect(nextToRead(some)).toMatchObject({ kind: 'continue', chapter: { id: 2 } });
    const partial = [ch(1, { read: true }), ch(2), ch(3, { lastPageRead: 4 })];
    expect(nextToRead(partial)).toMatchObject({ kind: 'continue', chapter: { id: 3 } });
    const done = [ch(1, { read: true }), ch(2, { read: true })];
    expect(nextToRead(done)).toMatchObject({ kind: 'again', chapter: { id: 1 } });
  });

  it('filters and sorts', () => {
    const list = [ch(1, { read: true }), ch(2, { bookmark: true }), ch(4), ch(5, { scanlator: null })];
    const ids = (xs: Chapter[]) => xs.map((c) => c.id);
    expect(ids(filterChapters(list, { unread: true, bookmarked: false, hiddenScanlators: [] }))).toEqual([
      2, 4, 5,
    ]);
    expect(ids(filterChapters(list, { unread: false, bookmarked: true, hiddenScanlators: [] }))).toEqual([2]);
    expect(ids(filterChapters(list, { unread: false, bookmarked: false, hiddenScanlators: ['B'] }))).toEqual([
      1, 2, 5,
    ]);
    expect(ids(sortChapters(list, 'source', true))).toEqual([5, 4, 2, 1]);
    expect(ids(sortChapters(list, 'number', false))).toEqual([1, 2, 4, 5]);
    expect(ids(sortChapters(list, 'upload', true))).toEqual([5, 4, 2, 1]);
    expect(scanlatorsOf(list)).toEqual(['A', 'B']);
    expect(progressLabel(ch(1, { lastPageRead: 11 }))).toBe('Page 12');
    expect(progressLabel(ch(1, { lastPageRead: 11, read: true }))).toBeNull();
  });
});

describe('window drops', () => {
  it('sorts backups, comics and the rest', () => {
    expect(
      planDrop([
        '/d/yorin.tachibk',
        '/d/other.proto.gz',
        '/d/Vol 1.cbz',
        '/d/scans.ZIP',
        '/d/My Comic',
        '/d/notes.txt',
      ]),
    ).toEqual({
      backup: '/d/yorin.tachibk',
      local: ['/d/Vol 1.cbz', '/d/scans.ZIP', '/d/My Comic'],
      other: ['/d/other.proto.gz', '/d/notes.txt'],
    });
  });
});
