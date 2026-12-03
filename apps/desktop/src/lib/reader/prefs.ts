import type { Direction, FitMode, PageLayout, ReadingMode } from './types';

/**
 * Persisted reader preferences: the `reader` group of the settings store. Names follow the iOS
 * `ReaderSettings` where there is one (page layout, shift/invert double pages, auto-scroll speed, page gap).
 * Pure: no store imports, so the settings schema can depend on it.
 */
export type ReaderPrefs = {
  mode: ReadingMode;
  direction: Direction;
  pageLayout: PageLayout;
  fit: FitMode;
  /** J2K's "shift double pages": each chapter's first page (the cover) stands alone. */
  shiftDoublePages: boolean;
  /** J2K's "invert double pages": the two pages of a spread swap sides. */
  invertDoublePages: boolean;
  /** Long strip width in % of the window, 40…100. */
  stripWidth: number;
  /** Long strip gap between pages in px, 0…24. */
  stripGap: number;
  /** Eased mouse-wheel scrolling in the long strip (trackpads keep native momentum). */
  smoothWheel: boolean;
  /** Filters, as CSS percentages: 50…150 (saturation 0…200). */
  brightness: number;
  contrast: number;
  saturation: number;
  grayscale: boolean;
  invert: boolean;
  sepia: boolean;
  /** Warm colour temperature overlay, 0 (off)…100. */
  warmth: number;
  /** The long strip's auto-scroll level, 1…10 (iOS `AutoScrollSpeed`). */
  autoScrollSpeed: number;
  /** Seconds between the paged viewer's timed page turns, 2…30. */
  autoPageInterval: number;
  resetZoomOnPage: boolean;
  /** The thumbnail strip (T) stays open. */
  thumbnails: boolean;
};

export const readerDefaults: ReaderPrefs = {
  mode: 'paged',
  direction: 'ltr',
  pageLayout: 'auto',
  fit: 'height',
  shiftDoublePages: true,
  invertDoublePages: false,
  stripWidth: 60,
  stripGap: 0,
  smoothWheel: true,
  brightness: 100,
  contrast: 100,
  saturation: 100,
  grayscale: false,
  invert: false,
  sepia: false,
  warmth: 0,
  autoScrollSpeed: 4,
  autoPageInterval: 8,
  resetZoomOnPage: true,
  thumbnails: false,
};

const oneOf =
  <T extends string>(...values: T[]) =>
  (v: unknown): v is T =>
    typeof v === 'string' && (values as string[]).includes(v);
const isBool = (v: unknown): v is boolean => typeof v === 'boolean';
const inRange = (lo: number, hi: number) => (v: unknown) =>
  typeof v === 'number' && Number.isFinite(v) && v >= lo && v <= hi;

export const readerRanges = {
  stripWidth: [40, 100],
  stripGap: [0, 24],
  brightness: [50, 150],
  contrast: [50, 150],
  saturation: [0, 200],
  warmth: [0, 100],
  autoScrollSpeed: [1, 10],
  autoPageInterval: [2, 30],
} as const;

const validators: { [K in keyof ReaderPrefs]: (v: unknown) => boolean } = {
  mode: oneOf('paged', 'strip'),
  direction: oneOf('ltr', 'rtl', 'vertical'),
  pageLayout: oneOf('single', 'double', 'auto'),
  fit: oneOf('height', 'width', 'original'),
  shiftDoublePages: isBool,
  invertDoublePages: isBool,
  stripWidth: inRange(...readerRanges.stripWidth),
  stripGap: inRange(...readerRanges.stripGap),
  smoothWheel: isBool,
  brightness: inRange(...readerRanges.brightness),
  contrast: inRange(...readerRanges.contrast),
  saturation: inRange(...readerRanges.saturation),
  grayscale: isBool,
  invert: isBool,
  sepia: isBool,
  warmth: inRange(...readerRanges.warmth),
  autoScrollSpeed: (v) => inRange(...readerRanges.autoScrollSpeed)(v) && Number.isInteger(v),
  autoPageInterval: (v) => inRange(...readerRanges.autoPageInterval)(v) && Number.isInteger(v),
  resetZoomOnPage: isBool,
  thumbnails: isBool,
};

/** Keeps each stored value that validates, defaults for the rest. Pass a `$state.snapshot`, not a proxy. */
export function sanitizeReaderPrefs(raw: unknown): ReaderPrefs {
  const out: ReaderPrefs = { ...readerDefaults };
  if (typeof raw !== 'object' || raw === null) return out;
  const input = raw as Record<string, unknown>;
  for (const key of Object.keys(readerDefaults) as (keyof ReaderPrefs)[]) {
    if (key in input && validators[key](input[key])) (out as Record<string, unknown>)[key] = input[key];
  }
  return out;
}

/** The filter values only, for "Reset filters". */
export const filterKeys = [
  'brightness',
  'contrast',
  'saturation',
  'grayscale',
  'invert',
  'sepia',
  'warmth',
] as const satisfies readonly (keyof ReaderPrefs)[];

/** The CSS `filter` for page images, or `none` when every filter is neutral. */
export function cssFilter(p: Pick<ReaderPrefs, (typeof filterKeys)[number]>): string {
  const parts: string[] = [];
  if (p.brightness !== 100) parts.push(`brightness(${p.brightness}%)`);
  if (p.contrast !== 100) parts.push(`contrast(${p.contrast}%)`);
  if (p.saturation !== 100) parts.push(`saturate(${p.saturation}%)`);
  if (p.grayscale) parts.push('grayscale(1)');
  if (p.sepia) parts.push('sepia(0.6)');
  if (p.invert) parts.push('invert(1) hue-rotate(180deg)');
  return parts.length ? parts.join(' ') : 'none';
}

/** The warm overlay's opacity for a warmth level (a multiply layer, so whites turn amber, blacks stay black). */
export function warmthOpacity(warmth: number): number {
  return (Math.max(0, Math.min(100, warmth)) / 100) * 0.42;
}

/** iOS `AutoScrollSpeed`: 20 px/s at level 1, each level 1.35× faster (≈ 300 px/s at 10). */
export function autoScrollPxPerSecond(level: number): number {
  const l = Math.min(10, Math.max(1, Math.round(level)));
  return 20 * Math.pow(1.35, l - 1);
}
