import { describe, expect, it } from 'vitest';
import { WatchProgress } from './logic';
import { MAX_AHEAD_S, PlayerModel, type Engine } from './model.svelte';

/**
 * The desktop bug: a movie watched for ~5 minutes and closed showed "Play · Watched". The close write used
 * `livePosition()`, which ran ahead of the last tick without bound (clamped only to the runtime), and the store
 * re-derived "watched" from whatever position a write carried.
 */

const MOVIE_S = 2 * 3600;

class FakeEngine implements Engine {
  readonly kind = 'mpv' as const;
  async open() {}
  async command() {}
  async stats() {
    return {};
  }
  async close() {}
}

/** A model five minutes into a movie, playing, ticks arriving until `t0`. */
async function fiveMinutesIn() {
  const m = new PlayerModel();
  await m.open(new FakeEngine(), { url: 'x' });
  m.handle({ kind: 'paused', paused: false });
  m.handle({ kind: 'loaded', duration: MOVIE_S });
  for (let s = 0; s <= 300; s += 10)
    m.handle({ kind: 'tick', position: s, duration: MOVIE_S, buffered: s + 30 });
  return { m, t0: performance.now() };
}

/** What `playback.report` sends: the live position, the runtime, and the player's own watched mark. */
function closeWrite(m: PlayerModel, w: WatchProgress, now: number, wall: number) {
  const positionMs = Math.round(m.livePosition(now) * 1000);
  const durationMs = Math.round(m.duration * 1000);
  return { sent: w.accept(positionMs, durationMs, wall), positionMs, watched: w.watched };
}

describe('the watched bug (movie marked watched after 5 minutes)', () => {
  it('the live position never runs more than a second past the last tick', async () => {
    const { m, t0 } = await fiveMinutesIn();
    // Ticks stop (stalled stream or render, a sleeping Mac, a hidden window) for two hours, then the user closes.
    const later = t0 + 2 * 3600 * 1000;
    expect(m.livePosition(later)).toBeLessThanOrEqual(300 + MAX_AHEAD_S);
    expect(m.livePosition(later)).not.toBe(MOVIE_S); // what it used to report
  });

  it('a close after a stall writes ~5 min and no watched mark', async () => {
    const { m, t0 } = await fiveMinutesIn();
    const w = new WatchProgress();
    w.reset(0, 0);
    // The ticks: never past the line.
    for (let s = 0; s <= 300; s += 10) expect(w.check(s * 1000, MOVIE_S * 1000, null)).toBe(false);
    expect(w.accept(290_000, MOVIE_S * 1000, 290_000)).toBe(true);
    const close = closeWrite(m, w, t0 + 2 * 3600 * 1000, 300_000 + 2 * 3600 * 1000);
    expect(close.positionMs).toBeLessThanOrEqual(301_000);
    expect(close.watched).toBe(false);
  });

  it('only a tick that crosses the line marks watched, and only with a known runtime', () => {
    const w = new WatchProgress();
    w.reset(0, 0);
    expect(w.check(300_000, 0, null)).toBe(false);
    expect(w.check(300_000, Number.NaN, null)).toBe(false);
    expect(w.check(300_000, Number.POSITIVE_INFINITY, null)).toBe(false);
    // A runtime that is really an intro or a trailer (5 min) only counts if the position is real and past 90 %.
    expect(w.check(300_000, MOVIE_S * 1000, null)).toBe(false);
    expect(w.check(MOVIE_S * 900, MOVIE_S * 1000, null)).toBe(true);
    expect(w.watched).toBe(true);
    expect(w.check(MOVIE_S * 950, MOVIE_S * 1000, null)).toBe(false); // once
  });

  it('the jump guard drops a position the elapsed time cannot explain, but not a seek', () => {
    const w = new WatchProgress();
    w.reset(0, 0);
    expect(w.accept(300_000, MOVIE_S * 1000, 300_000)).toBe(true);
    // 2 s later the player claims the end.
    expect(w.accept(MOVIE_S * 1000, MOVIE_S * 1000, 302_000)).toBe(false);
    // The user seeks there: fine.
    w.seeked();
    expect(w.accept(MOVIE_S * 950, MOVIE_S * 1000, 303_000)).toBe(true);
    // A resume counts as a seek.
    w.reset(3_000_000, 0);
    expect(w.accept(3_001_000, MOVIE_S * 1000, 1000)).toBe(true);
    // Without a runtime nothing is written.
    expect(w.accept(3_002_000, 0, 2000)).toBe(false);
  });

  it('a new file starts with an unknown runtime and ignores non-finite ones', async () => {
    const m = new PlayerModel();
    await m.open(new FakeEngine(), { url: 'a' });
    m.handle({ kind: 'loaded', duration: 300 });
    expect(m.duration).toBe(300);
    await m.open(new FakeEngine(), { url: 'b' });
    expect(m.duration).toBe(0);
    m.handle({ kind: 'tick', position: 300, duration: Number.NaN, buffered: 0 });
    m.handle({ kind: 'tick', position: 300, duration: Number.POSITIVE_INFINITY, buffered: 0 });
    expect(m.duration).toBe(0);
  });
});
