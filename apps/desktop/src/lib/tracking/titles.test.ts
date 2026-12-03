import { describe, expect, it } from 'vitest';
import { settings } from '$lib/settings/settings.svelte';
import { titleAliases } from './aliases.svelte';
import {
  displayTitle,
  englishMatches,
  libraryOtherTitle,
  libraryTitle,
  normaliseTitle,
  pickLibraryTitle,
  pickOtherTitle,
  pickTitle,
} from './titles';

const frieren = { title: 'Sousou no Frieren', englishTitle: "Frieren: Beyond Journey's End" };

describe('English titles', () => {
  it('shows the English title only when on and AniList has one', () => {
    expect(pickTitle(frieren, false)).toBe('Sousou no Frieren');
    expect(pickTitle(frieren, true)).toBe("Frieren: Beyond Journey's End");
    expect(pickTitle({ title: 'Mushishi', englishTitle: null }, true)).toBe('Mushishi');
    expect(pickTitle({ title: 'Mushishi', englishTitle: '  ' }, true)).toBe('Mushishi');
    expect(pickTitle({ title: 'Mushishi' }, true)).toBe('Mushishi');
  });

  it('follows the setting, off by default', () => {
    expect(settings.value.englishTitles).toBe(false);
    expect(displayTitle(frieren)).toBe('Sousou no Frieren');
    settings.set('englishTitles', true);
    expect(displayTitle(frieren)).toBe("Frieren: Beyond Journey's End");
    settings.set('englishTitles', false);
  });
});

// The test vectors of docs/english-titles.md.
describe('library titles', () => {
  it('normalises', () => {
    expect(normaliseTitle('Kaguya-sama: Love Is War')).toBe('kaguya sama love is war');
    expect(normaliseTitle('  ＯＮＥ　ＰＩＥＣＥ ')).toBe('one piece');
    expect(normaliseTitle('Re:Zero kara Hajimeru Isekai Seikatsu')).toBe(
      're zero kara hajimeru isekai seikatsu',
    );
    expect(normaliseTitle('Pokémon')).toBe('pokémon');
    expect(normaliseTitle('進撃の巨人')).toBe('進撃の巨人');
  });

  it('displays by the spec', () => {
    const kaguya = 'Kaguya-sama wa Kokurasetai';
    const en = 'Kaguya-sama: Love Is War';
    expect(pickLibraryTitle(kaguya, 'manga', true, en)).toBe(en);
    expect(pickLibraryTitle(kaguya, 'manga', false, en)).toBe(kaguya);
    expect(pickLibraryTitle('One Piece', 'anime', true, 'ONE PIECE')).toBe('One Piece');
    expect(pickLibraryTitle('Frieren', 'anime', true, null)).toBe('Frieren');
    expect(pickLibraryTitle('Dune', null, true, 'Dune: Part One')).toBe('Dune');
    expect(pickOtherTitle(kaguya, 'manga', true, en)).toBe(kaguya);
    expect(pickOtherTitle(kaguya, 'manga', false, en)).toBe(en);
    expect(pickOtherTitle('One Piece', 'anime', true, 'ONE PIECE')).toBeNull();
  });

  it('reads the cache by kind and normalised title', () => {
    titleAliases.set([
      { titleKey: 'kaguya sama wa kokurasetai', kind: 'manga', english: 'Kaguya-sama: Love Is War' },
    ]);
    expect(libraryTitle('Kaguya-sama wa Kokurasetai', 'manga')).toBe('Kaguya-sama wa Kokurasetai');
    expect(libraryOtherTitle('Kaguya-sama wa Kokurasetai', 'manga')).toBe('Kaguya-sama: Love Is War');
    expect(englishMatches('Kaguya-sama wa Kokurasetai', 'manga', 'love is war')).toBe(true);
    settings.set('englishTitles', true);
    expect(libraryTitle('KAGUYA-SAMA WA KOKURASETAI', 'manga')).toBe('Kaguya-sama: Love Is War');
    expect(libraryTitle('Kaguya-sama wa Kokurasetai', 'anime')).toBe('Kaguya-sama wa Kokurasetai');
    expect(libraryTitle('Kaguya-sama wa Kokurasetai', 'tv')).toBe('Kaguya-sama wa Kokurasetai');
    expect(libraryOtherTitle('Kaguya-sama wa Kokurasetai', 'manga')).toBe('Kaguya-sama wa Kokurasetai');
    settings.set('englishTitles', false);
    titleAliases.set([]);
  });
});
