/**
 * Paged mode: CSS multi-column. A page is exactly `view.clientWidth` wide and `scrollLeft = page * width`; it holds
 * `n` columns (1 or 2), each centred in its own `width / n` slice, so the gap between columns (and between pages)
 * is twice the side padding. Scroll mode: a single column. The line length is capped at `maxWidth` ch (0 = none).
 * Top and bottom padding follow `marginV` (24 px gives today's 28 / 36, room for the progress line).
 */

export const MEASURE_CH = 70;
/** `columns: 'auto'` uses this measure when `maxWidth` is 0. */
const AUTO_REFERENCE_CH = 70;
const PAD_TOP_EXTRA = 4;
const PAD_BOTTOM_EXTRA = 12; // room for the progress line

export interface Geometry {
  /** Side padding of each column's slice, px (also the outer margin of the page). */
  padX: number;
  /** Width of one text column, px (may be fractional with two columns). */
  colWidth: number;
}

/**
 * Side padding so that the text is `margin` from the edges but never wider than `measure`, centred in each of the
 * `columns` slices of the page.
 */
export function computeGeometry(width: number, margin: number, measure: number, columns = 1): Geometry {
  const w = Math.max(0, Math.floor(width));
  const n = Math.max(1, Math.floor(columns));
  const slice = w / n;
  const wanted = Math.max(1, slice - 2 * margin);
  const col = measure > 0 ? Math.min(wanted, Math.floor(measure)) : wanted;
  const padX = Math.max(margin, Math.floor((slice - col) / 2));
  return { padX, colWidth: Math.max(1, slice - 2 * padX) };
}

/** A window this wide shows a two-page spread with `columns: auto`. */
export const SPREAD_MIN_WIDTH = 1200;

/**
 * Two columns (a spread) for `auto`: the page is at least `SPREAD_MIN_WIDTH` wide, or wider than about twice the line
 * length (a short line length on a narrower window). Paged mode only.
 */
export function autoColumns(width: number, measurePx: number, margin: number): 1 | 2 {
  return width >= SPREAD_MIN_WIDTH || width - 2 * margin >= 2 * measurePx ? 2 : 1;
}

export interface LayoutOptions {
  mode: 'paged' | 'scroll';
  /** Side margin, px. */
  marginH: number;
  /** Top and bottom margin, px. */
  marginV: number;
  /** ch, 0 = none. */
  maxWidth: number;
  columns: '1' | '2' | 'auto';
  /** Paged mode: room kept above and below the text for the running header and footer, px. */
  runTop?: number;
  runBottom?: number;
}

export class Pager {
  mode: 'paged' | 'scroll' = 'paged';
  pageSize = 0;
  pages = 1;
  /** Columns per page in the current layout. */
  columns: 1 | 2 = 1;
  /** Side padding of the page in the current layout, px (the running header and footer line up with it). */
  padX = 0;
  private probe: HTMLElement;
  /** Paged mode: makes the scroll width a whole number of pages, so the last page (one column of two, or a short
   * last column) can be scrolled to exactly. */
  private spacer: HTMLElement;

  constructor(
    readonly view: HTMLElement,
    readonly flow: HTMLElement,
  ) {
    this.probe = view.ownerDocument.createElement('div');
    this.probe.setAttribute('aria-hidden', 'true');
    this.probe.style.cssText = 'position:absolute;visibility:hidden;pointer-events:none;height:0';
    this.spacer = view.ownerDocument.createElement('div');
    this.spacer.setAttribute('aria-hidden', 'true');
    this.spacer.style.cssText = 'position:absolute;top:0;left:0;width:1px;height:1px;visibility:hidden;pointer-events:none';
    view.appendChild(this.spacer);
  }

  /** Width of `ch` characters in the flow's font, px. */
  measurePx(ch: number): number {
    if (ch <= 0) return 0;
    this.probe.style.width = `${ch}ch`;
    this.flow.appendChild(this.probe);
    const w = this.probe.getBoundingClientRect().width;
    this.flow.removeChild(this.probe);
    return w;
  }

  layout(o: LayoutOptions) {
    const { mode } = o;
    this.mode = mode;
    const { view, flow } = this;
    const W = view.clientWidth;
    const H = view.clientHeight;
    this.spacer.style.left = '0px';
    const measure = this.measurePx(o.maxWidth);
    let n: 1 | 2 = 1;
    if (mode === 'paged') {
      if (o.columns === '2') n = 2;
      else if (o.columns === 'auto') n = autoColumns(W, measure || this.measurePx(AUTO_REFERENCE_CH), o.marginH);
    }
    this.columns = n;
    const g = computeGeometry(W, o.marginH, measure, n);
    this.padX = g.padX;
    const paged = mode === 'paged';
    const top = o.marginV + PAD_TOP_EXTRA + (paged ? (o.runTop ?? 0) : 0);
    const bottom = o.marginV + PAD_BOTTOM_EXTRA + (paged ? (o.runBottom ?? 0) : 0);
    flow.style.boxSizing = 'border-box';
    flow.style.setProperty('--nr-col-h', `${Math.max(0, H - top - bottom)}px`);
    if (mode === 'paged') {
      this.pageSize = W;
      flow.style.width = `${W}px`;
      flow.style.height = `${H}px`;
      flow.style.padding = `${top}px ${g.padX}px ${bottom}px`;
      // Slightly under the exact width, so that rounding never drops a column; the used width fills the slice.
      flow.style.columnWidth = `${Math.max(1, g.colWidth - 0.5)}px`;
      flow.style.columnCount = String(n);
      flow.style.columnGap = `${2 * g.padX}px`;
      flow.style.columnFill = 'auto';
      this.pages = W > 0 ? Math.max(1, Math.ceil((view.scrollWidth - 1) / W)) : 1;
      this.spacer.style.left = `${Math.max(0, this.pages * W - 1)}px`;
    } else {
      this.pageSize = H;
      flow.style.width = '';
      flow.style.height = '';
      flow.style.padding = `${top}px ${g.padX}px ${bottom * 2}px`;
      flow.style.columnWidth = '';
      flow.style.columnCount = '';
      flow.style.columnGap = '';
      flow.style.columnFill = '';
      this.pages = H > 0 ? Math.max(1, Math.ceil((view.scrollHeight - 1) / H)) : 1;
    }
  }

  get page(): number {
    if (this.pageSize <= 0) return 0;
    const pos = this.mode === 'paged' ? this.view.scrollLeft : this.view.scrollTop;
    return Math.min(this.pages - 1, Math.max(0, Math.round(pos / this.pageSize)));
  }

  goToPage(n: number) {
    const p = Math.min(Math.max(0, Math.trunc(n)), this.pages - 1);
    if (this.mode === 'paged') this.view.scrollLeft = p * this.pageSize;
    else this.view.scrollTop = p * this.pageSize;
  }

  /** Scroll mode: set scrollTop exactly. */
  scrollToY(y: number) {
    this.view.scrollTop = y;
  }

  get atStart(): boolean {
    return this.mode === 'paged' ? this.view.scrollLeft <= 1 : this.view.scrollTop <= 1;
  }

  get atEnd(): boolean {
    if (this.mode === 'paged') return this.page >= this.pages - 1;
    return this.view.scrollTop + this.view.clientHeight >= this.view.scrollHeight - 2;
  }

  /** Moves one page forward; false when already at the end. */
  next(): boolean {
    if (this.atEnd) return false;
    if (this.mode === 'paged') this.goToPage(this.page + 1);
    else this.view.scrollTop += Math.round(this.pageSize * 0.9);
    return true;
  }

  prev(): boolean {
    if (this.atStart) return false;
    if (this.mode === 'paged') this.goToPage(this.page - 1);
    else this.view.scrollTop -= Math.round(this.pageSize * 0.9);
    return true;
  }
}
