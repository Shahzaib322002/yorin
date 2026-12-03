import type { ModeId } from '$lib/ds/tokens/tokens.ts';

/**
 * The title shape the design-system cards (PosterCard, ContinueCard, Hero) and the title menu take, with its
 * helpers. Types and pure functions only: the mock catalogue that fills them lives in `$lib/mock/data` and never
 * reaches the Tauri app (see the `no-restricted-imports` rule in eslint.config.js).
 */
export type Kind = 'manga' | 'anime' | 'tv' | 'movie';

export type Title = {
  id: string;
  kind: Kind;
  title: string;
  native?: string;
  year: number;
  genres: string[];
  status: 'Ongoing' | 'Finished' | 'Airing' | 'Upcoming' | 'Released';
  by: string;
  synopsis: string;
  /** 0…10 */
  score: number;
  /** Chapters or episodes in total (0 for a movie). */
  total: number;
  /** Chapters read / episodes watched. */
  progress: number;
  /** New chapters or episodes since the last visit. */
  fresh: number;
  /** Minutes, for movies and episode length. */
  runtime?: number;
  inLibrary: boolean;
  category: string;
  /** Seconds left in the current episode or movie, for Continue. */
  left?: number;
  updatedAgo?: string;
  source: string;
};

export const modeKinds: Record<ModeId, Kind[]> = {
  manga: ['manga'],
  anime: ['anime'],
  movies: ['tv', 'movie'],
};

export function modeOf(kind: Kind): ModeId {
  return kind === 'manga' ? 'manga' : kind === 'anime' ? 'anime' : 'movies';
}

/** Seconds left as "52 min left" / "1 h 4 min left". */
export function formatLeft(seconds: number): string {
  const m = Math.round(seconds / 60);
  return m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min left` : `${m} min left`;
}

export function progressLabel(x: Title): string {
  if (x.kind === 'movie') return x.left ? formatLeft(x.left) : `${x.runtime} min`;
  if (x.kind === 'manga') return `Ch. ${Math.min(x.progress + 1, x.total)} of ${x.total}`;
  return `E${x.progress + 1}${x.left ? ' · ' + formatLeft(x.left) : ''}`;
}

export function progressValue(x: Title): number {
  if (x.kind === 'movie') return x.left && x.runtime ? 1 - x.left / (x.runtime * 60) : 0;
  if (x.kind === 'manga') return x.total ? x.progress / x.total : 0;
  const ep = x.left && x.runtime ? 1 - x.left / (x.runtime * 60) : 0;
  return ep || (x.total ? x.progress / x.total : 0);
}
