import { describe, expect, it } from 'vitest';
import { playerDefaults, qualityHeight, sanitizePlayerPrefs } from './prefs';

describe('player prefs', () => {
  it('continues with the last source on Play by default', () => {
    expect(playerDefaults.playPress).toBe('continue');
    expect(playerDefaults.quality).toBe('best');
    expect(sanitizePlayerPrefs(undefined).playPress).toBe('continue');
    expect(sanitizePlayerPrefs({ playPress: 'nope' }).playPress).toBe('continue');
    for (const v of ['continue', 'ask', 'best'] as const)
      expect(sanitizePlayerPrefs({ playPress: v }).playPress).toBe(v);
  });

  it('keeps only an explicit "Play the best stream" from older settings', () => {
    // The old key was written back with its default, so "ask" can't be told from never touched.
    expect(sanitizePlayerPrefs({ onPlay: 'best' }).playPress).toBe('best');
    expect(sanitizePlayerPrefs({ onPlay: 'ask' }).playPress).toBe('continue');
    expect(sanitizePlayerPrefs({ pickStream: 'never' }).playPress).toBe('best');
    expect(sanitizePlayerPrefs({ pickStream: 'first' }).playPress).toBe('continue');
    expect(sanitizePlayerPrefs({ pickStream: 'never', onPlay: 'ask' }).playPress).toBe('continue');
    // The new key wins, so a later "Always ask" stays.
    expect(sanitizePlayerPrefs({ onPlay: 'best', playPress: 'ask' }).playPress).toBe('ask');
    expect('onPlay' in sanitizePlayerPrefs({ onPlay: 'best' })).toBe(false);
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
