import { describe, expect, it } from 'vitest';
import { fuzzyFilter, fuzzyScore } from './fuzzy';

describe('fuzzy search', () => {
  it('requires characters in order', () => {
    expect(fuzzyScore('frn', 'Frieren')).not.toBeNull();
    expect(fuzzyScore('nrf', 'Frieren')).toBeNull();
  });

  it('ranks exact, prefix, word start and substring above scattered matches', () => {
    const items = ['Delicious in Dungeon', 'Dandadan', 'Dune: Part Two', 'Drive My Car'];
    expect(fuzzyFilter(items, 'dan', (s) => s)[0]).toBe('Dandadan');
    expect(fuzzyFilter(items, 'dune', (s) => s)[0]).toBe('Dune: Part Two');
    expect(fuzzyFilter(items, 'dmc', (s) => s)[0]).toBe('Drive My Car');
  });

  it('returns everything for an empty query', () => {
    expect(fuzzyFilter([1, 2, 3], '  ', String)).toEqual([1, 2, 3]);
  });
});
