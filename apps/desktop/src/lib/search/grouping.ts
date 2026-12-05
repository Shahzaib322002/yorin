import type { MangaCard as SourceManga } from '$lib/api/types';
import type { MediaCard, MediaHomeRow, MediaKind } from '$lib/media/types';

/**
 * Global search, split by type like Stremio: "In your library" first, then Movies, TV shows, Anime and Manga.
 * Pure: the store feeds it provider rows as they arrive and renders what comes back.
 */
export type SearchType = 'movie' | 'tv' | 'anime' | 'manga';

export const searchTypes: { id: SearchType; label: string; icon: string }[] = [
  { id: 'movie', label: 'Movies', icon: 'film' },
  { id: 'tv', label: 'TV shows', icon: 'tv' },
  { id: 'anime', label: 'Anime', icon: 'anime' },
  { id: 'manga', label: 'Manga', icon: 'manga' },
];

/**
 * Where a search was started. A section's search keeps to its types (Movies & TV: movies and TV shows; Anime: anime;
 * Manga: manga), "In your library" too; `all` is the global search (Search page, ⌘K).
 */
export type SearchScope = 'all' | 'movies' | 'anime' | 'manga';

export const searchScopes: SearchScope[] = ['all', 'movies', 'anime', 'manga'];

export function parseScope(raw: string | null | undefined): SearchScope {
  return searchScopes.includes(raw as SearchScope) ? (raw as SearchScope) : 'all';
}

/** The types a scope shows, before the enabled modes are applied. */
export function scopeTypes(scope: SearchScope): Record<SearchType, boolean> {
  return {
    movie: scope === 'all' || scope === 'movies',
    tv: scope === 'all' || scope === 'movies',
    anime: scope === 'all' || scope === 'anime',
    manga: scope === 'all' || scope === 'manga',
  };
}

/** The scope's types that are also enabled (modes the user turned off stay off). */
export function scopedTypes(
  scope: SearchScope,
  enabled: Record<SearchType, boolean>,
): Record<SearchType, boolean> {
  const s = scopeTypes(scope);
  return {
    movie: s.movie && enabled.movie,
    tv: s.tv && enabled.tv,
    anime: s.anime && enabled.anime,
    manga: s.manga && enabled.manga,
  };
}

/** One poster in a section: a media card, a source manga, or a library title. */
export type SearchHit =
  | {
      type: 'media';
      key: string;
      kind: MediaKind;
      title: string;
      thumb: string | null;
      caption: string | null;
      card: MediaCard;
    }
  | {
      type: 'manga';
      key: string;
      title: string;
      thumb: string | null;
      caption: string | null;
      manga: SourceManga;
    }
  | {
      type: 'library';
      key: string;
      /** `manga` or a media kind. */
      kind: SearchType;
      title: string;
      thumb: string | null;
      caption: string | null;
      href: string;
    };

export type SearchSection = { id: 'library' | SearchType; label: string; hits: SearchHit[] };

/** Lower-case, accents and punctuation gone, `the`/`a` prefixes kept: for "same title" checks only. */
export function normTitle(s: string): string {
  return s
    .normalize('NFKD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim();
}

/**
 * Round-robin over provider rows (each already in relevance order), so every provider's best matches surface
 * before anyone's tenth. Duplicates (same provider + url, or the same title and year from another provider)
 * keep the first copy; a copy already in the library wins over one that is not.
 */
export function interleave<T>(rows: T[][], key: (t: T) => string): T[] {
  const out: T[] = [];
  const seen = new Set<string>();
  const longest = Math.max(0, ...rows.map((r) => r.length));
  for (let i = 0; i < longest; i++) {
    for (const r of rows) {
      const t = r[i];
      if (t === undefined) continue;
      const k = key(t);
      if (seen.has(k)) continue;
      seen.add(k);
      out.push(t);
    }
  }
  return out;
}

const mediaKey = (c: MediaCard) => `${c.kind}:${normTitle(c.title)}:${c.year ?? ''}`;

/** Media rows from the anime and Movies & TV providers, split by the card's own kind. */
export function splitMedia(rows: MediaHomeRow[]): Record<'movie' | 'tv' | 'anime', MediaCard[]> {
  const out = { movie: [] as MediaCard[], tv: [] as MediaCard[], anime: [] as MediaCard[] };
  // Library copies first within each provider so the dedupe keeps them.
  const ordered = rows.map((r) => r.items);
  const all = interleave(ordered, (c) => `${c.provider}|${c.url}`);
  const best = new Map<string, MediaCard>();
  for (const c of all) {
    const k = mediaKey(c);
    const prev = best.get(k);
    if (!prev) best.set(k, c);
    else if (!prev.inLibrary && c.inLibrary) best.set(k, c);
  }
  for (const c of best.values()) out[c.kind].push(c);
  return out;
}

/** Manga from every source, round-robin, one per source + url (and one per same title across sources). */
export function mergeManga(rows: SourceManga[][]): SourceManga[] {
  const byUrl = interleave(rows, (m) => `${m.sourceId}|${m.url}`);
  return interleave([byUrl], (m) => normTitle(m.title));
}

export type GroupInput = {
  library: Extract<SearchHit, { type: 'library' }>[];
  media: MediaHomeRow[];
  manga: SourceManga[][];
  /** Types the user turned off (modes) are left out. */
  enabled: Record<SearchType, boolean>;
  /** Per-section cap (the "See all" view passes Infinity). */
  limit?: number;
  /** "In your library" shown (default). Off: no library section, and library titles show under their type. */
  showLibrary?: boolean;
};

/** The sections in display order; empty ones are dropped. */
export function groupResults(input: GroupInput): SearchSection[] {
  const limit = input.limit ?? 20;
  const media = splitMedia(input.media);
  const library = input.showLibrary === false ? [] : input.library;
  const inLib = new Set(library.map((h) => `${h.kind}:${normTitle(h.title)}`));
  const sections: SearchSection[] = [];
  const lib = library.filter((h) => input.enabled[h.kind]);
  if (lib.length) sections.push({ id: 'library', label: 'In your library', hits: lib.slice(0, limit) });
  for (const t of searchTypes) {
    if (!input.enabled[t.id]) continue;
    let hits: SearchHit[];
    if (t.id === 'manga') {
      hits = mergeManga(input.manga).map((m) => ({
        type: 'manga',
        key: `manga:${m.sourceId}:${m.url}`,
        title: m.title,
        thumb: m.thumbnailUrl,
        caption: null,
        manga: m,
      }));
    } else {
      hits = media[t.id].map((c) => ({
        type: 'media',
        key: `media:${c.provider}:${c.url}`,
        kind: c.kind,
        title: c.title,
        thumb: c.thumbnailUrl,
        caption: c.caption ?? (c.year ? String(c.year) : null),
        card: c,
      }));
    }
    // A title already shown under "In your library" is not repeated below it.
    hits = hits.filter((h) => !inLib.has(`${t.id}:${normTitle(h.title)}`));
    if (hits.length) sections.push({ id: t.id, label: t.label, hits: hits.slice(0, limit) });
  }
  return sections;
}
