import { describe, expect, it } from 'vitest';
import { seasonCards, seasonLabel, seasonOrder, startSeason } from './seasons';

const eps = (...seasons: number[]) => seasons.map((season) => ({ season, seen: false }));

describe('seasons', () => {
  it('orders seasons with Specials last, and makes no row for one season or none', () => {
    expect(seasonOrder(eps(0, 2, 1, 2, 0, 3))).toEqual([1, 2, 3, 0]);
    expect(seasonOrder(eps(1, 0))).toEqual([1, 0]);
    expect(seasonOrder(eps(1, 1, 1))).toEqual([]);
    expect(seasonOrder(eps(-1, -1))).toEqual([]);
  });

  it('labels seasons by their own name when known', () => {
    expect(seasonLabel(0)).toBe('Specials');
    expect(seasonLabel(2)).toBe('Season 2');
    expect(seasonLabel(2, { number: 2, name: 'The Return', posterUrl: null })).toBe('The Return');
  });

  it('builds cards with the season poster, else the show poster, and episode counts', () => {
    const cards = seasonCards(eps(1, 1, 2, 0), [{ number: 2, name: null, posterUrl: 's2.jpg' }], 'show.jpg');
    expect(cards).toEqual([
      { number: 1, label: 'Season 1', posterUrl: 'show.jpg', count: 2 },
      { number: 2, label: 'Season 2', posterUrl: 's2.jpg', count: 1 },
      { number: 0, label: 'Specials', posterUrl: 'show.jpg', count: 1 },
    ]);
  });

  it('opens on the first season with something unwatched, never on Specials first', () => {
    const list = [
      { season: 0, seen: false },
      { season: 1, seen: true },
      { season: 2, seen: false },
    ];
    expect(startSeason(list, [1, 2, 0])).toBe(2);
    expect(
      startSeason(
        [
          { season: 0, seen: false },
          { season: 1, seen: true },
        ],
        [1, 0],
      ),
    ).toBe(1);
    expect(startSeason([], [])).toBeNull();
  });
});
