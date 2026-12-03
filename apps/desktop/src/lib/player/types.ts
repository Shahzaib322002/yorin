import type { SubtitleStyle } from './subtitles';

/**
 * Player shapes shared by both engines. They mirror the Rust types in `crates/yorin-player` (see `bindings.ts`),
 * written once here without specta's Serialize/Deserialize split.
 */
export type Track = {
  id: number;
  type: 'video' | 'audio' | 'sub' | string;
  title?: string | null;
  lang?: string | null;
  selected: boolean;
  external: boolean;
  codec?: string | null;
};

export type SubtitleRef = { url: string; title?: string | null; lang?: string | null };

export type PlayRequest = {
  url: string;
  headers?: Record<string, string>;
  userAgent?: string | null;
  referrer?: string | null;
  subtitles?: SubtitleRef[];
  start?: number | null;
  /** mpv only: the output device id (`Settings › Audio output`); null = the system default. */
  audioDevice?: string | null;
};

export type PlayerCommand =
  | { kind: 'play' }
  | { kind: 'pause' }
  | { kind: 'togglePause' }
  | { kind: 'seek'; seconds: number; relative: boolean }
  | { kind: 'setAudio'; id: number | null }
  | { kind: 'setSubtitle'; id: number | null }
  | { kind: 'setVolume'; volume: number }
  | { kind: 'setSpeed'; speed: number }
  | { kind: 'setSubtitleDelay'; seconds: number }
  | { kind: 'setSubtitleStyle'; style: SubtitleStyle }
  | { kind: 'setAudioDevice'; id: string | null };

export type PlayerEvent =
  | { kind: 'loading' }
  | { kind: 'loaded'; duration: number | null }
  | { kind: 'tick'; position: number | null; duration: number | null; buffered: number | null }
  | { kind: 'paused'; paused: boolean }
  | { kind: 'buffering'; buffering: boolean }
  | { kind: 'tracks'; tracks: Track[] }
  | { kind: 'ended'; error?: string | null };
