import type { Chapter } from '$lib/api/types';

export type ChapterSort = 'source' | 'number' | 'upload';
export type ChapterFilter = {
  unread: boolean;
  bookmarked: boolean;
  /** Scanlators to hide (null scanlator is never hidden). */
  hiddenScanlators: string[];
};

export const noChapterFilter: ChapterFilter = { unread: false, bookmarked: false, hiddenScanlators: [] };

export function filterChapters(chapters: Chapter[], f: ChapterFilter): Chapter[] {
  const hidden = new Set(f.hiddenScanlators);
  return chapters.filter(
    (c) =>
      (!f.unread || !c.read) &&
      (!f.bookmarked || c.bookmark) &&
      (c.scanlator === null || !hidden.has(c.scanlator)),
  );
}

/**
 * Sorted copy. `descending` (the default view) puts the newest first: source order 0, the highest number,
 * the latest upload.
 */
export function sortChapters(chapters: Chapter[], sort: ChapterSort, descending: boolean): Chapter[] {
  const dir = descending ? 1 : -1;
  return [...chapters].sort((a, b) => {
    const d =
      sort === 'source'
        ? a.sourceOrder - b.sourceOrder
        : sort === 'number'
          ? b.chapterNumber - a.chapterNumber
          : b.dateUpload - a.dateUpload;
    return (d || a.sourceOrder - b.sourceOrder) * dir;
  });
}

export function scanlatorsOf(chapters: Chapter[]): string[] {
  return [...new Set(chapters.map((c) => c.scanlator).filter((s): s is string => !!s))].sort();
}

export type NextChapter = { chapter: Chapter; kind: 'start' | 'continue' | 'again' };

/**
 * What the primary button opens: a chapter in progress, else the first unread in reading order (oldest
 * first), else the first chapter again.
 */
export function nextToRead(chapters: Chapter[]): NextChapter | null {
  if (!chapters.length) return null;
  const reading = [...chapters].sort((a, b) => b.sourceOrder - a.sourceOrder);
  const anyRead = reading.some((c) => c.read || c.lastPageRead > 0);
  const partial = reading.find((c) => !c.read && c.lastPageRead > 0);
  if (partial) return { chapter: partial, kind: 'continue' };
  const unread = reading.find((c) => !c.read);
  if (unread) return { chapter: unread, kind: anyRead ? 'continue' : 'start' };
  return { chapter: reading[0]!, kind: 'again' };
}

/** "Page 12" for a chapter in progress. */
export function progressLabel(c: Pick<Chapter, 'read' | 'lastPageRead'>): string | null {
  return !c.read && c.lastPageRead > 0 ? `Page ${c.lastPageRead + 1}` : null;
}
