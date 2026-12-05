import { describe, expect, it } from 'vitest';
import { audioPreference, langCode, sameLanguage, shortLang, systemLanguage } from './languages';
import { audioMatchFor, availableLanguages, formatSize, streamBadge, streamChips } from './streams';
import type { StreamOption, StreamTags } from './types';

const tags = (t: Partial<StreamTags> = {}): StreamTags => ({
  resolution: null,
  hdr: [],
  sizeBytes: null,
  source: 'http',
  debrid: null,
  cached: null,
  codec: null,
  audioFormat: null,
  release: null,
  audioLangs: [],
  multiAudio: false,
  dualAudio: false,
  subLangs: [],
  seeders: null,
  ...t,
});

let n = 0;
const stream = (o: Partial<StreamOption> = {}): StreamOption => ({
  id: `s${n++}`,
  providerId: 'addon:example',
  providerName: 'Example',
  quality: '1080p',
  container: 'mkv',
  kind: 'raw',
  audioLang: null,
  label: null,
  subtitles: 0,
  bingeGroup: null,
  raw: null,
  tags: tags(),
  audioMatch: 'unknown',
  rank: 0,
  p2p: false,
  blocked: null,
  ...o,
});

describe('languages', () => {
  it('reads codes, tags and names', () => {
    expect(langCode('eng')).toBe('en');
    expect(langCode('spa')).toBe('es');
    expect(langCode('es_MX')).toBe('es-419');
    expect(langCode('en-US')).toBe('en');
    expect(langCode('Latino')).toBe('es-419');
    expect(langCode('English 5.1')).toBe('en');
    expect(langCode('und')).toBeNull();
    expect(langCode('Commentary')).toBeNull();
    expect(sameLanguage('es-419', 'spa')).toBe(true);
    expect(sameLanguage('en', 'es')).toBe(false);
    expect(shortLang('es-419')).toBe('LAT');
    expect(shortLang('en')).toBe('EN');
  });

  it('defaults the preference to the system language', () => {
    expect(systemLanguage('es-ES')).toBe('es');
    expect(systemLanguage(undefined)).toBe('en');
    const p = audioPreference({ audioLanguage: '', alsoOkLanguages: ['it'] });
    expect(p.preferred).toBe(systemLanguage());
    expect(p.alsoOk).toContain('it');
    expect(audioPreference({ audioLanguage: 'off', alsoOkLanguages: ['it'] })).toEqual({
      preferred: null,
      alsoOk: [],
      quality: null,
      preferSmaller: false,
    });
    // The preferred quality travels with it.
    expect(
      audioPreference({ audioLanguage: 'en', alsoOkLanguages: [], quality: '1080', preferSmaller: true }),
    ).toMatchObject({
      quality: 1080,
      preferSmaller: true,
    });
    // The preferred language never doubles as "also OK".
    expect(audioPreference({ audioLanguage: 'en', alsoOkLanguages: ['en', 'it'] }).alsoOk).toEqual(['it']);
  });
});

describe('stream chips', () => {
  it('formats sizes', () => {
    expect(formatSize(7.85 * 1024 ** 3)).toBe('7.8 GB');
    expect(formatSize(650 * 1024 ** 2)).toBe('650 MB');
    expect(formatSize(null)).toBeNull();
  });

  it('turns the parsed tags into chips in reading order', () => {
    const s = stream({
      audioMatch: 'other',
      tags: tags({
        resolution: '2160p',
        hdr: ['DV'],
        sizeBytes: 2 * 1024 ** 3,
        source: 'debrid',
        debrid: 'RD',
        cached: true,
        codec: 'HEVC',
        audioLangs: ['es'],
        subLangs: ['en'],
        seeders: 12,
      }),
    });
    expect(streamChips(s).map((c) => c.text)).toEqual([
      'DV',
      '2.0 GB',
      'RD ⚡',
      'HEVC',
      '🔊 ES',
      'CC EN',
      '👤 12',
    ]);
    expect(streamChips(s).find((c) => c.text === '🔊 ES')?.tone).toBe('warn');
    const uncached = stream({ tags: tags({ source: 'debrid', debrid: 'RD', cached: false }) });
    expect(streamChips(uncached)[0]).toMatchObject({ text: 'RD ⏳', tone: 'warn' });
  });

  it('builds the player badge', () => {
    const s = stream({ tags: tags({ resolution: '1080p', debrid: 'RD', audioLangs: ['en'] }) });
    expect(streamBadge(s)).toBe('1080p · EN · Example RD');
    // A multi-audio file: the playing track's language, not the list's first.
    const m = stream({
      quality: '2160p',
      tags: tags({ resolution: '2160p', audioLangs: ['es', 'en'], multiAudio: true }),
    });
    expect(streamBadge(m)).toBe('4K · Example');
    expect(streamBadge(m, 'en')).toBe('4K · EN · Example');
  });
});

describe('available languages', () => {
  it('lists the audio languages named, in order', () => {
    const list = [
      stream({ tags: tags({ audioLangs: ['es'] }) }),
      stream({ tags: tags({ audioLangs: ['en'] }) }),
      stream({ tags: tags({ multiAudio: true }) }),
    ];
    expect(availableLanguages(list)).toEqual(['en', 'es']);
  });
});

describe('audio buckets (mock copy of the core rule)', () => {
  const pref = { preferred: 'en', alsoOk: ['it'] };
  it('ranks preferred, also OK, multi, unknown, other', () => {
    expect(audioMatchFor(tags({ audioLangs: ['es', 'en'] }), pref)).toBe('preferred');
    expect(audioMatchFor(tags({ audioLangs: ['it'] }), pref)).toBe('ok');
    expect(audioMatchFor(tags({ audioLangs: ['fr'], dualAudio: true }), pref)).toBe('multi');
    expect(audioMatchFor(tags(), pref)).toBe('unknown');
    expect(audioMatchFor(tags({ audioLangs: ['es'] }), pref)).toBe('other');
    expect(audioMatchFor(tags({ audioLangs: ['es'] }), { preferred: null, alsoOk: [] })).toBe('unknown');
  });
});
