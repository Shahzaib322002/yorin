import type { ImportItem, ImportOutcome, ImportResult, TrackKind } from './types';

/** "Import from trackers": the preview's groups and toggles, and the results view (pure; `import.test.ts`). */

export type ImportGroup = 'manga' | 'anime' | 'video';

export const GROUP_LABELS: Record<ImportGroup, string> = {
  manga: 'Manga',
  anime: 'Anime',
  video: 'Movies & TV',
};

const WATCH = ['Watching', 'Plan to watch', 'Completed', 'On hold', 'Dropped'];
const BUCKETS: Record<ImportGroup, string[]> = {
  manga: ['Reading', 'Plan to read', 'Completed', 'Paused', 'Dropped'],
  anime: WATCH,
  video: WATCH,
};

export const groupOf = (kind: TrackKind): ImportGroup =>
  kind === 'manga' ? 'manga' : kind === 'anime' ? 'anime' : 'video';

/** The toggle key of a status list. */
export const listKey = (group: ImportGroup, bucket: string) => `${group}:${bucket}`;

export interface PreviewGroup {
  group: ImportGroup;
  label: string;
  total: number;
  lists: { key: string; bucket: string; count: number }[];
}

/** Counts per kind and status, in display order; empty groups and lists are left out. */
export function previewGroups(items: ImportItem[]): PreviewGroup[] {
  const counts = new Map<string, number>();
  for (const i of items) {
    const k = listKey(groupOf(i.kind), i.bucket);
    counts.set(k, (counts.get(k) ?? 0) + 1);
  }
  return (Object.keys(BUCKETS) as ImportGroup[])
    .map((group) => {
      const known = BUCKETS[group];
      const extra = [...counts.keys()]
        .filter((k) => k.startsWith(`${group}:`))
        .map((k) => k.slice(group.length + 1))
        .filter((b) => !known.includes(b));
      const lists = [...known, ...extra]
        .map((bucket) => ({
          key: listKey(group, bucket),
          bucket,
          count: counts.get(listKey(group, bucket)) ?? 0,
        }))
        .filter((l) => l.count > 0);
      return { group, label: GROUP_LABELS[group], total: lists.reduce((n, l) => n + l.count, 0), lists };
    })
    .filter((g) => g.total > 0);
}

/** The items whose status list is switched on. */
export const selectedItems = (items: ImportItem[], on: Set<string>) =>
  items.filter((i) => on.has(listKey(groupOf(i.kind), i.bucket)));

/** Every list on, except Dropped (rarely wanted back in the library). */
export const defaultLists = (groups: PreviewGroup[]) =>
  new Set(groups.flatMap((g) => g.lists.filter((l) => l.bucket !== 'Dropped').map((l) => l.key)));

export const OUTCOMES: { outcome: ImportOutcome; label: string }[] = [
  { outcome: 'added', label: 'Added' },
  { outcome: 'linked', label: 'Linked' },
  { outcome: 'notFound', label: 'Not found' },
];

export const byOutcome = (results: ImportResult[], outcome: ImportOutcome) =>
  results.filter((r) => r.outcome === outcome);

/** Where "Search" goes for a title that wasn't found: a search of that section. */
export function searchHref(r: Pick<ImportResult, 'title' | 'kind'>): string {
  const scope = r.kind === 'manga' ? 'manga' : r.kind === 'anime' ? 'anime' : 'movies';
  return `/search?q=${encodeURIComponent(r.title)}&scope=${scope}`;
}
