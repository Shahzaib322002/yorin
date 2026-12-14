/**
 * Reader settings: one model for every app (`docs/NOVELS_PLAN.md`, "Reader customisation"). The host sends a partial
 * object; `normalizeSettings` validates and clamps it over the previous settings; the reader applies the result as
 * CSS variables and data attributes. Golden cases: `contracts/fixtures/novels/reader/settings-cases.json`.
 *
 * Old keys still read: `justify: true` is `align: 'justify'`, `margin: 's'|'m'|'l'` sets `marginH` (16/32/56) and
 * `marginV` (24). An explicit `align`, `marginH` or `marginV` in the same message wins over them.
 */

export const STATUS_ITEMS = [
  'none',
  'chapterTitle',
  'bookTitle',
  'pageChapter',
  'pageBook',
  'percentBook',
  'percentChapter',
  'timeLeftChapter',
  'timeLeftBook',
  'clock',
  'battery',
] as const;
export type StatusItem = (typeof STATUS_ITEMS)[number];
export const TAP_ACTIONS = ['prev', 'next', 'menu', 'bookmark', 'none'] as const;
export type TapAction = (typeof TAP_ACTIONS)[number];
export const DEFAULT_TAP_GRID = 'prev,menu,next,prev,menu,next,prev,menu,next';

/** The nine tap cells as actions; anything but nine known words gives `fallback`. */
export function parseTapGrid(v: unknown, fallback = DEFAULT_TAP_GRID): string {
  const parts = Array.isArray(v) ? v : typeof v === 'string' ? v.split(',') : null;
  if (!parts || parts.length !== 9) return fallback;
  const out = parts.map((x) => (typeof x === 'string' ? x.trim() : ''));
  return out.every((x) => (TAP_ACTIONS as readonly string[]).includes(x)) ? out.join(',') : fallback;
}

export type BaseTheme = 'paper' | 'sepia' | 'night' | 'black';
export type ThemeName = BaseTheme | 'custom';
export type FontName = 'newsreader' | 'atkinson' | 'system-serif' | 'system-sans' | 'custom';
export type MarginName = 's' | 'm' | 'l';
export type Columns = '1' | '2' | 'auto';

/** @font-face the host wants loaded (the reader bundles no font files). */
export interface FontFaceSpec {
  family: string;
  url: string;
  weight?: string;
  style?: 'normal' | 'italic';
}

/** The keys that are stored and backed up (`novels.<key>`). */
export interface StoredSettings {
  // Text
  font: FontName;
  /** Family name of the user's imported font (`font: 'custom'`); the host loads it through `fontFaces`. */
  customFontName: string;
  /** px, 12..40 */
  fontSize: number;
  /** 300..700, steps of 100 */
  fontWeight: number;
  /** line-height multiplier, 1.0..2.5, steps of 0.05 */
  lineSpacing: number;
  /** em, 0..2, steps of 0.1 */
  paragraphSpacing: number;
  /** em, 0..3, steps of 0.1 */
  paragraphIndent: number;
  /** em, -0.05..0.2, steps of 0.01 */
  letterSpacing: number;
  /** em, 0..0.5, steps of 0.01 */
  wordSpacing: number;
  /** `auto`: justified for books (`kind`), left-aligned for web novels. */
  align: 'auto' | 'start' | 'justify';
  hyphenate: boolean;
  // Page
  /** px, 0..160 */
  marginH: number;
  /** px, 0..120 */
  marginV: number;
  /** Line length in characters (ch), 40..120, or 0 for none. */
  maxWidth: number;
  columns: Columns;
  mode: 'paged' | 'scroll';
  /** The page-turn animation (paged mode); `none` when motion is reduced. The design pass calls it `pageTransition`. */
  /** Page-turn animation (paged mode); `curl` is a light 3D flip (slide where 3D is missing), `scroll` slides vertically. */
  pageTurn: 'none' | 'slide' | 'cover' | 'fade' | 'curl' | 'scroll';
  pageTurnSpeed: 'fast' | 'normal' | 'slow';
  /** Quiet running header (the chapter title) and footer (`p. 4 of 12 · 7 min left`) in the margins, paged mode. */
  showHeader: boolean;
  showFooter: boolean;
  // Colours
  theme: ThemeName;
  customBg: string;
  customFg: string;
  customLink: string;
  /** Dark overlay, percent 0..60. */
  dim: number;
  followSystem: boolean;
  dayTheme: ThemeName;
  nightTheme: ThemeName;
  // Content
  images: 'show' | 'hide';
  publisherStyles: 'on' | 'off';
  chapterTitle: boolean;
  /** Drop cap and small-caps first line on a chapter's first paragraph; `auto`: books on, web novels off (`kind`). */
  dropCap: 'auto' | 'on' | 'off';
  /** Curly quotes, em dashes and ellipses in the text; `auto`: on for books, off for web novels. */
  smartQuotes: 'auto' | 'on' | 'off';
  // Reading (mostly the host's; the reader uses tapZones, invertTaps, autoScroll, autoPageSeconds, ttsRate, ttsVoice)
  status: 'none' | 'percent' | 'page' | 'timeLeft';
  clock: boolean;
  battery: boolean;
  header: boolean;
  tapZones: 'edges' | 'sides' | 'bottom' | 'grid' | 'off';
  /** The nine cells of the `grid` zones, row by row, comma separated: prev, next, menu, bookmark or none. */
  tapGrid: string;
  /** Header and footer slots (left, centre, right), each one of `STATUS_ITEMS`. */
  headerLeft: StatusItem;
  headerCentre: StatusItem;
  headerRight: StatusItem;
  footerLeft: StatusItem;
  footerCentre: StatusItem;
  footerRight: StatusItem;
  invertTaps: boolean;
  volumeKeys: boolean;
  keepAwake: boolean;
  /** 0 (off)..10 */
  autoScroll: number;
  /** 5..120 */
  autoPageSeconds: number;
  /** 0.5..2.0, steps of 0.05 */
  ttsRate: number;
  /** Platform voice id; '' = the system's default voice. */
  ttsVoice: string;
}

/** Runtime-only keys: sent by the host, never stored. */
export interface RuntimeSettings {
  reduceMotion: boolean;
  /** BCP 47 tag for the chapter text. */
  lang: string;
  dir: 'ltr' | 'rtl' | 'auto';
  fontFaces: FontFaceSpec[];
  /** The app's appearance for `followSystem`; null = the web view's `prefers-color-scheme`. */
  systemDark: boolean | null;
  /** What is being read: `book` (EPUB and local files) or `web` (web and light novels); decides `dropCap: 'auto'`. */
  kind: 'book' | 'web';
  /** Battery charge 0..1 when the host knows it (desktop omits it); null = unknown. */
  batteryLevel: number | null;
  /** Seed for the reading pace (words per minute) the host saved; 0 = none. 50..1500. */
  wpm: number;
}

export type Settings = StoredSettings & RuntimeSettings;

export const THEMES: Record<BaseTheme, { bg: string; fg: string }> = {
  paper: { bg: '#FBF8F1', fg: '#1E1F55' },
  sepia: { bg: '#F2E6CF', fg: '#3B2E1E' },
  night: { bg: '#17131F', fg: '#E9DFCB' },
  black: { bg: '#000000', fg: '#C9C6B4' },
};

export const FONT_STACKS: Record<Exclude<FontName, 'custom'>, string> = {
  newsreader: '"Newsreader", Georgia, "Times New Roman", serif',
  atkinson: '"Atkinson Hyperlegible", system-ui, -apple-system, "Segoe UI", sans-serif',
  'system-serif': 'ui-serif, "Iowan Old Style", Georgia, "Times New Roman", serif',
  'system-sans': 'system-ui, -apple-system, "Segoe UI", Roboto, sans-serif',
};

/** The old `margin` presets: side margin in px (top and bottom are 24). */
export const MARGINS: Record<MarginName, number> = { s: 16, m: 32, l: 56 };
export const PRESET_MARGIN_V = 24;
/** The overlay colour for `dim`. */
export const DIM_COLOUR = '#000000';
/** Highlight colours 0..3: yellow, green, blue, pink (drawn translucent over the text). */
export const HIGHLIGHT_COLOURS = ['#FFD54A', '#6FD08C', '#5AA9F0', '#F27BB0'] as const;
export const HIGHLIGHT_NAMES = ['Yellow', 'Green', 'Blue', 'Pink'] as const;
/** Search matches, and the novels accent (the current match, the bookmark ribbon). */
export const FIND_COLOUR = '#FFC27A';
export const ACCENT = '#FFC27A';
/** Text on the accent (the current match, primary buttons in popups). */
export const ON_ACCENT = '#1E1F55';
/** Text contrast kept for custom colours (WCAG AA). */
export const MIN_CONTRAST = 4.5;

export const THEME_NAMES: readonly ThemeName[] = ['paper', 'sepia', 'night', 'black', 'custom'];
const FONT_NAMES: readonly FontName[] = ['newsreader', 'atkinson', 'system-serif', 'system-sans', 'custom'];

export const DEFAULT_STORED: StoredSettings = {
  font: 'newsreader',
  customFontName: '',
  fontSize: 18,
  fontWeight: 400,
  lineSpacing: 1.6,
  paragraphSpacing: 1,
  paragraphIndent: 0,
  letterSpacing: 0,
  wordSpacing: 0,
  align: 'auto',
  hyphenate: true,
  marginH: 32,
  marginV: 24,
  maxWidth: 70,
  columns: 'auto',
  mode: 'paged',
  pageTurn: 'slide',
  pageTurnSpeed: 'normal',
  showHeader: true,
  showFooter: true,
  theme: 'paper',
  customBg: '#FBF8F1',
  customFg: '#1E1F55',
  customLink: '#1E1F55',
  dim: 0,
  followSystem: false,
  dayTheme: 'paper',
  nightTheme: 'night',
  images: 'show',
  publisherStyles: 'on',
  chapterTitle: true,
  dropCap: 'auto',
  smartQuotes: 'auto',
  status: 'percent',
  clock: false,
  battery: false,
  header: true,
  tapZones: 'edges',
  tapGrid: DEFAULT_TAP_GRID,
  headerLeft: 'chapterTitle',
  headerCentre: 'none',
  headerRight: 'none',
  footerLeft: 'pageChapter',
  footerCentre: 'pageBook',
  footerRight: 'timeLeftChapter',
  invertTaps: false,
  volumeKeys: false,
  keepAwake: true,
  autoScroll: 0,
  autoPageSeconds: 30,
  ttsRate: 1,
  ttsVoice: '',
};

export const STORED_KEYS = Object.keys(DEFAULT_STORED) as (keyof StoredSettings)[];

export const DEFAULT_SETTINGS: Settings = {
  ...DEFAULT_STORED,
  reduceMotion: false,
  lang: '',
  dir: 'auto',
  fontFaces: [],
  systemDark: null,
  kind: 'web',
  batteryLevel: null,
  wpm: 0,
};

const clamp = (n: number, lo: number, hi: number) => Math.min(Math.max(n, lo), hi);
const step = (n: number, s: number) => Math.round(Math.round(n / s) * s * 1000) / 1000;
const oneOf = <T extends string>(v: unknown, all: readonly T[], fallback: T): T =>
  typeof v === 'string' && (all as readonly string[]).includes(v) ? (v as T) : fallback;

/** `#RGB` or `#RRGGBB` (any case) to `#RRGGBB` upper case; null when it is not a colour. */
export function normalizeHex(v: unknown): string | null {
  if (typeof v !== 'string') return null;
  const s = v.trim();
  const m3 = /^#([0-9a-f])([0-9a-f])([0-9a-f])$/i.exec(s);
  if (m3) return `#${m3[1]}${m3[1]}${m3[2]}${m3[2]}${m3[3]}${m3[3]}`.toUpperCase();
  return /^#[0-9a-f]{6}$/i.test(s) ? s.toUpperCase() : null;
}

/** A plain text value: control characters, quotes and backslashes dropped, trimmed, at most `max` characters. */
function plainText(v: unknown, max: number): string | null {
  if (typeof v !== 'string') return null;
  return v.replace(/[\u0000-\u001f\u007f"'\\;{}<>]/g, '').trim().slice(0, max);
}

/** Merge a partial (untrusted) settings object over `prev`, clamping and validating every field. */
export function normalizeSettings(input: unknown, prev: Settings = DEFAULT_SETTINGS): Settings {
  const p = (typeof input === 'object' && input !== null ? input : {}) as Record<string, unknown>;
  const has = (k: string) => k in p && p[k] !== undefined;
  const num = (k: string, lo: number, hi: number, fallback: number) =>
    has(k) && typeof p[k] === 'number' && Number.isFinite(p[k] as number) ? clamp(p[k] as number, lo, hi) : fallback;
  const bool = (k: string, fallback: boolean) => (typeof p[k] === 'boolean' ? (p[k] as boolean) : fallback);
  const faces = Array.isArray(p.fontFaces)
    ? (p.fontFaces as unknown[]).flatMap((f): FontFaceSpec[] => {
        const o = f as Partial<FontFaceSpec> | null;
        if (!o || typeof o.family !== 'string' || typeof o.url !== 'string' || !o.family || !o.url) return [];
        return [
          {
            family: o.family,
            url: o.url,
            weight: typeof o.weight === 'string' ? o.weight : undefined,
            style: o.style === 'italic' ? 'italic' : 'normal',
          },
        ];
      })
    : prev.fontFaces;

  // Old keys first, so that new keys in the same message win.
  let marginH = prev.marginH;
  let marginV = prev.marginV;
  if (typeof p.margin === 'string' && p.margin in MARGINS) {
    marginH = MARGINS[p.margin as MarginName];
    marginV = PRESET_MARGIN_V;
  }
  let align = prev.align;
  if (typeof p.justify === 'boolean') align = p.justify ? 'justify' : 'start';
  align = oneOf(p.align, ['auto', 'start', 'justify'], align);
  // Switching to justified text turns hyphenation on unless the message says otherwise.
  const hyphenate = bool('hyphenate', align === 'justify' && prev.align !== 'justify' ? true : prev.hyphenate);

  let maxWidth = prev.maxWidth;
  if (has('maxWidth') && typeof p.maxWidth === 'number' && Number.isFinite(p.maxWidth)) {
    maxWidth = p.maxWidth <= 0 ? 0 : Math.round(clamp(p.maxWidth, 40, 120));
  }
  let columns = prev.columns;
  if (p.columns === 1 || p.columns === '1') columns = '1';
  else if (p.columns === 2 || p.columns === '2') columns = '2';
  else if (p.columns === 'auto') columns = 'auto';

  let systemDark = prev.systemDark;
  if (typeof p.systemDark === 'boolean' || p.systemDark === null) systemDark = p.systemDark as boolean | null;

  return {
    font: oneOf(p.font, FONT_NAMES, prev.font),
    customFontName: plainText(p.customFontName, 100) ?? prev.customFontName,
    fontSize: Math.round(num('fontSize', 12, 40, prev.fontSize)),
    fontWeight: step(num('fontWeight', 300, 700, prev.fontWeight), 100),
    lineSpacing: step(num('lineSpacing', 1, 2.5, prev.lineSpacing), 0.05),
    paragraphSpacing: step(num('paragraphSpacing', 0, 2, prev.paragraphSpacing), 0.1),
    paragraphIndent: step(num('paragraphIndent', 0, 3, prev.paragraphIndent), 0.1),
    letterSpacing: step(num('letterSpacing', -0.05, 0.2, prev.letterSpacing), 0.01),
    wordSpacing: step(num('wordSpacing', 0, 0.5, prev.wordSpacing), 0.01),
    align,
    hyphenate,
    marginH: Math.round(num('marginH', 0, 160, marginH)),
    marginV: Math.round(num('marginV', 0, 120, marginV)),
    maxWidth,
    columns,
    mode: oneOf(p.mode, ['paged', 'scroll'], prev.mode),
    pageTurn: oneOf(p.pageTurn, ['none', 'slide', 'cover', 'fade', 'curl', 'scroll'], prev.pageTurn),
    pageTurnSpeed: oneOf(p.pageTurnSpeed, ['fast', 'normal', 'slow'], prev.pageTurnSpeed),
    showHeader: bool('showHeader', prev.showHeader),
    showFooter: bool('showFooter', prev.showFooter),
    theme: oneOf(p.theme, THEME_NAMES, prev.theme),
    customBg: normalizeHex(p.customBg) ?? prev.customBg,
    customFg: normalizeHex(p.customFg) ?? prev.customFg,
    customLink: normalizeHex(p.customLink) ?? prev.customLink,
    dim: Math.round(num('dim', 0, 60, prev.dim)),
    followSystem: bool('followSystem', prev.followSystem),
    dayTheme: oneOf(p.dayTheme, THEME_NAMES, prev.dayTheme),
    nightTheme: oneOf(p.nightTheme, THEME_NAMES, prev.nightTheme),
    images: oneOf(p.images, ['show', 'hide'], prev.images),
    publisherStyles: oneOf(p.publisherStyles, ['on', 'off'], prev.publisherStyles),
    chapterTitle: bool('chapterTitle', prev.chapterTitle),
    dropCap: oneOf(p.dropCap, ['auto', 'on', 'off'], prev.dropCap),
    smartQuotes: oneOf(p.smartQuotes, ['auto', 'on', 'off'], prev.smartQuotes),
    status: oneOf(p.status, ['none', 'percent', 'page', 'timeLeft'], prev.status),
    clock: bool('clock', prev.clock),
    battery: bool('battery', prev.battery),
    header: bool('header', prev.header),
    tapZones: oneOf(p.tapZones, ['edges', 'sides', 'bottom', 'grid', 'off'], prev.tapZones),
    tapGrid: parseTapGrid(p.tapGrid, prev.tapGrid),
    headerLeft: oneOf(p.headerLeft, STATUS_ITEMS, prev.headerLeft),
    headerCentre: oneOf(p.headerCentre, STATUS_ITEMS, prev.headerCentre),
    headerRight: oneOf(p.headerRight, STATUS_ITEMS, prev.headerRight),
    footerLeft: oneOf(p.footerLeft, STATUS_ITEMS, prev.footerLeft),
    footerCentre: oneOf(p.footerCentre, STATUS_ITEMS, prev.footerCentre),
    footerRight: oneOf(p.footerRight, STATUS_ITEMS, prev.footerRight),
    invertTaps: bool('invertTaps', prev.invertTaps),
    volumeKeys: bool('volumeKeys', prev.volumeKeys),
    keepAwake: bool('keepAwake', prev.keepAwake),
    autoScroll: Math.round(num('autoScroll', 0, 10, prev.autoScroll)),
    autoPageSeconds: Math.round(num('autoPageSeconds', 5, 120, prev.autoPageSeconds)),
    ttsRate: step(num('ttsRate', 0.5, 2, prev.ttsRate), 0.05),
    ttsVoice: typeof p.ttsVoice === 'string' ? p.ttsVoice.replace(/[\u0000-\u001f\u007f]/g, '').slice(0, 200) : prev.ttsVoice,
    reduceMotion: bool('reduceMotion', prev.reduceMotion),
    lang: typeof p.lang === 'string' && /^[A-Za-z0-9-]{0,35}$/.test(p.lang) ? p.lang : prev.lang,
    dir: oneOf(p.dir, ['ltr', 'rtl', 'auto'], prev.dir),
    fontFaces: faces,
    systemDark,
    kind: oneOf(p.kind, ['book', 'web'], prev.kind),
    batteryLevel: has('batteryLevel') ? (typeof p.batteryLevel === 'number' && Number.isFinite(p.batteryLevel) ? clamp(p.batteryLevel, 0, 1) : null) : prev.batteryLevel,
    wpm: has('wpm') && typeof p.wpm === 'number' && Number.isFinite(p.wpm) ? (p.wpm <= 0 ? 0 : Math.round(clamp(p.wpm, 50, 1500))) : prev.wpm,
  };
}

/** Only the stored keys (what goes in `novels.*` and in a profile). */
export function storedSettings(s: Settings | StoredSettings): StoredSettings {
  const out = {} as Record<string, unknown>;
  for (const k of STORED_KEYS) out[k] = s[k];
  return out as unknown as StoredSettings;
}

// ---- profiles -----------------------------------------------------------------------------------------------

export const MAX_PROFILES = 5;
export const MAX_PROFILE_NAME = 40;

export interface Profile {
  name: string;
  settings: StoredSettings;
}

/**
 * `novels.profiles` (a JSON string or the parsed array): at most 5, names trimmed, non-empty, at most 40 characters,
 * unique (case-insensitive, the first wins); each profile's settings normalised over the defaults, stored keys only.
 */
export function normalizeProfiles(input: unknown): Profile[] {
  let v = input;
  if (typeof v === 'string') {
    try {
      v = JSON.parse(v);
    } catch {
      return [];
    }
  }
  if (!Array.isArray(v)) return [];
  const out: Profile[] = [];
  const seen = new Set<string>();
  for (const item of v) {
    if (out.length >= MAX_PROFILES) break;
    const o = item as { name?: unknown; settings?: unknown } | null;
    if (!o || typeof o !== 'object' || typeof o.name !== 'string') continue;
    const name = o.name.replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, MAX_PROFILE_NAME);
    if (!name || seen.has(name.toLowerCase())) continue;
    seen.add(name.toLowerCase());
    out.push({ name, settings: storedSettings(normalizeSettings(o.settings)) });
  }
  return out;
}

// ---- colours ------------------------------------------------------------------------------------------------

function rgbOf(hex: string): [number, number, number] {
  const n = parseInt(hex.slice(1), 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
}

function luminance(hex: string): number {
  const [r = 0, g = 0, b = 0] = rgbOf(hex).map((c) => {
    const s = c / 255;
    return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/** WCAG 2 contrast ratio of two `#RRGGBB` colours, 1..21. */
export function contrastRatio(a: string, b: string): number {
  const la = luminance(a);
  const lb = luminance(b);
  return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
}

const toHex = (rgb: number[]) => `#${rgb.map((c) => Math.round(c).toString(16).padStart(2, '0')).join('')}`.toUpperCase();

/**
 * `fg` as it is when it reaches `min` contrast against `bg`; otherwise mixed towards black or white (whichever side
 * can reach more contrast) in 5 % steps until it does.
 */
export function ensureContrast(fg: string, bg: string, min = MIN_CONTRAST): string {
  if (contrastRatio(fg, bg) >= min) return fg;
  const towards = contrastRatio('#000000', bg) >= contrastRatio('#FFFFFF', bg) ? 0 : 255;
  const src = rgbOf(fg);
  for (let k = 1; k < 20; k++) {
    const c = toHex(src.map((v) => v + ((towards - v) * k) / 20));
    if (contrastRatio(c, bg) >= min) return c;
  }
  return towards === 0 ? '#000000' : '#FFFFFF';
}

/** The theme shown: with `followSystem`, `dayTheme` or `nightTheme` by `dark`; otherwise `theme`. */
export function effectiveTheme(s: Settings, dark: boolean): ThemeName {
  return s.followSystem ? (dark ? s.nightTheme : s.dayTheme) : s.theme;
}

/** Background, text and link colours for a theme; custom text and link kept at 4.5:1 against the background. */
export function themeColours(s: Settings, theme: ThemeName): { bg: string; fg: string; link: string } {
  if (theme === 'custom') {
    const bg = s.customBg;
    return { bg, fg: ensureContrast(s.customFg, bg), link: ensureContrast(s.customLink, bg) };
  }
  const t = THEMES[theme];
  return { bg: t.bg, fg: t.fg, link: t.fg };
}

// ---- CSS ----------------------------------------------------------------------------------------------------

const cssString = (s: string) => `"${s.replace(/[\\"\n\r]/g, '')}"`;

export function fontFaceCss(faces: FontFaceSpec[]): string {
  return faces
    .map(
      (f) =>
        `@font-face{font-family:${cssString(f.family)};src:url(${cssString(f.url)});` +
        `font-weight:${/^[0-9 ]{1,9}$|^(normal|bold)$/.test(f.weight ?? '') ? f.weight : 'normal'};` +
        `font-style:${f.style ?? 'normal'};font-display:swap}`,
    )
    .join('\n');
}

export function fontStack(s: Pick<Settings, 'font' | 'customFontName'>): string {
  if (s.font === 'custom') return s.customFontName ? `${cssString(s.customFontName)}, ${FONT_STACKS.newsreader}` : FONT_STACKS.newsreader;
  return FONT_STACKS[s.font];
}

/** Justified text: asked for, or `auto` for a book. */
export const isJustified = (s: Pick<Settings, 'align' | 'kind'>) => s.align === 'justify' || (s.align === 'auto' && s.kind === 'book');
/** Drop cap and small-caps first line. */
export const hasDropCap = (s: Pick<Settings, 'dropCap' | 'kind'>) => s.dropCap === 'on' || (s.dropCap === 'auto' && s.kind === 'book');
/** Smart typography. */
export const hasSmartQuotes = (s: Pick<Settings, 'smartQuotes' | 'kind'>) => s.smartQuotes === 'on' || (s.smartQuotes === 'auto' && s.kind === 'book');

/** CSS custom properties for a settings object (the stylesheet reads only these). */
export function cssVars(s: Settings, dark = false): Record<string, string> {
  const c = themeColours(s, effectiveTheme(s, dark));
  return {
    '--nr-bg': c.bg,
    '--nr-fg': c.fg,
    '--nr-link': c.link,
    '--nr-font': fontStack(s),
    '--nr-size': `${s.fontSize}px`,
    '--nr-weight': String(s.fontWeight),
    '--nr-lh': String(s.lineSpacing),
    '--nr-pgap': `${s.paragraphSpacing}em`,
    '--nr-indent': `${s.paragraphIndent}em`,
    '--nr-ls': `${s.letterSpacing}em`,
    '--nr-ws': `${s.wordSpacing}em`,
    '--nr-align': isJustified(s) ? 'justify' : 'start',
    '--nr-hyphens': s.hyphenate ? 'auto' : 'manual',
    '--nr-margin': `${s.marginH}px`,
    '--nr-margin-v': `${s.marginV}px`,
    '--nr-dim': String(s.dim / 100),
    '--nr-dim-colour': DIM_COLOUR,
    ...Object.fromEntries(HIGHLIGHT_COLOURS.map((c, i) => [`--nr-hl${i}`, c])),
    '--nr-find': FIND_COLOUR,
    '--nr-accent': ACCENT,
    '--nr-on-accent': ON_ACCENT,
  };
}

export function applySettings(root: HTMLElement, s: Settings, styleEl?: HTMLStyleElement, dark = false) {
  for (const [k, v] of Object.entries(cssVars(s, dark))) root.style.setProperty(k, v);
  root.dataset.theme = effectiveTheme(s, dark);
  root.dataset.mode = s.mode;
  root.dataset.images = s.images;
  if (s.lang) root.setAttribute('lang', s.lang);
  else root.removeAttribute('lang');
  root.setAttribute('dir', s.dir);
  if (styleEl) styleEl.textContent = fontFaceCss(s.fontFaces);
}

export function prefersReducedMotion(win: Window = window): boolean {
  return !!win.matchMedia?.('(prefers-reduced-motion: reduce)').matches;
}

export function prefersDark(win: Window = window): boolean {
  return !!win.matchMedia?.('(prefers-color-scheme: dark)').matches;
}

// ---- publisher styles ---------------------------------------------------------------------------------------

/** Properties a publisher stylesheet may set: typography only, never layout, positions or URLs. */
const PUBLISHER_PROPS = new Set([
  'text-align', 'text-indent', 'text-transform', 'font-style', 'font-weight', 'font-variant', 'font-variant-caps',
  'font-size', 'letter-spacing', 'word-spacing', 'margin-top', 'margin-bottom', 'text-decoration',
  'text-decoration-line', 'font-feature-settings', 'hanging-punctuation',
]);

/**
 * A book's own stylesheet, cut down to what survives sanitising: element selectors only (chapters lose their
 * classes and ids), typographic properties only, every selector scoped under `.nr-flow` (`html`/`body` become
 * `.nr-flow` itself). At-rules, `url(...)`, `expression` and `!important` are dropped.
 */
export function scopePublisherCss(css: string): string {
  const src = css.replace(/\/\*[\s\S]*?\*\//g, '').replace(/@[^{;]*;/g, '');
  const out: string[] = [];
  let i = 0;
  while (i < src.length) {
    const open = src.indexOf('{', i);
    if (open < 0) break;
    const head = src.slice(i, open).trim();
    // Skip a whole at-rule block (with nested braces).
    if (head.startsWith('@')) {
      let depth = 1;
      let j = open + 1;
      for (; j < src.length && depth > 0; j++) {
        if (src[j] === '{') depth++;
        else if (src[j] === '}') depth--;
      }
      i = j;
      continue;
    }
    const close = src.indexOf('}', open);
    if (close < 0) break;
    const body = src.slice(open + 1, close);
    i = close + 1;
    const selectors = head
      .split(',')
      .map((x) => x.trim())
      .filter((x) => {
        const bare = x.replace(/::?(?:first-child|first-of-type|last-child|last-of-type|first-letter|first-line)\b/gi, '');
        return !!bare.trim() && /^[a-z0-9\s>+~*-]+$/i.test(bare);
      })
      .map((x) => {
        let rest = x;
        rest = rest.replace(/^html\b\s*>?\s*/i, '');
        rest = rest.replace(/^body\b\s*>?\s*/i, '');
        return rest ? `.nr-flow ${rest}` : '.nr-flow';
      });
    if (!selectors.length) continue;
    const decls = body
      .split(';')
      .map((d) => d.trim())
      .flatMap((d) => {
        const c = d.indexOf(':');
        if (c < 0) return [];
        const prop = d.slice(0, c).trim().toLowerCase();
        const value = d.slice(c + 1).trim();
        if (!PUBLISHER_PROPS.has(prop) || !value || /url\(|expression|!important|[<>{}\\]/i.test(value)) return [];
        return [`${prop}:${value}`];
      });
    if (decls.length) out.push(`${selectors.join(',')}{${decls.join(';')}}`);
  }
  return out.join('\n');
}
