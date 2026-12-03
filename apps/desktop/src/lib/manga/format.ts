/** Small formatting helpers shared by the manga screens. */

const DAY = 86_400_000;

export function startOfDay(t: number): number {
  const d = new Date(t);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}

/** "Today", "Yesterday", a weekday within the week, then a date ("12 Nov", with the year when not this year). */
export function dayLabel(t: number, now = Date.now()): string {
  const days = Math.round((startOfDay(now) - startOfDay(t)) / DAY);
  if (days <= 0) return 'Today';
  if (days === 1) return 'Yesterday';
  const d = new Date(t);
  if (days < 7) return d.toLocaleDateString('en-GB', { weekday: 'long' });
  const sameYear = d.getFullYear() === new Date(now).getFullYear();
  return d.toLocaleDateString('en-GB', {
    day: 'numeric',
    month: 'short',
    ...(sameYear ? {} : { year: 'numeric' }),
  });
}

/** "now", "5m", "3h", "2d", "3w", then a short date. */
export function ago(t: number, now = Date.now()): string {
  const s = Math.max(0, now - t) / 1000;
  if (s < 60) return 'now';
  if (s < 3600) return `${Math.floor(s / 60)}m`;
  if (s < 86400) return `${Math.floor(s / 3600)}h`;
  if (s < 86400 * 7) return `${Math.floor(s / 86400)}d`;
  if (s < 86400 * 35) return `${Math.floor(s / 86400 / 7)}w`;
  return shortDate(t, now);
}

export function shortDate(t: number, now = Date.now()): string {
  const d = new Date(t);
  const sameYear = d.getFullYear() === new Date(now).getFullYear();
  return d.toLocaleDateString('en-GB', {
    day: 'numeric',
    month: 'short',
    ...(sameYear ? {} : { year: 'numeric' }),
  });
}

export function clock(t: number): string {
  return new Date(t).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
}

const statuses = ['Unknown', 'Ongoing', 'Completed', 'Licensed', 'Finished', 'Cancelled', 'On hiatus'];
export function statusLabel(status: number): string {
  return statuses[status] ?? 'Unknown';
}

const langs: Record<string, string> = {
  all: 'Multi-language',
  other: 'Other',
  en: 'English',
  ja: 'Japanese',
  ko: 'Korean',
  zh: 'Chinese',
  'zh-Hans': 'Chinese (Simplified)',
  'zh-Hant': 'Chinese (Traditional)',
  fr: 'French',
  es: 'Spanish',
  'es-419': 'Spanish (Latin America)',
  pt: 'Portuguese',
  'pt-BR': 'Portuguese (Brazil)',
  de: 'German',
  it: 'Italian',
  ru: 'Russian',
  id: 'Indonesian',
  vi: 'Vietnamese',
  th: 'Thai',
  tr: 'Turkish',
  ar: 'Arabic',
  pl: 'Polish',
};
export function langName(code: string): string {
  if (langs[code]) return langs[code];
  try {
    return new Intl.DisplayNames(['en'], { type: 'language' }).of(code) ?? code;
  } catch {
    return code;
  }
}

/** "12" or "12.5"; empty when unknown. */
export function chapterNumber(n: number): string {
  if (n < 0) return '';
  return Number.isInteger(n) ? String(n) : n.toFixed(1).replace(/\.0$/, '');
}

export function plural(n: number, one: string, many = `${one}s`): string {
  return `${n.toLocaleString('en-GB')} ${n === 1 ? one : many}`;
}
