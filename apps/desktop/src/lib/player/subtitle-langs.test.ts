import { describe, expect, it } from 'vitest';
import { sanitizePlayerPrefs } from './prefs';
import {
  filterTracks,
  inLanguages,
  languagesChosen,
  isSubtitleFile,
  langFlag,
  sectionOf,
  subtitleLangName,
  wantedLanguages,
} from './subtitle-langs';

describe('subtitle languages', () => {
  it('gives flags for languages and regions', () => {
    expect(langFlag('en')).toBe('🇬🇧');
    expect(langFlag('eng')).toBe('🇬🇧');
    expect(langFlag('pt-BR')).toBe('🇧🇷');
    expect(langFlag('es-419')).toBe('🇲🇽');
    expect(langFlag('xx')).toBe('');
    expect(langFlag(null)).toBe('');
  });

  it('names languages', () => {
    expect(subtitleLangName('spa')).toBe('Spanish');
    expect(subtitleLangName(null)).toBeNull();
  });

  it('defaults to the system language and English, without duplicates', () => {
    expect(wantedLanguages([], 'et')).toEqual(['et', 'en']);
    expect(wantedLanguages([], 'en')).toEqual(['en']);
    expect(wantedLanguages(['de', 'ger', 'fr'], 'et')).toEqual(['de', 'fr']);
  });

  it('filters online results by language and keeps unknown ones', () => {
    const items = [{ l: 'eng' }, { l: 'ger' }, { l: null }, { l: 'est' }];
    expect(inLanguages(items, (x) => x.l, ['en', 'et']).map((x) => x.l)).toEqual(['eng', null, 'est']);
  });

  it('filters every section once a list is chosen', () => {
    const tracks = [
      { id: 1, l: 'eng', selected: false },
      { id: 2, l: 'jpn', selected: false },
      { id: 3, l: 'spa', selected: true },
      { id: 4, l: null, selected: false },
      { id: 5, l: 'en-US', selected: false },
    ];
    const f = filterTracks(
      tracks,
      (t) => t.l,
      ['en'],
      true,
      (t) => t.selected,
    );
    expect(f.shown.map((t) => t.id)).toEqual([1, 3, 5]);
    expect(f.other.map((t) => t.id)).toEqual([4]);
    expect(f.hidden.map((t) => t.id)).toEqual([2]);
    // "Show all languages", or no list chosen: everything, in order.
    expect(filterTracks(tracks, (t) => t.l, ['en'], false).shown.map((t) => t.id)).toEqual([1, 2, 3, 4, 5]);
    expect(languagesChosen([])).toBe(false);
    expect(languagesChosen(['en'])).toBe(true);
    expect(
      filterTracks([{ l: 'English' }, { l: 'pt-BR' }], (t) => t.l, ['en', 'pt-br'], true).shown,
    ).toHaveLength(2);
  });

  it('puts each track in its section', () => {
    const added = [
      { id: 's0', label: 'English' },
      { id: 'o3', label: 'OpenSubtitles · Spanish' },
      { id: 'c0', label: 'Custom · Movie.en' },
    ];
    expect(sectionOf({ external: false, title: 'English' }, added)).toBe('embedded');
    expect(sectionOf({ external: true, title: 'English' }, added)).toBe('stream');
    expect(sectionOf({ external: true, title: 'OpenSubtitles · Spanish' }, added)).toBe('online');
    expect(sectionOf({ external: true, title: 'SubtitleCat · German' }, added)).toBe('online');
    expect(sectionOf({ external: true, title: 'Custom · Movie.en' }, added)).toBe('custom');
    expect(sectionOf({ external: true, title: null }, added)).toBe('stream');
  });

  it('accepts subtitle files only', () => {
    expect(isSubtitleFile('/a/Movie.EN.SRT')).toBe(true);
    expect(isSubtitleFile('/a/subs.zip')).toBe(true);
    expect(isSubtitleFile('/a/movie.mkv')).toBe(false);
  });

  it('keeps the subtitle language preference clean', () => {
    expect(sanitizePlayerPrefs({}).subtitleLanguages).toEqual([]);
    expect(
      sanitizePlayerPrefs({ subtitleLanguages: ['de', 'de', 3, 'not a code', 'pt-br'] }).subtitleLanguages,
    ).toEqual(['de', 'pt-br']);
  });
});
