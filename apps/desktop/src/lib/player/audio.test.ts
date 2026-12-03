import { describe, expect, it } from 'vitest';
import { pickAudioTrack, trackLanguage } from './audio';
import type { Track } from './types';

const audio = (id: number, lang: string | null, title: string | null, selected = false): Track => ({
  id,
  type: 'audio',
  lang,
  title,
  selected,
  external: false,
});
const en = { preferred: 'en', alsoOk: [] as string[] };

describe('pickAudioTrack', () => {
  it('switches a multi-audio file to the preferred language', () => {
    const tracks = [audio(1, 'spa', 'Castellano', true), audio(2, 'eng', 'English 5.1')];
    expect(pickAudioTrack(tracks, en)).toBe(2);
  });

  it('reads the language from the title when the file has no tag', () => {
    expect(trackLanguage(audio(1, null, 'Latino'))).toBe('es-419');
    const tracks = [audio(1, null, 'Latino', true), audio(2, null, 'English')];
    expect(pickAudioTrack(tracks, en)).toBe(2);
  });

  it('keeps a fine choice, a single track, and files without the language', () => {
    expect(pickAudioTrack([audio(1, 'eng', null, true), audio(2, 'spa', null)], en)).toBeNull();
    expect(pickAudioTrack([audio(1, 'spa', null, true)], en)).toBeNull();
    expect(pickAudioTrack([audio(1, 'spa', null, true), audio(2, 'fre', null)], en)).toBeNull();
    expect(
      pickAudioTrack([audio(1, 'spa', null, true), audio(2, 'eng', null)], { preferred: null, alsoOk: [] }),
    ).toBeNull();
  });

  it('prefers the main track over commentary, then "also OK" languages', () => {
    const tracks = [
      audio(1, 'spa', null, true),
      audio(2, 'eng', "Director's commentary"),
      audio(3, 'eng', 'English'),
    ];
    expect(pickAudioTrack(tracks, en)).toBe(3);
    expect(
      pickAudioTrack([audio(1, 'spa', null, true), audio(2, 'ita', null)], {
        preferred: 'en',
        alsoOk: ['it'],
      }),
    ).toBe(2);
  });
});
