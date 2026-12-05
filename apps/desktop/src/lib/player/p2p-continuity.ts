import type { StreamOption } from '$lib/media/types';

/**
 * P2P from one episode to the next, and what happens when a torrent gets no peers (`docs/MEDIA_PLAN.md`, "P2P: next
 * episode, start deadline, retries"; iOS `MediaCore/Stremio/P2PContinuity.swift` has the same rules and names).
 * Pure: `playback.svelte.ts` feeds it the stream lists, the free space and the failures.
 */

/** The P2P offer label's suffix ("Seeder · P2P"). */
export const P2P_SUFFIX = ' · P2P';

/** Room a torrent's video needs beyond its size (`yorin_torrent::cache::FREE_SPACE_MARGIN`). */
export const FREE_SPACE_MARGIN = 1024 ** 3;

/** Rule 2: torrent info and peers get this long (the engine itself gives up resolving after 60 s). */
export const P2P_START_MS = 100_000;

/** Rule 3: torrents from one add-on per episode (the retry doesn't count). */
export const TORRENTS_PER_ADDON = 3;

/** The add-on a stream's name belongs to: "Seeder · P2P" and "Seeder" are both "Seeder". */
export function providerName(label: string | null | undefined): string | null {
  let name = label?.trim() ?? '';
  if (name.endsWith(P2P_SUFFIX)) name = name.slice(0, -P2P_SUFFIX.length).trim();
  return name || null;
}

/**
 * The release group of a release or file name: "Show.S01E02.1080p.WEB-DL.x264-NTb.mkv" → "ntb",
 * "[SubsPlease] Show - 02 (1080p).mkv" → "subsplease". Lower-cased; null when there is none.
 */
export function releaseGroup(name: string | null | undefined): string | null {
  const n = name?.trim();
  if (!n) return null;
  if (n.startsWith('[')) {
    const close = n.indexOf(']');
    if (close < 0) return null;
    const g = n.slice(1, close).trim();
    return g ? g.toLowerCase() : null;
  }
  let base = n;
  const dot = base.lastIndexOf('.');
  if (dot >= 0 && base.length - dot <= 5) base = base.slice(0, dot);
  // Scene names have no spaces ("Show - 05" is not a group).
  if (base.includes(' ')) return null;
  const dash = base.lastIndexOf('-');
  if (dash < 0) return null;
  const g = base.slice(dash + 1);
  if (g.length < 2 || g.length > 20 || !/^[\p{L}\p{N}]+$/u.test(g) || /^\d+$/.test(g)) return null;
  if (['dl', 'rip', 'hd', 'sd', 'raw', 'web'].includes(g.toLowerCase())) return null;
  return g.toLowerCase();
}

/** The group a stream names on any line of its text (the add-on's text, then its label). */
export function streamGroup(s: StreamOption): string | null {
  for (const line of [...(s.raw ?? '').split('\n'), s.label ?? '']) {
    const g = releaseGroup(line);
    if (g) return g;
  }
  return null;
}

/** "1080p" → 1080; null when unknown ("auto"). */
export function heightOf(s: StreamOption): number | null {
  const h = parseInt(s.tags.resolution ?? s.quality, 10);
  return Number.isFinite(h) && h > 0 ? h : null;
}

/** What a stream that played was: the next episode looks for the same. */
export interface StreamTrait {
  providerId: string;
  /** `providerName` of its name. */
  provider: string;
  p2p: boolean;
  resolution: number | null;
  sizeBytes: number | null;
  releaseGroup: string | null;
}

export function traitOf(s: StreamOption): StreamTrait {
  return {
    providerId: s.providerId,
    provider: providerName(s.providerName) ?? s.providerId,
    p2p: s.p2p,
    resolution: heightOf(s),
    sizeBytes: s.tags.sizeBytes ?? null,
    releaseGroup: streamGroup(s),
  };
}

/** Whether `s` is one of the add-on's streams, P2P or not (same provider id, or the same name). */
export function sameProvider(s: StreamOption, t: Pick<StreamTrait, 'providerId' | 'provider'>): boolean {
  return s.providerId === t.providerId || providerName(s.providerName) === t.provider;
}

/**
 * A P2P torrent fits in `free` bytes with the margin (`yorin_torrent::cache::fits`). Web streams, unknown sizes and
 * unknown free space always fit.
 */
export function fits(s: StreamOption, free: number | null): boolean {
  const size = s.tags.sizeBytes;
  if (!s.p2p || free == null || !size || size <= 0) return true;
  return size + FREE_SPACE_MARGIN <= free;
}

/** 2160 → 0, 1440 → 1, 1080 → 2, 720 → 3, 576/480 → 4, lower → 5. */
function step(h: number): number {
  if (h >= 2000) return 0;
  if (h >= 1300) return 1;
  if (h >= 1000) return 2;
  if (h >= 700) return 3;
  if (h >= 470) return 4;
  return 5;
}

/** Lower is closer: resolution steps away, a different release group, the size difference in tenths. */
function closeness(s: StreamOption, prev: StreamTrait): [number, number, number] {
  const h = heightOf(s);
  const steps =
    prev.resolution != null && h != null
      ? Math.abs(step(prev.resolution) - step(h))
      : prev.resolution == null && h == null
        ? 0
        : 1;
  const group = prev.releaseGroup ? (streamGroup(s) === prev.releaseGroup ? 0 : 1) : 0;
  const had = prev.sizeBytes;
  const has = s.tags.sizeBytes;
  const size =
    had && had > 0 && has && has > 0
      ? Math.min(100, Math.round((Math.abs(has - had) / had) * 10))
      : had == null
        ? 0
        : 100;
  return [steps, group, size];
}

/**
 * Rule 1: `options` with the previous provider's streams of the same kind first (same resolution, then the same
 * release group, then the nearest size), then that provider's other kind, then everything else in the order given.
 * A P2P torrent that can't fit in `free` bytes is never moved forward.
 */
export function sameSourceOrder(
  options: StreamOption[],
  previous: StreamTrait,
  free: number | null = null,
): StreamOption[] {
  const same: { i: number; key: [number, number, number]; s: StreamOption }[] = [];
  const otherKind: StreamOption[] = [];
  const rest: StreamOption[] = [];
  options.forEach((s, i) => {
    if (!fits(s, free) || !sameProvider(s, previous)) rest.push(s);
    else if (s.p2p === previous.p2p) same.push({ i, key: closeness(s, previous), s });
    else otherKind.push(s);
  });
  same.sort((a, b) => a.key[0] - b.key[0] || a.key[1] - b.key[1] || a.key[2] - b.key[2] || a.i - b.i);
  return [...same.map((x) => x.s), ...otherKind, ...rest];
}

/**
 * The stream the next episode starts with on its own: the first of the previous provider (in `sameSourceOrder`) that
 * can start now and fits. Null when that provider has none (Play's own order then).
 */
export function sameSourcePick(
  options: StreamOption[],
  previous: StreamTrait,
  free: number | null = null,
): StreamOption | null {
  return (
    sameSourceOrder(options, previous, free).find(
      (s) => sameProvider(s, previous) && !s.blocked && fits(s, free),
    ) ?? null
  );
}

/** Rule 2: a P2P start always gets the torrent deadline, whatever started it; a web stream keeps its own. */
export function startDeadlineMs(p2p: boolean, webMs: number): number {
  return p2p ? Math.max(webMs, P2P_START_MS) : webMs;
}

/** A torrent that played and then gets no new data for this long moves on (and a late start past its deadline). */
export const P2P_STALL_MS = 20_000;

/** Why a P2P torrent failed. */
export type P2PFailure = 'no-peers' | 'no-space' | 'blocked' | 'other';

/**
 * A torrent that hasn't played yet, every poll: null while it may still start, else why it failed. The deadline
 * counts from the torrent's own start (`startedAt`), so Play, a pick, the next episode, autoplay, a failover and a
 * retry all get the same 100 s. `engineError`: the engine's message when it reports failed (undefined otherwise);
 * `playerError`: the player gave up on the stream. Past the deadline it still waits while data keeps arriving.
 */
export function p2pStartCheck(o: {
  startedAt: number;
  now: number;
  progressAt: number;
  engineError?: string | null;
  playerError: boolean;
  peers: number;
  len: number | null;
}): P2PFailure | null {
  if (o.engineError !== undefined) return classifyFailure(o.engineError ?? 'failed');
  if (o.now - o.startedAt < startDeadlineMs(true, P2P_STALL_MS)) return null;
  if (!o.playerError && o.now - o.progressAt < P2P_STALL_MS) return null;
  return !o.len || !o.peers ? 'no-peers' : 'other';
}

/** From the engine's or the player's message ("No peers found for this torrent", "Needs a VPN", …). */
export function classifyFailure(message: string | null | undefined): P2PFailure {
  const m = (message ?? '').toLowerCase();
  if (m.includes('no peers') || m.includes('took too long') || m.includes('timed out')) return 'no-peers';
  if (m.includes('free space')) return 'no-space';
  if (
    m.includes('vpn') ||
    m.includes('streaming is off') ||
    m.includes('turned off') ||
    m.includes('needs your ok') ||
    m.includes('accept how torrent')
  )
    return 'blocked';
  return 'other';
}

/** One episode's P2P attempts: torrents started per add-on (first starts only) and whether the retry was used. */
export interface P2PAttempts {
  started: Record<string, string[]>;
  retried: boolean;
}

export const newAttempts = (): P2PAttempts => ({ started: {}, retried: false });

/** Records a torrent start (a retry of the same one doesn't add to the count). */
export function didStart(a: P2PAttempts, key: string, provider: string): P2PAttempts {
  const list = a.started[provider] ?? [];
  if (list.includes(key)) return a;
  return { ...a, started: { ...a.started, [provider]: [...list, key] } };
}

export type P2PRetryStep =
  { kind: 'retry'; stream: StreamOption } | { kind: 'next'; stream: StreamOption } | { kind: 'fall-back' };

/**
 * Rule 3: what follows a failed torrent. No peers → the same torrent again from scratch (once per episode, the first
 * torrent that got none); then the next-best fitting P2P stream of the same add-on that hasn't started (`candidates`
 * in their order), at most `TORRENTS_PER_ADDON` per add-on per episode; blocked (off, needs a VPN, not accepted)
 * stops P2P. `fall-back`: the add-on is done, failover goes on to other sources.
 */
export function p2pRetryStep(o: {
  failed: StreamOption;
  failure: P2PFailure;
  attempts: P2PAttempts;
  candidates: StreamOption[];
  free?: number | null;
}): P2PRetryStep {
  const { failed, failure, attempts, candidates } = o;
  if (failure === 'blocked') return { kind: 'fall-back' };
  if (failure === 'no-peers' && !attempts.retried) return { kind: 'retry', stream: failed };
  const provider = traitOf(failed);
  const started = attempts.started[provider.provider] ?? [];
  if (new Set([...started, failed.id]).size >= TORRENTS_PER_ADDON) return { kind: 'fall-back' };
  const next = candidates.find(
    (c) =>
      c.p2p &&
      c.id !== failed.id &&
      !c.blocked &&
      fits(c, o.free ?? null) &&
      !started.includes(c.id) &&
      sameProvider(c, provider),
  );
  return next ? { kind: 'next', stream: next } : { kind: 'fall-back' };
}

/** The notice while it happens: "No peers yet · retrying…", "Trying the next Seeder stream…". */
export function retryNotice(step: P2PRetryStep, provider: string): string | null {
  if (step.kind === 'retry') return 'No peers yet · retrying…';
  if (step.kind === 'next') return `Trying the next ${providerName(provider) ?? provider} stream…`;
  return null;
}

/** The P2P loading line: "Getting torrent info…" → "Finding peers (N)…" → "Buffering x% of 1.2 GB". */
export function p2pLoadingLine(
  t: {
    phase: string;
    peers: number;
    have: number | null;
    len: number | null;
    buffered: number | null;
  } | null,
  size: (bytes: number) => string | null,
): string {
  if (!t || (t.phase === 'finding-peers' && !t.len)) {
    return t && t.peers > 0 ? `Finding peers (${t.peers})…` : 'Getting torrent info…';
  }
  if (t.phase === 'finding-peers' || !t.peers) return `Finding peers (${t.peers})…`;
  const pct = Math.floor((t.buffered ?? 0) * 100);
  const of = t.len ? size(t.len) : null;
  return of ? `Buffering ${pct}% of ${of}` : `Buffering ${pct}%`;
}
