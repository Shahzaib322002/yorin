import { langCode, langName, sameLanguage } from '$lib/media/languages';

/**
 * The subtitle panel's languages: names with flags, the "Subtitle languages" preference (default: the system
 * language and English) and which section a subtitle belongs to. Unchosen, the preference filters online results;
 * once the user saves a list it filters every section (`docs/subtitle-languages.md`).
 */

/** A language's usual flag country (where one country stands for it; otherwise none). */
const FLAG_COUNTRY: Record<string, string> = {
  en: 'GB',
  es: 'ES',
  'es-419': 'MX',
  fr: 'FR',
  de: 'DE',
  it: 'IT',
  pt: 'PT',
  'pt-br': 'BR',
  ja: 'JP',
  ko: 'KR',
  zh: 'CN',
  ru: 'RU',
  uk: 'UA',
  pl: 'PL',
  nl: 'NL',
  sv: 'SE',
  no: 'NO',
  nb: 'NO',
  da: 'DK',
  fi: 'FI',
  et: 'EE',
  lv: 'LV',
  lt: 'LT',
  cs: 'CZ',
  sk: 'SK',
  hu: 'HU',
  ro: 'RO',
  bg: 'BG',
  el: 'GR',
  tr: 'TR',
  ar: 'SA',
  he: 'IL',
  fa: 'IR',
  hi: 'IN',
  bn: 'BD',
  th: 'TH',
  vi: 'VN',
  id: 'ID',
  ms: 'MY',
  tl: 'PH',
  hr: 'HR',
  sr: 'RS',
  sl: 'SI',
  is: 'IS',
  ga: 'IE',
  ca: 'AD',
  ka: 'GE',
  hy: 'AM',
  az: 'AZ',
  kk: 'KZ',
  ur: 'PK',
  ta: 'LK',
  sq: 'AL',
  mk: 'MK',
  bs: 'BA',
  af: 'ZA',
  sw: 'KE',
};

/** "🇬🇧" for English, "🇧🇷" for `pt-BR`; "" when the language has no single flag. */
export function langFlag(code: string | null | undefined): string {
  if (!code) return '';
  const raw = code.trim().toLowerCase().replace('_', '-');
  const region = raw.split('-')[1];
  const c = langCode(raw);
  const country =
    (c && FLAG_COUNTRY[c]) ??
    (region && /^[a-z]{2}$/.test(region) ? region.toUpperCase() : undefined) ??
    (c ? FLAG_COUNTRY[c.split('-')[0]!] : undefined);
  if (!country) return '';
  return String.fromCodePoint(...[...country].map((ch) => 0x1f1e6 + ch.charCodeAt(0) - 65));
}

/** "English", "Portuguese (Brazil)"; null for no language. */
export function subtitleLangName(code: string | null | undefined): string | null {
  return code ? langName(code) : null;
}

/** The preference as codes: the saved list, or (empty) the system language and English. */
export function wantedLanguages(saved: string[], system: string): string[] {
  const list = saved.length ? saved : [system, 'en'];
  const out: string[] = [];
  for (const l of list) {
    const c = langCode(l);
    if (c && !out.some((x) => sameLanguage(x, c))) out.push(c);
  }
  return out.length ? out : ['en'];
}

/** Online results in the wanted languages (unknown languages stay: they may be anything). */
export function inLanguages<T>(items: T[], lang: (t: T) => string | null | undefined, wanted: string[]): T[] {
  return items.filter((t) => {
    const l = lang(t);
    return !langCode(l) || wanted.some((w) => sameLanguage(w, l));
  });
}

/** The user saved a list: every section is filtered, not only online results. */
export function languagesChosen(saved: string[]): boolean {
  return saved.length > 0;
}

/** One section's tracks as the panel lists them. */
export interface FilteredTracks<T> {
  /** In a wanted language, or kept anyway (the selected track, custom files). */
  shown: T[];
  /** No known language: listed under "Other". */
  other: T[];
  /** In another language and hidden until "Show all languages". */
  hidden: T[];
}

/**
 * Splits a section's tracks. With `active` off (no list chosen, or "Show all languages") nothing is hidden and
 * every track stays in `shown`, in order.
 */
export function filterTracks<T>(
  items: T[],
  lang: (t: T) => string | null | undefined,
  wanted: string[],
  active: boolean,
  keep: (t: T) => boolean = () => false,
): FilteredTracks<T> {
  if (!active) return { shown: items, other: [], hidden: [] };
  const out: FilteredTracks<T> = { shown: [], other: [], hidden: [] };
  for (const t of items) {
    const l = lang(t);
    if (keep(t) || (langCode(l) && wanted.some((w) => sameLanguage(w, l)))) out.shown.push(t);
    else if (!langCode(l)) out.other.push(t);
    else out.hidden.push(t);
  }
  return out;
}

export type SubtitleSection = 'embedded' | 'stream' | 'online' | 'custom';

export const sectionTitles: Record<SubtitleSection, string> = {
  embedded: 'Embedded',
  stream: 'From the stream',
  online: 'Online',
  custom: 'Custom',
};

/**
 * Where a subtitle track came from. Tracks inside the file are embedded; external ones are matched by title to
 * what the session added: the stream's own (`s…`, `d…`), online searches (OpenSubtitles `o…`, SubtitleCat) and
 * loaded files (`Custom · …`).
 */
export function sectionOf(
  t: { external: boolean; title?: string | null },
  added: { id: string; label: string }[],
): SubtitleSection {
  if (!t.external) return 'embedded';
  const title = t.title ?? '';
  if (title.startsWith('Custom · ')) return 'custom';
  if (title.startsWith('SubtitleCat · ')) return 'online';
  const a = added.find((x) => x.label === title);
  if (a?.id.startsWith('c')) return 'custom';
  if (a?.id.startsWith('o')) return 'online';
  return 'stream';
}

/** Extensions "Load subtitle file…" accepts (the dialog and drag-and-drop). */
export const SUBTITLE_FILE_EXTS = ['srt', 'vtt', 'ass', 'ssa', 'sub', 'zip'];

export function isSubtitleFile(path: string): boolean {
  const ext = path.split('.').pop()?.toLowerCase() ?? '';
  return SUBTITLE_FILE_EXTS.includes(ext);
}
