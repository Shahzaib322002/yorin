import { describe, expect, it } from 'vitest';
import { settingsPages } from '$lib/commands';
import { searchSettings } from './search';

describe('searchSettings', () => {
  it('finds a page by what is on it, not only by its name', () => {
    const [hit] = searchSettings(settingsPages, 'torrent');
    expect(hit).toMatchObject({ id: 'player', anchor: 'torrents' });
    expect(searchSettings(settingsPages, 'vpn')[0]?.id).toBe('player');
    expect(searchSettings(settingsPages, 'subtitles')[0]?.id).toBe('player');
    expect(searchSettings(settingsPages, 'anilist')[0]?.id).toBe('tracking');
  });

  it('finds categories and smart categories in Library', () => {
    expect(searchSettings(settingsPages, 'smart categories')[0]).toMatchObject({
      id: 'library',
      anchor: 'categories',
    });
    expect(searchSettings(settingsPages, 'hide default')[0]?.id).toBe('library');
  });

  it('finds every "When I press Play" choice', () => {
    for (const q of ['continue with last source', 'last source', 'always ask', 'play the best stream'])
      expect(searchSettings(settingsPages, q)[0]?.id).toBe('player');
  });

  it('still finds pages by name, best first', () => {
    const [hit] = searchSettings(settingsPages, 'appearance');
    expect(hit).toMatchObject({ id: 'appearance', match: null });
  });

  it('returns nothing for nonsense', () => {
    expect(searchSettings(settingsPages, 'zzzqqq')).toEqual([]);
  });
});
