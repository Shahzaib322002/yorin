import { describe, expect, it } from 'vitest';
import type { MangaCard as SourceManga } from '$lib/api/types';
import type { MediaCard, MediaHomeRow } from '$lib/media/types';
import { groupResults, interleave, mergeManga, normTitle, splitMedia, type SearchHit } from './grouping';
import { addQuery, parseHistory, removeQuery } from './history';

const card = (title: string, kind: MediaCard['kind'], extra: Partial<MediaCard> = {}): MediaCard => ({
  provider: 'stremio',
  url: `${kind}/${title}`,
  title,
  kind,
  thumbnailUrl: null,
  year: 2010,
  mediaId: null,
  inLibrary: false,
  caption: null,
  ...extra,
});
const row = (id: string, items: MediaCard[]): MediaHomeRow => ({ id, title: id, caption: null, items });
const manga = (sourceId: string, title: string): SourceManga => ({
  id: Math.floor(Math.random() * 1e9),
  sourceId,
  url: `/m/${title}`,
  title,
  thumbnailUrl: null,
  inLibrary: false,
});
const all = { movie: true, tv: true, anime: true, manga: true };

describe('search grouping', () => {
  it('normalises titles for duplicate checks', () => {
    expect(normTitle('  Pokémon: The Movie!! ')).toBe('pokemon the movie');
  });

  it('interleaves providers round-robin and drops duplicate keys', () => {
    expect(interleave([['a1', 'a2', 'a3'], ['b1', 'a1'], ['c1']], (x) => x)).toEqual([
      'a1',
      'b1',
      'c1',
      'a2',
      'a3',
    ]);
  });

  it('splits media rows by kind and keeps the library copy of a duplicate', () => {
    const split = splitMedia([
      row('cinemeta', [card('Inception', 'movie'), card('Breaking Bad', 'tv')]),
      row('addon', [card('Inception', 'movie', { provider: 'addon', inLibrary: true, mediaId: 4 })]),
      row('anime', [card('Frieren', 'anime')]),
    ]);
    expect(split.movie).toHaveLength(1);
    expect(split.movie[0]!.inLibrary).toBe(true);
    expect(split.tv.map((c) => c.title)).toEqual(['Breaking Bad']);
    expect(split.anime.map((c) => c.title)).toEqual(['Frieren']);
  });

  it('merges manga sources and drops the same title from another source', () => {
    const merged = mergeManga([
      [manga('1', 'Berserk'), manga('1', 'Berserk of Gluttony')],
      [manga('2', 'berserk'), manga('2', 'Vagabond')],
    ]);
    expect(merged.map((m) => m.title)).toEqual(['Berserk', 'Berserk of Gluttony', 'Vagabond']);
  });

  it('orders sections library first, then Movies, TV shows, Anime, Manga; skips empty and disabled ones', () => {
    const lib: Extract<SearchHit, { type: 'library' }>[] = [
      {
        type: 'library',
        key: 'lib:movie:1',
        kind: 'movie',
        title: 'Inception',
        thumb: null,
        caption: null,
        href: '/title/movie/1',
      },
    ];
    const sections = groupResults({
      library: lib,
      media: [
        row('c', [card('Inception', 'movie'), card('Interstellar', 'movie'), card('Frieren', 'anime')]),
      ],
      manga: [[manga('1', 'Inception Manga')]],
      enabled: { ...all, anime: false },
    });
    expect(sections.map((s) => s.id)).toEqual(['library', 'movie', 'manga']);
    // Inception is already under "In your library".
    expect(sections[1]!.hits.map((h) => h.title)).toEqual(['Interstellar']);

    // Library results turned off: no library section, and Inception shows under Movies again.
    const off = groupResults({
      library: lib,
      media: [row('c', [card('Inception', 'movie'), card('Interstellar', 'movie')])],
      manga: [],
      enabled: all,
      showLibrary: false,
    });
    expect(off.map((s) => s.id)).toEqual(['movie']);
    expect(off[0]!.hits.map((h) => h.title)).toEqual(['Inception', 'Interstellar']);
  });

  it('caps each section', () => {
    const many = Array.from({ length: 30 }, (_, i) => card(`Movie ${i}`, 'movie'));
    expect(
      groupResults({ library: [], media: [row('c', many)], manga: [], enabled: all, limit: 5 })[0]!.hits,
    ).toHaveLength(5);
  });
});

describe('search history', () => {
  it('adds newest first, moves duplicates up regardless of case and spacing', () => {
    let h = addQuery([], 'Frieren');
    h = addQuery(h, 'one piece');
    h = addQuery(h, '  FRIEREN ');
    expect(h).toEqual(['FRIEREN', 'one piece']);
  });

  it('ignores blank and one-letter queries and caps the list', () => {
    expect(addQuery(['a1'], ' ')).toEqual(['a1']);
    expect(addQuery(['a1'], 'x')).toEqual(['a1']);
    const big = Array.from({ length: 25 }, (_, i) => `q${i}`).reduce(
      (l, q) => addQuery(l, q),
      [] as string[],
    );
    expect(big).toHaveLength(20);
    expect(big[0]).toBe('q24');
  });

  it('removes one', () => {
    expect(removeQuery(['Frieren', 'Bleach'], 'frieren')).toEqual(['Bleach']);
  });

  it('parses stored history defensively', () => {
    expect(parseHistory(null)).toEqual([]);
    expect(parseHistory('nope')).toEqual([]);
    expect(parseHistory('{"a":1}')).toEqual([]);
    expect(parseHistory('["Bleach", 3, "bleach", "x", " Naruto  Shippuden "]')).toEqual([
      'Bleach',
      'Naruto Shippuden',
    ]);
  });
});
