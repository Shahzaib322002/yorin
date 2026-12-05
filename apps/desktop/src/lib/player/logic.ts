/**
 * Pure player rules ported from iOS MediaCore (`SkipLogic.swift`, `WatchProgressPolicy.swift`), checked against the
 * shared `contracts/fixtures/logic-cases.json` like iOS, Android and the Rust core.
 */

export type SkipType = 'op' | 'ed' | 'mixed-op' | 'mixed-ed' | 'recap';
export type Segment = { type: SkipType; startMs: number; endMs: number };
export type SkipToggles = { op: boolean; ed: boolean; recap: boolean };

/** The last second of a segment is left alone: skipping there saves nothing. */
export const TAIL_MARGIN_MS = 1000;

/**
 * Maps a provider's type string. Recap first; `mixed-op` is an opening even though "mixed" contains "ed". The
 * core's `intro`/`outro` names (and `mixed-intro`/`mixed-outro`) map the same way. Unknown types give null.
 */
export function classify(raw: string): SkipType | null {
  const t = raw.trim().toLowerCase();
  if (t === 'recap') return 'recap';
  if (t.startsWith('mixed')) return t.endsWith('-ed') || t.endsWith('-outro') ? 'mixed-ed' : 'mixed-op';
  if (['op', 'opening', 'intro'].includes(t)) return 'op';
  if (['ed', 'ending', 'outro', 'credits'].includes(t)) return 'ed';
  return null;
}

export const isEnding = (t: SkipType) => t === 'ed' || t === 'mixed-ed';

export function skipLabel(t: SkipType): string {
  if (t === 'recap') return 'Skip Recap';
  return isEnding(t) ? 'Skip Ending' : 'Skip Opening';
}

export function isEnabled(t: SkipType, toggles: SkipToggles): boolean {
  if (t === 'recap') return toggles.recap;
  return isEnding(t) ? toggles.ed : toggles.op;
}

export const covers = (s: Segment, positionMs: number) =>
  positionMs >= s.startMs && positionMs < s.endMs - TAIL_MARGIN_MS;

/** The segment to auto-skip now (each start fires once per episode; nothing while a resume is pending). */
export function autoSkipAt(
  positionMs: number,
  segments: Segment[],
  toggles: SkipToggles,
  fired: Set<number>,
  resumePending: boolean,
): Segment | null {
  if (resumePending) return null;
  return (
    segments.find((s) => isEnabled(s.type, toggles) && !fired.has(s.startMs) && covers(s, positionMs)) ?? null
  );
}

/** The segment whose "Skip …" pill shows: one covering the position that is not about to be auto-skipped. */
export function pillSegment(
  positionMs: number,
  segments: Segment[],
  toggles: SkipToggles,
  fired: Set<number>,
  resumePending: boolean,
): Segment | null {
  const auto = autoSkipAt(positionMs, segments, toggles, fired, resumePending);
  return segments.find((s) => s !== auto && covers(s, positionMs)) ?? null;
}

/** Drops empty/out-of-range segments, clamps into [0, duration] and sorts by start (stable). */
export function sanitize(segments: Segment[], durationMs: number): Segment[] {
  const out: Segment[] = [];
  for (const s of segments) {
    const c = { ...s, startMs: Math.max(0, s.startMs) };
    if (durationMs > 0) {
      if (c.startMs >= durationMs) continue;
      c.endMs = Math.min(c.endMs, durationMs);
    }
    if (c.endMs > c.startMs) out.push(c);
  }
  return out
    .map((s, i) => [s, i] as const)
    .sort((a, b) => a[0].startMs - b[0].startMs || a[1] - b[1])
    .map((x) => x[0]);
}

// ── WatchProgressPolicy ──

export const WATCHED_THRESHOLD = 0.9;
export const ENDING_COUNTS_FROM = 0.7;
export const RESUME_FLOOR_MS = 30_000;

/** Jump guard: rejects negatives, positions past the end (+5 s), and big unexplained forward jumps. */
export function shouldPersist(
  positionMs: number,
  lastGoodMs: number,
  elapsedMs: number,
  durationMs: number,
  userSeeked: boolean,
): boolean {
  if (positionMs < 0) return false;
  if (durationMs > 0 && positionMs > durationMs + 5000) return false;
  if (!userSeeked && positionMs - lastGoodMs > Math.max(0, elapsedMs) * 4 + 10_000) return false;
  return true;
}

/** Watched at `threshold` of the runtime, or once an ending that starts at ≥ 70 % is reached. */
export function isWatched(
  positionMs: number,
  durationMs: number,
  endingStartMs: number | null = null,
  threshold = WATCHED_THRESHOLD,
): boolean {
  if (durationMs <= 0) return false;
  if (
    endingStartMs != null &&
    endingStartMs >= durationMs * ENDING_COUNTS_FROM &&
    positionMs >= endingStartMs
  )
    return true;
  return positionMs >= durationMs * threshold;
}

export function resumePosition(
  savedMs: number,
  durationMs: number,
  endingStartMs: number | null = null,
  threshold = WATCHED_THRESHOLD,
): number {
  if (savedMs <= RESUME_FLOOR_MS) return 0;
  return isWatched(savedMs, durationMs, endingStartMs, threshold) ? 0 : savedMs;
}

/** The start of the first ending segment (for the watched rule and the up-next pill). */
export function endingStart(segments: Segment[]): number | null {
  return segments.find((s) => isEnding(s.type))?.startMs ?? null;
}

// ── NextEpisodeRule ──

export type EpisodeCandidate = { id: string; number: number; playable: boolean; filler: boolean };

/** The next playable episode by number; with `skipFiller`, filler is passed over unless only filler remains. */
export function nextEpisode(
  currentId: string,
  episodes: EpisodeCandidate[],
  skipFiller: boolean,
): EpisodeCandidate | null {
  const ordered = episodes
    .map((e, i) => [e, i] as const)
    .sort((a, b) => a[0].number - b[0].number || a[1] - b[1])
    .map((x) => x[0]);
  const index = ordered.findIndex((e) => e.id === currentId);
  if (index < 0) return null;
  const following = ordered.slice(index + 1).filter((e) => e.playable);
  if (skipFiller) {
    const canon = following.find((e) => !e.filler);
    if (canon) return canon;
  }
  return following[0] ?? null;
}

/**
 * An episode's place in the whole show for "Up next": season first, then number (the same key the core builds in
 * `media_play`: `max(season, 0) × 10 000 + number`). Specials (season 0) sort before season 1, so a regular episode
 * is never followed by a special; while watching specials, the next special comes next, then S1·E1.
 */
export const episodeOrder = (season: number | null, number: number) =>
  Math.max(season ?? 0, 0) * 10_000 + number;

/** Up next for a show with seasons: the following episode in the same season, then the first of the next one. */
export function nextInShow(
  currentId: string,
  episodes: { id: string; season: number | null; number: number; playable?: boolean; filler?: boolean }[],
  skipFiller = false,
): string | null {
  return (
    nextEpisode(
      currentId,
      episodes.map((e) => ({
        id: e.id,
        number: episodeOrder(e.season, e.number),
        playable: e.playable ?? true,
        filler: e.filler ?? false,
      })),
      skipFiller,
    )?.id ?? null
  );
}

/**
 * The player's side of progress writes (iOS `PlayerModel.checkWatched` + `persistProgress`):
 *
 * - **watched** is decided only from engine ticks (`check`, a real position, never an extrapolated one) and only with
 *   a known runtime; the writes carry the mark and the store marks the episode seen only with it.
 * - **the jump guard** (`accept`) drops a write whose position jumped forward further than the time since the last
 *   good write explains, unless the user (or a resume, auto-skip or hand-over) seeked there.
 */
export class WatchProgress {
  watched = false;
  #lastGoodMs = 0;
  #lastGoodAt = 0;
  #userSeeked = false;

  /** A new episode or stream, starting at `startMs` (a resume or hand-over counts as a seek). */
  reset(startMs: number, nowMs: number, seeked = startMs > 0) {
    this.watched = false;
    this.#lastGoodMs = Math.max(0, startMs);
    this.#lastGoodAt = nowMs;
    this.#userSeeked = seeked;
  }

  /** The position moved on purpose (a user seek, an auto-skip, Skip). */
  seeked() {
    this.#userSeeked = true;
  }

  /** At an engine tick: true once, when the watched line is crossed. */
  check(positionMs: number, durationMs: number, endingStartMs: number | null): boolean {
    if (this.watched || !Number.isFinite(positionMs) || !(durationMs > 0) || !Number.isFinite(durationMs))
      return false;
    if (!isWatched(positionMs, durationMs, endingStartMs)) return false;
    this.watched = true;
    return true;
  }

  /** Whether a write of `positionMs` goes out now; records it as the last good one when it does. */
  accept(positionMs: number, durationMs: number, nowMs: number): boolean {
    if (!Number.isFinite(positionMs) || !(durationMs > 0) || !Number.isFinite(durationMs)) return false;
    const elapsed = nowMs - this.#lastGoodAt;
    if (!shouldPersist(positionMs, this.#lastGoodMs, elapsed, durationMs, this.#userSeeked)) return false;
    this.#lastGoodMs = positionMs;
    this.#lastGoodAt = nowMs;
    this.#userSeeked = false;
    return true;
  }
}

/**
 * When progress is written (iOS `ProgressWriteThrottle`): every 10 s of playback, and right away on pause, seek,
 * close, episode change and the watched threshold.
 */
export class ProgressThrottle {
  #lastWrite = 0;
  constructor(private intervalMs = 10_000) {}
  due(nowMs: number): boolean {
    if (nowMs - this.#lastWrite < this.intervalMs) return false;
    this.#lastWrite = nowMs;
    return true;
  }
  mark(nowMs: number) {
    this.#lastWrite = nowMs;
  }
}
