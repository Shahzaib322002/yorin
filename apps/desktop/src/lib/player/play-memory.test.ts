import { describe, expect, it } from 'vitest';
import { audioChoice, pickRememberedAudio, pickSubtitle, playMemory, subtitleChoice } from './play-memory';
import type { Track } from './types';

const t = (id: number, type: string, lang: string | null, title: string | null, external = false): Track => ({
  id,
  type,
  lang,
  title,
  external,
  selected: false,
});

describe('quick play memory', () => {
  const tracks = [
    t(1, 'audio', 'jpn', 'Japanese 2.0'),
    t(2, 'audio', 'eng', 'English 5.1'),
    t(1, 'sub', 'eng', 'Signs & Songs'),
    t(2, 'sub', 'eng', 'Full Subtitles'),
    t(3, 'sub', 'spa', 'Español'),
    t(4, 'sub', 'en', 'OpenSubtitles · English', true),
  ];

  it('finds the remembered subtitle by language and title, then by language', () => {
    expect(pickSubtitle(tracks, subtitleChoice(tracks[3]))).toBe(2);
    // The next episode names its tracks differently: the same language, built-in first.
    expect(pickSubtitle(tracks, { lang: 'en', title: 'Dialogue', external: false })).toBe(1);
    // An external (OpenSubtitles) choice prefers an external track in that language.
    expect(pickSubtitle(tracks, { lang: 'eng', title: 'other', external: true })).toBe(4);
    expect(pickSubtitle(tracks, { off: true })).toBeNull();
    expect(pickSubtitle(tracks, { lang: 'fr', title: null, external: false })).toBeUndefined();
    expect(pickSubtitle(tracks, undefined)).toBeUndefined();
  });

  it('finds the remembered audio track', () => {
    expect(pickRememberedAudio(tracks, audioChoice(tracks[1]!))).toBe(2);
    expect(pickRememberedAudio(tracks, { lang: 'ja', title: 'Japanese' })).toBe(1);
    expect(pickRememberedAudio(tracks, { lang: 'de', title: null })).toBeUndefined();
  });

  it('keeps choices per title', () => {
    playMemory.update(7, { sub: { off: true } });
    playMemory.update(7, { subDelay: 1.5 });
    expect(playMemory.get(7)).toMatchObject({ sub: { off: true }, subDelay: 1.5 });
    expect(playMemory.get(8)).toBeUndefined();
  });
});
