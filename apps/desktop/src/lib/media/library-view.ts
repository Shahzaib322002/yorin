import { COVER_MAX, COVER_MIN } from '$lib/library/layout';
import {
  DAY,
  decodeSmartCategories,
  matchesWith,
  newSmartCategory,
  type SmartCategory,
  type SmartContext,
  type SmartRule,
} from '$lib/manga/smart';
import type { MediaCategory, MediaLibraryEntry } from './types';

/**
 * The Anime and Movies & TV libraries' categories, statuses, smart categories and display options (pure, tested in
 * `library-view.test.ts`).
 *
 * Categories: each library shows its own (`section`) and the shared ones (made on a phone, or before sections). The
 * five status categories every platform seeds (Watching, Plan to watch, Completed, On hold, Dropped) stay real rows
 * of the shared `media_category` table (so sync and backups match iOS and Android), but are not tabs here: they are
 * the status chips. A title has at most one (`withStatus`); in none, it gets the status its progress says (as iOS
 * `MediaStatus.derived`).
 */
export type MediaSection = 'anime' | 'movies';

export const statusNames = ['Watching', 'Plan to watch', 'Completed', 'On hold', 'Dropped'] as const;
export type MediaStatusName = (typeof statusNames)[number];
const statusSet = new Set<string>(statusNames.map((s) => s.toLowerCase()));
export const isStatusCategory = (c: Pick<MediaCategory, 'name'>) =>
  statusSet.has(c.name.trim().toLowerCase());

/** The categories one library shows as tabs: its own and the shared ones, without the status categories. */
export function sectionCategories(cats: MediaCategory[], section: MediaSection): MediaCategory[] {
  return cats
    .filter((c) => (c.section == null || c.section === section) && !isStatusCategory(c))
    .sort((a, b) => a.sort - b.sort || a.id - b.id);
}

/** Every category a title in this library can be put in (the picker): its own, shared ones and the statuses. */
export const pickableCategories = (cats: MediaCategory[], section: MediaSection) =>
  cats.filter((c) => c.section == null || c.section === section).sort((a, b) => a.sort - b.sort);

/**
 * The whole category order after one library reordered its own: the ids of `subset` take the places they held in
 * `all`, in their new order; every other category (the other library's, the statuses) keeps its place.
 */
export function mergedOrder(all: number[], subset: number[]): number[] {
  const inSubset = new Set(subset);
  let i = 0;
  return all.map((id) => (inSubset.has(id) ? subset[i++]! : id));
}

const statusKey = (name: string) => name.trim().toLowerCase();

/**
 * The title's chosen status: the status category it is in (any of them when a sync made two rows of one name), or
 * null when it has none and its progress decides. Two statuses (an older client or sync) resolve in chip order.
 */
export function explicitStatus(categoryIds: number[], cats: MediaCategory[]): MediaStatusName | null {
  const names = new Set(cats.filter((c) => categoryIds.includes(c.id)).map((c) => statusKey(c.name)));
  return statusNames.find((s) => names.has(statusKey(s))) ?? null;
}

/** A title's status: the status category it is in, else what was watched (iOS `MediaStatus.derived`). */
export function entryStatus(
  e: Pick<MediaLibraryEntry, 'categoryIds' | 'seenEpisodes' | 'totalEpisodes' | 'lastSeenAt'>,
  cats: MediaCategory[],
): MediaStatusName {
  const chosen = explicitStatus(e.categoryIds, cats);
  if (chosen) return chosen;
  if (e.totalEpisodes > 0 && e.seenEpisodes >= e.totalEpisodes) return 'Completed';
  return e.seenEpisodes > 0 || e.lastSeenAt > 0 ? 'Watching' : 'Plan to watch';
}

/** The status categories this database lacks, in order (iOS `missingDefaults`: created all at once, shared). */
export const missingStatuses = (cats: MediaCategory[]): MediaStatusName[] =>
  statusNames.filter((s) => !cats.some((c) => statusKey(c.name) === statusKey(s)));

/**
 * A title's categories with exactly one status (`null`: none, progress decides): every status category is taken
 * out, then the chosen one's first row goes in. Its own categories stay. Statuses missing from `cats` are skipped
 * (create them first with `missingStatuses`).
 */
export function withStatus(
  categoryIds: number[],
  cats: MediaCategory[],
  status: MediaStatusName | null,
): number[] {
  const statusIds = new Set(cats.filter(isStatusCategory).map((c) => c.id));
  const out = categoryIds.filter((id) => !statusIds.has(id));
  if (status) {
    const target = [...cats]
      .sort((a, b) => a.sort - b.sort || a.id - b.id)
      .find((c) => statusKey(c.name) === statusKey(status));
    if (target) out.push(target.id);
  }
  return out;
}

/**
 * One edit of a title's categories, from the quick popover or the sheet: a status (`null` clears it, absent leaves
 * it), categories to add and to take out.
 */
export type CategoryChange = { status?: MediaStatusName | null; add?: number[]; remove?: number[] };

export function applyChange(categoryIds: number[], cats: MediaCategory[], change: CategoryChange): number[] {
  let out = categoryIds.filter((id) => !(change.remove ?? []).includes(id));
  for (const id of change.add ?? []) if (!out.includes(id)) out.push(id);
  if (change.status !== undefined) out = withStatus(out, cats, change.status);
  return out;
}

/** The status chips in the library's order (`statusOrder`, any status it misses at the end). */
export function orderedStatuses(order: readonly string[]): MediaStatusName[] {
  const known = order.filter((s): s is MediaStatusName => (statusNames as readonly string[]).includes(s));
  return [...new Set([...known, ...statusNames])];
}

// MARK: smart categories

export const videoRuleKinds = [
  'unwatchedAtLeast',
  'hasUnwatched',
  'airing',
  'ended',
  'finishedOnTracker',
  'addedWithin',
  'lastWatchedWithin',
  'lastWatchedOlderThan',
  'downloaded',
  'inCategory',
] as const;
export type VideoRuleKind = (typeof videoRuleKinds)[number];
export type VideoRule = SmartRule<VideoRuleKind>;
export type VideoSmartCategory = SmartCategory<VideoRuleKind>;

export const videoRuleTitles: Record<VideoRuleKind, string> = {
  unwatchedAtLeast: 'Unwatched episodes at least',
  hasUnwatched: 'Has unwatched episodes',
  airing: 'Still airing',
  ended: 'Ended',
  finishedOnTracker: 'Finished on a tracker',
  addedWithin: 'Added within',
  lastWatchedWithin: 'Last watched within',
  lastWatchedOlderThan: 'Last watched more than',
  downloaded: 'Has downloaded episodes',
  inCategory: 'In category',
};

export const videoTakesDays = (k: VideoRuleKind) =>
  k === 'addedWithin' || k === 'lastWatchedWithin' || k === 'lastWatchedOlderThan';

export function videoDefaultValue(kind: VideoRuleKind): number {
  switch (kind) {
    case 'unwatchedAtLeast':
      return 5;
    case 'addedWithin':
      return 30;
    case 'lastWatchedWithin':
      return 14;
    case 'lastWatchedOlderThan':
      return 30;
    default:
      return 0;
  }
}

export const videoRule = (kind: VideoRuleKind, value?: number, text = ''): VideoRule => ({
  kind,
  value: value ?? videoDefaultValue(kind),
  text,
});

/** Tracker status "completed" in `media_track.status` (the same for every tracker). */
const TRACK_COMPLETED = 2;
const unwatched = (e: MediaLibraryEntry) => Math.max(0, e.totalEpisodes - e.seenEpisodes);

export function matchesVideoRule(e: MediaLibraryEntry, r: VideoRule, ctx: SmartContext): boolean {
  switch (r.kind) {
    case 'unwatchedAtLeast':
      return unwatched(e) >= r.value;
    case 'hasUnwatched':
      return unwatched(e) > 0;
    case 'airing':
      return e.status === 1;
    case 'ended':
      return e.status === 2 || e.status === 4;
    case 'finishedOnTracker':
      return (e.trackStatuses ?? []).includes(TRACK_COMPLETED);
    case 'addedWithin':
      return e.dateAdded > 0 && ctx.now - e.dateAdded <= r.value * DAY;
    case 'lastWatchedWithin':
      return e.lastSeenAt > 0 && ctx.now - e.lastSeenAt <= r.value * DAY;
    case 'lastWatchedOlderThan':
      return e.lastSeenAt > 0 && ctx.now - e.lastSeenAt > r.value * DAY;
    case 'downloaded':
      return ctx.downloadedIds.has(e.id);
    case 'inCategory': {
      const wanted = r.text.trim().toLowerCase();
      return e.categoryIds.some((id) => ctx.categoryNames.get(id)?.trim().toLowerCase() === wanted);
    }
  }
}

export const matchesVideoSmart = (e: MediaLibraryEntry, c: VideoSmartCategory, ctx: SmartContext) =>
  matchesWith(c, (r) => matchesVideoRule(e, r, ctx));

export function describeVideoRule(r: VideoRule): string {
  const days = r.value === 1 ? 'day' : `${r.value} days`;
  switch (r.kind) {
    case 'unwatchedAtLeast':
      return `${r.value}+ unwatched`;
    case 'hasUnwatched':
      return 'has unwatched';
    case 'airing':
      return 'airing';
    case 'ended':
      return 'ended';
    case 'finishedOnTracker':
      return 'completed on a tracker';
    case 'addedWithin':
      return `added in the last ${days}`;
    case 'lastWatchedWithin':
      return `watched in the last ${days}`;
    case 'lastWatchedOlderThan':
      return `not watched for ${days}`;
    case 'downloaded':
      return 'downloaded';
    case 'inCategory':
      return `in ${r.text || 'a category'}`;
  }
}

export function videoSmartSummary(c: VideoSmartCategory): string {
  if (!c.rules.length) return 'No rules yet';
  return c.rules.map(describeVideoRule).join(c.matchAll ? ' and ' : ' or ');
}

export function videoSmartPresets(): { category: VideoSmartCategory; description: string }[] {
  const preset = (name: string, description: string, rules: VideoRule[]) => ({
    category: newSmartCategory<VideoRuleKind>({ name, rules }),
    description,
  });
  return [
    preset('Ready to binge', '5 or more unwatched episodes', [videoRule('unwatchedAtLeast', 5)]),
    preset('Airing now', 'Still airing, with something new to watch', [
      videoRule('airing'),
      videoRule('hasUnwatched'),
    ]),
    preset('Finished on tracker', 'Marked completed on a tracker', [videoRule('finishedOnTracker')]),
    preset('Stalled', 'Unwatched episodes, not watched for a month', [
      videoRule('hasUnwatched'),
      videoRule('lastWatchedOlderThan', 30),
    ]),
  ];
}

// MARK: display options

export type VideoSort = 'title' | 'watched' | 'added' | 'new' | 'unwatched';
export const videoSorts: { value: VideoSort; label: string }[] = [
  { value: 'title', label: 'Title' },
  { value: 'watched', label: 'Last watched' },
  { value: 'added', label: 'Date added' },
  { value: 'new', label: 'New episodes' },
  { value: 'unwatched', label: 'Unwatched episodes' },
];
export type StatusFilter = 'all' | MediaStatusName;

/** What each category can remember for itself. */
export type VideoView = { sort: VideoSort; reverse: boolean; status: StatusFilter };

export type VideoLibraryPrefs = VideoView & {
  view: 'grid' | 'list';
  /** Comfortable puts the title under the poster; compact sets it on the poster. */
  display: 'comfortable' | 'compact';
  coverSize: number;
  badges: { unwatched: boolean; downloaded: boolean; server: boolean; language: boolean };
  /** Sort and status filter per category instead of one for the library. */
  perCategory: boolean;
  views: Record<string, Partial<VideoView>>;
  /** The last category (`all`, a category id, or `smart:<uuid>`). */
  category: string;
  smartCategories: VideoSmartCategory[];
  /** Collapsed sections in the Sections layout. */
  collapsed: string[];
  /** The status chips' order (Settings › Library › Categories › Status). */
  statusOrder: MediaStatusName[];
  /** Status chips switched off with "Show in library" (their titles stay under All). */
  hiddenStatuses: MediaStatusName[];
};

export const videoLibraryDefaults: VideoLibraryPrefs = {
  sort: 'watched',
  reverse: false,
  status: 'all',
  view: 'grid',
  display: 'comfortable',
  coverSize: 150,
  badges: { unwatched: true, downloaded: false, server: true, language: false },
  perCategory: false,
  views: {},
  category: 'all',
  smartCategories: [],
  collapsed: [],
  statusOrder: [...statusNames],
  hiddenStatuses: [],
};

const isSort = (v: unknown): v is VideoSort => videoSorts.some((s) => s.value === v);
const isStatus = (v: unknown): v is StatusFilter =>
  v === 'all' || (statusNames as readonly unknown[]).includes(v);
const strings = (v: unknown) => (Array.isArray(v) ? v.filter((s): s is string => typeof s === 'string') : []);

function sanitizeView(raw: unknown): Partial<VideoView> {
  const out: Partial<VideoView> = {};
  if (typeof raw !== 'object' || raw === null) return out;
  const v = raw as Record<string, unknown>;
  if (isSort(v.sort)) out.sort = v.sort;
  if (typeof v.reverse === 'boolean') out.reverse = v.reverse;
  if (isStatus(v.status)) out.status = v.status;
  return out;
}

/** Keeps each stored field that validates; the rest take the defaults. */
export function sanitizeVideoLibrary(raw: unknown): VideoLibraryPrefs {
  const out: VideoLibraryPrefs = structuredClone(videoLibraryDefaults);
  if (typeof raw !== 'object' || raw === null) return out;
  const v = raw as Record<string, unknown>;
  Object.assign(out, sanitizeView(v));
  if (v.view === 'grid' || v.view === 'list') out.view = v.view;
  if (v.display === 'comfortable' || v.display === 'compact') out.display = v.display;
  if (typeof v.coverSize === 'number' && v.coverSize >= COVER_MIN && v.coverSize <= COVER_MAX) {
    out.coverSize = Math.round(v.coverSize);
  }
  if (typeof v.badges === 'object' && v.badges !== null) {
    const b = v.badges as Record<string, unknown>;
    for (const k of ['unwatched', 'downloaded', 'server', 'language'] as const) {
      if (typeof b[k] === 'boolean') out.badges[k] = b[k];
    }
  }
  if (typeof v.perCategory === 'boolean') out.perCategory = v.perCategory;
  if (typeof v.views === 'object' && v.views !== null) {
    for (const [k, view] of Object.entries(v.views as Record<string, unknown>))
      out.views[k] = sanitizeView(view);
  }
  if (typeof v.category === 'string' && v.category) out.category = v.category;
  out.smartCategories = decodeSmartCategories(v.smartCategories, videoRuleKinds);
  out.collapsed = strings(v.collapsed);
  out.statusOrder = orderedStatuses(strings(v.statusOrder));
  const hiddenStatuses = strings(v.hiddenStatuses);
  out.hiddenStatuses = statusNames.filter((s) => hiddenStatuses.includes(s));
  return out;
}

/** Sorted copy; ties fall back to the title. `titleOf` is the title as shown. */
export function sortVideo(
  list: MediaLibraryEntry[],
  sort: VideoSort,
  reverse: boolean,
  titleOf: (e: MediaLibraryEntry) => string,
): MediaLibraryEntry[] {
  const byTitle = (a: MediaLibraryEntry, b: MediaLibraryEntry) => titleOf(a).localeCompare(titleOf(b));
  const by: Record<VideoSort, (a: MediaLibraryEntry, b: MediaLibraryEntry) => number> = {
    title: byTitle,
    watched: (a, b) => b.lastSeenAt - a.lastSeenAt || byTitle(a, b),
    added: (a, b) => b.dateAdded - a.dateAdded || byTitle(a, b),
    new: (a, b) => b.newEpisodes - a.newEpisodes || byTitle(a, b),
    unwatched: (a, b) => unwatched(b) - unwatched(a) || byTitle(a, b),
  };
  const out = [...list].sort(by[sort]);
  return reverse ? out.reverse() : out;
}
