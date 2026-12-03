/**
 * The long strip's virtualiser (plan §4.1), dependency-free. Items have a height that is either fixed (the
 * chapter cards) or `aspect × width` (pages: known early from the page size, estimated until the image has
 * loaded, then measured). Offsets are prefix sums; ranges come from a binary search; when an item above the
 * viewport changes height, `anchorScroll` keeps the content under the reader's eyes still.
 */

export interface StripItemSpec {
  /** Height ÷ width when known. */
  aspect?: number | null;
  /** A height in px that does not follow the width (chapter cards). */
  fixed?: number;
}

/** `offsets[i]` is item i's top; `offsets[n]` the total height (no trailing gap). */
export function computeOffsets(heights: ArrayLike<number>, gap: number): Float64Array {
  const n = heights.length;
  const out = new Float64Array(n + 1);
  let y = 0;
  for (let i = 0; i < n; i++) {
    out[i] = y;
    y += heights[i]! + (i < n - 1 ? gap : 0);
  }
  out[n] = y;
  return out;
}

/** The item at content height `y` (the next one when `y` falls in a gap), clamped to the list. */
export function indexAt(offsets: Float64Array, y: number): number {
  const n = offsets.length - 1;
  if (n <= 0) return 0;
  let lo = 0;
  let hi = n - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (offsets[mid]! <= y) lo = mid;
    else hi = mid - 1;
  }
  return lo;
}

/** First and last item (inclusive) intersecting `[top, bottom]`. */
export function visibleRange(
  offsets: Float64Array,
  top: number,
  bottom: number,
): { start: number; end: number } {
  const n = offsets.length - 1;
  if (n <= 0) return { start: 0, end: -1 };
  return { start: indexAt(offsets, Math.max(0, top)), end: indexAt(offsets, Math.max(0, bottom)) };
}

/**
 * The scroll position that keeps the view steady when an item at `itemTop` changes from `before` to `after` px.
 * Items wholly above the viewport push it by the whole difference; the item under the viewport's top edge
 * pushes it in proportion, so the same part of that page stays at the top; items below change nothing.
 */
export function anchorScroll(scrollTop: number, itemTop: number, before: number, after: number): number {
  const delta = after - before;
  if (delta === 0 || itemTop >= scrollTop) return scrollTop;
  if (itemTop + before <= scrollTop) return scrollTop + delta;
  const within = before > 0 ? (scrollTop - itemTop) / before : 0;
  return itemTop + within * after;
}

/** The median of the known aspects, the estimate for pages whose size is not known yet. */
export function medianAspect(aspects: (number | null | undefined)[], fallback = 1.45): number {
  const known = aspects.filter((a): a is number => typeof a === 'number' && a > 0).sort((a, b) => a - b);
  if (!known.length) return fallback;
  const mid = known.length >> 1;
  return known.length % 2 ? known[mid]! : (known[mid - 1]! + known[mid]!) / 2;
}

/** Item heights and offsets for one strip; plain TypeScript so the maths is tested without a DOM. */
export class StripLayout {
  #specs: StripItemSpec[];
  #measured: (number | null)[];
  #estimate: number;
  width = 0;
  gap = 0;
  heights: Float64Array;
  offsets: Float64Array;

  constructor(specs: StripItemSpec[], width: number, gap: number) {
    this.#specs = specs;
    this.#measured = specs.map(() => null);
    this.#estimate = medianAspect(specs.map((s) => s.aspect));
    this.width = width;
    this.gap = gap;
    this.heights = new Float64Array(specs.length);
    this.offsets = new Float64Array(specs.length + 1);
    this.#recompute();
  }

  get count(): number {
    return this.#specs.length;
  }
  get total(): number {
    return this.offsets[this.count] ?? 0;
  }

  aspectOf(i: number): number {
    return this.#measured[i] ?? this.#specs[i]?.aspect ?? this.#estimate;
  }

  /** Whether item i's height is real (fixed, given or measured) rather than estimated. */
  known(i: number): boolean {
    const s = this.#specs[i];
    return !!s && (s.fixed != null || s.aspect != null || this.#measured[i] != null);
  }

  resize(width: number, gap: number) {
    if (width === this.width && gap === this.gap) return;
    this.width = width;
    this.gap = gap;
    this.#recompute();
  }

  /** Records item i's real aspect; returns its height before and after (equal when nothing changed). */
  measure(i: number, aspect: number): { before: number; after: number } {
    const before = this.heights[i] ?? 0;
    const spec = this.#specs[i];
    if (!spec || spec.fixed != null || !(aspect > 0)) return { before, after: before };
    this.#measured[i] = aspect;
    const after = this.#heightOf(i);
    if (Math.abs(after - before) < 0.5) return { before, after: before };
    this.#recompute();
    return { before, after };
  }

  range(top: number, bottom: number) {
    return visibleRange(this.offsets, top, bottom);
  }

  indexAt(y: number): number {
    return indexAt(this.offsets, y);
  }

  #heightOf(i: number): number {
    const s = this.#specs[i]!;
    if (s.fixed != null) return s.fixed;
    return Math.round(this.aspectOf(i) * this.width);
  }

  #recompute() {
    for (let i = 0; i < this.#specs.length; i++) this.heights[i] = this.#heightOf(i);
    this.offsets = computeOffsets(this.heights, this.gap);
  }
}

/**
 * Whether a wheel event comes from a notched mouse wheel (which the strip eases) rather than a trackpad (whose
 * native momentum is left alone). Line/page deltas are always a wheel; pixel deltas from a wheel are large,
 * whole and vertical only, while trackpads send small, fractional or diagonal deltas.
 */
export function isNotchedWheel(e: Pick<WheelEvent, 'deltaMode' | 'deltaX' | 'deltaY'>): boolean {
  if (e.deltaMode !== 0) return true;
  if (e.deltaX !== 0) return false;
  const d = Math.abs(e.deltaY);
  return d >= 50 && Math.abs(d - Math.round(d)) < 0.01;
}

/** Frame-rate independent lerp factor: `rate` is the fraction covered per 60 Hz frame. */
export function lerpFactor(rate: number, dtMs: number): number {
  return 1 - Math.pow(1 - rate, Math.max(0, dtMs) / (1000 / 60));
}
