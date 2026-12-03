import type { TrackKind, TrackerId, TrackLink } from './types';

/** An icon per status, from its label (trackers name them differently: Reading / Watching, Paused / On hold). */
export function statusIcon(label: string): string {
  const l = label.toLowerCase();
  if (l.startsWith('re')) return 'retry';
  if (l.includes('plan')) return 'bookmark';
  if (l.includes('complet')) return 'check-circle';
  if (l.includes('pause') || l.includes('hold')) return 'pause-circle';
  if (l.includes('drop')) return 'circle-x';
  return 'play-circle';
}

/** Trakt and Simkl keep no start or finish dates (iOS hides them too). */
export const keepsDates = (t: TrackerId) => t !== 'trakt' && t !== 'simkl';

export const unitFor = (kind: TrackKind) => (kind === 'manga' ? 'chapters' : 'episodes');

/** The big number on the stepper: `12`, `S2 · E5` for TV, `Not started`. */
export function progressMain(kind: TrackKind, progress: number): string {
  if (kind === 'tv')
    return progress > 0 ? `S${Math.floor(progress / 1000)} · E${progress % 1000}` : 'Not started';
  return String(Math.floor(progress));
}

/** One step forward or back: plain counts clamp to [0, total]; TV codes stay inside their season (iOS TVTrackRules). */
export function stepProgress(kind: TrackKind, l: TrackLink, d: number): number {
  const p = l.entry.progress;
  if (kind === 'tv') {
    const season = Math.max(1, Math.floor(p / 1000));
    const ep = Math.max(season === 1 ? 0 : 1, (p % 1000) + d);
    return ep === 0 ? 0 : season * 1000 + ep;
  }
  return clampProgress(l, Math.floor(p) + d);
}

export function clampProgress(l: TrackLink, n: number): number {
  const v = Math.max(0, Math.round(Number.isFinite(n) ? n : 0));
  return l.entry.total > 0 ? Math.min(v, l.entry.total) : v;
}

/** `<input type="date">` value for a millisecond date (local day), '' when unset. */
export function dateValue(ms: number): string {
  if (!ms) return '';
  const d = new Date(ms);
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}

/** Milliseconds (local noon, so time zones never move the day) from a date input; 0 when cleared. */
export function dateMs(value: string): number {
  if (!value) return 0;
  const [y, m, d] = value.split('-').map(Number);
  return new Date(y!, (m ?? 1) - 1, d ?? 1, 12).getTime();
}

export const shortDate = (ms: number) =>
  new Date(ms).toLocaleDateString([], { month: 'short', day: 'numeric', year: 'numeric' });

/** "AniList, MyAnimeList or Kitsu" */
export function orList(names: string[]): string {
  if (names.length < 2) return names[0] ?? '';
  return `${names.slice(0, -1).join(', ')} or ${names[names.length - 1]}`;
}

export const kindNoun = (kind: TrackKind) =>
  kind === 'manga' ? 'manga' : kind === 'anime' ? 'anime' : kind === 'movie' ? 'movie' : 'show';
