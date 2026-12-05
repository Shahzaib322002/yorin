/**
 * How the three libraries (Manga, Anime, Movies & TV) lay out their categories, and the small pure helpers behind it:
 * which categories show, stepping to the next or previous one (←/→, a trackpad swipe), and the sort and filter each
 * category remembers.
 *
 * - `tabs`: the tab row (the default).
 * - `sections`: every category as a collapsible section, one under the other.
 * - `title`: no tab row; the current category's name and count on the left (a dropdown to switch), sort on the right,
 *   in a sticky header; ←/→ and a horizontal trackpad swipe switch categories.
 */
export type CategoryLayout = 'tabs' | 'sections' | 'title';
export const categoryLayouts: { value: CategoryLayout; label: string }[] = [
  { value: 'tabs', label: 'Tabs' },
  { value: 'sections', label: 'Sections' },
  { value: 'title', label: 'Title only' },
];
export const isCategoryLayout = (v: unknown): v is CategoryLayout =>
  v === 'tabs' || v === 'sections' || v === 'title';

/** A library with its own categories and display options. */
export type LibraryId = 'manga' | 'anime' | 'movies';

/**
 * Category keys, the same across layouts and settings: a stored category's id as text (`0` is manga's Default, `all`
 * the video libraries' All), a smart one `smart:<uuid>`.
 */
export const smartKey = (uuid: string) => `smart:${uuid}`;

/**
 * The categories to show: those not switched off with "Show in library". Never empty while there is something to
 * show: with every one hidden, the first stays, so the library is never blank.
 */
export function visibleCategories<T extends { key: string }>(all: T[], hidden: readonly string[]): T[] {
  if (!hidden.length) return all;
  const off = new Set(hidden);
  const shown = all.filter((c) => !off.has(c.key));
  return shown.length || !all.length ? shown : [all[0]!];
}

/** Adds or removes `key` from the hidden list ("Show in library" on = not hidden). */
export function setShown(hidden: readonly string[], key: string, shown: boolean): string[] {
  const rest = hidden.filter((k) => k !== key);
  return shown ? rest : [...rest, key];
}

/** The current key if it is still there, else the first one (or `fallback` when there are none). */
export function validKey(keys: readonly string[], current: string, fallback = current): string {
  return keys.includes(current) ? current : (keys[0] ?? fallback);
}

/**
 * The category after (`1`) or before (`-1`) the current one. Stops at the ends rather than wrapping, so holding → or
 * a long swipe doesn't spin round; an unknown current one moves to the first.
 */
export function stepKey(keys: readonly string[], current: string, dir: 1 | -1): string {
  if (!keys.length) return current;
  const i = keys.indexOf(current);
  if (i < 0) return keys[0]!;
  return keys[Math.min(keys.length - 1, Math.max(0, i + dir))]!;
}

/**
 * Turns trackpad wheel events into category steps: horizontal movement adds up until it passes `threshold` px, then
 * one step fires (a swipe left goes to the next category) and further movement is ignored until the gesture pauses
 * for `quiet` ms. Mostly vertical events (scrolling) reset it.
 */
export class SwipeSteps {
  #sum = 0;
  #last = 0;
  #fired = false;
  readonly threshold: number;
  readonly quiet: number;
  constructor(threshold = 90, quiet = 260) {
    this.threshold = threshold;
    this.quiet = quiet;
  }

  /** Feed one wheel event; returns 1 (next), -1 (previous) or 0. */
  push(dx: number, dy: number, now: number): 1 | -1 | 0 {
    if (now - this.#last > this.quiet) {
      this.#sum = 0;
      this.#fired = false;
    }
    this.#last = now;
    if (Math.abs(dy) > Math.abs(dx)) {
      this.#sum = 0;
      return 0;
    }
    if (this.#fired) return 0;
    this.#sum += dx;
    if (Math.abs(this.#sum) < this.threshold) return 0;
    this.#fired = true;
    const dir = this.#sum > 0 ? 1 : -1;
    this.#sum = 0;
    return dir;
  }
}

/** Collapsed sections (Sections layout), by key. */
export function toggled(list: readonly string[], key: string): string[] {
  return list.includes(key) ? list.filter((k) => k !== key) : [...list, key];
}

/**
 * Sort and filter, kept for the whole library or, with "Remember per category" on, for each category: a category
 * without its own yet starts from the library's.
 */
export function viewFor<V extends object>(
  base: V,
  perCategory: boolean,
  views: Readonly<Record<string, Partial<V>>>,
  key: string,
): V {
  if (!perCategory) return base;
  const own = views[key];
  return own ? { ...base, ...own } : base;
}

/** Where a sort or filter change goes: the library's own, or the current category's (`views[key]`). */
export function withView<V extends object>(
  base: V,
  perCategory: boolean,
  views: Readonly<Record<string, Partial<V>>>,
  key: string,
  patch: Partial<V>,
): { base: V; views: Record<string, Partial<V>> } {
  if (!perCategory) return { base: { ...base, ...patch }, views: { ...views } };
  return { base, views: { ...views, [key]: { ...viewFor(base, true, views, key), ...patch } } };
}

/** Cover width bounds for the grid density slider, px. */
export const COVER_MIN = 104;
export const COVER_MAX = 220;
export const clampCover = (n: number) => Math.round(Math.min(COVER_MAX, Math.max(COVER_MIN, n)));
