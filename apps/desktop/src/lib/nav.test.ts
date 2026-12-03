import { describe, expect, it } from 'vitest';
import { leavesOnModeSwitch } from './nav';

describe('leavesOnModeSwitch', () => {
  it('leaves title, manga and source pages', () => {
    expect(leavesOnModeSwitch('/title/movie/tt123')).toBe(true);
    expect(leavesOnModeSwitch('/manga/42')).toBe(true);
    expect(leavesOnModeSwitch('/sources/mangadex')).toBe(true);
  });
  it('keeps sections that exist in every mode', () => {
    for (const p of [
      '/',
      '/library',
      '/discover',
      '/search',
      '/sources',
      '/tracking',
      '/downloads',
      '/settings/player',
    ]) {
      expect(leavesOnModeSwitch(p)).toBe(false);
    }
  });
});
