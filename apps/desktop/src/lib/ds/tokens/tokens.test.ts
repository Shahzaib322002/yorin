import { describe, expect, it } from 'vitest';
import { blend, contrast, parseHex, seedHue, toHex } from './color.ts';
import { palettes, resolvePalette } from './palettes.ts';
import { themeVars } from './theme.ts';

describe('colour helpers', () => {
  it('parses and prints hex', () => {
    expect(parseHex('#1C67E9')).toEqual({ r: 0x1c, g: 0x67, b: 0xe9, a: 1 });
    expect(toHex(parseHex('#abc'))).toBe('#AABBCC');
  });

  it('blends like Android blendARGB / iOS blended(with:ratio:)', () => {
    // Palette.surface for Tachiyomi light: background tinted 7.5% toward primary.
    expect(toHex(blend('#F2F2F2', '#1C67E9', 0.075))).toBe('#E2E8F1');
    expect(toHex(blend('#000000', '#FFFFFF', 0.5))).toBe('#808080');
  });

  it('computes WCAG contrast', () => {
    expect(contrast('#000000', '#FFFFFF')).toBeCloseTo(21, 0);
    expect(contrast('#777777', '#777777')).toBeCloseTo(1, 5);
  });

  it('seeds hues deterministically', () => {
    expect(seedHue('frieren')).toBe(seedHue('frieren'));
    expect(seedHue('frieren')).not.toBe(seedHue('dandadan'));
  });
});

describe('palettes (ported from AppTheme.swift)', () => {
  it('has the twelve iOS themes plus the Yorin palette first', () => {
    expect(palettes).toHaveLength(13);
    expect(palettes[0]!.id).toBe('yorin');
  });

  it('keeps the iOS values exactly', () => {
    const tako = palettes.find((p) => p.id === 'tako')!;
    expect(tako.light).toEqual({
      primary: '#66577E',
      secondary: '#3F2B49',
      onPrimary: '#F3B375',
      background: '#F2EDF7',
      onSurface: '#000000',
    });
    expect(tako.dark?.primary).toBe('#F3B375');
  });

  it('keeps Yotsuba light only and applies pure black in dark mode', () => {
    expect(resolvePalette('yotsuba', true)).toEqual(resolvePalette('yotsuba', false));
    expect(resolvePalette('tachiyomi', true, true).background).toBe('#000000');
    expect(resolvePalette('tachiyomi', false, true).background).toBe('#F2F2F2');
  });
});

describe('theme variables', () => {
  it('falls back to the text colour when the accent is unreadable on cards', () => {
    // Teal light (#05B1A4) is too pale for small text on its card colour (readableAccent(on:)).
    const v = themeVars(resolvePalette('tealAndSapphire', false), 'light');
    expect(v['color-accent-text']).toBe('#000000');
    const blue = themeVars(resolvePalette('tachiyomi', false), 'light');
    expect(blue['color-accent-text']).toBe('#1C67E9');
  });

  it('gives each mode its own accent; manga follows the palette', () => {
    const v = themeVars(resolvePalette('yorin', true), 'dark');
    expect(v['mode-manga']).toBe('#FFC27A');
    expect(v['mode-anime']).toBe('#FF375F');
    expect(v['mode-movies']).toBe('#FF9F0A');
  });
});
