import type { Cue, SubtitleStyle } from './subtitles';
import type { PlayerCommand, PlayerEvent, PlayRequest, Track } from './types';

/** A playback engine: libmpv in Rust (native surface under the page) or hls.js in the webview (plan §3.1). */
export interface Engine {
  readonly kind: 'mpv' | 'hls.js';
  open(request: PlayRequest, emit: (e: PlayerEvent) => void): Promise<void>;
  command(cmd: PlayerCommand): Promise<void>;
  stats(): Promise<Record<string, string>>;
  close(): Promise<void>;
  /**
   * The cues on screen now (subtitle delay applied), when this engine leaves subtitles to our overlay (hls.js).
   * Engines without it draw their own (mpv, styled through `setSubtitleStyle`).
   */
  cues?(): Cue[];
}

export type Phase = 'idle' | 'loading' | 'ready' | 'ended' | 'error';

/**
 * How far `livePosition` runs ahead of the last tick. Ticks come 4 times a second; when they stop (the stream or the
 * render stalls, the Mac sleeps, the window is hidden) the position must stop too. Unbounded, a close after a stall
 * reported the clamped runtime and the store marked a movie watched 5 minutes in.
 */
export const MAX_AHEAD_S = 1;

/** Ticks within this long mean the video is moving: no spinner, whatever the loading/buffering flags say. */
export const TICK_FRESH_MS = 1000;

/** A runtime the engine actually knows: finite and positive. */
export const knownDuration = (d: number | null | undefined): d is number =>
  typeof d === 'number' && Number.isFinite(d) && d > 0;

/**
 * The player state the controls render, named like the iOS `PlayerModel`. Engines publish slowly (4 Hz ticks);
 * `livePosition` interpolates between ticks so only the seek bar moves every frame (the mobile rule).
 */
export class PlayerModel {
  engine = $state<Engine | null>(null);
  phase = $state<Phase>('idle');
  paused = $state(true);
  buffering = $state(false);
  position = $state(0);
  duration = $state(0);
  buffered = $state(0);
  tracks = $state<Track[]>([]);
  error = $state<string | null>(null);
  speed = $state(1);
  volume = $state(100);
  subDelay = $state(0);
  /** The style mpv draws subtitles in; re-sent to every file (a new core starts with mpv's defaults). */
  subtitleStyle: SubtitleStyle | null = null;
  /** A tick came in the last `TICK_FRESH_MS`: the position is moving. */
  ticking = $state(false);
  #tickAt = 0;
  #tickTimer: ReturnType<typeof setTimeout> | undefined;
  #lastTick: number | null = null;
  /** Which `open` the events belong to: a late event from an earlier load (or channel) is dropped. */
  #gen = 0;

  get audioTracks() {
    return this.tracks.filter((t) => t.type === 'audio');
  }

  get subtitleTracks() {
    return this.tracks.filter((t) => t.type === 'sub');
  }

  /**
   * The spinner: loading or buffering, and no tick for a second. A flag that never cleared (a lost event, a stall
   * the engine didn't report as over) can't keep it up while the video visibly plays.
   */
  get waiting() {
    return (this.phase === 'loading' || this.buffering) && !this.ticking;
  }

  /** The position now, between ticks. */
  livePosition(now = performance.now()): number {
    if (this.paused || this.buffering || this.phase !== 'ready') return this.position;
    const ahead = Math.min(Math.max(0, (now - this.#tickAt) / 1000), MAX_AHEAD_S);
    const p = this.position + ahead * this.speed;
    return this.duration > 0 ? Math.min(p, this.duration) : p;
  }

  handle = (e: PlayerEvent) => {
    switch (e.kind) {
      case 'loading':
        this.phase = 'loading';
        this.error = null;
        break;
      case 'loaded':
        this.phase = 'ready';
        if (knownDuration(e.duration)) this.duration = e.duration;
        break;
      case 'tick': {
        const before = this.#lastTick;
        if (e.position != null && Number.isFinite(e.position)) {
          this.position = Math.max(0, e.position);
          this.#lastTick = this.position;
        }
        if (knownDuration(e.duration)) this.duration = e.duration;
        this.buffered = e.buffered ?? 0;
        this.#tickAt = performance.now();
        if (this.phase === 'loading') this.phase = 'ready';
        // Moving forward while playing (tick to tick, not a jump): whatever buffering said, it's over.
        const step = before == null ? 0 : this.position - before;
        if (!this.paused && step > 0 && step < 5) {
          this.buffering = false;
          this.ticking = true;
          clearTimeout(this.#tickTimer);
          this.#tickTimer = setTimeout(() => (this.ticking = false), TICK_FRESH_MS);
        }
        break;
      }
      case 'paused':
        this.paused = e.paused;
        this.#tickAt = performance.now();
        break;
      case 'buffering':
        this.buffering = e.buffering;
        break;
      case 'tracks':
        this.tracks = e.tracks;
        break;
      case 'ended':
        if (e.error) {
          this.phase = 'error';
          this.error = e.error;
        } else if (this.phase !== 'loading') {
          this.phase = 'ended';
        }
        break;
    }
  };

  async open(engine: Engine, request: PlayRequest) {
    if (this.engine && this.engine !== engine) await this.engine.close();
    this.engine = engine;
    const gen = ++this.#gen;
    this.#stopTicking();
    Object.assign(this, {
      phase: 'loading',
      position: 0,
      duration: 0,
      buffered: 0,
      buffering: false,
      tracks: [],
      error: null,
    });
    this.#tickAt = performance.now();
    try {
      // Events may arrive before `open` resolves (mpv is fast): they apply at once, the reset above came first.
      await engine.open(request, (e) => gen === this.#gen && this.handle(e));
      if (gen !== this.#gen) return;
      if (this.subtitleStyle) await this.#send({ kind: 'setSubtitleStyle', style: this.subtitleStyle });
      // Always: a reused mpv core keeps the last file's delay.
      await this.#send({ kind: 'setSubtitleDelay', seconds: this.subDelay });
    } catch (err) {
      this.phase = 'error';
      this.error = errorText(err);
    }
  }

  async #send(cmd: PlayerCommand) {
    try {
      await this.engine?.command(cmd);
    } catch (err) {
      this.error = errorText(err);
    }
  }

  togglePause() {
    if (this.phase === 'ended') return this.seek(0);
    this.paused = !this.paused;
    return this.#send({ kind: 'togglePause' });
  }

  seek(seconds: number, relative = false) {
    const target = relative ? this.livePosition() + seconds : seconds;
    this.position = Math.max(0, this.duration ? Math.min(target, this.duration) : target);
    this.#tickAt = performance.now();
    if (this.phase === 'ended') this.phase = 'ready';
    return this.#send({ kind: 'seek', seconds: this.position, relative: false });
  }

  setAudio(id: number | null) {
    this.tracks = this.tracks.map((t) => (t.type === 'audio' ? { ...t, selected: t.id === id } : t));
    return this.#send({ kind: 'setAudio', id });
  }

  setSubtitle(id: number | null) {
    this.tracks = this.tracks.map((t) => (t.type === 'sub' ? { ...t, selected: t.id === id } : t));
    return this.#send({ kind: 'setSubtitle', id });
  }

  setSpeed(speed: number) {
    this.speed = speed;
    return this.#send({ kind: 'setSpeed', speed });
  }

  setVolume(volume: number) {
    this.volume = Math.max(0, Math.min(200, Math.round(volume)));
    return this.#send({ kind: 'setVolume', volume: this.volume });
  }

  setSubDelay(seconds: number) {
    this.subDelay = Math.round(seconds * 10) / 10;
    return this.#send({ kind: 'setSubtitleDelay', seconds: this.subDelay });
  }

  setSubtitleStyle(style: SubtitleStyle) {
    this.subtitleStyle = style;
    return this.#send({ kind: 'setSubtitleStyle', style });
  }

  #stopTicking() {
    clearTimeout(this.#tickTimer);
    this.ticking = false;
    this.#lastTick = null;
  }

  async close() {
    const engine = this.engine;
    this.engine = null;
    this.#gen++;
    this.#stopTicking();
    this.phase = 'idle';
    await engine?.close();
  }
}

export function errorText(err: unknown): string {
  if (err && typeof err === 'object' && 'message' in err)
    return String((err as { message: unknown }).message);
  return String(err);
}

/** "1:05", "12:31", "1:02:03". */
export function formatTime(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds < 0) seconds = 0;
  const s = Math.floor(seconds);
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const sec = String(s % 60).padStart(2, '0');
  return h > 0 ? `${h}:${String(m).padStart(2, '0')}:${sec}` : `${m}:${sec}`;
}

/** The label of a track as the iOS panels show it: title, else language, else "Track n". */
export function trackLabel(t: Track): string {
  const lang = t.lang ? languageName(t.lang) : null;
  if (t.title && lang && !t.title.toLowerCase().includes(lang.toLowerCase())) return `${t.title} · ${lang}`;
  return t.title || lang || `Track ${t.id}`;
}

function languageName(code: string): string {
  try {
    return new Intl.DisplayNames(['en'], { type: 'language' }).of(code) ?? code;
  } catch {
    return code;
  }
}
