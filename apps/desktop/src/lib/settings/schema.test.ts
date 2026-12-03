import { describe, expect, it } from 'vitest';
import { defaults, sanitize } from './schema';

describe('settings schema', () => {
  it('falls back to defaults for missing or broken input', () => {
    expect(sanitize(null)).toEqual(defaults);
    expect(sanitize('nope')).toEqual(defaults);
  });

  it('keeps valid values and drops invalid ones', () => {
    const s = sanitize({
      themeMode: 'dark',
      lightPalette: 'tako',
      darkPalette: 'not-a-palette',
      textScale: 4,
      extra: 1,
    });
    expect(s.themeMode).toBe('dark');
    expect(s.lightPalette).toBe('tako');
    expect(s.darkPalette).toBe(defaults.darkPalette);
    expect(s.textScale).toBe(1);
    expect('extra' in s).toBe(false);
  });

  it('never allows every mode off, and moves off a disabled mode', () => {
    expect(sanitize({ enabledModes: { manga: false, anime: false, movies: false } }).enabledModes).toEqual(
      defaults.enabledModes,
    );
    const s = sanitize({ mode: 'anime', enabledModes: { manga: true, anime: false, movies: true } });
    expect(s.mode).toBe('manga');
  });
});

describe('reader settings group', () => {
  it('defaults when missing and keeps valid fields one by one', () => {
    expect(sanitize({}).reader).toEqual(defaults.reader);
    const s = sanitize({
      reader: { mode: 'strip', stripWidth: 300, direction: 'rtl', brightness: 120, extra: 1 },
    });
    expect(s.reader.mode).toBe('strip');
    expect(s.reader.direction).toBe('rtl');
    expect(s.reader.brightness).toBe(120);
    expect(s.reader.stripWidth).toBe(defaults.reader.stripWidth);
    expect('extra' in s.reader).toBe(false);
  });
});
