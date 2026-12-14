/**
 * Cover and curl page turns without copying the chapter. A "sheet" is a viewport-sized layer that shows ONE page: only
 * the blocks (or the column fragments of blocks) that are on that page are cloned, each in a box at the position the
 * real page has them (position, width and height from `getClientRects`; a fragment that continues from the previous
 * column is moved up by the height of the fragments before it). Same width and fonts, so the lines break the same way.
 * A turn is then one transform on that layer: the real view underneath is already on the other page.
 */

export type SheetKind = 'cover' | 'curl';

export interface Sheet {
  el: HTMLElement;
  /** 1: the sheet is the outgoing page and leaves to the left; -1: it is the incoming (previous) page and arrives from the left. */
  dir: 1 | -1;
  /** `p` 0..1 is how far the turn has gone. */
  set(p: number): void;
  remove(): void;
}

/** Index of the first child that ends to the right of the page's left edge (children with no box are skipped). */
function firstOnPage(kids: HTMLCollection, left: number): number {
  let lo = 0;
  let hi = kids.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    // A child without a box (a hidden image) says nothing: look at the next one.
    let probe = mid;
    let rects: DOMRectList | null = null;
    while (probe < hi) {
      const r = (kids[probe] as HTMLElement).getClientRects();
      if (r.length) {
        rects = r;
        break;
      }
      probe++;
    }
    if (!rects) hi = mid;
    else if (rects[rects.length - 1]!.right - left > 0.5) hi = probe;
    else lo = probe + 1;
  }
  return lo;
}

/**
 * Builds the sheet of the page now on view (the caller has scrolled the view to it) and puts it into `root` before
 * `before`. `pageSize` is the page width in px.
 */
export function buildSheet(
  root: HTMLElement,
  before: Element | null,
  view: HTMLElement,
  flow: HTMLElement,
  pageSize: number,
  kind: SheetKind,
  dir: 1 | -1,
): Sheet {
  const doc = root.ownerDocument;
  const vr = view.getBoundingClientRect();
  const sheet = doc.createElement('div');
  sheet.className = `nr-sheet nr-flow nr-sheet-${kind}`;
  sheet.setAttribute('aria-hidden', 'true');
  const colH = flow.style.getPropertyValue('--nr-col-h');
  if (colH) sheet.style.setProperty('--nr-col-h', colH);
  const kids = flow.children;
  for (let i = firstOnPage(kids, vr.left); i < kids.length; i++) {
    const child = kids[i] as HTMLElement;
    const rects = child.getClientRects();
    if (!rects.length) continue;
    if (rects[0]!.left - vr.left >= pageSize - 0.5) break;
    let above = 0;
    for (let k = 0; k < rects.length; k++) {
      const r = rects[k]!;
      const x = r.left - vr.left;
      if (x + r.width > 0.5 && x < pageSize - 0.5 && r.height > 0) {
        const frag = doc.createElement('div');
        frag.className = 'nr-frag';
        frag.style.cssText = `left:${x}px;top:${r.top - vr.top}px;width:${r.width}px;height:${r.height}px`;
        const c = child.cloneNode(true) as HTMLElement;
        c.style.cssText = `margin:0;width:${rects[0]!.width}px;${above > 0 ? `margin-top:-${above}px;` : ''}`;
        frag.appendChild(c);
        sheet.appendChild(frag);
      }
      above += r.height;
    }
  }
  if (kind === 'curl') sheet.appendChild(doc.createElement('i')).className = 'nr-fold';
  root.insertBefore(sheet, before);
  const set = (p: number) => {
    const s = dir === 1 ? p : 1 - p; // how far the sheet is out of the way: 0 covering the page, 1 gone
    const x = -s * pageSize;
    if (kind === 'curl') {
      const lift = Math.sin(Math.PI * Math.min(1, Math.max(0, s)));
      sheet.style.transform = `perspective(1100px) translate3d(${x}px,0,0) rotateY(${(-6 * lift).toFixed(2)}deg)`;
      sheet.style.setProperty('--nr-lift', lift.toFixed(3));
    } else {
      sheet.style.transform = `translate3d(${x}px,0,0)`;
    }
    sheet.style.setProperty('--nr-s', s.toFixed(3));
  };
  set(0);
  return { el: sheet, dir, set, remove: () => sheet.remove() };
}
