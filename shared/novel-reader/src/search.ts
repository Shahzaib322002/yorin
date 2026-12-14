/**
 * Search in a chapter: plain, case- and accent-insensitive matching inside each block's text (a match never spans
 * two blocks). Pure, so a host can run it over the chapters it fetched (desktop's "search the whole book") and get
 * the same offsets the reader marks.
 */
import type { Block } from './sanitize';

export interface Match {
  block: number;
  /** UTF-16 offsets in `Block.text` (the locator's offsets). */
  start: number;
  end: number;
}

/** Folding keeps the length of every character: lower case and accent stripped one code unit at a time. */
function fold(s: string): string {
  let out = '';
  for (const ch of s.normalize('NFC')) {
    const d = (QUOTES[ch] ?? ch).normalize('NFD');
    // Only a letter plus combining marks loses its marks (é -> e); Hangul and the like stay whole.
    const base = /^\P{M}\p{M}+$/u.test(d) ? String.fromCodePoint(d.codePointAt(0) ?? 0) : ch;
    const lower = base.toLowerCase();
    // A character that would change length (İ -> i̇) stays as it is.
    out += lower.length === ch.length ? lower : ch;
  }
  return out;
}

/** Curly quotes match straight ones (smart typography changes the text, not what a reader types). */
const QUOTES: Record<string, string> = { '\u2019': "'", '\u2018': "'", '\u201C': '"', '\u201D': '"' };

export const MIN_QUERY = 2;
export const MAX_MATCHES = 2000;

/** Every match of `query` in the blocks, in reading order. Queries shorter than `MIN_QUERY` characters match nothing. */
export function findMatches(blocks: Pick<Block, 'index' | 'tag' | 'text'>[], query: string, max = MAX_MATCHES): Match[] {
  const q = fold(query.trim().replace(/\s+/g, ' '));
  if (q.length < MIN_QUERY) return [];
  const out: Match[] = [];
  for (const b of blocks) {
    if (b.tag === 'img' || b.tag === 'hr' || !b.text) continue;
    const hay = fold(b.text);
    // `fold` keeps lengths for the characters it changes; others pass through, so offsets line up with `b.text`.
    if (hay.length !== b.text.length) continue;
    for (let i = hay.indexOf(q); i >= 0; i = hay.indexOf(q, i + q.length)) {
      out.push({ block: b.index, start: i, end: i + q.length });
      if (out.length >= max) return out;
    }
  }
  return out;
}

/** A line of context around a match: up to `around` characters each side, cut at word edges, with ellipses. */
export function snippet(text: string, start: number, end: number, around = 48): { before: string; hit: string; after: string } {
  let from = Math.max(0, start - around);
  let to = Math.min(text.length, end + around);
  if (from > 0) {
    const sp = text.indexOf(' ', from);
    if (sp >= 0 && sp < start) from = sp + 1;
  }
  if (to < text.length) {
    const sp = text.lastIndexOf(' ', to);
    if (sp > end) to = sp;
  }
  return {
    before: (from > 0 ? '…' : '') + text.slice(from, start).replace(/\s+/g, ' '),
    hit: text.slice(start, end),
    after: text.slice(end, to).replace(/\s+/g, ' ') + (to < text.length ? '…' : ''),
  };
}

/** The index of the first match at or after (block, offset), wrapping to 0; -1 when there is none. */
export function matchAtOrAfter(matches: Match[], block: number, offset: number): number {
  if (matches.length === 0) return -1;
  const i = matches.findIndex((m) => m.block > block || (m.block === block && m.end > offset));
  return i < 0 ? 0 : i;
}
