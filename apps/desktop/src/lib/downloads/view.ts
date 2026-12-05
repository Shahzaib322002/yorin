/** How the Downloads screen sorts, groups and filters the queue (pure, so it is tested without the core). */

export type DownloadType = 'movie' | 'tv' | 'anime' | 'manga';
export type DownloadFilter = 'all' | DownloadType;

type Item = {
  id: number;
  kind: string;
  mode: string;
  ownerId: number;
  targetId: number;
  title: string;
  label: string;
  state: string;
  bytes: number | null;
  quality: string | null;
  cover: string | null;
  finishedAt: number | null;
};

export const downloadTypes: { id: DownloadType; label: string; plural: string; icon: string }[] = [
  { id: 'movie', label: 'Movie', plural: 'Movies', icon: 'film' },
  { id: 'tv', label: 'TV show', plural: 'TV', icon: 'tv' },
  { id: 'anime', label: 'Anime', plural: 'Anime', icon: 'anime' },
  { id: 'manga', label: 'Manga', plural: 'Manga', icon: 'manga' },
];

/**
 * One colour per type, distinct in light and dark (the poster accents, except manga: its accent follows the theme
 * and would match Movies in dark).
 */
export const typeAccent: Record<DownloadType, string> = {
  movie: '#E5B045',
  tv: 'var(--sys-purple)',
  anime: '#FF2D55',
  manga: 'var(--sys-indigo)',
};

export const typeInfo = (t: DownloadType) => downloadTypes.find((x) => x.id === t)!;

/** The item's type from its kind and mode: chapters are manga; episodes say movie, tv or anime (TV if unknown). */
export function typeOf(d: Pick<Item, 'kind' | 'mode'>): DownloadType {
  if (d.kind === 'chapter' || d.mode === 'manga') return 'manga';
  if (d.mode === 'movie' || d.mode === 'anime' || d.mode === 'tv') return d.mode;
  return 'tv';
}

export function matches(d: Pick<Item, 'kind' | 'mode'>, filter: DownloadFilter): boolean {
  return filter === 'all' || typeOf(d) === filter;
}

/** Items per type, plus `all`. */
export function countByType(items: readonly Pick<Item, 'kind' | 'mode'>[]): Record<DownloadFilter, number> {
  const out: Record<DownloadFilter, number> = { all: items.length, movie: 0, tv: 0, anime: 0, manga: 0 };
  for (const d of items) out[typeOf(d)]++;
  return out;
}

export type TitleGroup<T extends Item> = {
  key: string;
  type: DownloadType;
  kind: string;
  mode: string;
  ownerId: number;
  title: string;
  cover: string | null;
  items: T[];
  bytes: number;
  /** The newest `finishedAt` (groups sort by it, newest first). */
  latest: number;
  /** One quality for all items, else null. */
  quality: string | null;
};

const natural = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });

/** Finished downloads per title, newest first; each title's items in reading / watching order. */
export function groupByTitle<T extends Item>(items: readonly T[]): TitleGroup<T>[] {
  const map = new Map<string, TitleGroup<T>>();
  for (const d of items) {
    const key = `${d.kind}:${d.ownerId}`;
    let g = map.get(key);
    if (!g) {
      g = {
        key,
        type: typeOf(d),
        kind: d.kind,
        mode: d.mode,
        ownerId: d.ownerId,
        title: d.title,
        cover: d.cover,
        items: [],
        bytes: 0,
        latest: 0,
        quality: d.quality,
      };
      map.set(key, g);
    }
    g.items.push(d);
    g.bytes += d.bytes ?? 0;
    g.latest = Math.max(g.latest, d.finishedAt ?? 0);
    g.cover ??= d.cover;
    if (g.quality !== d.quality) g.quality = null;
  }
  const groups = [...map.values()];
  for (const g of groups)
    g.items.sort((a, b) => natural.compare(a.label, b.label) || a.targetId - b.targetId);
  return groups.sort((a, b) => b.latest - a.latest || natural.compare(a.title, b.title));
}

/** "12 episodes", "1 chapter", "Movie". */
export function countLabel(type: DownloadType, n: number): string {
  if (type === 'movie') return n === 1 ? 'Movie' : `${n} files`;
  const word = type === 'manga' ? 'chapter' : 'episode';
  return `${n} ${word}${n === 1 ? '' : 's'}`;
}

/** "3.4 MB/s". */
export function formatSpeed(bytesPerSecond: number): string {
  const b = Math.max(0, bytesPerSecond);
  if (b >= 1e6) return `${(b / 1e6).toFixed(b >= 1e8 ? 0 : 1)} MB/s`;
  if (b >= 1e3) return `${Math.round(b / 1e3)} KB/s`;
  return `${Math.round(b)} B/s`;
}

/** "40 s left", "12 min left", "1 h 5 min left"; null when unknown. */
export function formatEta(
  remainingBytes: number | null,
  bytesPerSecond: number | null | undefined,
): string | null {
  if (remainingBytes == null || !bytesPerSecond || bytesPerSecond <= 0 || remainingBytes <= 0) return null;
  const s = Math.round(remainingBytes / bytesPerSecond);
  if (s < 60) return `${Math.max(1, s)} s left`;
  const m = Math.round(s / 60);
  if (m < 60) return `${m} min left`;
  const h = Math.floor(m / 60);
  return `${h} h${m % 60 ? ` ${m % 60} min` : ''} left`;
}

/**
 * The download speed of each transfer from its byte counts over time (an exponential moving average, so one late
 * tick doesn't swing it). Samples closer than 200 ms are merged.
 */
export class SpeedMeter {
  #last = new Map<number, { bytes: number; at: number }>();
  #speed = new Map<number, number>();

  sample(id: number, bytes: number, at: number): number | undefined {
    const prev = this.#last.get(id);
    if (!prev || bytes < prev.bytes) {
      this.#last.set(id, { bytes, at });
      this.#speed.delete(id);
      return undefined;
    }
    const dt = (at - prev.at) / 1000;
    if (dt < 0.2) return this.#speed.get(id);
    const now = (bytes - prev.bytes) / dt;
    const old = this.#speed.get(id);
    const next = old === undefined ? now : old * 0.7 + now * 0.3;
    this.#speed.set(id, next);
    this.#last.set(id, { bytes, at });
    return next;
  }

  get(id: number): number | undefined {
    return this.#speed.get(id);
  }

  forget(id: number) {
    this.#last.delete(id);
    this.#speed.delete(id);
  }
}

const FILTER_KEY = 'pref_downloads_filter';
const filters: DownloadFilter[] = ['all', 'movie', 'tv', 'anime', 'manga'];

/** The remembered type filter (a per-viewer convenience in localStorage). */
export function loadFilter(): DownloadFilter {
  try {
    const v = localStorage.getItem(FILTER_KEY) as DownloadFilter | null;
    return v && filters.includes(v) ? v : 'all';
  } catch {
    return 'all';
  }
}

export function saveFilter(f: DownloadFilter) {
  try {
    if (f === 'all') localStorage.removeItem(FILTER_KEY);
    else localStorage.setItem(FILTER_KEY, f);
  } catch {
    /* private window */
  }
}
