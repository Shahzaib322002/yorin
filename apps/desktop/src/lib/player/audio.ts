import { langCode, sameLanguage } from '$lib/media/languages';
import type { AudioPreference } from '$lib/media/types';
import type { Track } from './types';

/** A track's language: its `lang` (mpv/hls.js), else a language named in its title ("Latino", "English 5.1"). */
export function trackLanguage(t: Track): string | null {
  return langCode(t.lang) ?? langCode(t.title);
}

/**
 * The audio track to switch to when a file has several (multi-audio releases): the preferred language, else an
 * "also OK" one; commentary tracks last. `null` keeps what the engine chose (it already plays a fine track, there is
 * only one track, or none fits).
 */
export function pickAudioTrack(tracks: Track[], pref: AudioPreference): number | null {
  const audio = tracks.filter((t) => t.type === 'audio');
  if (audio.length < 2 || !pref.preferred) return null;
  const wanted = [pref.preferred, ...pref.alsoOk];
  const score = (t: Track) => {
    const lang = trackLanguage(t);
    const i = wanted.findIndex((w) => sameLanguage(w, lang));
    const commentary = /comment|director/i.test(t.title ?? '') ? 0.5 : 0;
    return i < 0 ? Infinity : i + commentary;
  };
  const current = audio.find((t) => t.selected);
  const best = audio.reduce((a, b) => (score(b) < score(a) ? b : a));
  if (score(best) === Infinity) return null;
  if (current && score(current) <= score(best)) return null;
  return best.id;
}
