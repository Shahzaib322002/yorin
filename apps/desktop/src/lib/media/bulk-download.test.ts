import { describe, expect, it } from 'vitest';
import { bulkEpisodes, selectedInOrder } from './bulk-download';
import type { Episode } from './types';

const NOW = 1_800_000_000_000;

function ep(id: number, season: number, number: number, extra: Partial<Episode> = {}): Episode {
  return {
    id,
    mediaId: 1,
    url: `e${id}`,
    name: `Episode ${number}`,
    number,
    season,
    seen: false,
    bookmark: false,
    filler: false,
    positionMs: 0,
    durationMs: 0,
    summary: null,
    previewUrl: null,
    dateUpload: 0,
    rating: null,
    ...extra,
  };
}

// S1E1–E8 (E1–E3 watched), S2E1–E8, one special, one S2 episode airing later; listed newest first.
const show: Episode[] = [
  ...Array.from({ length: 8 }, (_, i) => ep(100 + i, 1, i + 1, { seen: i < 3 })),
  ...Array.from({ length: 8 }, (_, i) => ep(200 + i, 2, i + 1)),
  ep(300, 0, 1),
  ep(299, 2, 9, { dateUpload: NOW + 86_400_000 }),
].reverse();
const none = () => false;
const ids = (list: Episode[]) => list.map((e) => e.id);

describe('bulkEpisodes', () => {
  it('next 5 starts after the last watched episode, in order', () => {
    expect(ids(bulkEpisodes(show, 'next5', none, NOW))).toEqual([103, 104, 105, 106, 107]);
  });

  it('next 10 runs into the next season', () => {
    expect(ids(bulkEpisodes(show, 'next10', none, NOW))).toEqual([
      103, 104, 105, 106, 107, 200, 201, 202, 203, 204,
    ]);
  });

  it('skips episodes already downloaded or queued and fills up to N', () => {
    const has = (id: number) => id === 104 || id === 105;
    expect(ids(bulkEpisodes(show, 'next5', has, NOW))).toEqual([103, 106, 107, 200, 201]);
  });

  it('next N skips an unwatched episode before the last watched one', () => {
    const gap = show.map((e) => (e.id === 101 ? { ...e, seen: false } : e));
    expect(ids(bulkEpisodes(gap, 'next5', none, NOW))[0]).toBe(103);
  });

  it('all unwatched includes earlier gaps but no specials or unaired episodes', () => {
    const gap = show.map((e) => (e.id === 101 ? { ...e, seen: false } : e));
    const out = ids(bulkEpisodes(gap, 'unwatched', none, NOW));
    expect(out[0]).toBe(101);
    expect(out).toHaveLength(14);
    expect(out).not.toContain(300);
    expect(out).not.toContain(299);
  });

  it('all takes watched episodes and specials (last), never unaired ones', () => {
    const out = ids(bulkEpisodes(show, 'all', none, NOW));
    expect(out).toHaveLength(17);
    expect(out[0]).toBe(100);
    expect(out.at(-1)).toBe(300);
    expect(out).not.toContain(299);
  });

  it('a fully watched show has no next episodes', () => {
    const done = show.map((e) => ({ ...e, seen: true }));
    expect(bulkEpisodes(done, 'next5', none, NOW)).toEqual([]);
    expect(bulkEpisodes(done, 'unwatched', none, NOW)).toEqual([]);
  });

  it('anime without seasons (season 1 or unknown numbers) works the same', () => {
    const anime = [ep(1, 1, 1, { seen: true }), ep(2, 1, 2), ep(3, 1, 3)];
    expect(ids(bulkEpisodes(anime, 'next5', none, NOW))).toEqual([2, 3]);
  });
});

describe('selectedInOrder', () => {
  it('queues a selection in watching order whatever the list order', () => {
    expect(ids(selectedInOrder(show, [201, 103, 300, 200]))).toEqual([103, 200, 201, 300]);
  });
});
