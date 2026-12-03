import { describe, expect, it, vi } from 'vitest';

vi.mock('$app/navigation', () => ({ goto: vi.fn() }));

const { modeFor } = await import('./routes');

describe('notification routes', () => {
  const all = { manga: true, anime: true, movies: true };

  it('switches to the mode a notification belongs to', () => {
    expect(modeFor({ path: '/title/anime/3', mode: 'anime' }, 'manga', all)).toBe('anime');
    expect(modeFor({ path: '/updates', mode: 'manga' }, 'movies', all)).toBe('manga');
  });

  it('stays when already there, the mode is off, or none is given', () => {
    expect(modeFor({ path: '/updates', mode: 'manga' }, 'manga', all)).toBeNull();
    expect(modeFor({ path: '/library', mode: 'movies' }, 'anime', { ...all, movies: false })).toBeNull();
    expect(modeFor({ path: '/downloads', mode: null }, 'anime', all)).toBeNull();
    expect(modeFor({ path: '/x', mode: 'books' }, 'anime', all)).toBeNull();
  });
});
