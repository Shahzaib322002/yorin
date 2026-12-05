import { describe, expect, it } from 'vitest';
import {
  countByType,
  countLabel,
  formatEta,
  formatSpeed,
  groupByTitle,
  matches,
  SpeedMeter,
  typeOf,
} from './view';

const it_ = (p: Partial<Parameters<typeof groupByTitle>[0][number]>) => ({
  id: 1,
  kind: 'episode',
  mode: 'anime',
  ownerId: 1,
  targetId: 1,
  title: 'T',
  label: 'Episode 1',
  state: 'done',
  bytes: 10,
  quality: '1080p',
  cover: null,
  finishedAt: 0,
  ...p,
});

describe('downloads view', () => {
  it('derives the type from kind and mode', () => {
    expect(typeOf({ kind: 'chapter', mode: 'manga' })).toBe('manga');
    expect(typeOf({ kind: 'episode', mode: 'movie' })).toBe('movie');
    expect(typeOf({ kind: 'episode', mode: 'anime' })).toBe('anime');
    expect(typeOf({ kind: 'episode', mode: 'tv' })).toBe('tv');
    expect(typeOf({ kind: 'episode', mode: 'something' })).toBe('tv');
    expect(matches({ kind: 'chapter', mode: 'manga' }, 'all')).toBe(true);
    expect(matches({ kind: 'chapter', mode: 'manga' }, 'anime')).toBe(false);
  });

  it('counts per type', () => {
    const c = countByType([
      { kind: 'chapter', mode: 'manga' },
      { kind: 'episode', mode: 'movie' },
      { kind: 'episode', mode: 'anime' },
      { kind: 'episode', mode: 'anime' },
    ]);
    expect(c).toEqual({ all: 4, movie: 1, tv: 0, anime: 2, manga: 1 });
  });

  it('groups per title, newest first, items in natural order', () => {
    const g = groupByTitle([
      it_({ id: 1, ownerId: 1, label: 'Episode 10', finishedAt: 5 }),
      it_({ id: 2, ownerId: 1, label: 'Episode 2', finishedAt: 1, quality: '720p' }),
      it_({ id: 3, ownerId: 2, kind: 'chapter', mode: 'manga', label: 'Chapter 1', finishedAt: 9 }),
    ]);
    expect(g.map((x) => x.ownerId)).toEqual([2, 1]);
    expect(g[1]!.items.map((x) => x.label)).toEqual(['Episode 2', 'Episode 10']);
    expect(g[1]!.bytes).toBe(20);
    expect(g[1]!.quality).toBeNull();
    expect(g[0]!.type).toBe('manga');
  });

  it('labels counts, speed and time left', () => {
    expect(countLabel('manga', 1)).toBe('1 chapter');
    expect(countLabel('tv', 3)).toBe('3 episodes');
    expect(countLabel('movie', 1)).toBe('Movie');
    expect(formatSpeed(4.2e6)).toBe('4.2 MB/s');
    expect(formatSpeed(800e3)).toBe('800 KB/s');
    expect(formatEta(100e6, 2e6)).toBe('50 s left');
    expect(formatEta(600e6, 1e6)).toBe('10 min left');
    expect(formatEta(4e9, 1e6)).toBe('1 h 7 min left');
    expect(formatEta(null, 1e6)).toBeNull();
    expect(formatEta(10, 0)).toBeNull();
  });

  it('measures speed from byte counts', () => {
    const m = new SpeedMeter();
    expect(m.sample(1, 0, 0)).toBeUndefined();
    expect(m.sample(1, 1e6, 1000)).toBe(1e6);
    expect(m.sample(1, 1.1e6, 1100)).toBe(1e6); // too close: unchanged
    expect(m.sample(1, 4e6, 2000)).toBeCloseTo(1e6 * 0.7 + 3e6 * 0.3);
    expect(m.sample(1, 0, 3000)).toBeUndefined(); // restarted
  });
});
