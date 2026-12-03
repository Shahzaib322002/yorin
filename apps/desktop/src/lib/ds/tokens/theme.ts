import { blend, contrast, toCss, withAlpha } from './color.ts';
import { resolvePalette, type Palette, type PaletteId } from './palettes.ts';
import { modeAccents, system, type ModeId } from './tokens.ts';

export type Scheme = 'light' | 'dark';

/**
 * Turns a palette into the semantic colour variables every component reads. Surfaces follow the iOS code:
 * `surface` is the background tinted 7.5% toward primary (`Palette.surface`), `card` is
 * `Palette.card(dark:)` from ChapterListComponents.swift.
 */
export function themeVars(palette: Palette, scheme: Scheme, black = false): Record<string, string> {
  const dark = scheme === 'dark';
  const { primary, onPrimary, background: bg, onSurface: fg, secondary } = palette;
  const card = dark ? blend(blend(bg, '#FFFFFF', 0.07), primary, 0.05) : blend(bg, '#FFFFFF', 0.75);
  const elevated = dark ? blend(blend(bg, '#FFFFFF', 0.11), primary, 0.06) : blend(bg, '#FFFFFF', 0.92);
  const surface = blend(bg, primary, 0.075);
  // The primary as text on the card colour when it reads, otherwise plain text (`readableAccent(on:)`).
  const accentText = contrast(primary, card) >= 3 ? primary : fg;
  const sidebar = dark ? blend(bg, '#000000', black ? 0 : 0.18) : blend(bg, primary, 0.035);
  const vars: Record<string, string> = {
    'color-bg': bg,
    'color-bg-raised': toCss(dark ? blend(bg, '#FFFFFF', 0.03) : blend(bg, '#FFFFFF', 0.4)),
    'color-surface': toCss(surface),
    'color-card': toCss(card),
    'color-elevated': toCss(elevated),
    'color-sidebar': toCss(sidebar),
    'color-sidebar-glass': toCss(withAlpha(sidebar, dark ? 0.55 : 0.5)),
    'color-overlay': dark ? 'rgb(0 0 0 / 0.55)' : 'rgb(10 10 30 / 0.28)',
    'color-text': fg,
    'color-text-2': toCss(withAlpha(fg, dark ? 0.64 : 0.6)),
    'color-text-3': toCss(withAlpha(fg, dark ? 0.42 : 0.38)),
    'color-separator': toCss(withAlpha(fg, dark ? 0.1 : 0.09)),
    'color-hairline': toCss(withAlpha(fg, dark ? 0.07 : 0.06)),
    'color-fill': toCss(withAlpha(fg, dark ? 0.08 : 0.055)),
    'color-fill-2': toCss(withAlpha(fg, dark ? 0.13 : 0.09)),
    'color-hover': toCss(withAlpha(fg, dark ? 0.06 : 0.045)),
    'color-primary': primary,
    'color-on-primary': onPrimary,
    'color-secondary': secondary,
    'color-primary-soft': toCss(withAlpha(primary, dark ? 0.2 : 0.12)),
    'color-accent-text': accentText,
    'color-focus': toCss(withAlpha(primary, 0.55)),
    'color-danger': system.red[dark ? 1 : 0],
    'color-success': system.green[dark ? 1 : 0],
    'color-warning': system.orange[dark ? 1 : 0],
  };
  for (const [name, color] of Object.entries(system)) vars[`sys-${name}`] = color[dark ? 1 : 0];
  for (const [mode, accent] of Object.entries(modeAccents) as [ModeId, (typeof modeAccents)[ModeId]][]) {
    vars[`mode-${mode}`] = mode === 'manga' ? primary : accent[dark ? 'dark' : 'light'];
    vars[`mode-${mode}-glow`] = mode === 'manga' ? primary : accent.glow;
    vars[`mode-${mode}-on`] = mode === 'manga' ? onPrimary : '#FFFFFF';
  }
  return vars;
}

export function themeFor(id: PaletteId, scheme: Scheme, black: boolean) {
  return themeVars(resolvePalette(id, scheme === 'dark', black), scheme, black);
}

/** Writes the theme onto an element (the document root at runtime). */
export function applyTheme(el: HTMLElement, id: PaletteId, scheme: Scheme, black: boolean) {
  for (const [k, v] of Object.entries(themeFor(id, scheme, black))) el.style.setProperty(`--${k}`, v);
  el.dataset.theme = scheme;
  el.style.colorScheme = scheme;
}
