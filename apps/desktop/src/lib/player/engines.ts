import type { Engine } from './model.svelte';
import { activeCues, type Cue } from './subtitles';
import type { PlayerCommand, PlayerEvent, PlayRequest, Track } from './types';

const bindings = () => import('$lib/ipc/bindings').then((m) => m.commands);

/** What the Rust side can do here: libmpv loaded, and a native surface on this OS. */
export async function mpvSupport() {
  try {
    return await (await bindings()).playerSupport();
  } catch (err) {
    return { mpv: false, surface: false, library: null, mpvVersion: null, reason: String(err) };
  }
}

/** libmpv in the Rust core; video on a native layer under the transparent page (plan §3.1 option A). */
export class MpvEngine implements Engine {
  readonly kind = 'mpv' as const;

  async open(request: PlayRequest, emit: (e: PlayerEvent) => void) {
    const { Channel } = await import('@tauri-apps/api/core');
    const channel = new Channel<PlayerEvent>();
    channel.onmessage = emit;
    const cmds = await bindings();
    await cmds.playerOpen(request, channel as never);
  }

  async command(cmd: PlayerCommand) {
    await (await bindings()).playerCommand(cmd);
  }

  async stats() {
    const s = await (await bindings()).playerStats();
    return { ...s.mpv, frames: String(s.frames), 'app rss (MB)': (s.rssMb ?? 0).toFixed(0) };
  }

  async close() {
    await (await bindings()).playerClose();
  }
}

type HlsInstance = import('hls.js').default;

/**
 * hls.js (MSE) in the webview: the fallback engine and the path for previews (plan §3.1 option D). Request
 * headers go through `xhrSetup`, which browsers limit (no User-Agent or Referer); real sources reach it through
 * the core's loopback proxy (M2), which adds them.
 */
export class HlsJsEngine implements Engine {
  readonly kind = 'hls.js' as const;
  #hls: HlsInstance | null = null;
  #emit: (e: PlayerEvent) => void = () => {};
  #off: (() => void)[] = [];
  #subDelay = 0;

  constructor(private video: HTMLVideoElement) {}

  async open(request: PlayRequest, emit: (e: PlayerEvent) => void) {
    await this.close();
    this.#emit = emit;
    const v = this.video;
    emit({ kind: 'loading' });
    const on = (name: string, fn: () => void) => {
      v.addEventListener(name, fn);
      this.#off.push(() => v.removeEventListener(name, fn));
    };
    // Without hls.js (a file, native HLS) the resume point is set once the element knows the file: a seek before
    // `loadedmetadata` is dropped or races the load. hls.js seeks itself (`startPosition`).
    let pendingStart = request.start ?? null;
    on('loadedmetadata', () => {
      if (pendingStart && !this.#hls) v.currentTime = pendingStart;
      pendingStart = null;
      emit({ kind: 'loaded', duration: this.#duration() });
      this.#publishTracks();
    });
    // The runtime can arrive (or change) after the metadata: pass it on at once, not at the next timeupdate.
    on('durationchange', () => {
      if (v.readyState >= HTMLMediaElement.HAVE_METADATA)
        emit({ kind: 'loaded', duration: this.#duration() });
    });
    on('timeupdate', () =>
      emit({ kind: 'tick', position: v.currentTime, duration: this.#duration(), buffered: bufferedEnd(v) }),
    );
    // Our overlay draws the cues (the subtitle style, the delay): the browser's own rendering stays off.
    const hide = () => {
      for (const t of Array.from(v.textTracks)) if (t.mode === 'showing') t.mode = 'hidden';
    };
    v.textTracks.addEventListener('change', hide);
    v.textTracks.addEventListener('addtrack', hide);
    this.#off.push(() => {
      v.textTracks.removeEventListener('change', hide);
      v.textTracks.removeEventListener('addtrack', hide);
    });
    on('play', () => emit({ kind: 'paused', paused: false }));
    on('pause', () => emit({ kind: 'paused', paused: true }));
    on('waiting', () => emit({ kind: 'buffering', buffering: true }));
    on('playing', () => emit({ kind: 'buffering', buffering: false }));
    on('canplay', () => emit({ kind: 'buffering', buffering: false }));
    on('ended', () => emit({ kind: 'ended' }));
    on('error', () => emit({ kind: 'ended', error: v.error?.message || 'the video could not be played' }));

    for (const [i, s] of (request.subtitles ?? []).entries()) {
      // <track> takes WebVTT only: SRT/ASS reach this engine converted by the core's proxy (or are skipped).
      if (/\.(srt|ass|ssa)(\?|$)/i.test(s.url)) continue;
      const t = document.createElement('track');
      Object.assign(t, {
        kind: 'subtitles',
        src: s.url,
        label: s.title ?? `Subtitle ${i + 1}`,
        srclang: s.lang ?? '',
      });
      t.dataset.external = '1';
      v.appendChild(t);
    }

    const headers = request.headers ?? {};
    if (request.url.includes('.m3u8')) {
      const { default: Hls } = await import('hls.js');
      if (Hls.isSupported()) {
        const hls = new Hls({
          xhrSetup: (xhr) => Object.entries(headers).forEach(([k, val]) => xhr.setRequestHeader(k, val)),
          renderTextTracksNatively: true,
          startPosition: request.start ?? -1,
        });
        this.#hls = hls;
        // Selected text tracks stay "hidden": their cues load and our overlay draws them.
        hls.subtitleDisplay = false;
        hls.on(Hls.Events.AUDIO_TRACKS_UPDATED, () => this.#publishTracks());
        hls.on(Hls.Events.SUBTITLE_TRACKS_UPDATED, () => this.#publishTracks());
        hls.on(Hls.Events.ERROR, (_e, data) => {
          if (data.fatal) emit({ kind: 'ended', error: `hls.js: ${data.details}` });
        });
        hls.loadSource(request.url);
        hls.attachMedia(v);
      } else {
        v.src = request.url; // native HLS (Safari/WKWebView) when MSE is missing
      }
    } else {
      v.src = request.url;
    }
    await v.play().catch(() => emit({ kind: 'paused', paused: true }));
  }

  /** Audio ids are hls.js indexes + 1; subtitles: hls.js tracks are 1…, external <track>s 100…. */
  #publishTracks() {
    const hls = this.#hls;
    const tracks: Track[] = [];
    hls?.audioTracks.forEach((a, i) =>
      tracks.push({
        id: i + 1,
        type: 'audio',
        title: a.name,
        lang: a.lang,
        selected: hls.audioTrack === i,
        external: false,
      }),
    );
    hls?.subtitleTracks.forEach((s, i) =>
      tracks.push({
        id: i + 1,
        type: 'sub',
        title: s.name,
        lang: s.lang,
        selected: hls.subtitleTrack === i,
        external: false,
      }),
    );
    let ext = 100;
    for (const t of Array.from(this.video.textTracks)) {
      const el = Array.from(this.video.querySelectorAll('track')).find((x) => x.track === t);
      if (!el?.dataset.external) continue;
      tracks.push({
        id: ext++,
        type: 'sub',
        title: t.label,
        lang: t.language,
        selected: t.mode !== 'disabled',
        external: true,
      });
    }
    this.#emit({ kind: 'tracks', tracks });
  }

  async command(cmd: PlayerCommand) {
    const v = this.video;
    switch (cmd.kind) {
      case 'play':
        await v.play();
        break;
      case 'pause':
        v.pause();
        break;
      case 'togglePause':
        if (v.paused) await v.play();
        else v.pause();
        break;
      case 'seek':
        v.currentTime = cmd.relative ? v.currentTime + cmd.seconds : cmd.seconds;
        break;
      case 'setAudio':
        if (this.#hls && cmd.id != null) this.#hls.audioTrack = cmd.id - 1;
        break;
      case 'setSubtitle': {
        const externals = Array.from(this.video.querySelectorAll<HTMLTrackElement>('track[data-external]'));
        externals.forEach((el, i) => (el.track.mode = cmd.id === 100 + i ? 'hidden' : 'disabled'));
        if (this.#hls) this.#hls.subtitleTrack = cmd.id != null && cmd.id < 100 ? cmd.id - 1 : -1;
        break;
      }
      case 'setVolume':
        v.volume = Math.min(1, cmd.volume / 100); // the webview can't boost past 100%
        break;
      case 'setSpeed':
        v.playbackRate = cmd.speed;
        break;
      case 'setSubtitleDelay':
        this.#subDelay = cmd.seconds; // the overlay asks for the cues at t − delay
        break;
      case 'setSubtitleStyle':
        break; // the overlay reads the style itself
      case 'setAudioDevice':
        break; // the webview always plays to the system output
    }
    if (cmd.kind === 'setAudio' || cmd.kind === 'setSubtitle') this.#publishTracks();
  }

  /** The runtime, or null while unknown: NaN before metadata, Infinity or a growing window for live playlists. */
  #duration(): number | null {
    if (this.#hls?.latestLevelDetails?.live) return null;
    return finite(this.video.duration);
  }

  /** The cues of the selected subtitle track at the position minus the delay (positive delay = later). */
  cues(): Cue[] {
    const v = this.video;
    const t = v.currentTime - this.#subDelay;
    const out: Cue[] = [];
    for (const track of Array.from(v.textTracks)) {
      if (track.mode === 'disabled' || !track.cues) continue;
      out.push(...activeCues(track.cues as unknown as ArrayLike<VTTCue>, t));
    }
    return out;
  }

  async stats() {
    const v = this.video;
    const q = v.getVideoPlaybackQuality?.();
    return {
      engine: 'hls.js',
      resolution: `${v.videoWidth}×${v.videoHeight}`,
      'dropped frames': String(q?.droppedVideoFrames ?? '-'),
      'total frames': String(q?.totalVideoFrames ?? '-'),
      'decoded frames': String(
        (v as HTMLVideoElement & { webkitDecodedFrameCount?: number }).webkitDecodedFrameCount ?? '-',
      ),
      level: String(this.#hls?.currentLevel ?? '-'),
      bandwidth: this.#hls ? `${Math.round((this.#hls.bandwidthEstimate ?? 0) / 1000)} kbps` : '-',
    };
  }

  async close() {
    this.#off.forEach((f) => f());
    this.#off = [];
    this.#hls?.destroy();
    this.#hls = null;
    this.video.querySelectorAll('track[data-external]').forEach((t) => t.remove());
    this.video.removeAttribute('src');
    this.video.load();
  }
}

function finite(n: number): number | null {
  return Number.isFinite(n) ? n : null;
}

function bufferedEnd(v: HTMLVideoElement): number {
  return v.buffered.length ? v.buffered.end(v.buffered.length - 1) : 0;
}
