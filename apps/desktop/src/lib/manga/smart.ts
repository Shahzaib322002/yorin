import type { LibraryEntry } from '$lib/api/types';

/**
 * Smart categories, as on iOS (`apps/ios/App/Library/SmartCategories.swift`): categories the library fills on its
 * own with every title matching all (or any) of their rules. Titles can't be moved into them by hand. They show as
 * library tabs after your categories, marked "✨". The same names, rules, defaults, summaries and presets as the
 * phones; stored in the `library` settings group (the phones' `library_smart_categories` preference).
 *
 * Desktop differences: the per-category `sort` is kept but the desktop library sorts every tab with its one library
 * sort (as it does stored categories); a `sourceIs` rule keeps the exact source id in `text` as well, because source
 * ids are 64-bit and lose digits as JS numbers.
 */
export const smartRuleKinds = [
  'unreadAtLeast',
  'hasUnread',
  'genreIs',
  'genreIsNot',
  'sourceIs',
  'trackerStatus',
  'sourceStatus',
  'updatedWithin',
  'lastReadWithin',
  'lastReadOlderThan',
  'downloaded',
  'inCategory',
] as const;
export type SmartRuleKind = (typeof smartRuleKinds)[number];

/** `value` holds the number (count, days, source id or a raw status) and `text` the genre or category name. */
export type SmartRule<K extends string = SmartRuleKind> = { kind: K; value: number; text: string };

/** Generic over the rule kinds: the Anime and Movies & TV libraries use the same shape with video rules (`$lib/media/smart.ts`). */
export type SmartCategory<K extends string = SmartRuleKind> = {
  /** A UUID string, as iOS writes it. */
  id: string;
  name: string;
  /** All rules must match, or any one of them. */
  matchAll: boolean;
  rules: SmartRule<K>[];
  /** The phones' own sort for this category (a J2K one-letter code); empty follows the library sort. */
  sort: string;
  /** Kept but left out of the library tabs (and of the Default coverage check). "Show in library" off. */
  hidden: boolean;
};

export const SMART_MARKER = '✨';
export const smartName = (c: Pick<SmartCategory, 'name'>) => `${SMART_MARKER} ${c.name}`;

export const ruleTitles: Record<SmartRuleKind, string> = {
  unreadAtLeast: 'Unread chapters at least',
  hasUnread: 'Has unread chapters',
  genreIs: 'Genre is',
  genreIsNot: 'Genre isn’t',
  sourceIs: 'Source is',
  trackerStatus: 'Tracker status is',
  sourceStatus: 'Publishing status is',
  updatedWithin: 'Updated within',
  lastReadWithin: 'Last read within',
  lastReadOlderThan: 'Last read more than',
  downloaded: 'Has downloaded chapters',
  inCategory: 'In category',
};

/** A tracker status as the library badges it: 0 plan to read, 1 reading, 2 on hold, 3 dropped, 4 completed. */
export const trackStatuses: { value: number; title: string }[] = [
  { value: 0, title: 'Plan to read' },
  { value: 1, title: 'Reading' },
  { value: 2, title: 'On hold' },
  { value: 3, title: 'Dropped' },
  { value: 4, title: 'Completed' },
];
const PLAN = 0;
const READING = 1;
const ON_HOLD = 2;
const DROPPED = 3;
const COMPLETED = 4;

/** Publishing statuses a source reports, for the picker (iOS order). */
export const sourceStatuses: { value: number; title: string }[] = [
  { value: 1, title: 'Ongoing' },
  { value: 2, title: 'Completed' },
  { value: 4, title: 'Publishing finished' },
  { value: 6, title: 'On hiatus' },
  { value: 5, title: 'Cancelled' },
  { value: 3, title: 'Licensed' },
  { value: 0, title: 'Unknown' },
];

/** What a new rule of this kind starts with. */
export function defaultValue(kind: SmartRuleKind): number {
  switch (kind) {
    case 'unreadAtLeast':
      return 10;
    case 'trackerStatus':
      return READING;
    case 'sourceStatus':
      return 1;
    case 'updatedWithin':
      return 7;
    case 'lastReadWithin':
      return 14;
    case 'lastReadOlderThan':
      return 30;
    default:
      return 0;
  }
}

export const takesDays = (kind: SmartRuleKind) =>
  kind === 'updatedWithin' || kind === 'lastReadWithin' || kind === 'lastReadOlderThan';

export const rule = (kind: SmartRuleKind, value?: number, text = ''): SmartRule => ({
  kind,
  value: value ?? defaultValue(kind),
  text,
});

const uuid = () =>
  (typeof crypto !== 'undefined' && 'randomUUID' in crypto
    ? crypto.randomUUID()
    : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
        const r = Math.floor(Math.random() * 16);
        return (c === 'x' ? r : (r & 3) | 8).toString(16);
      })
  ).toUpperCase();

export const newSmartCategory = <K extends string = SmartRuleKind>(
  over: Partial<SmartCategory<K>> = {},
): SmartCategory<K> => ({
  id: uuid(),
  name: '',
  matchAll: true,
  rules: [],
  sort: '',
  hidden: false,
  ...over,
});

// MARK: tracker statuses

/** Each tracker's stored status as a badge (each tracker numbers its statuses its own way), as iOS `TrackStatusBadge.from`. */
export function trackStatusFrom(syncId: number, status: number): number | null {
  let map: Record<number, number>;
  switch (syncId) {
    case 7: // MangaUpdates: reading list, wish list, complete, unfinished, on hold.
      map = { 0: READING, 1: PLAN, 2: COMPLETED, 3: DROPPED, 4: ON_HOLD };
      break;
    case 1: // MyAnimeList
      map = { 1: READING, 2: COMPLETED, 3: ON_HOLD, 4: DROPPED, 6: PLAN, 7: READING };
      break;
    case 3: // Kitsu
      map = { 1: READING, 2: COMPLETED, 3: ON_HOLD, 4: DROPPED, 5: PLAN };
      break;
    default: // AniList's numbering, which the other trackers share.
      map = { 1: READING, 2: COMPLETED, 3: ON_HOLD, 4: DROPPED, 5: PLAN, 6: READING };
  }
  return map[status] ?? null;
}

// MARK: matching

/** What rules are checked against besides the title. */
export type SmartContext = {
  /** Now, ms. */
  now: number;
  /** Titles with a finished chapter download. */
  downloadedIds: ReadonlySet<number>;
  /** Category names by id (`inCategory` matches by name, so a rule means the same on every device). */
  categoryNames: ReadonlyMap<number, string>;
};

export const DAY = 86_400_000;
/** The local source (files on this computer), always "downloaded". */
export const LOCAL_SOURCE = '0';

const normalized = (text: string) => text.trim().toLowerCase();

function hasGenre(e: LibraryEntry, genre: string): boolean {
  const wanted = normalized(genre);
  return wanted !== '' && (e.genres ?? []).some((g) => normalized(g) === wanted);
}

/** The exact source id a `sourceIs` rule names. */
export const ruleSourceId = (r: SmartRule) => (r.text ? r.text : String(r.value));

export function matchesRule(e: LibraryEntry, r: SmartRule, ctx: SmartContext): boolean {
  switch (r.kind) {
    case 'unreadAtLeast':
      return e.unread >= r.value;
    case 'hasUnread':
      return e.unread > 0;
    case 'genreIs':
      return hasGenre(e, r.text);
    case 'genreIsNot':
      return !hasGenre(e, r.text);
    case 'sourceIs':
      return e.sourceId === ruleSourceId(r);
    case 'trackerStatus':
      return (e.tracks ?? []).some((t) => trackStatusFrom(t.syncId, t.status) === r.value);
    case 'sourceStatus':
      return e.status === r.value;
    case 'updatedWithin': {
      const latest = Math.max(e.lastUpdate || 0, e.latestFetch || 0);
      return latest > 0 && ctx.now - latest <= r.value * DAY;
    }
    case 'lastReadWithin':
      return e.lastRead > 0 && ctx.now - e.lastRead <= r.value * DAY;
    case 'lastReadOlderThan':
      return e.lastRead > 0 && ctx.now - e.lastRead > r.value * DAY;
    case 'downloaded':
      return e.sourceId === LOCAL_SOURCE || ctx.downloadedIds.has(e.id);
    case 'inCategory': {
      const wanted = normalized(r.text);
      return e.categoryIds.some((id) => {
        const name = ctx.categoryNames.get(id);
        return name !== undefined && normalized(name) === wanted;
      });
    }
  }
}

/** All (or any) of the rules, each checked by `match`. A category with no rules matches nothing, rather than everything. */
export function matchesWith<K extends string>(
  c: SmartCategory<K>,
  match: (r: SmartRule<K>) => boolean,
): boolean {
  if (!c.rules.length) return false;
  return c.matchAll ? c.rules.every(match) : c.rules.some(match);
}

export function matchesSmart(e: LibraryEntry, c: SmartCategory, ctx: SmartContext): boolean {
  return matchesWith(c, (r) => matchesRule(e, r, ctx));
}

/**
 * The library tab id of a smart category: negative and stable per category (an FNV-1a hash of its UUID, as iOS
 * `groupID`), so the remembered tab survives renames and reordering.
 */
export function smartTabId(id: string): number {
  let hash = 0xcbf29ce484222325n;
  for (const byte of new TextEncoder().encode(id.toUpperCase())) {
    hash = ((hash ^ BigInt(byte)) * 0x100000001b3n) & 0xffffffffffffffffn;
  }
  return -Number(hash & 0xffffffffffffn) - 1;
}

export type SmartTab = { id: number; name: string; category: SmartCategory; entries: LibraryEntry[] };

/** The smart tabs, after the stored categories, in the user's order; hidden ones are left out, empty ones stay. */
export function smartTabs(entries: LibraryEntry[], smart: SmartCategory[], ctx: SmartContext): SmartTab[] {
  return smart
    .filter((c) => !c.hidden)
    .map((c) => ({
      id: smartTabId(c.id),
      name: smartName(c),
      category: c,
      entries: entries.filter((e) => matchesSmart(e, c, ctx)),
    }));
}

/**
 * "Hide Default when smart categories cover it" (iOS `DefaultCategoryCoverage.hidesDefault`): Default hides only
 * while the setting is on, at least one visible smart category with rules exists, and every title Default would
 * show (after filters) also shows in one of them. Purely visual: no title's categories change.
 */
export function hidesDefault<ID>(enabled: boolean, defaultItems: ID[], smartGroups: ID[][]): boolean {
  if (!enabled || !smartGroups.length) return false;
  const covered = new Set(smartGroups.flat());
  return defaultItems.every((id) => covered.has(id));
}

/** `hidesDefault` over library entries: Default's titles against the visible smart categories that have rules. */
export function defaultCovered(
  enabled: boolean,
  entries: LibraryEntry[],
  smart: SmartCategory[],
  ctx: SmartContext,
): boolean {
  if (!enabled) return false;
  const shown = smart.filter((c) => !c.hidden && c.rules.length);
  return hidesDefault(
    true,
    entries.filter((e) => e.categoryIds.length === 0).map((e) => e.id),
    shown.map((c) => entries.filter((e) => matchesSmart(e, c, ctx)).map((e) => e.id)),
  );
}

// MARK: words

/** One rule in words, for lists. */
export function describeRule(r: SmartRule, sourceNames: ReadonlyMap<string, string> = new Map()): string {
  const days = r.value === 1 ? 'day' : `${r.value} days`;
  switch (r.kind) {
    case 'unreadAtLeast':
      return `${r.value}+ unread`;
    case 'hasUnread':
      return 'has unread';
    case 'genreIs':
      return `genre is ${r.text || '…'}`;
    case 'genreIsNot':
      return `genre isn’t ${r.text || '…'}`;
    case 'sourceIs':
      return `from ${sourceNames.get(ruleSourceId(r)) ?? 'a source'}`;
    case 'trackerStatus':
      return `${trackStatuses.find((s) => s.value === r.value)?.title.toLowerCase() ?? 'any'} on a tracker`;
    case 'sourceStatus':
      return (sourceStatuses.find((s) => s.value === r.value)?.title ?? 'Unknown').toLowerCase();
    case 'updatedWithin':
      return `updated in the last ${days}`;
    case 'lastReadWithin':
      return `read in the last ${days}`;
    case 'lastReadOlderThan':
      return `not read for ${days}`;
    case 'downloaded':
      return 'downloaded';
    case 'inCategory':
      return `in ${r.text || 'a category'}`;
  }
}

/** The rules in one line. */
export function smartSummary(c: SmartCategory, sourceNames?: ReadonlyMap<string, string>): string {
  if (!c.rules.length) return 'No rules yet';
  return c.rules.map((r) => describeRule(r, sourceNames)).join(c.matchAll ? ' and ' : ' or ');
}

/** Starting points offered when creating one. */
export function smartPresets(stalledDays = 30): SmartCategory[] {
  const preset = (name: string, rules: SmartRule[]) => newSmartCategory({ name, rules });
  return [
    preset('Binge-ready', [rule('unreadAtLeast', 10)]),
    preset('Finished on tracker', [rule('trackerStatus', COMPLETED)]),
    preset('Updated this week', [rule('updatedWithin', 7)]),
    preset('Stalled', [rule('hasUnread'), rule('lastReadOlderThan', stalledDays)]),
  ];
}

export const presetDescriptions: Record<string, string> = {
  'Binge-ready': '10 or more unread chapters',
  'Finished on tracker': 'Marked completed on a tracker',
  'Updated this week': 'A chapter came out in the last 7 days',
  Stalled: 'Unread chapters, not read for a month',
};

// MARK: storage

function decodeRule<K extends string>(raw: unknown, kinds: readonly K[]): SmartRule<K> | null {
  if (typeof raw !== 'object' || raw === null) return null;
  const v = raw as Record<string, unknown>;
  if (typeof v.kind !== 'string' || !(kinds as readonly string[]).includes(v.kind)) return null;
  return {
    kind: v.kind as K,
    value: typeof v.value === 'number' && Number.isFinite(v.value) ? Math.trunc(v.value) : 0,
    text: typeof v.text === 'string' ? v.text : '',
  };
}

function decodeCategory<K extends string>(raw: unknown, kinds: readonly K[]): SmartCategory<K> | null {
  if (typeof raw !== 'object' || raw === null) return null;
  const v = raw as Record<string, unknown>;
  if (typeof v.id !== 'string' || !v.id || typeof v.name !== 'string') return null;
  return {
    id: v.id,
    name: v.name,
    matchAll: typeof v.matchAll === 'boolean' ? v.matchAll : true,
    rules: Array.isArray(v.rules)
      ? v.rules.map((r) => decodeRule(r, kinds)).filter((r): r is SmartRule<K> => r !== null)
      : [],
    sort: typeof v.sort === 'string' ? v.sort : '',
    hidden: v.hidden === true,
  };
}

/**
 * Lenient, so a newer build's rule kinds or fields don't make the list unreadable: missing fields take their
 * defaults, unknown rules are dropped, and so is a category without an id or name. Takes the stored array or the
 * phones' JSON string.
 */
export function decodeSmartCategories<K extends string = SmartRuleKind>(
  raw: unknown,
  kinds: readonly K[] = smartRuleKinds as unknown as readonly K[],
): SmartCategory<K>[] {
  let list = raw;
  if (typeof raw === 'string') {
    try {
      list = JSON.parse(raw);
    } catch {
      return [];
    }
  }
  if (!Array.isArray(list)) return [];
  return list.map((c) => decodeCategory(c, kinds)).filter((c): c is SmartCategory<K> => c !== null);
}

/** The phones' JSON (keys sorted; `hidden` written only when on, which older builds don't know). */
export function encodeSmartCategories<K extends string>(list: SmartCategory<K>[]): string {
  return JSON.stringify(
    list.map((c) => ({
      ...(c.hidden ? { hidden: true } : {}),
      id: c.id,
      matchAll: c.matchAll,
      name: c.name,
      rules: c.rules.map((r) => ({ kind: r.kind, text: r.text, value: r.value })),
      sort: c.sort,
    })),
  );
}

/** Adds `c`, or replaces the one with its id. */
export const savedSmart = <T extends { id: string }>(list: T[], c: T): T[] =>
  list.some((x) => x.id === c.id) ? list.map((x) => (x.id === c.id ? c : x)) : [...list, c];

/** Moves the category at `from` to `to` (both indexes in the list). */
export function movedSmart<T>(list: T[], from: number, to: number): T[] {
  if (from === to || from < 0 || to < 0 || from >= list.length || to >= list.length) return list;
  const next = [...list];
  const [m] = next.splice(from, 1);
  next.splice(to, 0, m!);
  return next;
}
