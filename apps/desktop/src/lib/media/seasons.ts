import type { Episode, SeasonArt } from './types';

/**
 * Seasons like Nuvio: a row of season cards (the season's poster, name and episode count), or plain tabs. Specials
 * (season 0) come last; episodes without a season (-1, most anime) make no row.
 */
export type SeasonCard = {
  number: number;
  label: string;
  posterUrl: string | null;
  count: number;
};

/** The seasons to pick from, in order: 1, 2, 3… then Specials. Empty when there is only one. */
export function seasonOrder(episodes: Pick<Episode, 'season'>[]): number[] {
  const all = [...new Set(episodes.map((e) => e.season).filter((s) => s >= 0))];
  const regular = all.filter((s) => s > 0).sort((a, b) => a - b);
  const out = all.includes(0) ? [...regular, 0] : regular;
  return out.length > 1 ? out : [];
}

export function seasonLabel(n: number, art?: SeasonArt | null): string {
  if (art?.name) return art.name;
  return n === 0 ? 'Specials' : `Season ${n}`;
}

/** One card per season: its own poster when TMDB/TVmaze has one, else the show's. */
export function seasonCards(
  episodes: Pick<Episode, 'season'>[],
  art: SeasonArt[],
  fallbackPoster: string | null,
): SeasonCard[] {
  return seasonOrder(episodes).map((n) => {
    const a = art.find((x) => x.number === n) ?? null;
    return {
      number: n,
      label: seasonLabel(n, a),
      posterUrl: a?.posterUrl ?? fallbackPoster,
      count: episodes.filter((e) => e.season === n).length,
    };
  });
}

/** The season to open on: the first with an unwatched episode (Specials only when nothing else is left). */
export function startSeason(episodes: Pick<Episode, 'season' | 'seen'>[], order: number[]): number | null {
  if (!order.length) return null;
  const unseen = episodes.find((e) => !e.seen && e.season > 0 && order.includes(e.season));
  return unseen?.season ?? order[0]!;
}
