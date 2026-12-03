import type { Direction, ReaderChapterInfo } from './types';

/** -1 previous, 0 nothing, 1 next, in reading order. */
export type Step = -1 | 0 | 1;

/**
 * Which way a click on the paged stage turns, from its horizontal position (0…1). The outer 40% on each side
 * turn the page (direction-aware: in right-to-left reading the left side is "next"); the middle 20% is neutral,
 * so the chrome toggle and double-click zoom live there without a delayed page turn.
 */
export function clickStep(xFraction: number, dir: Direction): Step {
  if (xFraction >= 0.4 && xFraction <= 0.6) return 0;
  const right = xFraction > 0.6;
  if (dir === 'rtl') return right ? -1 : 1;
  return right ? 1 : -1;
}

/** The step a key turns in the paged viewer. Arrows follow the direction; Page keys and Space always read on. */
export function keyStep(key: string, dir: Direction, shift = false): Step {
  switch (key) {
    case 'ArrowRight':
      return dir === 'rtl' ? -1 : 1;
    case 'ArrowLeft':
      return dir === 'rtl' ? 1 : -1;
    case 'ArrowDown':
    case 'PageDown':
      return 1;
    case 'ArrowUp':
    case 'PageUp':
      return -1;
    case ' ':
      return shift ? -1 : 1;
    default:
      return 0;
  }
}

/** J2K's missing chapters warning: whole chapter numbers skipped between two chapters. */
export function missingChapters(from: ReaderChapterInfo, to: ReaderChapterInfo | null | undefined): number {
  const a = from.number ?? 0;
  const b = to?.number ?? 0;
  if (!(a > 0) || !(b > 0)) return 0;
  return Math.max(0, Math.abs(Math.floor(b) - Math.floor(a)) - 1);
}

/** "12–13 / 21" for the pages shown (0-based indices), "12 / 21" for one page. */
export function pageLabel(indices: number[], total: number): string {
  if (!indices.length) return `– / ${total}`;
  const lo = Math.min(...indices) + 1;
  const hi = Math.max(...indices) + 1;
  return `${lo === hi ? lo : `${lo}–${hi}`} / ${total}`;
}

/** "Ch. 152 Bath": the chapter number unless the name already starts with it. */
export function chapterLabel(c: Pick<ReaderChapterInfo, 'name' | 'number'>): string {
  const n = c.number;
  if (n == null || n < 0 || /^\s*(ch(apter)?\.?|vol)/i.test(c.name)) return c.name;
  const num = String(n);
  if (c.name.trim() === num || c.name.trim() === '') return `Ch. ${num}`;
  return `Ch. ${num} ${c.name}`;
}

/** Where a freshly opened chapter starts: the last page read, or the beginning for a chapter finished before. */
export function resumeIndex(chapter: ReaderChapterInfo, total: number): number {
  if (total <= 0) return 0;
  const last = Math.max(0, Math.min(total - 1, chapter.lastPageRead | 0));
  if (chapter.read && last >= total - 1) return 0;
  return last;
}
