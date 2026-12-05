import { formatLeft, formatRuntime } from '$lib/media/format';
import { seasonLabel, seasonOrder } from '$lib/media/seasons';
import type { Episode } from '$lib/media/types';

/**
 * The player's Episodes panel: one season at a time, picked with chips (a few seasons) or a menu (many), opening on
 * the playing episode's season. Specials last; episodes without a season (most anime, absolute numbering) make no
 * selector. Pure, so the panel only renders what comes back.
 */
type Ep = Pick<Episode, 'id' | 'season' | 'number'>;

/** Seasons shown as chips up to this many; a menu beyond. */
export const CHIP_LIMIT = 6;

/** -1: episodes without a season next to ones with one (listed last as "Other"). */
export const NO_SEASON = -1;

export type PanelSeason = { number: number; label: string; count: number };

/** The seasons to pick from, in order (1, 2, 3…, Specials, Other); empty when there is only one group. */
export function panelSeasons(episodes: Pick<Episode, 'season'>[]): PanelSeason[] {
  const order = seasonOrder(episodes);
  const regular = order.length ? order : [...new Set(episodes.map((e) => e.season).filter((s) => s >= 0))];
  const loose = episodes.some((e) => e.season < 0);
  const all = loose && regular.length ? [...regular, NO_SEASON] : order;
  if (all.length < 2) return [];
  return all.map((n) => ({
    number: n,
    label: n === NO_SEASON ? 'Other' : seasonLabel(n),
    count: episodes.filter((e) => (n === NO_SEASON ? e.season < 0 : e.season === n)).length,
  }));
}

/** The season the panel opens on: the playing episode's, else the first. Null without a selector. */
export function openingSeason(episodes: Ep[], playingId: number, seasons: PanelSeason[]): number | null {
  if (!seasons.length) return null;
  const playing = episodes.find((e) => e.id === playingId);
  if (playing) {
    const s = playing.season < 0 ? NO_SEASON : playing.season;
    if (seasons.some((x) => x.number === s)) return s;
  }
  return seasons[0]!.number;
}

/** That season's episodes in order (all of them, in season order, when `season` is null). */
export function seasonEpisodes<E extends Ep>(episodes: E[], season: number | null): E[] {
  const list =
    season === null
      ? episodes
      : episodes.filter((e) => (season === NO_SEASON ? e.season < 0 : e.season === season));
  const rank = (s: number) => (s < 0 ? 1e6 : s === 0 ? 1e5 : s);
  return [...list].sort((a, b) => rank(a.season) - rank(b.season) || a.number - b.number);
}

/** A partly watched episode's progress (0–1); null when unstarted, finished or without a runtime. */
export function episodeProgress(e: Pick<Episode, 'seen' | 'positionMs' | 'durationMs'>): number | null {
  if (e.seen || e.positionMs <= 0 || e.durationMs <= 0) return null;
  return Math.min(1, e.positionMs / e.durationMs);
}

/** "24 min", or "12 min left" when partly watched; null without a runtime. */
export function episodeRuntime(e: Pick<Episode, 'seen' | 'positionMs' | 'durationMs'>): string | null {
  if (e.durationMs <= 0) return null;
  if (episodeProgress(e) !== null) return formatLeft(e.durationMs - e.positionMs);
  return formatRuntime(Math.max(1, Math.round(e.durationMs / 60_000)));
}
