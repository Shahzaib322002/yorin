/**
 * Episode display options (media-show-page.md "Display options sheet"), stored per title with a default, as
 * `d=0;g=0;a=0;r=1;w=0;f=0` like the mobile apps. A per-viewer convenience in localStorage (never required).
 */
export type EpisodeDisplay = {
  /** Newest first. */
  descending: boolean;
  grid: boolean;
  airDates: boolean;
  ratings: boolean;
  hideWatched: boolean;
  hideFiller: boolean;
};

export const defaultDisplay: EpisodeDisplay = {
  descending: false,
  grid: false,
  airDates: false,
  ratings: true,
  hideWatched: false,
  hideFiller: false,
};

const KEY = 'pref_media_episode_display';
const keys = ['d', 'g', 'a', 'r', 'w', 'f'] as const;
const fields: (keyof EpisodeDisplay)[] = [
  'descending',
  'grid',
  'airDates',
  'ratings',
  'hideWatched',
  'hideFiller',
];

export function encodeDisplay(d: EpisodeDisplay): string {
  return keys.map((k, i) => `${k}=${d[fields[i]!] ? 1 : 0}`).join(';');
}

export function decodeDisplay(s: string | null | undefined): EpisodeDisplay | null {
  if (!s) return null;
  const out = { ...defaultDisplay };
  for (const part of s.split(';')) {
    const [k, v] = part.split('=');
    const i = keys.indexOf(k as (typeof keys)[number]);
    if (i >= 0) out[fields[i]!] = v === '1';
  }
  return out;
}

function read(key: string): string | null {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
}

function write(key: string, value: string | null) {
  try {
    if (value == null) localStorage.removeItem(key);
    else localStorage.setItem(key, value);
  } catch {
    /* storage unavailable: options last for this session only */
  }
}

/** `{ display, own }`: the title's options, and whether they are its own or the default. */
export function loadDisplay(mediaId: number): { display: EpisodeDisplay; own: boolean } {
  const own = decodeDisplay(read(`${KEY}_${mediaId}`));
  return { display: own ?? decodeDisplay(read(KEY)) ?? { ...defaultDisplay }, own: !!own };
}

export function saveDisplay(mediaId: number, d: EpisodeDisplay) {
  write(`${KEY}_${mediaId}`, encodeDisplay(d));
}

/** "Use for all titles": the options become the default and the title's own copy is dropped. */
export function useForAll(mediaId: number, d: EpisodeDisplay) {
  write(KEY, encodeDisplay(d));
  write(`${KEY}_${mediaId}`, null);
}
