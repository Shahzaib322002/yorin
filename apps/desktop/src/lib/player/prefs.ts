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
  /** Play shows the stream list when there's a choice (`always`), only the first time per title (`first`), or
   *  picks the best stream itself (`never`). */
  pickStream: 'always' | 'first' | 'never';
  /** The quality Play aims for: `best` available, or a height. */
  quality: PreferredQuality;
  /** Among streams of the same quality, smaller files first. */
  preferSmaller: boolean;
  /** Where the sound plays (mpv's device id + its name, kept to show it while unplugged); null = system default. */
  audioOutput: AudioOutput | null;
};

export type AudioOutput = { id: string; name: string };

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
  pickStream: 'first',
  quality: 'best',
  preferSmaller: false,
  audioOutput: null,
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

const PICK = ['always', 'first', 'never'] as const;
const LANG = /^[a-z]{2,3}(-[a-z0-9]{2,4})?$/;

export function sanitizePlayerPrefs(raw: unknown): PlayerPrefs {
  const out: PlayerPrefs = { ...playerDefaults, subtitles: { ...subtitleDefaults }, alsoOkLanguages: [] };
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
  if (PICK.includes(input.pickStream as PlayerPrefs['pickStream']))
    out.pickStream = input.pickStream as PlayerPrefs['pickStream'];
  if (QUALITIES.includes(input.quality as PreferredQuality)) out.quality = input.quality as PreferredQuality;
  // Quick play: settings saved before the quality setting existed had "When there's a choice" as the default; they
  // move to one-click Play (the list once per title). A later choice of `always` is kept.
  else if (out.pickStream === 'always') out.pickStream = 'first';
  out.audioOutput = sanitizeAudioOutput(input.audioOutput);
  return out;
}

function sanitizeAudioOutput(raw: unknown): AudioOutput | null {
  if (typeof raw !== 'object' || raw === null) return null;
  const { id, name } = raw as Record<string, unknown>;
  if (typeof id !== 'string' || !id || id.length > 512 || id === 'auto') return null;
  return { id, name: typeof name === 'string' && name.trim() ? name.trim().slice(0, 200) : id };
}
