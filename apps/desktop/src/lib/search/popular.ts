import type { MediaHomeRow } from '$lib/media/types';
import { scopeTypes, type SearchScope } from './grouping';

/**
 * The rows under recent searches before anything is typed, like Stremio: popular movies and TV shows from the
 * installed Stremio catalogs (Cinemeta's "Popular" first) and popular anime from AniList (trending).
 */
export type PopularKind = 'movie' | 'tv' | 'anime';

export const popularKinds: { id: PopularKind; label: string }[] = [
  { id: 'movie', label: 'Popular movies' },
  { id: 'tv', label: 'Popular TV shows' },
  { id: 'anime', label: 'Popular anime' },
];

export function parsePopular(raw: string | null | undefined): PopularKind | null {
  return popularKinds.some((k) => k.id === raw) ? (raw as PopularKind) : null;
}

/** The popular rows a scope shows, among the enabled modes. */
export function popularFor(scope: SearchScope, enabled: { movies: boolean; anime: boolean }): PopularKind[] {
  const s = scopeTypes(scope);
  return popularKinds
    .map((k) => k.id)
    .filter((k) => (k === 'anime' ? s.anime && enabled.anime : s[k] && enabled.movies));
}

/** `catalog:<add-on id>/<type>/<catalog id>` → its parts, or null for another row. */
export function catalogParts(rowId: string): { addon: string; type: string; id: string } | null {
  if (!rowId.startsWith('catalog:')) return null;
  const [addon, type, ...rest] = rowId.slice('catalog:'.length).split('/');
  if (!addon || !type || !rest.length) return null;
  return { addon, type, id: rest.join('/') };
}

/**
 * The catalog row behind "Popular movies" / "Popular TV shows": Cinemeta's `top` (its "Popular"), else any add-on's
 * `top` or a row named Popular, else the first catalog of that type.
 */
export function pickCatalog(rows: MediaHomeRow[], kind: 'movie' | 'tv'): MediaHomeRow | null {
  const type = kind === 'movie' ? 'movie' : 'series';
  const ofType = rows.filter((r) => catalogParts(r.id)?.type === type && r.items.length);
  return (
    ofType.find((r) => {
      const p = catalogParts(r.id)!;
      return p.id === 'top' && p.addon.includes('cinemeta');
    }) ??
    ofType.find((r) => catalogParts(r.id)!.id === 'top' || /popular/i.test(r.title)) ??
    ofType[0] ??
    null
  );
}
