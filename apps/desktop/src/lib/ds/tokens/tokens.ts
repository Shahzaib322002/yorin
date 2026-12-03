/**
 * The single source of the design tokens. `scripts/gen-tokens.ts` turns it into `tokens.css` (custom
 * properties) and `tokens.json` (DTCG-shaped, ready to move to `contracts/design/tokens.json`).
 * Palette colours are not here: they depend on the user's theme and are applied at runtime by `theme.ts`.
 */

export type ModeId = 'manga' | 'anime' | 'movies';

/** Each mode shares the skeleton and gets its own accent, as the iOS `MediaMode.tint` (accent, pink, orange). */
export const modeAccents: Record<ModeId, { light: string; dark: string; glow: string }> = {
  manga: { light: 'var(--color-primary)', dark: 'var(--color-primary)', glow: 'var(--color-primary)' },
  anime: { light: '#FF2D55', dark: '#FF375F', glow: '#FF5C8A' },
  movies: { light: '#F28A00', dark: '#FF9F0A', glow: '#FFB547' },
};

/** Brand colours from the Crescent O palette (brand guide, palette.json). */
export const brand = {
  primary: '#1E1F55',
  accent: '#FFC27A',
  night: '#0F1030',
  light: '#F6F1E6',
  moon: '#F3EAD3',
  dusk: '#2A2B6E',
};

/** iOS system colours used for icon squares (Settings, What's new), light / dark. */
export const system = {
  red: ['#FF3B30', '#FF453A'],
  orange: ['#FF9500', '#FF9F0A'],
  yellow: ['#FFCC00', '#FFD60A'],
  green: ['#34C759', '#30D158'],
  mint: ['#00C7BE', '#63E6E2'],
  teal: ['#30B0C7', '#40C8E0'],
  cyan: ['#32ADE6', '#64D2FF'],
  blue: ['#007AFF', '#0A84FF'],
  indigo: ['#5856D6', '#5E5CE6'],
  purple: ['#AF52DE', '#BF5AF2'],
  pink: ['#FF2D55', '#FF375F'],
  brown: ['#A2845E', '#AC8E68'],
  gray: ['#8E8E93', '#98989D'],
} as const;
export type SystemColor = keyof typeof system;

export const font = {
  sans: "'Outfit', 'Zen Kaku Gothic New', -apple-system, BlinkMacSystemFont, 'Segoe UI Variable Text', 'Segoe UI', system-ui, sans-serif",
  jp: "'Zen Kaku Gothic New', 'Outfit', 'Hiragino Sans', 'Yu Gothic UI', sans-serif",
  mono: "ui-monospace, 'SF Mono', 'Cascadia Code', Menlo, Consolas, monospace",
};

/** The type scale: [size px, line height, weight, tracking em]. Plan §1.11: 12/13/15/17/22/28/34, plus a hero size. */
export const type = {
  caption: [12, 1.35, 500, 0.01],
  footnote: [13, 1.4, 400, 0],
  body: [15, 1.5, 400, 0],
  headline: [17, 1.35, 600, -0.005],
  title3: [22, 1.25, 600, -0.01],
  title2: [28, 1.2, 700, -0.015],
  title1: [34, 1.12, 700, -0.02],
  display: [52, 1.04, 700, -0.03],
} as const;

/** A 4 px grid. */
export const space = {
  0: 0,
  1: 4,
  2: 8,
  3: 12,
  4: 16,
  5: 20,
  6: 24,
  7: 32,
  8: 40,
  9: 48,
  10: 64,
  11: 80,
} as const;

/** Corner radii. Cards use 18 like the iOS sheets and onboarding cards; the brand stage 28. */
export const radius = { xs: 6, sm: 8, md: 12, lg: 18, xl: 28, pill: 999 } as const;

export const shadow = {
  1: '0 1px 2px rgb(0 0 0 / 0.06), 0 1px 1px rgb(0 0 0 / 0.04)',
  2: '0 6px 16px -4px rgb(0 0 0 / 0.14), 0 2px 6px -2px rgb(0 0 0 / 0.08)',
  3: '0 24px 48px -12px rgb(0 0 0 / 0.28), 0 8px 20px -8px rgb(0 0 0 / 0.16)',
  poster: '0 14px 28px -10px rgb(0 0 0 / 0.38)',
} as const;

/** Motion: short and spring-like (plan §1.12). `spring` is a CSS `linear()` approximation of SwiftUI's `.smooth`. */
export const motion = {
  durFast: '120ms',
  durBase: '180ms',
  durSlow: '240ms',
  durPage: '420ms',
  easeOut: 'cubic-bezier(0.22, 1, 0.36, 1)',
  easeInOut: 'cubic-bezier(0.65, 0, 0.35, 1)',
  spring:
    'linear(0, 0.009, 0.035 2.1%, 0.141 4.4%, 0.723 12.9%, 0.938 16.7%, 1.017 19.4%, 1.067, 1.099 24.3%, 1.108 26%, 1.103 27.9%, 1.077 32.1%, 0.997 41.3%, 0.981 45.4%, 0.976 49.5%, 0.983 56.3%, 1.001 68.3%, 1)',
} as const;

export const layout = {
  titlebar: 52,
  sidebar: 236,
  sidebarCollapsed: 68,
  contentMax: 1480,
} as const;

export const tokens = { modeAccents, brand, system, font, type, space, radius, shadow, motion, layout };
