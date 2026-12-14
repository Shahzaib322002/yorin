/**
 * Footnotes. A tap on an in-book link whose target is a note opens a popover with the note's text instead of
 * jumping. A target is a note when it is marked as one (`epub:type` footnote, endnote or rearnote, `role` doc-footnote
 * or doc-endnote, an id like `fn3`, `note-2`, `footnote_1`, `en4`), or when the link itself is a marker (`1`, `[2]`,
 * `*`, `†`) and its target is a short element in the same chapter.
 */

const NOTE_ID = /^(?:fn|fnref|footnote|foot-note|note|endnote|en|rn|n)[-_:]?\d+$|^(?:fn|footnote|note|endnote)[-_:]/i;
const NOTE_TYPES = /\b(?:footnote|endnote|rearnote|note)\b/i;
const NOTE_ROLES = /\bdoc-(?:footnote|endnote|noteref)\b/i;
const MARKER = /^[\[(]?\s*(?:\d{1,3}|[*†‡§¶]+|[a-z])\s*[\])]?$/i;
/** Back-link glyphs at the end of a note. */
const BACKLINK = /\s*[↩↩︎↑⤴⏎^]+\s*$/u;
const MAX_NOTE = 700;
/** A target longer than this is a section, not a note (when only the link's look says it is a note). */
const MAX_UNMARKED = 900;

/** True when the anchor itself says it is a note reference. */
export function isNoteref(a: Element): boolean {
  const type = a.getAttribute('epub:type') ?? a.getAttribute('type') ?? '';
  const role = a.getAttribute('role') ?? '';
  return /\bnoteref\b/i.test(type) || /doc-noteref/i.test(role);
}

function plain(el: Element): string {
  const clone = el.cloneNode(true) as Element;
  // Drop back-links ("↩") and the leading marker's own link.
  clone.querySelectorAll('a[href]').forEach((a) => {
    const t = (a.textContent ?? '').trim();
    if (BACKLINK.test(t) || MARKER.test(t) || /^back|^return/i.test(t)) a.remove();
  });
  let text = (clone.textContent ?? '').normalize('NFC').replace(/\s+/g, ' ').trim();
  text = text.replace(BACKLINK, '').replace(/^[\[(]?(?:\d{1,3}|[*†‡§¶]+)[\])]?[.:)]?\s+/, '').trim();
  return text.length > MAX_NOTE ? `${text.slice(0, MAX_NOTE).trimEnd()}…` : text;
}

/** Element that carries the note for `id`: the target itself, or the nearest list item, aside or paragraph around it. */
function noteHolder(target: Element): Element {
  if (/^(?:li|aside|p|div|section|blockquote|dd)$/i.test(target.tagName)) return target;
  return target.closest('li, aside, p, div, dd') ?? target;
}

function isMarked(target: Element, id: string): boolean {
  const holder = noteHolder(target);
  for (const e of [target, holder]) {
    if (NOTE_TYPES.test(e.getAttribute('epub:type') ?? '')) return true;
    if (NOTE_ROLES.test(e.getAttribute('role') ?? '')) return true;
  }
  return NOTE_ID.test(id) || NOTE_ID.test(holder.getAttribute('id') ?? '');
}

/**
 * The text of the footnote a link to `#id` points to, or null when it is no note. `linkText` and `linkIsNoteref` come
 * from the anchor that was tapped.
 */
export function footnoteText(doc: Document, id: string, linkText: string, linkIsNoteref = false): string | null {
  if (!id) return null;
  let target: Element | null = null;
  try {
    target = doc.getElementById(id);
  } catch {
    target = null;
  }
  if (!target) return null;
  const holder = noteHolder(target);
  const marked = linkIsNoteref || isMarked(target, id);
  const text = plain(holder);
  if (!text) return null;
  if (marked) return text;
  if (MARKER.test(linkText.trim()) && text.length <= MAX_UNMARKED && !/^h[1-6]$/i.test(holder.tagName)) return text;
  return null;
}

/** True when a link's text looks like a note marker (`1`, `[2]`, `*`, `†`). */
export function looksLikeMarker(text: string): boolean {
  const t = text.trim();
  return t.length > 0 && t.length <= 5 && MARKER.test(t);
}

/** The fragment of an in-book link href (`ch3.xhtml#fn2` -> `fn2`), decoded; '' when none. */
export function fragmentOf(href: string): string {
  const i = href.indexOf('#');
  if (i < 0) return '';
  try {
    return decodeURIComponent(href.slice(i + 1));
  } catch {
    return href.slice(i + 1);
  }
}
