import type { Episode, MediaKind, StreamOption } from './types';

/** Per-kind identity (media-detail-v2.md): accent, text on the accent, the kind label. */
export const kindStyle: Record<MediaKind, { accent: string; on: string; label: string; icon: string }> = {
  anime: { accent: '#FF2D55', on: '#ffffff', label: 'Anime', icon: 'anime' },
  tv: { accent: '#AF52DE', on: '#ffffff', label: 'TV series', icon: 'movies' },
  movie: { accent: '#E5B045', on: '#1F1606', label: 'Movie', icon: 'film' },
};

/** Inline style for a page or sheet that takes a kind's accent (`style={accentStyle(kind)}`). */
export function accentStyle(kind: MediaKind): string {
  const k = kindStyle[kind];
  return `--mode-accent:${k.accent};--mode-on:${k.on};--mode-glow:color-mix(in srgb, ${k.accent} 40%, transparent)`;
}

export const mediaHref = (kind: MediaKind, id: number) => `/title/${kind}/${id}`;

/**
 * The player. `press` (with `media`, the title): Play was pressed, so Settings › When I press Play decides in the
 * player (`play`), or Where to watch opens there (`ask`, the secondary action).
 */
export function watchHref(
  episodeId: number,
  opts: {
    stream?: string | null;
    category?: string | null;
    press?: 'play' | 'ask' | null;
    media?: number | null;
  } = {},
) {
  const q = new URLSearchParams({ episode: String(episodeId) });
  if (opts.stream) q.set('stream', opts.stream);
  if (opts.category) q.set('category', opts.category);
  if (opts.press && opts.media != null) {
    q.set('press', opts.press);
    q.set('media', String(opts.media));
  }
  return `/watch?${q}`;
}

/** Play pressed on a title's episode (Continue watching, Recents, the tray). */
export const pressHref = (episodeId: number, mediaId: number) =>
  watchHref(episodeId, { press: 'play', media: mediaId });

/** "52 min left", "1 h 4 min left", "<1 min left". */
export function formatLeft(ms: number): string {
  const min = Math.round(Math.max(0, ms) / 60_000);
  if (min < 1) return '<1 min left';
  if (min < 60) return `${min} min left`;
  return `${Math.floor(min / 60)} h ${min % 60} min left`;
}

/** "2h 35m", "12 min". */
export function formatRuntime(minutes: number | null | undefined): string | null {
  if (!minutes) return null;
  if (minutes < 60) return `${minutes} min`;
  return `${Math.floor(minutes / 60)}h ${minutes % 60}m`;
}

export function shortDate(ms: number): string | null {
  if (!ms) return null;
  return new Date(ms).toLocaleDateString('en', { month: 'short', day: 'numeric', year: 'numeric' });
}

/** `E5`, `S2·E5`, or empty for a movie. */
export function episodeCode(kind: MediaKind, e: Pick<Episode, 'number' | 'season'>): string {
  if (kind === 'movie') return '';
  const n = e.number >= 0 ? (Number.isInteger(e.number) ? String(e.number) : e.number.toFixed(1)) : '?';
  return kind === 'tv' && e.season > 0 ? `S${e.season}·E${n}` : `E${n}`;
}

/** The episode Play resumes or starts: the last started unwatched one, else the first unwatched, else the first. */
export function nextUp(episodes: Episode[]): { episode: Episode; resume: boolean } | null {
  if (!episodes.length) return null;
  const ordered = [...episodes].sort((a, b) => a.season - b.season || a.number - b.number);
  const started = ordered.find((e) => !e.seen && e.positionMs > 30_000);
  if (started) return { episode: started, resume: true };
  const unseen = ordered.find((e) => !e.seen);
  return { episode: unseen ?? ordered[0]!, resume: false };
}

const qualityRank = (q: string) => (q === 'auto' ? 100_000 : parseInt(q, 10) || 0);

/** Best quality first, then HLS before MP4 (the iOS ranker's tie-break), keeping provider order otherwise. */
export function rankStreams(streams: StreamOption[]): StreamOption[] {
  const order = (s: StreamOption) => (s.container === 'hls' ? 0 : s.container === 'mp4' ? 1 : 2);
  return streams
    .map((s, i) => [s, i] as const)
    .sort(
      (a, b) =>
        qualityRank(b[0].quality) - qualityRank(a[0].quality) || order(a[0]) - order(b[0]) || a[1] - b[1],
    )
    .map((x) => x[0]);
}

/** "2.4 MB/s", "310 KB/s" (the player's P2P chip). */
export function formatSpeed(bps: number): string {
  if (bps >= 1024 ** 2) return `${(bps / 1024 ** 2).toFixed(1)} MB/s`;
  return `${Math.round(bps / 1024)} KB/s`;
}

export const plural = (n: number, word: string) => `${n} ${word}${n === 1 ? '' : 's'}`;
