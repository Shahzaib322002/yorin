import { describe, expect, it, vi } from 'vitest';
import { PlayerModel, formatTime, trackLabel, type Engine } from './model.svelte';
import type { PlayerCommand, PlayerEvent, PlayRequest } from './types';

class FakeEngine implements Engine {
  readonly kind = 'mpv' as const;
  sent: PlayerCommand[] = [];
  async open(_request: PlayRequest, _emit: (e: PlayerEvent) => void) {}
  async command(cmd: PlayerCommand) {
    this.sent.push(cmd);
  }
  async stats() {
    return {};
  }
  async close() {}
}

describe('player model', () => {
  it('formats times like the iOS player', () => {
    expect(formatTime(0)).toBe('0:00');
    expect(formatTime(65.9)).toBe('1:05');
    expect(formatTime(3723)).toBe('1:02:03');
    expect(formatTime(Number.NaN)).toBe('0:00');
  });

  it('labels tracks by title, then language', () => {
    const base = { id: 1, type: 'audio', selected: false, external: false };
    expect(trackLabel({ ...base, title: 'Commentary', lang: 'en' })).toBe('Commentary · English');
    expect(trackLabel({ ...base, lang: 'ja' })).toBe('Japanese');
    expect(trackLabel({ ...base, id: 3 })).toBe('Track 3');
  });

  it('follows engine events and interpolates between ticks', async () => {
    const m = new PlayerModel();
    const engine = new FakeEngine();
    await m.open(engine, { url: 'x' });
    expect(m.phase).toBe('loading');
    m.handle({ kind: 'loaded', duration: 600 });
    m.handle({ kind: 'paused', paused: false });
    m.handle({ kind: 'tick', position: 10, duration: 600, buffered: 40 });
    expect(m.phase).toBe('ready');
    const later = performance.now() + 1000;
    expect(m.livePosition(later)).toBeGreaterThan(10.9);
    m.handle({ kind: 'paused', paused: true });
    expect(m.livePosition(later)).toBe(10);
    m.handle({ kind: 'ended', error: 'boom' });
    expect(m.phase).toBe('error');
    expect(m.error).toBe('boom');
  });

  it('clamps seeks and volume, and sends absolute seeks', async () => {
    const m = new PlayerModel();
    const engine = new FakeEngine();
    await m.open(engine, { url: 'x' });
    m.handle({ kind: 'loaded', duration: 100 });
    await m.seek(500);
    await m.setVolume(250);
    expect(m.position).toBe(100);
    expect(engine.sent).toEqual([
      // Sent on every open: a reused mpv core keeps the last file's delay.
      { kind: 'setSubtitleDelay', seconds: 0 },
      { kind: 'seek', seconds: 100, relative: false },
      { kind: 'setVolume', volume: 200 },
    ]);
  });

  it('marks the chosen subtitle and clears it with Off', async () => {
    const m = new PlayerModel();
    await m.open(new FakeEngine(), { url: 'x' });
    m.handle({
      kind: 'tracks',
      tracks: [
        { id: 1, type: 'sub', selected: true, external: false },
        { id: 2, type: 'sub', selected: false, external: true },
      ],
    });
    await m.setSubtitle(2);
    expect(m.subtitleTracks.map((t) => t.selected)).toEqual([false, true]);
    await m.setSubtitle(null);
    expect(m.subtitleTracks.some((t) => t.selected)).toBe(false);
  });

  // The resume bug: mpv's events (Loaded, the first tick at the resume point) can arrive before `open` resolves.
  it('keeps events that arrive while the engine opens', async () => {
    const m = new PlayerModel();
    const fast = new (class extends FakeEngine {
      override async open(_r: PlayRequest, emit: (e: PlayerEvent) => void) {
        emit({ kind: 'paused', paused: false });
        emit({ kind: 'loaded', duration: 1440 });
        emit({ kind: 'tick', position: 75, duration: 1440, buffered: 0 });
      }
    })();
    await m.open(fast, { url: 'x', start: 75 });
    expect(m.phase).toBe('ready');
    expect(m.duration).toBe(1440);
    expect(m.position).toBe(75);
    expect(m.waiting).toBe(false);
  });

  it('drops late events from an earlier load', async () => {
    const m = new PlayerModel();
    let first: ((e: PlayerEvent) => void) | null = null;
    const engine = new (class extends FakeEngine {
      override async open(_r: PlayRequest, emit: (e: PlayerEvent) => void) {
        first ??= emit;
      }
    })();
    await m.open(engine, { url: 'a' });
    await m.open(engine, { url: 'b' });
    first!({ kind: 'tick', position: 600, duration: 600, buffered: 0 });
    first!({ kind: 'ended' });
    expect(m.phase).toBe('loading');
    expect(m.position).toBe(0);
  });

  it('shows the spinner only while nothing moves for a second', async () => {
    vi.useFakeTimers();
    try {
      const m = new PlayerModel();
      await m.open(new FakeEngine(), { url: 'x', start: 75 });
      expect(m.waiting).toBe(true);
      m.handle({ kind: 'paused', paused: false });
      m.handle({ kind: 'buffering', buffering: true });
      // A stuck flag: the "false" never came, but the ticks move on.
      m.handle({ kind: 'tick', position: 75, duration: 0, buffered: 0 });
      m.handle({ kind: 'tick', position: 75.25, duration: 0, buffered: 0 });
      expect(m.phase).toBe('ready');
      expect(m.waiting).toBe(false);
      // A real stall: buffering, and no ticks for a second.
      m.handle({ kind: 'buffering', buffering: true });
      expect(m.waiting).toBe(false);
      vi.advanceTimersByTime(1100);
      expect(m.waiting).toBe(true);
      // A seek jump isn't "moving".
      m.handle({ kind: 'tick', position: 300, duration: 1440, buffered: 0 });
      expect(m.waiting).toBe(true);
      expect(m.duration).toBe(1440);
    } finally {
      vi.useRealTimers();
    }
  });
});
