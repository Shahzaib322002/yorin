import { describe, expect, it } from 'vitest';
import {
  NO_SEASON,
  episodeProgress,
  episodeRuntime,
  openingSeason,
  panelSeasons,
  seasonEpisodes,
} from './episode-panel';

let id = 0;
const ep = (
  season: number,
  number: number,
  extra: Partial<{ seen: boolean; positionMs: number; durationMs: number }> = {},
) => ({
  id: ++id,
  season,
  number,
  seen: false,
  positionMs: 0,
  durationMs: 0,
  ...extra,
});

describe('player episode panel', () => {
  const show = [ep(2, 2), ep(0, 1), ep(1, 1), ep(2, 1), ep(1, 2)];

  it('lists seasons in order with Specials last, and counts them', () => {
    expect(panelSeasons(show)).toEqual([
      { number: 1, label: 'Season 1', count: 2 },
      { number: 2, label: 'Season 2', count: 2 },
      { number: 0, label: 'Specials', count: 1 },
    ]);
  });

  it('has no selector for one season or for absolute numbering', () => {
    expect(panelSeasons([ep(1, 1), ep(1, 2)])).toEqual([]);
    expect(panelSeasons([ep(-1, 1), ep(-1, 2), ep(-1, 3)])).toEqual([]);
  });

  it('keeps episodes without a season next to seasons as "Other"', () => {
    const mixed = [ep(1, 1), ep(-1, 7)];
    expect(panelSeasons(mixed).map((s) => s.label)).toEqual(['Season 1', 'Other']);
    expect(seasonEpisodes(mixed, NO_SEASON).map((e) => e.number)).toEqual([7]);
  });

  it("opens on the playing episode's season, else the first", () => {
    const seasons = panelSeasons(show);
    expect(openingSeason(show, show[0]!.id, seasons)).toBe(2);
    expect(openingSeason(show, show[1]!.id, seasons)).toBe(0);
    expect(openingSeason(show, -5, seasons)).toBe(1);
    expect(openingSeason(show, show[0]!.id, [])).toBeNull();
  });

  it("lists one season's episodes in order, or everything when there is no selector", () => {
    expect(seasonEpisodes(show, 2).map((e) => [e.season, e.number])).toEqual([
      [2, 1],
      [2, 2],
    ]);
    expect(seasonEpisodes(show, null).map((e) => [e.season, e.number])).toEqual([
      [1, 1],
      [1, 2],
      [2, 1],
      [2, 2],
      [0, 1],
    ]);
  });

  it('shows progress and runtime', () => {
    const half = { seen: false, positionMs: 12 * 60_000, durationMs: 24 * 60_000 };
    expect(episodeProgress(half)).toBe(0.5);
    expect(episodeRuntime(half)).toBe('12 min left');
    expect(episodeProgress({ ...half, seen: true })).toBeNull();
    expect(episodeRuntime({ ...half, seen: true })).toBe('24 min');
    expect(episodeRuntime({ seen: false, positionMs: 0, durationMs: 0 })).toBeNull();
    expect(episodeRuntime({ seen: false, positionMs: 0, durationMs: 65 * 60_000 })).toBe('1h 5m');
  });
});
