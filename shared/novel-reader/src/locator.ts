/**
 * Reading position: {chapter, block, offset, progression}.
 *
 * The first half is pure arithmetic on block text lengths (no layout), pinned by
 * contracts/fixtures/novels/locator/cases.json. The second half maps blocks and offsets to screen positions.
 *
 * A "character" is a UTF-16 code unit of `Block.text`; in the DOM each <br> counts as one character.
 */

export type ChapterId = string | number;

export interface Locator {
  /** Opaque chapter id as given by the host (a url, a number, ...). */
  chapter: ChapterId;
  block: number;
  offset: number;
  /** Characters before the position / total characters, 0..1. */
  progression: number;
  /** A highlight's (or search match's) end point in the same chapter; positions never have one. */
  end?: { block: number; offset: number };
}

export function totalChars(lengths: number[]): number {
  let t = 0;
  for (const l of lengths) t += l;
  return t;
}

/** Characters before (block, offset). Out-of-range values are clamped. */
export function charIndexOf(lengths: number[], block: number, offset: number): number {
  if (lengths.length === 0) return 0;
  const b = Math.min(Math.max(Math.trunc(block), 0), lengths.length - 1);
  let before = 0;
  for (let i = 0; i < b; i++) before += lengths[i];
  return before + Math.min(Math.max(Math.trunc(offset), 0), lengths[b]);
}

/**
 * Inverse of charIndexOf. Blocks without text are skipped, a boundary belongs to the block that starts there,
 * and an index at or past the end maps to the end of the last block with text.
 */
export function fromCharIndex(lengths: number[], index: number): { block: number; offset: number } {
  const total = totalChars(lengths);
  if (total === 0) return { block: 0, offset: 0 };
  const idx = Math.min(Math.max(Math.trunc(index), 0), total);
  let start = 0;
  let last = 0;
  for (let i = 0; i < lengths.length; i++) {
    const len = lengths[i];
    if (len > 0) {
      if (idx < start + len) return { block: i, offset: idx - start };
      last = i;
    }
    start += len;
  }
  return { block: last, offset: lengths[last] };
}

export function progressionOf(lengths: number[], block: number, offset: number): number {
  const total = totalChars(lengths);
  if (total === 0) return 0;
  return round6(charIndexOf(lengths, block, offset) / total);
}

export function fromProgression(lengths: number[], progression: number): { block: number; offset: number } {
  const p = Math.min(Math.max(progression, 0), 1);
  return fromCharIndex(lengths, Math.round(p * totalChars(lengths)));
}

export function makeLocator(chapter: ChapterId, lengths: number[], block: number, offset: number): Locator {
  const at = fromCharIndex(lengths, charIndexOf(lengths, block, offset));
  const empty = totalChars(lengths) === 0;
  return {
    chapter,
    block: empty ? Math.max(0, Math.min(block, lengths.length - 1)) : at.block,
    offset: empty ? 0 : at.offset,
    progression: progressionOf(lengths, block, offset),
  };
}

function round6(n: number): number {
  return Math.round(n * 1e6) / 1e6;
}

// ---------------------------------------------------------------------------------------------------------------
// Layout-dependent half

/** The scrolling viewport and how it is paged. */
export interface ViewInfo {
  mode: 'paged' | 'scroll';
  view: HTMLElement;
  /** Page width (paged) or height (scroll) in px. */
  pageSize: number;
  /** Blocks not shown (hidden images): they take no room, so they sit where the next shown block starts. */
  hidden?: (index: number) => boolean;
}

interface Atom {
  node: Text | Element;
  start: number;
  len: number;
}

function atomsOf(block: Element): Atom[] {
  const out: Atom[] = [];
  let pos = 0;
  const visit = (n: Node) => {
    if (n.nodeType === 3) {
      const len = (n as Text).data.length;
      if (len) out.push({ node: n as Text, start: pos, len });
      pos += len;
    } else if (n.nodeType === 1) {
      if ((n as Element).tagName === 'BR') {
        out.push({ node: n as Element, start: pos, len: 1 });
        pos += 1;
      } else {
        n.childNodes.forEach(visit);
      }
    }
  };
  block.childNodes.forEach(visit);
  return out;
}

/** Length of the block text as the DOM sees it. */
export function domTextLength(block: Element): number {
  const a = atomsOf(block);
  const last = a[a.length - 1];
  return last ? last.start + last.len : 0;
}

/** Character offset inside the block of a DOM (node, offset) boundary point. */
export function offsetInBlock(block: Element, node: Node, nodeOffset: number): number {
  const atoms = atomsOf(block);
  for (const a of atoms) {
    if (a.node === node) return a.start + (a.node.nodeType === 3 ? nodeOffset : 0);
  }
  // Boundary point inside an element: count the characters of everything before it.
  let pos = 0;
  for (const a of atoms) {
    const rel = (a.node as Node).compareDocumentPosition(node);
    const nodeBefore = !!(rel & 2) && !(rel & 8);
    if (nodeBefore) break;
    pos = a.start + a.len;
  }
  return pos;
}

function rectOfChar(atoms: Atom[], offset: number): DOMRect | null {
  const a = atoms.find((x) => offset >= x.start && offset < x.start + x.len);
  if (!a) return null;
  let r: DOMRect | undefined;
  if (a.node.nodeType === 3) {
    const range = document.createRange();
    range.setStart(a.node, offset - a.start);
    range.setEnd(a.node, offset - a.start + 1);
    const rects = range.getClientRects();
    r = rects.length ? rects[0] : range.getBoundingClientRect();
  } else {
    r = (a.node as Element).getBoundingClientRect();
  }
  return r && (r.width > 0 || r.height > 0) ? r : null;
}

/** Rect of the first character at or after `offset` that has one (collapsed spaces have none). */
function rectAtOrAfter(atoms: Atom[], offset: number, len: number): { rect: DOMRect; offset: number } | null {
  for (let k = 0; k < 16 && offset + k < len; k++) {
    const rect = rectOfChar(atoms, offset + k);
    if (rect) return { rect, offset: offset + k };
  }
  return null;
}

/** True when the rect lies on or after the current page / scroll position. */
function onOrAfterStart(rect: DOMRect, info: ViewInfo): boolean {
  const vr = info.view.getBoundingClientRect();
  if (info.mode === 'paged') return (rect.left + rect.right) / 2 >= vr.left;
  return rect.top >= vr.top - 2;
}

function blockEndOnOrAfterStart(block: Element, info: ViewInfo): boolean {
  const atoms = atomsOf(block);
  const len = atoms.length ? atoms[atoms.length - 1].start + atoms[atoms.length - 1].len : 0;
  if (len > 0) {
    for (let o = len - 1; o >= Math.max(0, len - 16); o--) {
      const r = rectOfChar(atoms, o);
      if (r) return onOrAfterStart(r, info);
    }
  }
  const r = block.getBoundingClientRect();
  const vr = info.view.getBoundingClientRect();
  if (info.mode === 'paged') return (r.left + r.right) / 2 >= vr.left;
  return r.bottom > vr.top + 2;
}

/** The first visible character: {block, offset}. Falls back to the end of the last block. */
export function firstVisible(blocks: Element[], info: ViewInfo): { block: number; offset: number } {
  if (blocks.length === 0) return { block: 0, offset: 0 };
  const hidden = info.hidden ?? (() => false);
  const shownFrom = (i: number) => {
    let j = i;
    while (j < blocks.length && hidden(j)) j++;
    return j;
  };
  let lo = 0;
  let hi = blocks.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    const j = shownFrom(mid);
    if (j < blocks.length && blockEndOnOrAfterStart(blocks[j], info)) hi = mid;
    else lo = mid + 1;
  }
  lo = shownFrom(lo);
  if (lo >= blocks.length) {
    let last = blocks.length - 1;
    while (last > 0 && hidden(last)) last--;
    return { block: last, offset: domTextLength(blocks[last]) };
  }
  const atoms = atomsOf(blocks[lo]);
  const len = atoms.length ? atoms[atoms.length - 1].start + atoms[atoms.length - 1].len : 0;
  let l = 0;
  let h = len;
  while (l < h) {
    const mid = (l + h) >> 1;
    const at = rectAtOrAfter(atoms, mid, len);
    if (!at) {
      h = mid;
    } else if (onOrAfterStart(at.rect, info)) {
      h = mid;
      // The first character with a rect at or after mid is at.offset; nothing before it is measurable.
      if (at.offset < h) h = at.offset;
    } else {
      l = at.offset + 1;
    }
  }
  return { block: lo, offset: Math.min(l, len) };
}

/**
 * The scroll position that puts (block, offset) at the top of the view: a page index (paged) or a scrollTop (scroll).
 * Returns null when the character has no layout (hidden view).
 */
export function scrollTargetFor(blockEl: Element, offset: number, info: ViewInfo): number | null {
  const atoms = atomsOf(blockEl);
  const len = atoms.length ? atoms[atoms.length - 1].start + atoms[atoms.length - 1].len : 0;
  let rect: DOMRect | null = null;
  if (len > 0) {
    const at = rectAtOrAfter(atoms, Math.min(Math.max(offset, 0), len - 1), len);
    rect = at ? at.rect : null;
    if (!rect) {
      for (let o = Math.min(offset, len - 1); o >= 0 && !rect; o--) rect = rectOfChar(atoms, o);
    }
  } else {
    rect = blockEl.getBoundingClientRect();
  }
  if (!rect || (rect.width === 0 && rect.height === 0)) return null;
  const vr = info.view.getBoundingClientRect();
  if (info.mode === 'paged') {
    if (info.pageSize <= 0) return null;
    const docX = (rect.left + rect.right) / 2 - vr.left + info.view.scrollLeft;
    return Math.max(0, Math.floor(docX / info.pageSize));
  }
  return Math.max(0, info.view.scrollTop + (rect.top - vr.top));
}
