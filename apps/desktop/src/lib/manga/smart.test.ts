import { describe, expect, it } from 'vitest';
import type { LibraryEntry } from '$lib/api/types';
import { libraryDefaults, sanitizeLibraryPrefs } from './library';
import {
  DAY,
  decodeSmartCategories,
  defaultCovered,
  encodeSmartCategories,
  hidesDefault,
  matchesSmart,
  movedSmart,
  newSmartCategory,
  rule,
  savedSmart,
  smartPresets,
  smartSummary,
  smartTabId,
  smartTabs,
  trackStatusFrom,
  type SmartContext,
  type SmartRule,
} from './smart';

/** Mirrors apps/ios/AppTests/SmartCategoryTests.swift (and the Default coverage tests). */
const now = 1000 * DAY;

const item = (
  id: number,
  o: {
    source?: string;
    status?: number;
    genres?: string[];
    unread?: number;
    lastRead?: number;
    lastUpdate?: number;
    latestFetch?: number;
    categories?: number[];
  } = {},
): LibraryEntry => ({
  id,
  sourceId: o.source ?? '2',
  sourceName: 'Source',
  title: `Manga ${id}`,
  author: null,
  thumbnailUrl: null,
  status: o.status ?? 1,
  unread: o.unread ?? 3,
  readCount: 1,
  bookmarks: 0,
  total: (o.unread ?? 3) + 1,
  lastRead: o.lastRead ?? 0,
  latestFetch: o.latestFetch ?? 0,
  dateAdded: 0,
  lastUpdate: o.lastUpdate ?? 0,
  categoryIds: o.categories ?? [],
  genres: o.genres ?? [],
  // AniList numbering: 2 completed, 5 plan to read.
  tracks: id === 1 ? [{ syncId: 2, status: 2 }] : id === 2 ? [{ syncId: 2, status: 5 }] : [],
});

const ctx: SmartContext = {
  now,
  downloadedIds: new Set([3]),
  categoryNames: new Map([
    [7, 'Favourites'],
    [8, 'Later'],
  ]),
};

const ids = (items: LibraryEntry[], rules: SmartRule[], all = true) => {
  const c = newSmartCategory({ name: 'Test', matchAll: all, rules });
  return items.filter((e) => matchesSmart(e, c, ctx)).map((e) => e.id);
};

describe('smart category rules', () => {
  it('unread and download rules', () => {
    const items = [
      item(1, { unread: 12 }),
      item(2, { unread: 0 }),
      item(3, { unread: 4 }),
      item(4, { source: '0' }),
    ];
    expect(ids(items, [rule('unreadAtLeast', 10)])).toEqual([1]);
    expect(ids(items, [rule('hasUnread')])).toEqual([1, 3, 4]);
    // Downloaded, or local (source 0), which is always on the computer.
    expect(ids(items, [rule('downloaded')])).toEqual([3, 4]);
  });

  it('genre, source and status rules', () => {
    const items = [
      item(1, { source: '5', status: 2, genres: ['Action', 'Romance'] }),
      item(2, { source: '6', status: 1, genres: ['Comedy'] }),
      item(3, { source: '5', status: 6 }),
    ];
    expect(ids(items, [rule('genreIs', 0, 'romance ')])).toEqual([1]);
    expect(ids(items, [rule('genreIsNot', 0, 'Romance')])).toEqual([2, 3]);
    expect(ids(items, [rule('sourceIs', 5)])).toEqual([1, 3]);
    expect(ids(items, [rule('sourceStatus', 6)])).toEqual([3]);
    // An empty genre matches nothing.
    expect(ids(items, [rule('genreIs', 0, '')])).toEqual([]);
  });

  it('a 64-bit source id matches exactly through the rule text', () => {
    const big = '7445812301923456789';
    const items = [item(1, { source: big }), item(2, { source: '7445812301923456790' })];
    expect(ids(items, [rule('sourceIs', Number(big), big)])).toEqual([1]);
  });

  it('tracker status rule', () => {
    const items = [item(1), item(2), item(3)];
    expect(ids(items, [rule('trackerStatus', 4)])).toEqual([1]);
    expect(ids(items, [rule('trackerStatus', 0)])).toEqual([2]);
    // Each tracker numbers its statuses its own way.
    expect(trackStatusFrom(7, 2)).toBe(4); // MangaUpdates complete
    expect(trackStatusFrom(1, 6)).toBe(0); // MyAnimeList plan to read
    expect(trackStatusFrom(3, 5)).toBe(0); // Kitsu planned
    expect(trackStatusFrom(2, 9)).toBeNull();
  });

  it('date rules', () => {
    const items = [
      item(1, { lastRead: now - 2 * DAY, lastUpdate: now - 3 * DAY }),
      item(2, { lastRead: now - 40 * DAY, latestFetch: now - 6 * DAY }),
      item(3, { lastRead: 0, lastUpdate: now - 30 * DAY }),
    ];
    expect(ids(items, [rule('updatedWithin', 7)])).toEqual([1, 2]);
    expect(ids(items, [rule('lastReadWithin', 7)])).toEqual([1]);
    // Never read is neither recent nor old.
    expect(ids(items, [rule('lastReadOlderThan', 30)])).toEqual([2]);
  });

  it('category rule matches by name', () => {
    const items = [item(1, { categories: [7] }), item(2, { categories: [8, 7] }), item(3)];
    expect(ids(items, [rule('inCategory', 0, 'favourites')])).toEqual([1, 2]);
    expect(ids(items, [rule('inCategory', 0, 'Gone')])).toEqual([]);
  });

  it('all and any', () => {
    const items = [
      item(1, { genres: ['Action'], unread: 12 }),
      item(2, { genres: ['Action'], unread: 1 }),
      item(3, { unread: 20 }),
    ];
    const rules = [rule('unreadAtLeast', 10), rule('genreIs', 0, 'Action')];
    expect(ids(items, rules, true)).toEqual([1]);
    expect(ids(items, rules, false)).toEqual([1, 2, 3]);
    // No rules: nothing, rather than everything.
    expect(ids(items, [])).toEqual([]);
  });

  it('presets match their promise', () => {
    const presets = new Map(smartPresets(30).map((p) => [p.name, p]));
    const items = [
      item(1, { unread: 15, lastRead: now - 45 * DAY, lastUpdate: now - 2 * DAY }),
      item(2, { unread: 2, lastRead: now - 3 * DAY }),
    ];
    const matching = (name: string) =>
      items.filter((e) => matchesSmart(e, presets.get(name)!, ctx)).map((e) => e.id);
    expect(matching('Binge-ready')).toEqual([1]);
    expect(matching('Updated this week')).toEqual([1]);
    expect(matching('Stalled')).toEqual([1]);
    expect(matching('Finished on tracker')).toEqual([1]);
  });

  it('summaries read like iOS', () => {
    const c = newSmartCategory({ name: 'S', rules: [rule('hasUnread'), rule('lastReadOlderThan', 30)] });
    expect(smartSummary(c)).toBe('has unread and not read for 30 days');
    expect(
      smartSummary({ ...c, matchAll: false, rules: [rule('trackerStatus', 4), rule('updatedWithin', 1)] }),
    ).toBe('completed on a tracker or updated in the last day');
    expect(smartSummary({ ...c, rules: [] })).toBe('No rules yet');
  });
});

describe('smart tabs', () => {
  it('come in order with stable negative ids; hidden ones are left out, empty ones stay', () => {
    const binge = newSmartCategory({ name: 'Binge', rules: [rule('unreadAtLeast', 10)], sort: 'e' });
    const none = newSmartCategory({ name: 'Nothing', rules: [rule('genreIs', 0, 'Horror')] });
    const off = newSmartCategory({ name: 'Off', rules: [rule('hasUnread')], hidden: true });
    const tabs = smartTabs([item(1, { unread: 12 }), item(2, { unread: 1 })], [binge, none, off], ctx);
    expect(tabs.map((t) => t.name)).toEqual(['✨ Binge', '✨ Nothing']);
    expect(tabs[0]!.id).toBe(smartTabId(binge.id));
    expect(tabs[0]!.id).toBeLessThan(0);
    expect(tabs[0]!.entries.map((e) => e.id)).toEqual([1]);
    expect(tabs[1]!.entries).toEqual([]);
    expect(smartTabId(binge.id)).toBe(smartTabId(binge.id.toLowerCase()));
    expect(smartTabId(binge.id)).not.toBe(smartTabId(none.id));
    expect(Number.isSafeInteger(smartTabId(binge.id))).toBe(true);
  });

  it('save, move and delete keep the order', () => {
    const one = newSmartCategory({ name: 'One', rules: [rule('hasUnread')] });
    const two = newSmartCategory({ name: 'Two', rules: [rule('downloaded')] });
    let list = savedSmart(savedSmart([], one), two);
    list = movedSmart(list, 1, 0);
    expect(list.map((c) => c.name)).toEqual(['Two', 'One']);
    list = savedSmart(list, { ...one, sort: 'e' });
    expect(list.map((c) => c.sort)).toEqual(['', 'e']);
    expect(list.filter((c) => c.id !== two.id).map((c) => c.name)).toEqual(['One']);
  });
});

describe('smart category storage', () => {
  it('round-trips the JSON and skips unknown rules', () => {
    const c = newSmartCategory({
      name: 'A',
      matchAll: false,
      rules: [rule('genreIs', 0, 'Action'), rule('sourceIs', 123_456_789_012)],
    });
    expect(decodeSmartCategories(encodeSmartCategories([c]))).toEqual([c]);
    // A newer build's rule kind is dropped rather than losing the whole list.
    const newer = `[{"id":"${c.id}","name":"A","rules":[{"kind":"futureRule","value":1},{"kind":"hasUnread"}],"extra":true}]`;
    const decoded = decodeSmartCategories(newer);
    expect(decoded).toHaveLength(1);
    expect(decoded[0]!.rules).toEqual([{ kind: 'hasUnread', value: 0, text: '' }]);
    expect(decoded[0]!.matchAll).toBe(true);
    expect(decoded[0]!.hidden).toBe(false);
    expect(decodeSmartCategories('not json')).toEqual([]);
  });

  it('writes hidden only when on', () => {
    const c = newSmartCategory({ name: 'A', rules: [rule('hasUnread')] });
    expect(encodeSmartCategories([c])).not.toContain('hidden');
    const off = { ...c, hidden: true };
    expect(encodeSmartCategories([off])).toContain('"hidden":true');
    expect(decodeSmartCategories(encodeSmartCategories([off]))).toEqual([off]);
  });

  it('lives in the library prefs, sanitised', () => {
    const c = newSmartCategory({ name: 'A', rules: [rule('hasUnread')] });
    const p = sanitizeLibraryPrefs({ smartCategories: [c, { name: 'no id' }, 4], hideCoveredDefault: true });
    expect(p.smartCategories).toEqual([c]);
    expect(p.hideCoveredDefault).toBe(true);
    expect(libraryDefaults.hideCoveredDefault).toBe(false);
    expect(sanitizeLibraryPrefs({ hideCoveredDefault: 'yes' }).hideCoveredDefault).toBe(false);
  });
});

describe('hide a covered Default', () => {
  it('follows the rule', () => {
    // Off: unchanged.
    expect(hidesDefault(false, [1, 2], [[1, 2]])).toBe(false);
    // On, all covered: hidden.
    expect(hidesDefault(true, [1, 2], [[1], [2, 3]])).toBe(true);
    // On, one uncovered: shown.
    expect(hidesDefault(true, [1, 2], [[1]])).toBe(false);
    // On, no visible smart categories: shown.
    expect(hidesDefault(true, [1], [])).toBe(false);
  });

  it('counts only visible smart categories with rules', () => {
    const items = [item(1, { unread: 12 }), item(2, { unread: 0, categories: [7] }), item(3, { unread: 11 })];
    const binge = newSmartCategory({ name: 'Binge', rules: [rule('unreadAtLeast', 10)] });
    expect(defaultCovered(true, items, [binge], ctx)).toBe(true);
    expect(defaultCovered(false, items, [binge], ctx)).toBe(false);
    // Hidden smart categories don't count.
    expect(defaultCovered(true, items, [{ ...binge, hidden: true }], ctx)).toBe(false);
    // Nor do ones without rules.
    expect(defaultCovered(true, items, [{ ...binge, rules: [] }], ctx)).toBe(false);
    // A title in Default that no smart category shows keeps Default.
    expect(defaultCovered(true, [...items, item(4, { unread: 1 })], [binge], ctx)).toBe(false);
  });
});
