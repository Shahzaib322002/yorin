import { qualityHeight, type PreferredQuality } from '$lib/player/prefs';
import type { AudioPreference } from './types';

/**
 * Audio languages: the list Settings offers, short labels for chips ("EN", "LAT"), and matching the codes players
 * and add-ons use (`eng`, `spa`, `es-419`, "English") against the preference. The core does the same for ranking
 * (`yorin_media_core::language`); this side only labels and picks tracks inside a file.
 */
export const LANGUAGES: { code: string; name: string }[] = [
  { code: 'en', name: 'English' },
  { code: 'es', name: 'Spanish' },
  { code: 'es-419', name: 'Spanish (Latin America)' },
  { code: 'fr', name: 'French' },
  { code: 'de', name: 'German' },
  { code: 'it', name: 'Italian' },
  { code: 'pt', name: 'Portuguese' },
  { code: 'pt-br', name: 'Portuguese (Brazil)' },
  { code: 'ja', name: 'Japanese' },
  { code: 'ko', name: 'Korean' },
  { code: 'zh', name: 'Chinese' },
  { code: 'hi', name: 'Hindi' },
  { code: 'ru', name: 'Russian' },
  { code: 'pl', name: 'Polish' },
  { code: 'nl', name: 'Dutch' },
  { code: 'tr', name: 'Turkish' },
  { code: 'ar', name: 'Arabic' },
  { code: 'sv', name: 'Swedish' },
  { code: 'no', name: 'Norwegian' },
  { code: 'da', name: 'Danish' },
  { code: 'fi', name: 'Finnish' },
  { code: 'cs', name: 'Czech' },
  { code: 'hu', name: 'Hungarian' },
  { code: 'ro', name: 'Romanian' },
  { code: 'el', name: 'Greek' },
  { code: 'he', name: 'Hebrew' },
  { code: 'uk', name: 'Ukrainian' },
  { code: 'th', name: 'Thai' },
  { code: 'vi', name: 'Vietnamese' },
  { code: 'id', name: 'Indonesian' },
  { code: 'ta', name: 'Tamil' },
  { code: 'te', name: 'Telugu' },
];

/** ISO 639-2 (both forms) and the scene's tags → ISO 639-1. */
const THREE: Record<string, string> = {
  eng: 'en',
  spa: 'es',
  esp: 'es',
  lat: 'es-419',
  fre: 'fr',
  fra: 'fr',
  ger: 'de',
  deu: 'de',
  ita: 'it',
  por: 'pt',
  pob: 'pt-br',
  jpn: 'ja',
  kor: 'ko',
  chi: 'zh',
  zho: 'zh',
  hin: 'hi',
  rus: 'ru',
  pol: 'pl',
  dut: 'nl',
  nld: 'nl',
  tur: 'tr',
  ara: 'ar',
  swe: 'sv',
  nor: 'no',
  nob: 'no',
  dan: 'da',
  fin: 'fi',
  cze: 'cs',
  ces: 'cs',
  hun: 'hu',
  rum: 'ro',
  ron: 'ro',
  gre: 'el',
  ell: 'el',
  heb: 'he',
  ukr: 'uk',
  tha: 'th',
  vie: 'vi',
  ind: 'id',
  tam: 'ta',
  tel: 'te',
};

const REGION: Record<string, string> = {
  'es-mx': 'es-419',
  'es-la': 'es-419',
  'es-us': 'es-419',
  'pt-pt': 'pt',
};

/** A language code from what a player, add-on or user wrote: `eng` → `en`, `es_MX` → `es-419`, "Latino" → `es-419`. */
export function langCode(raw: string | null | undefined): string | null {
  if (!raw) return null;
  const v = raw.trim().toLowerCase().replace('_', '-');
  if (!v || v === 'und' || v === 'unknown') return null;
  if (REGION[v]) return REGION[v];
  if (v === 'es-419' || v === 'pt-br') return v;
  const base = v.split('-')[0]!;
  if (base.length === 2) return v.startsWith('pt-br') ? 'pt-br' : base;
  if (THREE[base]) return THREE[base];
  const byName = LANGUAGES.find((l) => l.name.toLowerCase() === v);
  if (byName) return byName.code;
  if (/latino|latinoam|latam/.test(v)) return 'es-419';
  if (/castellano|español|espanol/.test(v)) return 'es';
  const word = LANGUAGES.find((l) => v.includes(l.name.toLowerCase()));
  return word?.code ?? null;
}

/** Same language ignoring the region (`es-419` is Spanish). */
export function sameLanguage(a: string | null | undefined, b: string | null | undefined): boolean {
  const x = langCode(a);
  const y = langCode(b);
  return !!x && !!y && x.split('-')[0] === y.split('-')[0];
}

/** "EN", "ES", "LAT", "PT-BR"; "MULTI" for multi. */
export function shortLang(code: string): string {
  if (code === 'multi') return 'MULTI';
  if (code === 'es-419') return 'LAT';
  return code.toUpperCase();
}

/** "English", "Spanish (Latin America)"; the code uppercased when unknown. */
export function langName(code: string | null | undefined): string {
  const c = langCode(code);
  if (!c) return 'Unknown';
  const known = LANGUAGES.find((l) => l.code === c);
  if (known) return known.name;
  try {
    return new Intl.DisplayNames(['en'], { type: 'language' }).of(c) ?? c.toUpperCase();
  } catch {
    return c.toUpperCase();
  }
}

/** The OS / webview language as a code (`en-US` → `en`), English when there is none. */
export function systemLanguage(locale: string | undefined = globalThis.navigator?.language): string {
  return langCode(locale) ?? 'en';
}

/**
 * What the player settings mean: `''` follows the system; `off` turns the preference off. The preferred quality
 * travels with it (Play and the stream list order by both).
 */
export function audioPreference(p: {
  audioLanguage: string;
  alsoOkLanguages: string[];
  quality?: PreferredQuality;
  preferSmaller?: boolean;
}): AudioPreference {
  const q = { quality: qualityHeight(p.quality ?? 'best'), preferSmaller: p.preferSmaller ?? false };
  if (p.audioLanguage === 'off') return { preferred: null, alsoOk: [], ...q };
  const preferred = p.audioLanguage || systemLanguage();
  return { preferred, alsoOk: p.alsoOkLanguages.filter((l) => !sameLanguage(l, preferred)), ...q };
}
