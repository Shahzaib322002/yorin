import { describe, expect, it } from 'vitest';
import {
  DEFAULT_SETTINGS,
  DEFAULT_STORED,
  STORED_KEYS,
  THEMES,
  contrastRatio,
  cssVars,
  effectiveTheme,
  ensureContrast,
  fontFaceCss,
  normalizeProfiles,
  normalizeSettings,
  scopePublisherCss,
  storedSettings,
} from '../src/settings';
import { autoColumns, computeGeometry } from '../src/paginate';
import { readFixture } from './helpers';

interface Fixture {
  defaults: Record<string, unknown>;
  cases: { name: string; prev?: unknown; input: unknown; expected: Record<string, unknown> }[];
  contrast: { cases: { fg: string; bg: string; ratio: number; adjusted: string }[] };
  profiles: { cases: { name: string; input: string; expected: { name: string; settings: Record<string, unknown> }[] }[] };
}
const fx = JSON.parse(readFixture('reader/settings-cases.json')) as Fixture;

describe('settings fixture (contracts/fixtures/novels/reader/settings-cases.json)', () => {
  it('defaults are the stored defaults, key for key', () => {
    expect(DEFAULT_STORED).toEqual(fx.defaults);
    expect(Object.keys(fx.defaults).sort()).toEqual([...STORED_KEYS].sort());
  });
  for (const c of fx.cases) {
    it(c.name, () => {
      const prev = c.prev === undefined ? DEFAULT_SETTINGS : normalizeSettings(c.prev);
      const out = storedSettings(normalizeSettings(c.input, prev));
      expect(out).toEqual({ ...fx.defaults, ...c.expected });
    });
  }
  for (const c of fx.contrast.cases) {
    it(`contrast ${c.fg} on ${c.bg}`, () => {
      expect(Math.round(contrastRatio(c.fg, c.bg) * 100) / 100).toBe(c.ratio);
      expect(ensureContrast(c.fg, c.bg)).toBe(c.adjusted);
      expect(contrastRatio(c.adjusted, c.bg)).toBeGreaterThanOrEqual(c.fg === c.adjusted ? 0 : 4.5);
    });
  }
  for (const c of fx.profiles.cases) {
    it(`profiles: ${c.name}`, () => {
      expect(normalizeProfiles(c.input)).toEqual(
        c.expected.map((p) => ({ name: p.name, settings: { ...fx.defaults, ...p.settings } })),
      );
    });
  }
});

describe('settings', () => {
  it('themes are the design colours', () => {
    expect(THEMES.paper).toEqual({ bg: '#FBF8F1', fg: '#1E1F55' });
    expect(THEMES.sepia).toEqual({ bg: '#F2E6CF', fg: '#3B2E1E' });
    expect(THEMES.night).toEqual({ bg: '#17131F', fg: '#E9DFCB' });
    expect(THEMES.black).toEqual({ bg: '#000000', fg: '#C9C6B4' });
  });
  it('built-in themes pass 4.5:1', () => {
    for (const t of Object.values(THEMES)) expect(contrastRatio(t.fg, t.bg)).toBeGreaterThanOrEqual(4.5);
  });
  it('emits css variables', () => {
    expect(cssVars(normalizeSettings({ theme: 'black', justify: true }))).toMatchObject({
      '--nr-bg': '#000000',
      '--nr-align': 'justify',
      '--nr-size': '18px',
      '--nr-margin': '32px',
      '--nr-pgap': '1em',
      '--nr-hyphens': 'auto',
      '--nr-dim': '0',
    });
  });
  it('custom colours are contrast-adjusted in the css, not in the stored value', () => {
    const s = normalizeSettings({ theme: 'custom', customBg: '#777777', customFg: '#888888', customLink: '#7A7A7A' });
    expect(s.customFg).toBe('#888888');
    const v = cssVars(s);
    expect(v['--nr-bg']).toBe('#777777');
    expect(contrastRatio(v['--nr-fg'], '#777777')).toBeGreaterThanOrEqual(4.5);
    expect(contrastRatio(v['--nr-link'], '#777777')).toBeGreaterThanOrEqual(4.5);
  });
  it('follow system picks the day or night theme', () => {
    const s = normalizeSettings({ followSystem: true, theme: 'sepia', dayTheme: 'paper', nightTheme: 'black' });
    expect(effectiveTheme(s, false)).toBe('paper');
    expect(effectiveTheme(s, true)).toBe('black');
    expect(effectiveTheme({ ...s, followSystem: false }, true)).toBe('sepia');
    expect(cssVars(s, true)['--nr-bg']).toBe('#000000');
  });
  it('custom font goes first in the stack', () => {
    expect(cssVars(normalizeSettings({ font: 'custom', customFontName: 'Mine' }))['--nr-font']).toMatch(/^"Mine", "Newsreader"/);
    expect(cssVars(normalizeSettings({ font: 'custom' }))['--nr-font']).toMatch(/^"Newsreader"/);
  });
  it('runtime keys: systemDark and wpm', () => {
    expect(normalizeSettings({ systemDark: true, wpm: 9999 })).toMatchObject({ systemDark: true, wpm: 1500 });
    expect(normalizeSettings({ systemDark: null }, normalizeSettings({ systemDark: true })).systemDark).toBeNull();
    expect(normalizeSettings({ wpm: 0 }).wpm).toBe(0);
  });
  it('font faces are sanitised', () => {
    const css = fontFaceCss([{ family: 'A"; x', url: 'f.woff2")', style: 'italic' }]);
    expect(css).not.toContain('"; x');
    expect(css).toContain('font-style:italic');
  });
});

describe('publisher styles', () => {
  it('keeps element selectors and typographic properties, scoped', () => {
    const css = scopePublisherCss(`
      @import url(x.css);
      @font-face { font-family: X; src: url(x.ttf) }
      /* comment */
      body { text-align: justify; position: fixed }
      p { text-indent: 1.5em; margin-top: 0; color: red; background: url(evil.png) }
      p.first, #x { font-weight: bold }
      h2:first-child, blockquote > p::first-line { font-variant: small-caps }
      @media screen { p { text-indent: 9em } }
      em { font-style: normal !important }
      a:hover { text-decoration: none }`);
    expect(css).toBe(
      [
        '.nr-flow{text-align:justify}',
        '.nr-flow p{text-indent:1.5em;margin-top:0}',
        '.nr-flow h2:first-child,.nr-flow blockquote > p::first-line{font-variant:small-caps}',
      ].join('\n'),
    );
  });
});

describe('geometry', () => {
  it('uses the margin on narrow screens', () => {
    expect(computeGeometry(400, 32, 700)).toEqual({ padX: 32, colWidth: 336 });
  });
  it('caps the measure and centres on wide screens', () => {
    expect(computeGeometry(1400, 32, 600)).toEqual({ padX: 400, colWidth: 600 });
  });
  it('page stride equals the width', () => {
    const g = computeGeometry(1001, 40, 600);
    expect(g.colWidth + 2 * g.padX).toBe(1001);
  });
  it('no cap when the measure is 0', () => {
    expect(computeGeometry(1400, 32, 0)).toEqual({ padX: 32, colWidth: 1336 });
  });
  it('two columns: each centred in its half, columns plus gaps make one page', () => {
    const g = computeGeometry(1401, 32, 500, 2);
    expect(g.colWidth).toBe(500.5); // the odd pixel is shared: a page is exactly two slices
    expect(2 * (g.colWidth + 2 * g.padX)).toBe(1401);
    const n = computeGeometry(700, 32, 500, 2);
    expect(n.padX).toBe(32);
    expect(n.colWidth).toBe(350 - 64);
  });
  it('auto columns: two when the page is wider than about twice the line', () => {
    expect(autoColumns(1400, 600, 32)).toBe(2);
    expect(autoColumns(1199, 600, 32)).toBe(1);
    expect(autoColumns(1200, 600, 32)).toBe(2);
    expect(autoColumns(1024, 600, 32)).toBe(1);
  });
});
