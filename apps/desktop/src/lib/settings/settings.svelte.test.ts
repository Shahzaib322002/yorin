import { describe, expect, it } from 'vitest';
import { settings } from './settings.svelte';

describe('settings store', () => {
  // Regression: spreading the reactive value left nested $state proxies (enabledModes) inside, and
  // sanitize()'s structuredClone threw, so "Start using Yorin" and every settings change did nothing.
  it('updates and sets values while nested objects are reactive proxies', () => {
    settings.set('enabledModes', { ...settings.value.enabledModes, anime: true });
    expect(() => settings.update({ onboarded: true })).not.toThrow();
    expect(settings.value.onboarded).toBe(true);
    expect(() => settings.set('pureBlack', true)).not.toThrow();
    expect(settings.value.pureBlack).toBe(true);
    expect(settings.value.enabledModes.anime).toBe(true);
  });
});
