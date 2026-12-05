import { langCode, langName } from './languages';
import { audioLangs, byRank, qualityLabel } from './streams';
import type { PlayPress } from '$lib/player/prefs';
import type { StreamList, StreamOption, StreamProvider } from './types';

/**
 * The calmer stream picker's logic (`docs/stream-picker.md`): filter chips (quality, language, type, Sub/Dub), the
 * Best match (Play's pick among what the filters let through), provider groups collapsed to their best 3 with
 * "Show all N", a search inside big groups and the lazily grown window of rows. Built over providers that answer
 * one after another: everything is derived from the streams loaded so far.
 */

export type QualityBucket = '4k' | '1080p' | '720p' | 'other';
export type StreamType = 'web' | 'debrid' | 'p2p';
export type SubDub = 'sub' | 'dub';

export interface PickerSelection {
  quality: QualityBucket[];
  language: string[];
  type: StreamType[];
  subDub: SubDub[];
}

export const emptySelection = (): PickerSelection => ({ quality: [], language: [], type: [], subDub: [] });

/** Collapsed groups show this many rows. */
export const PREVIEW = 3;
/** Groups with more streams than this get a search field. */
export const SEARCH_FROM = 30;
/** Rows drawn at a time in an expanded group; more as the list scrolls. */
export const WINDOW = 60;

export const qualityNames: Record<QualityBucket, string> = {
  '4k': '4K',
  '1080p': '1080p',
  '720p': '720p',
  other: 'Other',
};
export const typeNames: Record<StreamType, string> = { web: 'Web', debrid: 'Debrid', p2p: 'P2P' };
export const subDubNames: Record<SubDub, string> = { sub: 'Sub', dub: 'Dub' };

/** 4K (2160p and up), 1080p, 720p, or Other (everything else, unknown included). */
export function qualityBucket(s: StreamOption): QualityBucket {
  const h = parseInt(s.tags.resolution ?? s.quality, 10);
  if (h >= 2160) return '4k';
  if (h >= 1080) return '1080p';
  if (h >= 720) return '720p';
  return 'other';
}

/** P2P (a torrent), Debrid (debrid / TorBox / cached links) or Web (plain HTTP). */
export function typeOf(s: StreamOption): StreamType {
  if (s.p2p || s.tags.source === 'p2p') return 'p2p';
  if (s.tags.source === 'debrid' || s.tags.debrid || s.tags.cached) return 'debrid';
  return 'web';
}

/** The audio and subtitle languages a stream names, as canonical codes. */
export function languages(s: StreamOption): string[] {
  const out: string[] = [];
  for (const raw of [...audioLangs(s), ...s.tags.subLangs]) {
    const code = raw === 'multi' ? null : (langCode(raw) ?? raw);
    if (code && !out.includes(code)) out.push(code);
  }
  return out;
}

export const languageName = (code: string) => langName(code);

/** Sub, Dub, both (dual / multi audio), or neither (not anime, raw). */
export function subDub(s: StreamOption): SubDub[] {
  if (s.kind !== 'sub' && s.kind !== 'dub') return [];
  if (s.tags.dualAudio || s.tags.multiAudio) return ['sub', 'dub'];
  return [s.kind];
}

export interface Facets {
  quality: QualityBucket[];
  language: string[];
  type: StreamType[];
  subDub: SubDub[];
}

/** The chip values present, each facet only when it has at least two (languages by count, then name). */
export function facets(streams: StreamOption[]): Facets {
  const present = <T>(order: readonly T[], of: (s: StreamOption) => T[]) => {
    const found = order.filter((v) => streams.some((s) => of(s).includes(v)));
    return found.length >= 2 ? found : [];
  };
  const counts = new Map<string, number>();
  for (const s of streams) for (const l of languages(s)) counts.set(l, (counts.get(l) ?? 0) + 1);
  const language = [...counts.entries()]
    .sort((a, b) => b[1] - a[1] || languageName(a[0]).localeCompare(languageName(b[0])))
    .map(([l]) => l);
  return {
    quality: present(['4k', '1080p', '720p', 'other'] as const, (s) => [qualityBucket(s)]),
    language: language.length >= 2 ? language : [],
    type: present(['web', 'debrid', 'p2p'] as const, (s) => [typeOf(s)]),
    subDub: present(['sub', 'dub'] as const, subDub),
  };
}

export const isEmpty = (sel: PickerSelection) =>
  !sel.quality.length && !sel.language.length && !sel.type.length && !sel.subDub.length;

/** Within a facet any chip (OR), across facets every facet (AND); nothing selected lets everything through. */
export function passes(s: StreamOption, sel: PickerSelection): boolean {
  const any = <T>(picked: T[], values: T[]) => !picked.length || values.some((v) => picked.includes(v));
  return (
    any(sel.quality, [qualityBucket(s)]) &&
    any(sel.language, languages(s)) &&
    any(sel.type, [typeOf(s)]) &&
    any(sel.subDub, subDub(s))
  );
}

export function filter(streams: StreamOption[], sel: PickerSelection): StreamOption[] {
  return isEmpty(sel) ? streams : streams.filter((s) => passes(s, sel));
}

/** A chip toggled on or off. */
export function toggle<K extends keyof PickerSelection>(
  sel: PickerSelection,
  facet: K,
  value: PickerSelection[K][number],
): PickerSelection {
  const list = sel[facet] as PickerSelection[K][number][];
  const next = list.includes(value) ? list.filter((v) => v !== value) : [...list, value];
  return { ...sel, [facet]: next };
}

/** A Nuvio or SkyStream plugin's stream: plugins scrape by title and can find the wrong video. */
export const isPlugin = (s: { providerId: string }) => s.providerId.startsWith('plugin:');

/**
 * What Play would pick among the streams the filters let through: the first in Play's order that can start. Never a
 * torrent (torrents only play when picked), so it settles on a web or debrid stream as providers answer. A plugin
 * stream only while no add-on, source or server stream can start, unless the plugin is the title's `remembered`
 * provider (the core's order says the same; this holds while providers are still answering).
 */
export function bestMatch(
  streams: StreamOption[],
  sel: PickerSelection,
  remembered: string | null = null,
): StreamOption | null {
  const late = (s: StreamOption) => (isPlugin(s) && s.providerId !== remembered ? 1 : 0);
  let best: StreamOption | null = null;
  for (const s of filter(streams, sel))
    if (
      !s.blocked &&
      typeOf(s) !== 'p2p' &&
      (!best || late(s) < late(best) || (late(s) === late(best) && s.rank < best.rank))
    )
      best = s;
  return best;
}

/** "Continue with Seeder": the best stream of the provider the title was last picked from, if it has one. */
export function continueWith(streams: StreamOption[], providers: StreamProvider[]): StreamOption | null {
  const remembered = providers.find((p) => p.remembered)?.id;
  return remembered ? bestOf(streams, remembered) : null;
}

/** A provider's best stream that can start (Play's order), if it has one. */
function bestOf(streams: StreamOption[], providerId: string): StreamOption | null {
  let best: StreamOption | null = null;
  for (const s of streams)
    if (s.providerId === providerId && !s.blocked && (!best || s.rank < best.rank)) best = s;
  return best;
}

// "When I press Play" (Settings): the same rule on iOS, Android and desktop.

/** The title's last source: its provider id and its name (for the notes). */
export interface RememberedSource {
  id: string;
  name: string;
}

export type PlayDecision =
  { kind: 'ask'; note?: string } | { kind: 'source'; source: RememberedSource } | { kind: 'best' };

/**
 * What pressing Play does. The secondary action (Where to watch…, right-click) always asks; "Always ask" asks;
 * "Play the best stream" plays the best; "Continue with last source" starts the remembered source, or asks when the
 * title has none. Never another source in its place.
 */
export function decidePlayPress(
  behavior: PlayPress,
  remembered: RememberedSource | null,
  secondary = false,
): PlayDecision {
  if (secondary || behavior === 'ask') return { kind: 'ask' };
  if (behavior === 'best') return { kind: 'best' };
  return remembered ? { kind: 'source', source: remembered } : { kind: 'ask' };
}

export const missingNote = (name: string) => `${name} doesn't have this episode`;
export const failedNote = (name: string) => `${name} couldn't play it`;

/** The remembered source's best stream for the episode, or Where to watch saying it has none. */
export function resolveRemembered(
  streams: StreamOption[],
  remembered: RememberedSource,
): { kind: 'play'; stream: StreamOption } | { kind: 'ask'; note: string } {
  const stream = bestOf(streams, remembered.id);
  return stream ? { kind: 'play', stream } : { kind: 'ask', note: missingNote(remembered.name) };
}

/**
 * Where a live list stands on the title's last source: `null` when the title has none (or it isn't installed any
 * more), `'waiting'` until it has answered, else the source with its name.
 */
export function rememberedIn(list: StreamList): RememberedSource | null | 'waiting' {
  const id = list.rememberedProvider;
  if (!id) return null;
  const p = list.providers.find((x) => x.id === id);
  if (p) return { id, name: p.name };
  return list.complete ? null : 'waiting';
}

export interface PickerGroup {
  provider: StreamProvider;
  /** Every stream of the provider, in Play's order. */
  streams: StreamOption[];
}

/** One group per provider with streams, in the providers' order (late providers appended as they answer). */
export function groups(streams: StreamOption[], providers: StreamProvider[]): PickerGroup[] {
  const byProvider = new Map<string, StreamOption[]>();
  for (const s of streams) {
    const list = byProvider.get(s.providerId);
    if (list) list.push(s);
    else byProvider.set(s.providerId, [s]);
  }
  const known = new Map(providers.map((p) => [p.id, p]));
  const order = [...new Set([...providers.map((p) => p.id), ...byProvider.keys()])];
  return order.flatMap((id) => {
    const list = byProvider.get(id);
    if (!list) return [];
    list.sort(byRank);
    const provider: StreamProvider = known.get(id) ?? {
      id,
      name: list[0]!.providerName,
      iconUrl: null,
      qualities: [],
      matchedTitle: null,
      count: list.length,
      error: null,
      remembered: false,
      p2p: list.every((s) => s.p2p),
      timedOut: false,
    };
    return [{ provider, streams: list }];
  });
}

/** Every word of `query` appears in the stream's text (name, title, release line, quality, server label). */
export function matchesQuery(s: StreamOption, query: string): boolean {
  const words = query.toLowerCase().split(/\s+/).filter(Boolean);
  if (!words.length) return true;
  const text = [s.providerName, s.label, s.raw, s.quality, qualityLabel(s), s.tags.release, s.tags.codec]
    .filter(Boolean)
    .join(' ')
    .toLowerCase();
  return words.every((w) => text.includes(w));
}

export interface GroupView {
  /** The rows to draw. */
  rows: StreamOption[];
  /** Streams passing the filters ("Show all N"). */
  matching: number;
  /** All streams of the provider, before filters. */
  total: number;
  /** "Show all N" is worth offering (collapsed, more than the preview). */
  canExpand: boolean;
  /** The group gets a search field (when expanded). */
  searchable: boolean;
  /** Rows the search or the window leaves out, still to come as the list scrolls. */
  more: number;
}

/** What one group shows: its best 3 collapsed; expanded, every matching stream (searched when big), windowed. */
export function visible(
  group: PickerGroup,
  sel: PickerSelection,
  expanded: boolean,
  query = '',
  limit = WINDOW,
): GroupView {
  const matching = filter(group.streams, sel);
  const searchable = group.streams.length > SEARCH_FROM;
  if (!expanded) {
    return {
      rows: matching.slice(0, PREVIEW),
      matching: matching.length,
      total: group.streams.length,
      canExpand: matching.length > PREVIEW,
      searchable,
      more: 0,
    };
  }
  const searched = searchable && query.trim() ? matching.filter((s) => matchesQuery(s, query)) : matching;
  return {
    rows: searched.slice(0, limit),
    matching: matching.length,
    total: group.streams.length,
    canExpand: false,
    searchable,
    more: Math.max(0, searched.length - limit),
  };
}

/** "A, B and 3 more" for the "Still searching" line (`docs/LIVE_STREAMS.md`). */
export function stillSearching(names: string[], shown = 2): string {
  if (names.length <= shown + 1) {
    return names.length > 1 ? `${names.slice(0, -1).join(', ')} and ${names.at(-1)}` : (names[0] ?? '');
  }
  return `${names.slice(0, shown).join(', ')} and ${names.length - shown} more`;
}
