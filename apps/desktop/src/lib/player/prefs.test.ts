import { describe, expect, it } from 'vitest';
import { playerDefaults, qualityHeight, sanitizePlayerPrefs } from './prefs';

describe('player prefs', () => {
  it('plays with one click by default: the stream list only the first time per title', () => {
    expect(playerDefaults.pickStream).toBe('first');
    expect(playerDefaults.quality).toBe('best');
    expect(sanitizePlayerPrefs(undefined).pickStream).toBe('first');
  });

  it('moves settings saved before quick play to one-click Play, and keeps a later choice', () => {
    expect(sanitizePlayerPrefs({ pickStream: 'always' }).pickStream).toBe('first');
    expect(sanitizePlayerPrefs({ pickStream: 'never' }).pickStream).toBe('never');
    expect(sanitizePlayerPrefs({ pickStream: 'always', quality: 'best' }).pickStream).toBe('always');
  });

  it('reads the preferred quality', () => {
    const p = sanitizePlayerPrefs({ quality: '1080', preferSmaller: true });
    expect(p.quality).toBe('1080');
    expect(p.preferSmaller).toBe(true);
    expect(sanitizePlayerPrefs({ quality: '999' }).quality).toBe('best');
    expect(qualityHeight('720')).toBe(720);
    expect(qualityHeight('best')).toBeNull();
  });

  it('reads the audio output, and plays to the system default without a valid one', () => {
    expect(playerDefaults.audioOutput).toBeNull();
    const tv = { id: 'wasapi/{0.0.0.00000000}.{abc}', name: 'LG TV (NVIDIA High Definition Audio)' };
    expect(sanitizePlayerPrefs({ audioOutput: tv }).audioOutput).toEqual(tv);
    expect(sanitizePlayerPrefs({ audioOutput: { id: 'coreaudio/x' } }).audioOutput).toEqual({
      id: 'coreaudio/x',
      name: 'coreaudio/x',
    });
    for (const bad of [null, 'wasapi/x', { id: '' }, { id: 'auto', name: 'Auto' }, { id: 7 }])
      expect(sanitizePlayerPrefs({ audioOutput: bad }).audioOutput).toBeNull();
  });
});
