import { describe, expect, it } from 'vitest';
import { DAY, newSmartCategory } from '$lib/manga/smart';
import {
  applyChange,
  entryStatus,
  explicitStatus,
  missingStatuses,
  orderedStatuses,
  withStatus,
  isStatusCategory,
  matchesVideoSmart,
  mergedOrder,
  pickableCategories,
  sanitizeVideoLibrary,
  sectionCategories,
  sortVideo,
  videoLibraryDefaults,
  videoRule,
  videoSmartSummary,
  type VideoRuleKind,
} from './library-view';
import type { MediaCategory, MediaLibraryEntry } from './types';

const cats: MediaCategory[] = [
  { id: 1, name: 'Watching', sort: 0, section: null },
  { id: 2, name: 'Seasonal', sort: 3, section: 'anime' },
  { id: 3, name: 'Noir', sort: 2, section: 'movies' },
  { id: 4, name: 'Favourites', sort: 1, section: null },
  { id: 5, name: 'dropped', sort: 4, section: null },
];

const NOW = 1_000 * DAY;
const entry = (over: Partial<MediaLibraryEntry> = {}): MediaLibraryEntry => ({
  id: 1,
  kind: 'anime',
  title: 'A',
  thumbnailUrl: null,
  year: null,
  sourceName: 'S',
  sourceId: '1',
  categoryIds: [],
  totalEpisodes: 12,
  seenEpisodes: 0,
  newEpisodes: 0,
  dateAdded: NOW - 40 * DAY,
  lastSeenAt: 0,
  status: 0,
  trackStatuses: [],
  language: null,
  ...over,
});

describe('categories per library', () => {
  it('shows its own and shared ones, without the statuses, in order', () => {
    expect(sectionCategories(cats, 'anime').map((c) => c.name)).toEqual(['Favourites', 'Seasonal']);
    expect(sectionCategories(cats, 'movies').map((c) => c.name)).toEqual(['Favourites', 'Noir']);
    expect(isStatusCategory({ name: ' Plan to watch ' })).toBe(true);
  });
  it('lets titles be put in statuses too', () => {
    expect(pickableCategories(cats, 'anime').map((c) => c.id)).toEqual([1, 4, 2, 5]);
  });
  it('merges one library’s new order into the whole order', () => {
    expect(mergedOrder([1, 4, 3, 2, 5], [2, 4])).toEqual([1, 2, 3, 4, 5]);
    expect(mergedOrder([1, 2], [])).toEqual([1, 2]);
  });
});

describe('status', () => {
  it('takes a status category first, else what was watched', () => {
    expect(entryStatus(entry({ categoryIds: [5] }), cats)).toBe('Dropped');
    expect(entryStatus(entry(), cats)).toBe('Plan to watch');
    expect(entryStatus(entry({ seenEpisodes: 3 }), cats)).toBe('Watching');
    expect(entryStatus(entry({ seenEpisodes: 12 }), cats)).toBe('Completed');
    expect(entryStatus(entry({ totalEpisodes: 0, lastSeenAt: 5 }), cats)).toBe('Watching');
  });
});

describe('video smart categories', () => {
  const ctx = {
    now: NOW,
    downloadedIds: new Set([7]),
    categoryNames: new Map(cats.map((c) => [c.id, c.name])),
  };
  const cat = (rules: ReturnType<typeof videoRule>[], matchAll = true) =>
    newSmartCategory<VideoRuleKind>({ name: 'x', rules, matchAll });

  it('matches each rule', () => {
    const e = entry({
      id: 7,
      seenEpisodes: 4,
      status: 1,
      trackStatuses: [2],
      lastSeenAt: NOW - 3 * DAY,
      categoryIds: [2],
    });
    const yes = (k: VideoRuleKind, v?: number, t = '') =>
      matchesVideoSmart(e, cat([videoRule(k, v, t)]), ctx);
    expect(yes('unwatchedAtLeast', 8)).toBe(true);
    expect(yes('unwatchedAtLeast', 9)).toBe(false);
    expect(yes('hasUnwatched')).toBe(true);
    expect(yes('airing')).toBe(true);
    expect(yes('ended')).toBe(false);
    expect(yes('finishedOnTracker')).toBe(true);
    expect(yes('addedWithin', 30)).toBe(false);
    expect(yes('addedWithin', 60)).toBe(true);
    expect(yes('lastWatchedWithin', 7)).toBe(true);
    expect(yes('lastWatchedOlderThan', 7)).toBe(false);
    expect(yes('downloaded')).toBe(true);
    expect(yes('inCategory', 0, 'seasonal')).toBe(true);
    expect(yes('inCategory', 0, 'Noir')).toBe(false);
  });
  it('needs all or any rules, and matches nothing without rules', () => {
    const e = entry({ status: 2 });
    expect(matchesVideoSmart(e, cat([videoRule('ended'), videoRule('airing')]), ctx)).toBe(false);
    expect(matchesVideoSmart(e, cat([videoRule('ended'), videoRule('airing')], false), ctx)).toBe(true);
    expect(matchesVideoSmart(e, cat([]), ctx)).toBe(false);
  });
  it('says the rules in words', () => {
    expect(videoSmartSummary(cat([videoRule('hasUnwatched'), videoRule('lastWatchedOlderThan', 30)]))).toBe(
      'has unwatched and not watched for 30 days',
    );
  });
});

describe('display options', () => {
  it('sanitises field by field, dropping unknown rules', () => {
    const p = sanitizeVideoLibrary({
      sort: 'unwatched',
      status: 'Completed',
      coverSize: 999,
      display: 'compact',
      badges: { language: true, unwatched: 'yes' },
      views: { '2': { sort: 'nope', reverse: true } },
      smartCategories: [{ id: 'U', name: 'N', rules: [{ kind: 'airing' }, { kind: 'genreIs' }] }],
      collapsed: ['all', 3],
    });
    expect(p.sort).toBe('unwatched');
    expect(p.status).toBe('Completed');
    expect(p.coverSize).toBe(videoLibraryDefaults.coverSize);
    expect(p.display).toBe('compact');
    expect(p.badges).toEqual({ ...videoLibraryDefaults.badges, language: true });
    expect(p.views).toEqual({ '2': { reverse: true } });
    expect(p.smartCategories[0]!.rules.map((r) => r.kind)).toEqual(['airing']);
    expect(p.collapsed).toEqual(['all']);
    expect(sanitizeVideoLibrary(null)).toEqual(videoLibraryDefaults);
  });
  it('sorts with title ties', () => {
    const list = [
      entry({ id: 1, title: 'B', seenEpisodes: 10 }),
      entry({ id: 2, title: 'A', seenEpisodes: 2 }),
      entry({ id: 3, title: 'C', seenEpisodes: 2 }),
    ];
    const ids = (s: Parameters<typeof sortVideo>[1], r = false) =>
      sortVideo(list, s, r, (e) => e.title).map((e) => e.id);
    expect(ids('unwatched')).toEqual([2, 3, 1]);
    expect(ids('title')).toEqual([2, 1, 3]);
    expect(ids('title', true)).toEqual([3, 1, 2]);
  });
});

describe('statuses', () => {
  const all: MediaCategory[] = [
    { id: 1, name: 'Watching', sort: 0, section: null },
    { id: 2, name: 'Plan to watch', sort: 1, section: null },
    { id: 3, name: 'Seasonal', sort: 2, section: 'anime' },
    // A second row of one status, as two devices seeding before a sync leave it.
    { id: 9, name: 'plan to watch', sort: 9, section: null },
  ];
  const watched = { seenEpisodes: 3, totalEpisodes: 12, lastSeenAt: 5 };

  it('a picked status wins over progress, also from a duplicate row', () => {
    expect(entryStatus({ categoryIds: [2], ...watched }, all)).toBe('Plan to watch');
    expect(entryStatus({ categoryIds: [9], ...watched }, all)).toBe('Plan to watch');
    expect(entryStatus({ categoryIds: [3], ...watched }, all)).toBe('Watching');
    expect(explicitStatus([3], all)).toBeNull();
  });

  it('withStatus keeps exactly one status and the own categories', () => {
    expect(withStatus([1, 3], all, 'Plan to watch')).toEqual([3, 2]);
    expect(withStatus([1, 9, 3], all, null)).toEqual([3]);
    // A status missing from the table is skipped until it is created.
    expect(withStatus([3], all, 'Dropped')).toEqual([3]);
    expect(missingStatuses(all)).toEqual(['Completed', 'On hold', 'Dropped']);
  });

  it('applyChange adds, removes and sets the status in one go', () => {
    expect(applyChange([1, 3], all, { status: 'Plan to watch' })).toEqual([3, 2]);
    expect(applyChange([1, 3], all, { remove: [3] })).toEqual([1]);
    expect(applyChange([2], all, { add: [3] })).toEqual([2, 3]);
  });

  it('orders and sanitizes the status chips', () => {
    expect(orderedStatuses(['Dropped', 'nope', 'Watching'])).toEqual([
      'Dropped',
      'Watching',
      'Plan to watch',
      'Completed',
      'On hold',
    ]);
    const p = sanitizeVideoLibrary({ statusOrder: ['Completed'], hiddenStatuses: ['Dropped', 'x'] });
    expect(p.statusOrder[0]).toBe('Completed');
    expect(p.hiddenStatuses).toEqual(['Dropped']);
    expect(sanitizeVideoLibrary({}).hiddenStatuses).toEqual([]);
  });
});
