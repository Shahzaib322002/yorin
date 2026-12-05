import { goto } from '$app/navigation';
import { untrack } from 'svelte';
import { api, errorText } from '$lib/api';
import { commands, type TorrentStatus } from '$lib/ipc/bindings';
import { mediaApi } from '$lib/media';
import { formatSpeed, mediaHref } from '$lib/media/format';
import { audioPreference } from '$lib/media/languages';
import {
  decidePlayPress,
  failedNote,
  rememberedIn,
  resolveRemembered,
  type RememberedSource,
} from '$lib/media/picker';
import { streamMemory } from '$lib/media/stream-memory.svelte';
import { byRank, formatSize, streamBadge } from '$lib/media/streams';
import type {
  Episode,
  PlaybackSession,
  PlayIntro,
  ProgressReport,
  StreamOption,
  StreamProvider,
  SubtitleCatFile,
  SubtitleCatRelease,
  SubtitleOption,
} from '$lib/media/types';
import { downloads } from '$lib/downloads/store.svelte';
import { ui } from '$lib/stores/ui.svelte';
import { SUBTITLE_FILE_EXTS } from './subtitle-langs';
import { isTauri } from '$lib/platform';
import { settings } from '$lib/settings/settings.svelte';
import { libraryTitle } from '$lib/tracking/titles';
import { pickAudioTrack, trackLanguage } from './audio';
import { HlsJsEngine, MpvEngine, mpvSupport } from './engines';
import {
  autoSkipAt,
  classify,
  endingStart,
  pillSegment,
  ProgressThrottle,
  sanitize,
  skipLabel,
  WatchProgress,
  type Segment,
} from './logic';
import { knownDuration, PlayerModel, type Engine } from './model.svelte';
import { audioChoice, pickRememberedAudio, pickSubtitle, playMemory, subtitleChoice } from './play-memory';
import {
  classifyFailure,
  didStart,
  newAttempts,
  p2pLoadingLine,
  p2pRetryStep,
  p2pStartCheck,
  P2P_STALL_MS,
  retryNotice,
  sameSourceOrder,
  sameSourcePick,
  startDeadlineMs,
  traitOf,
  type P2PAttempts,
  type P2PFailure,
  type StreamTrait,
} from './p2p-continuity';
import type { PlayRequest } from './types';

/** This webview is the always-on-top pop-out window (`/watch?…&popout=1`, plan §1.5). */
export const isPopout = typeof window !== 'undefined' && /[?&]popout(=|&|$)/.test(window.location.search);

export type PlaybackMode = 'off' | 'full' | 'mini';

/**
 * Torrent streams: stalled this long with no new data moves on. A start gets the torrent deadline instead
 * (`startDeadlineMs`: 100 s for torrent info and peers), whatever started it.
 */
const P2P_PATIENCE_MS = P2P_STALL_MS;

/** The P2P chip: "P2P · 12 peers · 2.4 MB/s · 37%", or the phase while there is nothing to count. */
export function p2pLine(t: TorrentStatus | null): string {
  if (!t) return 'P2P · Starting…';
  switch (t.phase) {
    case 'finding-peers':
      return 'P2P · Finding peers…';
    case 'vpn-lost':
      return 'P2P · Paused: VPN disconnected';
    case 'paused':
      return 'P2P · Paused';
    case 'failed':
      return `P2P · ${t.error ?? 'Failed'}`;
    default:
      return [
        'P2P',
        `${t.peers} peer${t.peers === 1 ? '' : 's'}`,
        t.phase === 'complete' ? null : formatSpeed(t.downBps ?? 0),
        `${Math.floor((t.buffered ?? 0) * 100)}%`,
      ]
        .filter(Boolean)
        .join(' · ');
  }
}

type UserChoices = {
  seek: () => void;
  subtitle: (id: number | null) => void;
  audio: (id: number | null) => void;
  subDelay: (seconds: number) => void;
};

/** The model the controls drive: the user's seeks, track picks and delay reach `on` (Playback's own calls don't). */
function watchModel(on: UserChoices): PlayerModel {
  class WatchModel extends PlayerModel {
    override seek(seconds: number, relative = false) {
      const r = super.seek(seconds, relative);
      on.seek();
      return r;
    }
    override setSubtitle(id: number | null) {
      const r = super.setSubtitle(id);
      on.subtitle(id);
      return r;
    }
    override setAudio(id: number | null) {
      const r = super.setAudio(id);
      on.audio(id);
      return r;
    }
    override setSubDelay(seconds: number) {
      const r = super.setSubDelay(seconds);
      on.subDelay(this.subDelay);
      return r;
    }
  }
  return new WatchModel();
}

/** How long after a load a remembered subtitle may still turn up (external subtitles are added asynchronously). */
const SUB_WAIT_MS = 15_000;

export type StartOptions = {
  episodeId: number;
  streamId?: string | null;
  category?: 'sub' | 'dub' | null;
  /** Seconds to start at (a hand-over from the pop-out or the main window); null = the resume point. */
  at?: number | null;
  /** `hls.js` forces the webview engine (`?engine=hls.js`). */
  engine?: string | null;
  /**
   * Play was pressed somewhere (a Continue watching card, Recents, the tray) rather than a stream picked:
   * `play` follows Settings › When I press Play, `ask` opens Where to watch (the secondary action).
   */
  press?: 'play' | 'ask' | null;
  /** The title (Where to watch remembers the pick for it). */
  mediaId?: number | null;
};

/** Where to watch over the player: what it is for, the note on top, and whether a lone stream just plays. */
export type AskSheet = { mediaId: number; note: string | null; autoplay: boolean };

type PressOutcome = { kind: 'play'; stream: StreamOption } | { kind: 'ask'; note?: string };

/**
 * The one playback of this window, outside any page (plan §3.3): the media flow that used to live in `/watch`
 * (resume, skips and auto-skip, the watched rule and progress writes, failover, sub/dub, up next and autoplay,
 * media keys) plus where it shows. `full` is the `/watch` route; `mini` is the corner player over the rest of the
 * app (`MiniPlayer`), so playback survives navigation. The `<video>` for hls.js and the native mpv surface are owned
 * by `PlaybackHost` in the root layout and never move in the DOM (a removed video element stops). Torrent (P2P)
 * streams add a status poll (the chip: peers, speed, downloaded) and `p2p-continuity.ts`: a start gets 100 s for
 * torrent info and peers, then the same torrent once more from scratch, then the add-on's next torrents (3 at most),
 * then other sources; 20 s stalled mid-way with no new data moves on; the next episode keeps the add-on and kind.
 */
class Playback {
  mode = $state<PlaybackMode>('off');
  episodeId = $state(0);
  category = $state<'sub' | 'dub' | null>(null);
  session = $state<PlaybackSession | null>(null);
  /** Providers the Sources panel is still waiting for (Play starts with the best stream so far). */
  sourcesPending = $state<{ id: string; name: string }[]>([]);
  /** Providers that answered, for the Sources panel's errors and Retry. */
  sourceProviders = $state<StreamProvider[]>([]);
  #sourcesFor = 0;
  fatal = $state<string | null>(null);
  /**
   * Where to watch over the player (`/watch` shows the sheet): Play pressed with "Always ask", a card's "Where to
   * watch…", or "Continue with last source" when the title has none, it has no stream for the episode or it
   * couldn't play (the note says which).
   */
  ask = $state<AskSheet | null>(null);
  /** Started on the title's last source by "Continue with last source": failing to start asks, never moves on. */
  #lastSource: (RememberedSource & { mediaId: number }) | null = null;
  engineKind = $state<'mpv' | 'hls.js'>('hls.js');
  episodes = $state<Episode[]>([]);
  extraSubs = $state<SubtitleOption[]>([]);
  moreSubs = $state<SubtitleOption[] | null>(null);
  moreLoading = $state(false);
  /** SubtitleCat: the releases found for this episode, and each opened release's languages (or its error). */
  catReleases = $state<SubtitleCatRelease[] | null>(null);
  catLoading = $state(false);
  catError = $state<string | null>(null);
  catFiles = $state<Record<string, SubtitleCatFile[] | 'loading' | { error: string }>>({});
  /** A subtitle being loaded ("Custom · Sintel.en"), for the panel's spinner. */
  subBusy = $state<string | null>(null);
  notice = $state<string | null>(null);
  segments = $state<Segment[]>([]);
  resumePending = $state(false);
  resumedAt = $state<number | null>(null);
  pill = $state<Segment | null>(null);
  countdown = $state<number | null>(null);
  /** The loading screen's logo and backdrop: fetched next to each episode's `play`, kept while the title plays on. */
  intro = $state<PlayIntro | null>(null);
  #introFor = 0;
  /** "Playing in Spanish — no English stream found" (Play had no stream in the preferred language). */
  langNotice = $state<string | null>(null);
  /** The playing torrent's status (null for HTTP streams, or before the first answer). */
  p2p = $state<TorrentStatus | null>(null);
  /** The P2P chip's text, for torrent streams only. */
  p2pText = $derived(this.session?.stream.p2p ? p2pLine(this.p2p) : null);
  p2pWarn = $derived(this.p2p?.phase === 'vpn-lost' || this.p2p?.phase === 'failed');
  /** The `<video>` the host renders (hls.js). */
  video: HTMLVideoElement | null = null;

  /** A seek by the user ends the resume prompt and writes progress. */
  readonly model: PlayerModel = watchModel({
    seek: () => {
      this.resumePending = false;
      this.#progress.seeked();
      void this.report('seek');
    },
    // Quick play: the title's next play starts with what the user picks now.
    subtitle: (id) => {
      this.#subChosen = true;
      const s = this.session;
      if (!s) return;
      const t = id == null ? null : this.model.subtitleTracks.find((x) => x.id === id);
      playMemory.update(s.mediaId, { sub: subtitleChoice(t) });
    },
    audio: (id) => {
      this.#audioChosen = true;
      const t = this.model.audioTracks.find((x) => x.id === id);
      if (this.session && t) playMemory.update(this.session.mediaId, { audio: audioChoice(t) });
    },
    subDelay: (seconds) => {
      if (this.session) playMemory.update(this.session.mediaId, { subDelay: seconds });
    },
  });

  // Plain on purpose: read in the tick, never rendered.
  #fired = new Set<number>();
  #tried = new Set<string>();
  #everPlayed = false;
  /** The watched mark and the jump guard (iOS `persistProgress`). */
  #progress = new WatchProgress();
  #countdownTimer: ReturnType<typeof setInterval> | undefined;
  #throttle = new ProgressThrottle();
  #mpv: MpvEngine | null = null;
  #web: HlsJsEngine | null = null;
  #token = 0;
  #initialized = false;
  #langNoticeTimer: ReturnType<typeof setTimeout> | undefined;
  /** The preferred audio track was chosen for this load (once: a later manual pick stays). */
  #audioChosen = false;
  /** The remembered subtitle was applied for this load (or the user picked one). */
  #subChosen = false;
  #loadedAt = 0;
  /** The title whose memory the model's subtitle delay came from. */
  #delayFor: number | null = null;
  // The torrent watch: the most data seen, when it last grew, since when playback has been waiting.
  #p2pHave = -1;
  #p2pProgressAt = 0;
  #p2pWaitingSince: number | null = null;
  /** When the playing torrent started (its deadline counts from here). */
  #p2pStartedAt = 0;
  /** The session the torrent clock above belongs to. */
  #p2pFor: string | null = null;
  /** The player gave up on a torrent that was still starting: opened again once data arrives. */
  p2pHolding = $state(false);
  /** A P2P retry or switch is under way (the poll must not start another). */
  #p2pBusy = false;
  /** This episode's torrents per add-on and whether its one retry was used. */
  #attempts: P2PAttempts = newAttempts();

  get active() {
    return this.mode !== 'off';
  }
  get prefs() {
    return settings.value.player;
  }
  isMovie = $derived(this.session?.kind === 'movie');
  /** The loading screen's line while a torrent starts: "Getting torrent info…" → "Finding peers (3)…" → "Buffering…". */
  p2pLoading = $derived(
    this.session?.stream.p2p && this.model.phase !== 'ready' ? p2pLoadingLine(this.p2p, formatSize) : null,
  );
  #durMs = $derived(this.model.duration * 1000);
  #endMs = $derived(endingStart(this.segments));
  marks = $derived(
    this.segments.map((s) => ({ start: s.startMs / 1000, end: s.endMs / 1000, label: skipLabel(s.type) })),
  );
  showNext = $derived(
    !!this.session?.next &&
      !this.isMovie &&
      this.model.phase === 'ready' &&
      this.#durMs > 0 &&
      (this.#endMs != null
        ? this.model.position * 1000 >= this.#endMs
        : this.#durMs - this.model.position * 1000 <= 90_000),
  );
  subtitleLabel = $derived(
    this.session
      ? [this.isMovie ? null : this.session.episodeLabel, this.session.stream.providerName]
          .filter(Boolean)
          .join(' · ')
      : '',
  );
  /** Settings › Preferred audio language, as the core takes it. */
  audioPref = $derived(audioPreference(settings.value.player));
  /** The playing audio track's language when the file has several (multi-audio releases). */
  playingLang = $derived.by(() => {
    const audio = this.model.audioTracks;
    if (audio.length < 2) return null;
    const t = audio.find((x) => x.selected);
    return t ? trackLanguage(t) : null;
  });
  /** The top bar's "1080p · EN · Example RD". */
  badge = $derived(this.session ? streamBadge(this.session.stream, this.playingLang) : '');
  /** The playing stream and the others, for the Sources panel. */
  allStreams = $derived(this.session ? [this.session.stream, ...this.session.alternatives] : []);
  hasDub = $derived(
    !!this.session &&
      [this.session.stream, ...this.session.alternatives].some((s) => s.kind === 'dub' || s.kind === 'sub'),
  );
  /** The series title as shown (English for anime when "English titles" is on). */
  titleOf = (s: PlaybackSession) => libraryTitle(s.title, s.kind);
  seriesTitle = $derived(this.session ? this.titleOf(this.session) : '');
  /** The title line the mini player shows ("Frieren · S1 E5"). */
  shortLabel = $derived(
    this.session ? (this.isMovie ? this.seriesTitle : (this.session.episodeLabel ?? this.seriesTitle)) : '',
  );

  /** Effects that follow the model: the tick, pause writes, the end, Now Playing. Once per window. */
  init() {
    if (this.#initialized) return;
    this.#initialized = true;
    $effect.root(() => {
      $effect(() => {
        const pos = this.model.position;
        untrack(() => this.#tick(pos));
      });
      $effect(() => {
        const paused = this.model.paused;
        untrack(() => {
          if (paused && this.model.phase === 'ready' && this.#everPlayed) void this.report('pause');
        });
      });
      $effect(() => {
        const phase = this.model.phase;
        untrack(() => {
          if (phase === 'ended') {
            void this.report('pause');
            if (this.session?.next && !this.isMovie && this.prefs.autoplay) this.#startCountdown();
          } else if (phase === 'error') this.#failover();
        });
      });
      // Multi-audio files: the preferred language's track, once per load (mpv track-list, hls.js audioTracks).
      $effect(() => {
        const tracks = this.model.tracks;
        untrack(() => {
          this.#applySubtitleMemory();
          if (this.#audioChosen || tracks.filter((t) => t.type === 'audio').length < 2) return;
          this.#audioChosen = true;
          // The track the user picked last for this title, else the preferred language.
          const memory = this.session ? playMemory.get(this.session.mediaId) : undefined;
          const remembered = pickRememberedAudio(tracks, memory?.audio);
          const id = remembered ?? pickAudioTrack(tracks, this.audioPref);
          const current = tracks.find((t) => t.type === 'audio' && t.selected)?.id;
          if (id != null && id !== current) void PlayerModel.prototype.setAudio.call(this.model, id);
        });
      });
      // The subtitle style follows Settings live (mpv restyles; the hls.js overlay reads it itself).
      $effect(() => {
        const style = $state.snapshot(settings.value.player.subtitles);
        untrack(() => {
          this.model.subtitleStyle = style;
          if (this.active && this.model.engine) void this.model.setSubtitleStyle(style);
        });
      });
      // Torrent streams: poll the engine every second for the chip and the start/stall rule.
      $effect(() => {
        const s = this.session;
        untrack(() => (this.p2p = null));
        if (!s?.stream.p2p || !isTauri) return;
        const id = s.sessionId;
        // A new torrent starts its clock; the same session with new alternatives (late live results) keeps it.
        if (this.#p2pFor !== id) {
          this.#p2pFor = id;
          this.#p2pHave = -1;
          this.#p2pProgressAt = Date.now();
          this.#p2pWaitingSince = null;
          this.#p2pStartedAt = Date.now();
          untrack(() => (this.p2pHolding = false));
        }
        let gone = false;
        const poll = async () => {
          const st = await commands.mediaTorrentStatus(id).catch(() => null);
          if (gone) return;
          this.p2p = st;
          untrack(() => this.#p2pWatch(st));
        };
        void poll();
        const timer = setInterval(() => void poll(), 1000);
        return () => {
          gone = true;
          clearInterval(timer);
        };
      });
      $effect(() => {
        void this.model.paused;
        void this.model.duration;
        void this.session;
        void this.mode;
        untrack(() => this.#nowPlaying());
      });
    });
    if (typeof window !== 'undefined') {
      window.addEventListener('pagehide', () => this.active && void this.report('close'));
      // Hidden (minimised, another space, the window closed to the tray): save now, timers may stop.
      document.addEventListener('visibilitychange', () => {
        if (document.visibilityState === 'hidden' && this.active) void this.report('pause');
      });
    }
    if (isTauri) void this.#listenMediaKeys();
  }

  #engine(): Engine {
    if (this.engineKind === 'mpv') return (this.#mpv ??= new MpvEngine());
    if (!this.video) throw new Error('no video element');
    return (this.#web ??= new HlsJsEngine(this.video));
  }

  /** Plays an episode or movie here (stops whatever played before). */
  async start(o: StartOptions) {
    const token = ++this.#token;
    this.intro = null;
    this.#introFor = 0;
    if (this.active) await this.stop({ quiet: true });
    // Only one window plays: the pop-out lets go first when the main window starts something.
    if (isTauri && !isPopout) {
      const open = await commands.playerPopoutOpen().catch(() => false);
      if (open) await commands.playerPopoutClose(false).catch(() => {});
    }
    if (token !== this.#token) return;
    const support = isTauri ? await mpvSupport() : null;
    this.engineKind = support?.mpv && support.surface && o.engine !== 'hls.js' ? 'mpv' : 'hls.js';
    this.category = o.category ?? null;
    this.episodes = [];
    this.mode = 'full';
    this.ask = null;
    this.#lastSource = null;
    if (!o.episodeId) {
      this.fatal = 'No episode to play';
      return;
    }
    if (o.press && !o.streamId && o.mediaId) {
      await this.#press(o.episodeId, o.mediaId, o.press, o.at ?? null, token);
      return;
    }
    await this.#load(o.episodeId, o.streamId ?? null, o.at ?? null, token);
  }

  /**
   * Play pressed (Settings › When I press Play): the best stream, Where to watch, or the title's last source's best
   * stream for the episode (`decidePlayPress`). A downloaded episode always plays its copy.
   */
  async #press(id: number, mediaId: number, press: 'play' | 'ask', at: number | null, token: number) {
    const behavior = press === 'ask' ? 'ask' : this.prefs.playPress;
    const offline = downloads.of('episode', id)?.state === 'done';
    if (behavior === 'best' || (press === 'play' && offline)) return this.#load(id, null, at, token);
    this.episodeId = id;
    this.#fetchIntro(id);
    if (behavior === 'ask') {
      this.ask = { mediaId, note: null, autoplay: press === 'play' };
      return;
    }
    const free = await this.#freeSpace();
    if (token !== this.#token) return;
    const outcome = await this.#lastSourceStream(id, streamMemory.lastTrait(mediaId), free);
    if (token !== this.#token) return;
    if (outcome.kind === 'ask') {
      this.ask = { mediaId, note: outcome.note ?? null, autoplay: !outcome.note };
      return;
    }
    this.#lastSource = { id: outcome.stream.providerId, name: outcome.stream.providerName, mediaId };
    await this.#load(id, outcome.stream.id, at, token);
  }

  /**
   * The title's last source's best stream for the episode, decided as soon as that source has answered: the one
   * closest to the stream that played last (same kind, resolution, group, size; P2P included), else its best.
   */
  #lastSourceStream(id: number, last: StreamTrait | null, free: number | null): Promise<PressOutcome> {
    return new Promise((resolve) => {
      let done = false;
      const settle = (o: PressOutcome) => {
        if (done) return;
        done = true;
        resolve(o);
      };
      void mediaApi
        .streamsLive(id, this.category, this.audioPref, (list) => {
          if (done) return;
          const remembered = rememberedIn(list);
          if (remembered === 'waiting') return;
          const d = decidePlayPress('continue', remembered);
          if (d.kind !== 'source') return settle({ kind: 'ask' });
          const near =
            last && last.providerId === d.source.id ? sameSourcePick(list.streams, last, free) : null;
          settle(near ? { kind: 'play', stream: near } : resolveRemembered(list.streams, d.source));
        })
        .then(
          () => settle({ kind: 'ask' }),
          () => settle({ kind: 'ask' }),
        );
    });
  }

  /** Where to watch answered: plays the pick (`null`: Play's own pick, nothing to choose between). */
  chooseFromSheet(stream: StreamOption | null) {
    this.ask = null;
    this.#lastSource = null;
    void this.#load(this.episodeId, stream?.id ?? null, null, this.#token);
  }

  /** The title's last source couldn't start: Where to watch with the note, never another source in its place. */
  #askInstead() {
    const last = this.#lastSource;
    if (!last) return;
    this.#lastSource = null;
    const s = this.session;
    if (s) void mediaApi.endSession(s.sessionId);
    this.session = null;
    void this.model.close();
    this.ask = { mediaId: last.mediaId, note: failedNote(last.name), autoplay: false };
  }

  /**
   * A stream answered after a newer start or a stop took over (the user left while it loaded, or a slow close
   * finished late): it must not come back to life with nothing on screen. Ends that session; true = drop it.
   */
  #stale(token: number, s: PlaybackSession): boolean {
    if (token === this.#token) return false;
    void mediaApi.endSession(s.sessionId);
    return true;
  }

  #request(s: PlaybackSession, start: number | null): PlayRequest {
    const subs = [...s.subtitles, ...this.extraSubs].map((x) => ({
      url: x.url,
      title: x.label,
      lang: x.lang,
    }));
    if (this.engineKind === 'mpv')
      return {
        url: s.mpv.url,
        headers: s.mpv.headers,
        userAgent: s.mpv.userAgent,
        referrer: s.mpv.referrer,
        subtitles: subs,
        start,
        audioDevice: settings.value.player.audioOutput?.id ?? null,
      };
    return { url: s.proxyUrl, subtitles: subs, start };
  }

  /** Opens a session in the engine. `start` in seconds; null = the session's resume point (if any). */
  async #begin(s: PlaybackSession, start: number | null, fresh: boolean) {
    this.session = s;
    this.fatal = null;
    if (fresh) {
      this.#fired = new Set();
      this.#everPlayed = false;
      this.#tried = new Set([s.stream.id]);
      this.#attempts = newAttempts();
      this.extraSubs = [];
      this.moreSubs = null;
      this.catReleases = null;
      this.catError = null;
      this.catFiles = {};
      this.cancelCountdown();
    }
    this.segments = sanitize(
      s.skips.flatMap((k) => {
        const type = classify(k.kind);
        return type ? [{ type, startMs: k.startMs, endMs: k.endMs }] : [];
      }),
      0,
    );
    let at = start;
    this.resumedAt = null;
    this.resumePending = false;
    if (at == null && s.resumeMs) {
      at = s.resumeMs / 1000;
      this.resumedAt = at;
      this.resumePending = true;
      setTimeout(() => {
        this.resumePending = false;
        this.resumedAt = null;
      }, 6000);
    }
    this.#throttle.mark(Date.now());
    // Watched starts over with a new episode; a new stream of the same one keeps it. Starting anywhere but 0 (a
    // resume, a hand-over, a stream switch) is a seek for the jump guard.
    const watched = !fresh && this.#progress.watched;
    this.#progress.reset((at ?? 0) * 1000, Date.now());
    this.#progress.watched = watched;
    this.#publishMediaSession(s);
    this.#audioChosen = false;
    this.#subChosen = false;
    this.#loadedAt = Date.now();
    // The subtitle delay is the title's own (a new title starts at 0, not at the last title's delay).
    if (this.#delayFor !== s.mediaId) {
      this.#delayFor = s.mediaId;
      this.model.subDelay = playMemory.get(s.mediaId)?.subDelay ?? 0;
    }
    if (s.stream.p2p) this.#attempts = didStart(this.#attempts, s.stream.id, traitOf(s.stream).provider);
    if (!s.offline) streamMemory.rememberTrait(s.mediaId, traitOf(s.stream));
    streamMemory.record(s.mediaId, s.episodeId, [s.stream, ...s.alternatives]);
    // Played once: the title's stream memory knows it.
    streamMemory.markPicked(s.mediaId);
    clearTimeout(this.#langNoticeTimer);
    this.langNotice = s.languageNotice ?? null;
    if (this.langNotice) this.#langNoticeTimer = setTimeout(() => (this.langNotice = null), 9000);
    await this.model.open(this.#engine(), this.#request(s, at));
  }

  /** Asks for the loading screen of an episode; the screen shows the title until (and unless) it arrives. */
  #fetchIntro(episodeId: number) {
    if (this.#introFor === episodeId) return;
    this.#introFor = episodeId;
    void mediaApi.playIntro(episodeId).then(
      (intro) => {
        if (this.#introFor === episodeId) this.intro = intro;
      },
      () => {}, // no logo screen: the title stands in
    );
  }

  async #load(id: number, streamId: string | null, start: number | null = null, token = this.#token) {
    this.#fetchIntro(id);
    try {
      const s = await mediaApi.play(id, streamId, this.category, undefined, this.audioPref);
      if (this.#stale(token, s)) return;
      if (this.session && this.session.sessionId !== s.sessionId)
        void mediaApi.endSession(this.session.sessionId);
      this.episodeId = id;
      if (this.mode === 'full' && location.pathname.startsWith('/watch')) {
        const url = new URL(location.href);
        url.searchParams.set('episode', String(id));
        url.searchParams.delete('stream');
        url.searchParams.delete('t');
        url.searchParams.delete('press');
        url.searchParams.delete('media');
        history.replaceState(history.state, '', url);
      }
      await this.#begin(s, start, true);
      this.refreshSources();
      if (!this.episodes.length || this.episodes[0]?.mediaId !== s.mediaId)
        void mediaApi.episodes(s.mediaId).then((e) => (this.episodes = e));
    } catch (e) {
      if (this.#lastSource && token === this.#token) this.#askInstead();
      else this.fatal = errorText(e);
    }
  }

  /**
   * Fills the Sources panel as providers answer: Play started with the best stream it had, so the others arrive
   * here (the core remembers answers for a few minutes, so those already in come back at once). Also Retry.
   */
  refreshSources() {
    const s = this.session;
    if (!s) return;
    const run = ++this.#sourcesFor;
    const same = (a: StreamOption, b: StreamOption) =>
      a.id === b.id ||
      (a.providerId === b.providerId && a.raw === b.raw && a.quality === b.quality && a.label === b.label);
    void mediaApi
      .streamsLive(s.episodeId, this.category, this.audioPref, (list) => {
        const now = this.session;
        if (run !== this.#sourcesFor || !now || now.episodeId !== s.episodeId) return;
        this.sourcesPending = list.complete ? [] : list.pending;
        this.sourceProviders = list.providers;
        const others = list.streams.filter((x) => !same(x, now.stream));
        // Never fewer than Play already knew (a retry starts empty).
        if (others.length >= now.alternatives.length || list.complete)
          this.session = { ...now, alternatives: others };
      })
      .catch(() => {
        if (run === this.#sourcesFor) this.sourcesPending = [];
      });
  }

  /**
   * Writes the position now (the tick throttles itself to 10 s; pause, seek, close, mini player, pop-out, hidden
   * window and episode change write at once). Nothing without a known runtime; the jump guard drops a position the
   * elapsed time can't explain. `watched` is only ever set by a tick that crossed the line.
   */
  async report(reason: ProgressReport['reason']) {
    const s = this.session;
    if (!s || this.prefs.incognito || !knownDuration(this.model.duration)) return;
    const now = Date.now();
    const positionMs = Math.round(this.model.livePosition() * 1000);
    const durationMs = Math.round(this.model.duration * 1000);
    if (!this.#progress.accept(positionMs, durationMs, now)) return;
    this.#throttle.mark(now);
    await mediaApi
      .reportProgress({
        sessionId: s.sessionId,
        positionMs,
        durationMs,
        reason,
        watched: this.#progress.watched,
      })
      .catch(() => {});
  }

  /**
   * The subtitle the user picked last for this title: Off at once, a track as soon as it is listed (external ones
   * join a moment after the file loads). Gives up after `SUB_WAIT_MS`, and never overrides a pick made since.
   */
  #applySubtitleMemory() {
    const s = this.session;
    if (this.#subChosen || !s) return;
    const choice = playMemory.get(s.mediaId)?.sub;
    if (!choice || Date.now() - this.#loadedAt > SUB_WAIT_MS) {
      this.#subChosen = true;
      return;
    }
    const subs = this.model.subtitleTracks;
    if (!subs.length) return;
    const id = pickSubtitle(subs, choice);
    if (id === undefined) return;
    this.#subChosen = true;
    if ((subs.find((t) => t.selected)?.id ?? null) !== id)
      void PlayerModel.prototype.setSubtitle.call(this.model, id);
  }

  // Every tick (4 Hz from the engine): auto-skip, the pill, the watched threshold, the 10 s progress write.
  #tick(pos: number) {
    if (!this.session || this.model.phase !== 'ready') return;
    const ms = pos * 1000;
    if (pos > 0.5) this.#everPlayed = true;
    const toggles = {
      op: this.prefs.autoSkipOpening,
      ed: this.prefs.autoSkipEnding,
      recap: this.prefs.autoSkipRecap,
    };
    const auto = autoSkipAt(ms, this.segments, toggles, this.#fired, this.resumePending);
    if (auto) {
      this.#fired.add(auto.startMs);
      this.#progress.seeked();
      this.flash(`Skipped ${skipLabel(auto.type).replace('Skip ', '').toLowerCase()}`, 2200);
      void PlayerModel.prototype.seek.call(this.model, auto.endMs / 1000);
    }
    this.pill = pillSegment(ms, this.segments, toggles, this.#fired, this.resumePending);
    if (this.#progress.check(ms, this.#durMs, this.#endMs)) {
      void this.report('threshold');
    } else if (!this.model.paused && this.#throttle.due(Date.now())) {
      void this.report('tick');
    }
  }

  flash(text: string, ms = 3500) {
    this.notice = text;
    setTimeout(() => {
      if (this.notice === text) this.notice = null;
    }, ms);
  }

  /** Nothing ever played → the next stream we haven't tried (best first); a dead end only when none is left. */
  #failover() {
    const s = this.session;
    if (!s || this.#everPlayed) return;
    // A torrent: the player may give up while the torrent still starts. It keeps its deadline (opened again once
    // data arrives); past it, or when the engine failed, the retry rule decides.
    if (s.stream.p2p && !s.offline) {
      const starting = Date.now() - this.#p2pStartedAt < startDeadlineMs(true, P2P_PATIENCE_MS);
      if (this.p2p?.phase !== 'failed' && starting) {
        this.p2pHolding = true;
        return;
      }
      void this.#p2pFail(this.#p2pFailure());
      return;
    }
    // "Continue with last source" never moves to another source: Where to watch says it couldn't play.
    if (this.#lastSource) {
      this.#askInstead();
      return;
    }
    // The downloaded copy didn't play: ask the source once (iOS batch 5), then the usual failover.
    if (s.offline) {
      this.flash("The download didn't play. Trying online…");
      const token = this.#token;
      void (async () => {
        try {
          const next = await mediaApi.play(this.episodeId, null, this.category, true, this.audioPref);
          if (this.#stale(token, next)) return;
          void mediaApi.endSession(s.sessionId);
          await this.#begin(next, null, false);
        } catch (e) {
          this.fatal = errorText(e);
        }
      })();
      return;
    }
    const next = this.#nextStream(s);
    if (!next) {
      if (s.stream.p2p) this.fatal = 'This torrent isn’t getting any data (no peers). Try another stream.';
      return;
    }
    this.#tried.add(next.id);
    this.flash(`${s.stream.providerName} didn't play. Trying ${next.providerName} ${next.quality}…`);
    void this.switchStream(next, false);
  }

  /**
   * The best stream not tried yet that can start now (a torrent without the VPN it needs can't). After a torrent
   * failed, no other torrent starts on its own (`noP2P`).
   */
  #nextStream(s: PlaybackSession, noP2P = false): StreamOption | undefined {
    return [...s.alternatives]
      .sort(byRank)
      .find((a) => !this.#tried.has(a.id) && !a.blocked && !(noP2P && a.p2p));
  }

  async #freeSpace(): Promise<number | null> {
    if (!isTauri) return null;
    return commands.torrentFreeSpace().catch(() => null);
  }

  /** Why the playing torrent failed, from the engine's status. */
  #p2pFailure(): P2PFailure {
    const st = this.p2p;
    if (st?.phase === 'failed') return classifyFailure(st.error);
    return !st?.len || !st.peers ? 'no-peers' : 'other';
  }

  /**
   * A torrent failed (rule 3): the same one again from scratch (no peers, once per episode), the add-on's next
   * torrent that fits, then other sources (`#p2pFallBack`).
   */
  async #p2pFail(failure: P2PFailure) {
    const id = this.session?.sessionId;
    if (!id || this.#p2pBusy) return;
    this.#p2pBusy = true;
    try {
      const free = await this.#freeSpace();
      // The same session (late live results may have replaced its alternatives meanwhile).
      const s = this.session;
      if (!s || s.sessionId !== id) return;
      const candidates = sameSourceOrder([...s.alternatives].sort(byRank), traitOf(s.stream), free);
      const step = p2pRetryStep({ failed: s.stream, failure, attempts: this.#attempts, candidates, free });
      const notice = retryNotice(step, s.stream.providerName);
      if (step.kind === 'retry') {
        this.#attempts = { ...this.#attempts, retried: true };
        if (notice) this.flash(notice, 8000);
        await this.#restartTorrent(s);
      } else if (step.kind === 'next') {
        this.#tried.add(step.stream.id);
        if (notice) this.flash(notice, 8000);
        await this.switchStream(step.stream, true, true);
      } else this.#p2pFallBack(s, failure);
    } finally {
      this.#p2pBusy = false;
    }
  }

  /** The add-on is done: other sources as before (never another torrent on its own); the source lock asks. */
  #p2pFallBack(s: PlaybackSession, failure: P2PFailure) {
    if (this.#lastSource && !this.#everPlayed) {
      this.#askInstead();
      return;
    }
    const why =
      failure === 'no-peers'
        ? 'no peers'
        : failure === 'no-space'
          ? 'not enough free space'
          : failure === 'blocked'
            ? (this.p2p?.error ?? s.stream.blocked ?? "torrents can't start")
            : this.#everPlayed
              ? 'it stalled'
              : (this.p2p?.error ?? "it didn't start");
    const next = this.#nextStream(s, true);
    if (!next) {
      if (!this.#everPlayed)
        this.fatal =
          failure === 'no-peers'
            ? 'This torrent isn’t getting any data (no peers). Try another stream.'
            : `P2P failed: ${why}. Try another stream.`;
      else this.flash(`P2P failed: ${why}. Try another stream.`, 8000);
      return;
    }
    this.#tried.add(next.id);
    this.flash(`P2P failed: ${why} · trying ${next.providerName} ${next.quality}…`);
    void this.switchStream(next, true);
  }

  /** "No peers yet · retrying…": the torrent closes (its data goes), then the same stream opens again. */
  async #restartTorrent(s: PlaybackSession) {
    const token = this.#token;
    const pos = this.#everPlayed ? this.model.livePosition() : null;
    try {
      this.session = null;
      await this.model.close();
      await mediaApi.endSession(s.sessionId);
      if (token !== this.#token) return;
      const again = await mediaApi.play(
        this.episodeId,
        s.stream.id,
        this.category,
        undefined,
        this.audioPref,
      );
      if (this.#stale(token, again)) return;
      await this.#begin(again, pos, false);
      this.refreshSources();
    } catch (e) {
      if (token === this.#token) {
        if (this.#lastSource) this.#askInstead();
        else this.fatal = errorText(e);
      }
    }
  }

  /**
   * The torrent watch, every poll: a start gets the torrent deadline (100 s) while data may still come; the engine
   * failing or the deadline passing goes to the retry rule. Once it played, 20 s stalled with no new data moves on.
   */
  #p2pWatch(st: TorrentStatus | null) {
    const s = this.session;
    if (!st || !s || this.fatal || this.#p2pBusy) return;
    const now = Date.now();
    const have = st.have ?? 0;
    if (have > this.#p2pHave) {
      this.#p2pHave = have;
      this.#p2pProgressAt = now;
    }
    // Paused on purpose (the VPN dropped) or all here: nothing to fail over from.
    if (st.phase === 'vpn-lost' || st.phase === 'complete' || st.phase === 'paused') {
      this.#p2pWaitingSince = null;
      return;
    }
    if (!this.#everPlayed) {
      // The player gave up while the torrent was starting: now that data comes, open it again.
      if (this.p2pHolding && this.model.phase === 'error' && st.phase === 'streaming' && have > 0) {
        this.p2pHolding = false;
        void this.model.open(this.#engine(), this.#request(s, null));
        return;
      }
      const failure = p2pStartCheck({
        startedAt: this.#p2pStartedAt,
        now,
        progressAt: this.#p2pProgressAt,
        engineError: st.phase === 'failed' ? (st.error ?? null) : undefined,
        playerError: this.model.phase === 'error',
        peers: st.peers,
        len: st.len,
      });
      if (failure) void this.#p2pFail(failure);
      return;
    }
    const waiting = this.model.phase === 'loading' || this.model.buffering;
    if (st.phase !== 'failed' && !waiting) {
      this.#p2pWaitingSince = null;
      return;
    }
    this.#p2pWaitingSince ??= now;
    const stuck =
      now - this.#p2pWaitingSince >= P2P_PATIENCE_MS && now - this.#p2pProgressAt >= P2P_PATIENCE_MS;
    if (st.phase !== 'failed' && !stuck) return;
    this.#p2pWaitingSince = null;
    // Stalled mid-way: the add-on's next torrent (or another source) at the same position.
    void this.#p2pFail(st.phase === 'failed' ? classifyFailure(st.error) : 'other');
  }

  /** Plays another stream of this episode; `keepLock`: the add-on's next torrent keeps "Continue with" locked. */
  async switchStream(stream: StreamOption, keepPosition = true, keepLock = false) {
    const s = this.session;
    if (!s) return;
    const pos = keepPosition && this.#everPlayed ? this.model.livePosition() : null;
    const token = this.#token;
    try {
      if (!keepLock) this.#lastSource = null;
      const next = await mediaApi.play(this.episodeId, stream.id, this.category, undefined, this.audioPref);
      if (this.#stale(token, next)) return;
      void mediaApi.endSession(s.sessionId);
      void mediaApi.rememberStream(next.mediaId, stream.providerId, stream.quality);
      const keep = this.#tried;
      await this.#begin(next, pos ?? (this.#everPlayed ? 0 : null), false);
      this.#tried = new Set([...keep, stream.id]);
    } catch (e) {
      if (keepLock && this.#lastSource) this.#askInstead();
      else this.fatal = errorText(e);
    }
  }

  /** "Switch source for this show": moves the title, then the same episode goes on from the same position. */
  async switchSource(key: string) {
    const s = this.session;
    if (!s) return;
    const pos = this.model.livePosition();
    try {
      await mediaApi.switchSource(s.mediaId, key);
    } catch (e) {
      this.flash(errorText(e));
      return;
    }
    const token = this.#token;
    try {
      // The episode rows survive the move, so the same episode id plays on the new source.
      const next = await mediaApi.play(this.episodeId, null, this.category, undefined, this.audioPref);
      if (this.#stale(token, next)) return;
      void mediaApi.endSession(s.sessionId);
      await this.#begin(next, pos, false);
    } catch (e) {
      this.fatal = errorText(e);
    }
  }

  async switchCategory(c: 'sub' | 'dub') {
    if (!this.session || c === this.category) return;
    this.category = c;
    const pos = this.model.livePosition();
    const s = this.session;
    const token = this.#token;
    try {
      const next = await mediaApi.play(this.episodeId, null, c, undefined, this.audioPref);
      if (this.#stale(token, next)) return;
      void mediaApi.endSession(s.sessionId);
      await this.#begin(next, pos, false);
    } catch (e) {
      this.fatal = errorText(e);
    }
  }

  /**
   * The next episode (Up next, autoplay, Next, the episode list): the add-on and kind that played go first, closest
   * to the last stream (`sameSourcePick`, rule 1); Play's own order when that add-on has nothing for it.
   */
  async playEpisode(id: number) {
    this.cancelCountdown();
    this.#lastSource = null;
    const token = this.#token;
    const s = this.session;
    const prev = s && !s.offline ? traitOf(s.stream) : null;
    await this.report('episode');
    const pick = prev ? await this.#sameSourceStream(id, prev) : null;
    if (token !== this.#token) return;
    await this.#load(id, pick?.id ?? null, null, token);
  }

  /** The episode's stream nearest `prev` from the same add-on, as soon as that add-on has answered. */
  async #sameSourceStream(id: number, prev: StreamTrait): Promise<StreamOption | null> {
    const free = prev.p2p ? await this.#freeSpace() : null;
    return new Promise((resolve) => {
      let done = false;
      const settle = (x: StreamOption | null) => {
        if (done) return;
        done = true;
        resolve(x);
      };
      void mediaApi
        .streamsLive(id, this.category, this.audioPref, (list) => {
          if (done) return;
          const answered = list.complete || list.providers.some((p) => p.id === prev.providerId);
          if (answered) settle(sameSourcePick(list.streams, prev, free));
        })
        .then(
          () => settle(null),
          () => settle(null),
        );
    });
  }

  goNext = () => {
    if (this.session?.next && !this.isMovie) void this.playEpisode(this.session.next.episodeId);
  };

  #startCountdown() {
    this.cancelCountdown();
    this.countdown = 5;
    this.#countdownTimer = setInterval(() => {
      if (this.countdown == null) return;
      this.countdown -= 1;
      if (this.countdown <= 0) {
        this.cancelCountdown();
        this.goNext();
      }
    }, 1000);
  }

  cancelCountdown = () => {
    clearInterval(this.#countdownTimer);
    this.countdown = null;
  };

  async addSubtitle(sub: SubtitleOption) {
    if (!this.session) return;
    if (!this.extraSubs.some((x) => x.id === sub.id)) this.extraSubs = [...this.extraSubs, sub];
    const pos = this.model.livePosition();
    await this.model.open(this.#engine(), this.#request(this.session, pos));
    // Select it once the engine lists it.
    for (let i = 0; i < 40; i++) {
      const t = this.model.subtitleTracks.find((x) => x.title === sub.label);
      if (t) {
        await this.model.setSubtitle(t.id);
        break;
      }
      await new Promise((r) => setTimeout(r, 150));
    }
  }

  /** Every subtitle the session added (the stream's own, online, loaded files), for the panel's sections. */
  get addedSubs(): SubtitleOption[] {
    return [...(this.session?.subtitles ?? []), ...this.extraSubs];
  }

  /** "Load subtitle file…": the file dialog, or a path dropped on the player. Selected at once. */
  async loadSubtitleFile(path?: string) {
    if (!this.session) return;
    const file = path ?? (await api.pickFile('Load subtitle file', SUBTITLE_FILE_EXTS));
    if (!file || !this.session) return;
    const name = file.split(/[\\/]/).pop() ?? file;
    this.subBusy = name;
    try {
      const sub = await mediaApi.loadSubtitleFile(this.session.sessionId, file);
      await this.addSubtitle(sub);
    } catch (e) {
      ui.toast({ title: `Couldn't load ${name}`, detail: errorText(e), tone: 'danger' });
    } finally {
      this.subBusy = null;
    }
  }

  async searchSubtitleCat(query: string | null = null) {
    if (!this.session || this.catLoading) return;
    this.catLoading = true;
    this.catError = null;
    try {
      this.catReleases = await mediaApi.subtitleCatSearch(this.session.sessionId, query);
      // The best match opens at once, so its languages show without another click.
      const first = this.catReleases[0];
      if (first) void this.openCatRelease(first.url);
    } catch (e) {
      this.catError = errorText(e);
      this.catReleases = [];
    } finally {
      this.catLoading = false;
    }
  }

  async openCatRelease(url: string) {
    const have = this.catFiles[url];
    if (have && (have === 'loading' || Array.isArray(have))) return;
    this.catFiles = { ...this.catFiles, [url]: 'loading' };
    try {
      const files = await mediaApi.subtitleCatFiles(url);
      this.catFiles = { ...this.catFiles, [url]: files };
    } catch (e) {
      this.catFiles = { ...this.catFiles, [url]: { error: errorText(e) } };
    }
  }

  async loadSubtitleCat(f: SubtitleCatFile) {
    if (!this.session) return;
    this.subBusy = `SubtitleCat · ${f.name}`;
    try {
      const sub = await mediaApi.subtitleCatLoad(this.session.sessionId, f);
      await this.addSubtitle(sub);
    } catch (e) {
      ui.toast({ title: "Couldn't load the subtitle", detail: errorText(e), tone: 'danger' });
    } finally {
      this.subBusy = null;
    }
  }

  async findMoreSubtitles() {
    if (!this.session || this.moreLoading) return;
    this.moreLoading = true;
    try {
      this.moreSubs = await mediaApi.moreSubtitles(this.session.sessionId);
    } catch {
      this.moreSubs = [];
    } finally {
      this.moreLoading = false;
    }
  }

  skipNow = () => {
    if (!this.pill) return;
    this.#fired.add(this.pill.startMs);
    this.#progress.seeked();
    void this.model.seek(this.pill.endMs / 1000);
  };

  /**
   * Stops playback here: writes the position, ends the session, closes the engine. The close write is awaited, and a
   * `start` may begin meanwhile (leaving `/watch` without its close button, then Resume at once; Jellyfin's write
   * reads the keychain and is slow): that start owns the playback then and stops this session itself, so this one
   * lets go instead of switching the new playback "off" (its audio would play with the page opaque over the video).
   */
  async stop(o: { quiet?: boolean } = {}) {
    const token = o.quiet ? this.#token : ++this.#token;
    this.cancelCountdown();
    await this.report('close');
    if (token !== this.#token) return;
    const s = this.session;
    if (s) void mediaApi.endSession(s.sessionId);
    this.mode = 'off';
    this.session = null;
    this.fatal = null;
    this.ask = null;
    this.#lastSource = null;
    this.pill = null;
    this.notice = null;
    this.langNotice = null;
    this.p2p = null;
    this.resumedAt = null;
    this.segments = [];
    await this.model.close();
    if (isTauri) void commands.mediaKeysUpdate(null).catch(() => {});
  }

  /** The `/watch` query that resumes this playback elsewhere (the pop-out or back in the main window). */
  handoverQuery(): string {
    const q: [string, string][] = [['episode', String(this.episodeId)]];
    if (this.session?.stream.id) q.push(['stream', this.session.stream.id]);
    if (this.category) q.push(['category', this.category]);
    if (this.model.duration > 0) q.push(['t', String(Math.floor(this.model.livePosition()))]);
    return q.map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');
  }

  /** Where "close" goes from `/watch`: back, else the title's page. */
  leaveHref(): string {
    const s = this.session;
    return s ? mediaHref(s.kind, s.mediaId) : '/library';
  }

  /** The corner player: keep playing while the app is browsed. `toTitle` opens the title's page instead of going back. */
  minimize(toTitle = false) {
    if (this.mode !== 'full' || isPopout) return;
    void this.report('pause');
    const href = this.leaveHref();
    this.mode = 'mini';
    if (!toTitle && history.length > 1) history.back();
    else void goto(href);
  }

  /** Back to the full player. */
  expand() {
    if (!this.active) return;
    void goto(`/watch?episode=${this.episodeId}`);
  }

  /** Into the always-on-top pop-out window; this window stops. */
  async popOut() {
    if (!isTauri || isPopout || !this.session) return;
    const query = `${this.handoverQuery()}&popout=1`;
    const wasFull = this.mode === 'full';
    const href = this.leaveHref();
    await this.stop();
    await commands.playerPopout(query).catch((e) => (this.fatal = errorText(e)));
    if (wasFull) {
      if (history.length > 1) history.back();
      else void goto(href);
    }
  }

  /** From the pop-out back into the main window, where it goes on at the same position. */
  async expandFromPopout() {
    if (!isPopout) return;
    const query = this.handoverQuery();
    await this.stop();
    await commands.playerExpand(query).catch(() => {});
    await commands.playerPopoutClose(true).catch(() => {});
  }

  #publishMediaSession(s: PlaybackSession) {
    const ms = typeof navigator !== 'undefined' ? navigator.mediaSession : undefined;
    if (!ms) return;
    try {
      ms.metadata = new MediaMetadata({
        title: s.kind === 'movie' ? this.titleOf(s) : (s.episodeLabel ?? this.titleOf(s)),
        artist: s.kind === 'movie' ? '' : this.titleOf(s),
        artwork: s.thumbnailUrl ? [{ src: s.thumbnailUrl }] : [],
      });
      ms.setActionHandler('play', () => this.model.paused && void this.model.togglePause());
      ms.setActionHandler('pause', () => !this.model.paused && void this.model.togglePause());
      ms.setActionHandler('seekbackward', () => void this.model.seek(-10, true));
      ms.setActionHandler('seekforward', () => void this.model.seek(10, true));
      ms.setActionHandler('nexttrack', s.next && s.kind !== 'movie' ? this.goNext : null);
    } catch {
      /* media session not available in this webview */
    }
  }

  /** The OS Now Playing / media keys for the mpv path (souvlaki in the core); the webview's session covers hls.js. */
  #nowPlaying() {
    const s = this.session;
    if (!isTauri || !this.active) return;
    const cover = s?.thumbnailUrl ? new URL(s.thumbnailUrl, location.href).searchParams.get('u') : null;
    void commands
      .mediaKeysUpdate(
        s
          ? {
              title: s.kind === 'movie' ? this.titleOf(s) : (s.episodeLabel ?? this.titleOf(s)),
              artist: s.kind === 'movie' ? null : this.titleOf(s),
              coverUrl: cover,
              durationS: this.model.duration || null,
              positionS: this.model.livePosition(),
              playing: !this.model.paused,
            }
          : null,
      )
      .catch(() => {});
  }

  async #listenMediaKeys() {
    const { listen } = await import('@tauri-apps/api/event');
    await listen<string>('media-key', (e) => {
      if (!this.active) return;
      const m = this.model;
      const k = e.payload;
      if (k === 'toggle') void m.togglePause();
      else if (k === 'play') {
        if (m.paused) void m.togglePause();
      } else if (k === 'pause') {
        if (!m.paused) void m.togglePause();
      } else if (k === 'next') this.goNext();
      else if (k === 'forward') void m.seek(10, true);
      else if (k === 'backward' || k === 'previous') void m.seek(-10, true);
      else if (k.startsWith('seek:')) void m.seek(Number(k.slice(5)));
    });
  }
}

export const playback = new Playback();

/** A separate playback, for tests. */
export const createPlayback = () => new Playback();
