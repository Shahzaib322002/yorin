import { sanitizeSubtitleStyle, subtitleDefaults, type SubtitleStyle } from './subtitles';

/** Player settings (Settings → Anime, Movies & TV), sanitised field by field like the reader's. */
export type PlayerPrefs = {
  /** Play the next episode after the "Up next" countdown. Episodes only. */
  autoplay: boolean;
  /** Autoplay passes over filler episodes. */
  skipFiller: boolean;
  autoSkipOpening: boolean;
  autoSkipEnding: boolean;
  autoSkipRecap: boolean;
  /** Watch without saving progress or history. */
  incognito: boolean;
  /** How subtitles look (both engines, the preview). Older settings without it get the defaults. */
  subtitles: SubtitleStyle;
  /** Preferred audio language (movies and TV): a code (`en`), `''` = the system language, `off` = no preference. */
  audioLanguage: string;
  /** Languages that are fine too, ranked after the preferred one. */
  alsoOkLanguages: string[];
  /** "When I press Play": start the title's last source (`continue`, the default; asks when there is none, it has
   *  no stream for the episode or it can't play), open "Where to watch" every time (`ask`), or play the best stream at
   *  once (`best`). The player's next episode keeps the current source either way. */
  playPress: PlayPress;
  /** The quality Play aims for: `best` available, or a height. */
  quality: PreferredQuality;
  /** Among streams of the same quality, smaller files first. */
  preferSmaller: boolean;
  /** Where the sound plays (mpv's device id + its name, kept to show it while unplugged); null = system default. */
  audioOutput: AudioOutput | null;
  /** Subtitle languages online searches show (OpenSubtitles, SubtitleCat); empty = the system language + English. */
  subtitleLanguages: string[];
};

export type AudioOutput = { id: string; name: string };

export type PlayPress = 'continue' | 'ask' | 'best';
export const PLAY_PRESSES: PlayPress[] = ['continue', 'ask', 'best'];

export type PreferredQuality = 'best' | '2160' | '1080' | '720' | '480';
export const QUALITIES: PreferredQuality[] = ['best', '2160', '1080', '720', '480'];

/** The height Play aims for (`null`: best available). */
export function qualityHeight(q: PreferredQuality): number | null {
  return q === 'best' ? null : Number(q);
}

export const playerDefaults: PlayerPrefs = {
  autoplay: true,
  skipFiller: false,
  autoSkipOpening: false,
  autoSkipEnding: false,
  autoSkipRecap: false,
  incognito: false,
  subtitles: subtitleDefaults,
  audioLanguage: '',
  alsoOkLanguages: [],
  playPress: 'continue',
  quality: 'best',
  preferSmaller: false,
  audioOutput: null,
  subtitleLanguages: [],
};

type Flag =
  | 'autoplay'
  | 'skipFiller'
  | 'autoSkipOpening'
  | 'autoSkipEnding'
  | 'autoSkipRecap'
  | 'incognito'
  | 'preferSmaller';
const flags: Flag[] = [
  'autoplay',
  'skipFiller',
  'autoSkipOpening',
  'autoSkipEnding',
  'autoSkipRecap',
  'incognito',
  'preferSmaller',
];

const LANG = /^[a-z]{2,3}(-[a-z0-9]{2,4})?$/;

export function sanitizePlayerPrefs(raw: unknown): PlayerPrefs {
  const out: PlayerPrefs = {
    ...playerDefaults,
    subtitles: { ...subtitleDefaults },
    alsoOkLanguages: [],
    subtitleLanguages: [],
  };
  if (typeof raw !== 'object' || raw === null) return out;
  const input = raw as Record<string, unknown>;
  for (const key of flags) {
    if (typeof input[key] === 'boolean') out[key] = input[key] as boolean;
  }
  out.subtitles = sanitizeSubtitleStyle(input.subtitles);
  const lang = input.audioLanguage;
  if (typeof lang === 'string' && (lang === '' || lang === 'off' || LANG.test(lang)))
    out.audioLanguage = lang;
  if (Array.isArray(input.alsoOkLanguages))
    out.alsoOkLanguages = [
      ...new Set(input.alsoOkLanguages.filter((l): l is string => typeof l === 'string' && LANG.test(l))),
    ].slice(0, 8);
  out.playPress = migratePlayPress(input);
  if (QUALITIES.includes(input.quality as PreferredQuality)) out.quality = input.quality as PreferredQuality;
  out.audioOutput = sanitizeAudioOutput(input.audioOutput);
  if (Array.isArray(input.subtitleLanguages))
    out.subtitleLanguages = [
      ...new Set(input.subtitleLanguages.filter((l): l is string => typeof l === 'string' && LANG.test(l))),
    ].slice(0, 12);
  return out;
}

function sanitizeAudioOutput(raw: unknown): AudioOutput | null {
  if (typeof raw !== 'object' || raw === null) return null;
  const { id, name } = raw as Record<string, unknown>;
  if (typeof id !== 'string' || !id || id.length > 512 || id === 'auto') return null;
  return { id, name: typeof name === 'string' && name.trim() ? name.trim().slice(0, 200) : id };
}

/**
 * "When I press Play", from the stored settings. Migration: the settings file is always written back whole
 * (sanitised, defaults filled in), so the old `onPlay: 'ask'` can't tell a user who chose "Ask where to watch" from one
 * who never touched it. So only an explicit "Play the best stream" (`onPlay: 'best'`, or the older
 * `pickStream: 'never'`) carries over; everyone else gets the new default, "Continue with last source". The choice
 * now lives under its own key (`playPress`), so a later "Always ask" is kept.
 */
function migratePlayPress(input: Record<string, unknown>): PlayPress {
  if (PLAY_PRESSES.includes(input.playPress as PlayPress)) return input.playPress as PlayPress;
  if (input.onPlay === 'best') return 'best';
  // Before "When I press Play": "Show the stream list: Never" played the best stream.
  if (input.onPlay === undefined && input.pickStream === 'never') return 'best';
  return 'continue';
}
