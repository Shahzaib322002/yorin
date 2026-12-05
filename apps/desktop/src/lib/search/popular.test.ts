import { describe, expect, it } from 'vitest';
import type { MediaCard, MediaHomeRow } from '$lib/media/types';
import { groupResults, parseScope, scopedTypes, type SearchHit } from './grouping';
import { catalogParts, parsePopular, pickCatalog, popularFor } from './popular';

const card = (title: string, kind: MediaCard['kind']): MediaCard => ({
  provider: 'stremio',
  url: `${kind}/${title}`,
  title,
  kind,
  thumbnailUrl: null,
  year: 2010,
  mediaId: null,
  inLibrary: false,
  caption: null,
});
const row = (id: string, title = id, items = [card('x', 'movie')]): MediaHomeRow => ({
  id,
  title,
  caption: null,
  items,
});
const all = { movie: true, tv: true, anime: true, manga: true };

describe('search scope', () => {
  it('parses the scope and falls back to all', () => {
    expect(parseScope('anime')).toBe('anime');
    expect(parseScope('nope')).toBe('all');
    expect(parseScope(null)).toBe('all');
  });

  it('keeps a section to its types, and off modes stay off', () => {
    expect(scopedTypes('movies', all)).toEqual({ movie: true, tv: true, anime: false, manga: false });
    expect(scopedTypes('anime', all)).toEqual({ movie: false, tv: false, anime: true, manga: false });
    expect(scopedTypes('manga', all)).toEqual({ movie: false, tv: false, anime: false, manga: true });
    expect(scopedTypes('all', { ...all, manga: false }).manga).toBe(false);
  });

  it('filters "In your library" by the scope too', () => {
    const lib = (title: string, kind: 'movie' | 'tv' | 'anime' | 'manga') =>
      ({
        type: 'library',
        key: `${kind}:${title}`,
        kind,
        title,
        thumb: null,
        caption: null,
        href: '',
      }) as Extract<SearchHit, { type: 'library' }>;
    const sections = groupResults({
      library: [lib('Up', 'movie'), lib('Frieren', 'anime'), lib('Berserk', 'manga')],
      media: [row('m', 'm', [card('Heat', 'movie'), card('Naruto', 'anime')])],
      manga: [],
      enabled: scopedTypes('movies', all),
    });
    expect(sections.map((s) => s.id)).toEqual(['library', 'movie']);
    expect(sections[0]!.hits.map((h) => h.title)).toEqual(['Up']);
  });
});

describe('popular rows', () => {
  it('shows the rows of the scope among enabled modes', () => {
    expect(popularFor('all', { movies: true, anime: true })).toEqual(['movie', 'tv', 'anime']);
    expect(popularFor('movies', { movies: true, anime: true })).toEqual(['movie', 'tv']);
    expect(popularFor('anime', { movies: true, anime: true })).toEqual(['anime']);
    expect(popularFor('manga', { movies: true, anime: true })).toEqual([]);
    expect(popularFor('all', { movies: false, anime: true })).toEqual(['anime']);
    expect(parsePopular('tv')).toBe('tv');
    expect(parsePopular('x')).toBeNull();
  });

  it('reads catalog row ids', () => {
    expect(catalogParts('catalog:com.linvo.cinemeta/movie/top')).toEqual({
      addon: 'com.linvo.cinemeta',
      type: 'movie',
      id: 'top',
    });
    expect(catalogParts('catalog:a/series/x/y')?.id).toBe('x/y');
    expect(catalogParts('latest')).toBeNull();
  });

  it("picks Cinemeta's Popular first, else another top or Popular row, else the first of the type", () => {
    const rows = [
      row('catalog:other/movie/new'),
      row('catalog:other/movie/top'),
      row('catalog:com.linvo.cinemeta/movie/year'),
      row('catalog:com.linvo.cinemeta/movie/top'),
      row('catalog:other/series/hot', 'Popular shows'),
      row('catalog:other/series/new'),
    ];
    expect(pickCatalog(rows, 'movie')?.id).toBe('catalog:com.linvo.cinemeta/movie/top');
    expect(pickCatalog(rows, 'tv')?.id).toBe('catalog:other/series/hot');
    expect(pickCatalog([row('catalog:a/series/one')], 'tv')?.id).toBe('catalog:a/series/one');
    expect(pickCatalog([row('catalog:a/series/one', 'x', [])], 'tv')).toBeNull();
    expect(pickCatalog(rows.slice(0, 1), 'tv')).toBeNull();
  });
});
