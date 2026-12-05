import type { Episode } from './types';

/** "Download…" on a show page (like manga's): the next 5 or 10 unwatched, every unwatched one, or all. */
export type BulkDownload = 'next5' | 'next10' | 'unwatched' | 'all';

export const BULK_DOWNLOADS: { key: BulkDownload; label: string }[] = [
  { key: 'next5', label: 'Next 5 episodes' },
  { key: 'next10', label: 'Next 10 episodes' },
  { key: 'unwatched', label: 'All unwatched' },
  { key: 'all', label: 'All episodes' },
];

/**
 * The episodes a bulk download queues, in watching order (season, then number). Episodes already downloaded or in
 * the queue are skipped (`has`), and so are ones that haven't aired yet (an air date after `now`). Specials (season
 * 0) only come with "All". "Next N" starts after the last watched episode, so a skipped early episode the viewer
 * never meant to watch isn't fetched first.
 */
export function bulkEpisodes(
  episodes: Episode[],
  option: BulkDownload,
  has: (id: number) => boolean,
  now: number = Date.now(),
): Episode[] {
  const aired = (e: Episode) => !(e.dateUpload > now);
  const ordered = [...episodes].filter(aired).sort((a, b) => order(a) - order(b) || a.number - b.number);
  if (option === 'all') return ordered.filter((e) => !has(e.id));
  const main = ordered.filter((e) => e.season !== 0);
  let from = 0;
  if (option !== 'unwatched') {
    const lastSeen = main.findLastIndex((e) => e.seen);
    from = lastSeen + 1;
  }
  const todo = main.slice(from).filter((e) => !e.seen && !has(e.id));
  if (option === 'next5') return todo.slice(0, 5);
  if (option === 'next10') return todo.slice(0, 10);
  return todo;
}

/** Specials (season 0) sort after the seasons, as on the season chips. */
const order = (e: Episode) => (e.season === 0 ? Number.MAX_SAFE_INTEGER : e.season);

/** The selection's episodes in watching order (the list may be sorted newest first). */
export function selectedInOrder(episodes: Episode[], ids: Iterable<number>): Episode[] {
  const set = new Set(ids);
  return episodes.filter((e) => set.has(e.id)).sort((a, b) => order(a) - order(b) || a.number - b.number);
}
