import { describe, expect, it } from 'vitest';
import { byOutcome, defaultLists, groupOf, previewGroups, searchHref, selectedItems } from './import';
import type { ImportItem, ImportResult, TrackKind } from './types';

const item = (kind: TrackKind, bucket: string, title = 'T'): ImportItem => ({
  key: `${kind}:${bucket}:${title}`,
  kind,
  bucket,
  title,
  names: [title],
  coverUrl: null,
  progress: 0,
  ids: [],
  links: [],
});

describe('import from trackers', () => {
  const items = [
    item('manga', 'Completed'),
    item('manga', 'Reading'),
    item('manga', 'Reading', 'U'),
    item('anime', 'Dropped'),
    item('movie', 'Completed'),
    item('tv', 'Watching'),
  ];

  it('groups kinds', () => {
    expect([groupOf('manga'), groupOf('anime'), groupOf('tv'), groupOf('movie')]).toEqual([
      'manga',
      'anime',
      'video',
      'video',
    ]);
  });

  it('counts per kind and status in display order', () => {
    const g = previewGroups(items);
    expect(g.map((x) => [x.label, x.total])).toEqual([
      ['Manga', 3],
      ['Anime', 1],
      ['Movies & TV', 2],
    ]);
    expect(g[0]!.lists.map((l) => [l.bucket, l.count])).toEqual([
      ['Reading', 2],
      ['Completed', 1],
    ]);
    expect(g[2]!.lists.map((l) => l.bucket)).toEqual(['Watching', 'Completed']);
  });

  it('switches lists on except Dropped, and filters by them', () => {
    const on = defaultLists(previewGroups(items));
    expect(on.has('anime:Dropped')).toBe(false);
    expect(selectedItems(items, on)).toHaveLength(5);
    on.delete('manga:Reading');
    expect(selectedItems(items, on).map((i) => i.title)).toEqual(['T', 'T', 'T']);
  });

  it('splits results and builds the search link', () => {
    const r = (outcome: ImportResult['outcome']): ImportResult => ({
      key: outcome,
      title: 'Dune: Part Two',
      kind: 'movie',
      outcome,
      owner: null,
      localId: null,
    });
    expect(byOutcome([r('added'), r('notFound'), r('added')], 'added')).toHaveLength(2);
    expect(searchHref(r('notFound'))).toBe('/search?q=Dune%3A%20Part%20Two&scope=movies');
    expect(searchHref({ title: 'A', kind: 'manga' })).toBe('/search?q=A&scope=manga');
  });
});
