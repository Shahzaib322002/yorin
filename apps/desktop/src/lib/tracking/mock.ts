import { coverUrl } from '$lib/api/covers';
import type { TrackingApi } from './api';
import type {
  Choice,
  DiscoverCard,
  ImportProgress,
  LoginEvent,
  SearchHit,
  TitleTracking,
  TrackEntry,
  TrackerId,
  TrackerInfo,
  TrackKind,
  TrackLink,
  TrackToast,
} from './types';

const importListeners = new Set<(p: ImportProgress) => void>();

/** The browser mock: logins succeed at once, links live in memory, Discover shows open titles. */
const TRACKERS: Omit<TrackerInfo, 'loggedIn' | 'username'>[] = [
  {
    tracker: 'anilist',
    name: 'AniList',
    short: 'AL',
    color: '#02A9FF',
    loginKind: 'browser',
    kinds: ['manga', 'anime'],
    configured: true,
    redirect: 'http://127.0.0.1:47811/callback/anilist',
    setupHint: null,
  },
  {
    tracker: 'myanimelist',
    name: 'MyAnimeList',
    short: 'MAL',
    color: '#2E52A2',
    loginKind: 'browser',
    kinds: ['manga', 'anime'],
    configured: true,
    redirect: 'http://127.0.0.1:47811/callback/mal',
    setupHint: null,
  },
  {
    tracker: 'kitsu',
    name: 'Kitsu',
    short: 'KT',
    color: '#F75239',
    loginKind: 'password',
    kinds: ['manga', 'anime'],
    configured: true,
    redirect: '',
    setupHint: null,
  },
  {
    tracker: 'mangaupdates',
    name: 'MangaUpdates',
    short: 'MU',
    color: '#FF7E1D',
    loginKind: 'password',
    kinds: ['manga'],
    configured: true,
    redirect: '',
    setupHint: null,
  },
  {
    tracker: 'trakt',
    name: 'Trakt',
    short: 'TR',
    color: '#ED1C24',
    loginKind: 'browser',
    kinds: ['tv', 'movie'],
    configured: true,
    redirect: 'http://127.0.0.1:47811/callback/trakt',
    setupHint: null,
  },
  {
    tracker: 'simkl',
    name: 'Simkl',
    short: 'SK',
    color: '#1C1C1E',
    loginKind: 'pin',
    kinds: ['tv', 'movie'],
    configured: true,
    redirect: '',
    setupHint: null,
  },
];
const IDS: Record<TrackerId, number> = {
  myanimelist: 1,
  anilist: 2,
  kitsu: 3,
  mangaupdates: 7,
  simkl: 101,
  trakt: 7701,
};

const logged = new Map<TrackerId, string>([
  ['anilist', 'yorin'],
  ['trakt', 'yorin'],
]);
const links = new Map<string, Map<TrackerId, TrackEntry>>();
/** Mock sync states per `owner:id:tracker` (everything else is synced). */
const states = new Map<string, string>([['media:2:anilist', 'queued']]);
const DAY = 86_400_000;
const entry = (t: TrackerId, title: string, e: Partial<TrackEntry>): TrackEntry => ({
  trackerId: IDS[t],
  remoteId: 1000 + title.length,
  libraryId: 1,
  title,
  progress: 0,
  total: 12,
  status: 1,
  score: 0,
  remoteUrl: 'https://example.org',
  startDate: 0,
  finishDate: 0,
  private: false,
  remoteUpdatedAt: 0,
  ...e,
});
// A few links so the sheet, the chips and the dashboard have something to show in the browser.
links.set(
  'media:1',
  new Map([
    [
      'anilist',
      entry('anilist', 'Caminandes', { progress: 3, total: 3, score: 8, startDate: Date.now() - 9 * DAY }),
    ],
  ]),
);
links.set(
  'media:2',
  new Map([['anilist', entry('anilist', 'Pepper & Carrot', { progress: 5, total: 10, score: 7 })]]),
);
links.set(
  'media:3',
  new Map([['trakt', entry('trakt', 'Open Movie Nights', { progress: 1, total: 1, status: 2 })]]),
);
links.set(
  'manga:1',
  new Map([['anilist', entry('anilist', 'Pepper&Carrot', { progress: 12, total: 38, score: 9 })]]),
);
/** Covers for the dashboard: one real-looking, one that 404s (shows the placeholder). */
const covers: Record<string, string | null> = {
  'media:1': coverUrl('caminandes', 'Caminandes'),
  'media:2': 'https://example.invalid/missing-poster.jpg',
  'media:3': null,
  'manga:1': coverUrl('pepper', 'Pepper&Carrot'),
};
const changed = new Set<() => void>();
const toasts = new Set<(t: TrackToast) => void>();
const logins = new Set<(e: LoginEvent) => void>();
const emit = () => changed.forEach((f) => f());

const info = (t: (typeof TRACKERS)[number]): TrackerInfo => ({
  ...t,
  loggedIn: logged.has(t.tracker),
  username: logged.get(t.tracker) ?? null,
});
const statuses = (kind: TrackKind): Choice[] =>
  (kind === 'manga'
    ? ['Reading', 'Plan to read', 'Completed', 'Rereading', 'Paused', 'Dropped']
    : ['Watching', 'Plan to watch', 'Completed', 'Rewatching', 'On hold', 'Dropped']
  ).map((label, i) => ({ value: [1, 5, 2, 6, 3, 4][i]!, label }));
const scores: Choice[] = Array.from({ length: 11 }, (_, i) => ({ value: i, label: i ? String(i) : '–' }));
const kindOf = (owner: string, id: number): TrackKind =>
  owner === 'manga' ? 'manga' : id === 3 ? 'movie' : id % 3 === 0 ? 'tv' : 'anime';

function title(owner: string, id: number): TitleTracking {
  const kind = kindOf(owner, id);
  const own = links.get(`${owner}:${id}`) ?? new Map();
  const ls: TrackLink[] = [...own].map(([tracker, entry]) => {
    const st = statuses(kind).find((s) => s.value === entry.status);
    return {
      tracker,
      entry,
      statusTitle: st?.label ?? 'Watching',
      progressLabel: entry.total ? `${entry.progress}/${entry.total}` : String(entry.progress),
      scoreLabel: entry.score ? `★${entry.score}` : null,
      state: states.get(`${owner}:${id}:${tracker}`) ?? 'synced',
      error: null,
      failure: null,
      statuses: statuses(kind),
      scores,
    };
  });
  return {
    owner,
    localId: id,
    kind,
    title: [...own.values()][0]?.title ?? 'Mock title',
    links: ls,
    trackers: TRACKERS.filter((t) => t.kinds.includes(kind)).map(info),
    ahead:
      owner === 'media' && id === 1 && own.get('anilist')?.progress === 3
        ? {
            tracker: 'anilist',
            progress: 3,
            message:
              'AniList is ahead: you watched up to episode 3 there. Mark episodes 1–3 as watched here?',
          }
        : null,
    localProgress: 0,
  };
}

/** Mock Discover covers: generated art for most, a dead link (placeholder) or none for the rest. */
const mockCover = (t: string) =>
  t === 'Big Buck Bunny'
    ? 'https://example.invalid/hotlink-refused.jpg'
    : t === 'Tears of Steel'
      ? null
      : coverUrl(t, t);
/** Longer English names for a few, as AniList keeps beside the romaji title (anime and manga only). */
const mockEnglish: Record<string, string> = {
  Sintel: 'Sintel: The Dragon Keeper',
  'Agent 327': 'Agent 327: Operation Barbershop',
  'Cosmos Laundromat': 'Cosmos Laundromat: First Cycle',
  Spring: "Spring: The Shepherd's Song",
};
const card = (t: string, kind: TrackKind, because: string | null = null): DiscoverCard => ({
  title: t,
  englishTitle: kind === 'anime' || kind === 'manga' ? (mockEnglish[t] ?? null) : null,
  cover: mockCover(t),
  year: 2024,
  caption: kind === 'movie' ? 'Movie · 2024' : 'TV · 2024 · 12 eps',
  summary: 'An open title from the mock catalogue.',
  kind,
  card: null,
  query: t,
  url: 'https://example.org',
  because,
});

export const mockTrackingApi: TrackingApi = {
  accounts: async () => TRACKERS.map(info),
  loginStart: async (t, oob) => {
    if (oob) return { url: 'https://trakt.tv/oauth/authorize?redirect_uri=oob', userCode: null };
    // The Simkl device login finishes by itself; browser logins wait for a pasted code (as when the browser can't come back).
    if (t === 'simkl')
      setTimeout(() => {
        logged.set(t, 'yorin');
        logins.forEach((f) => f({ tracker: t, ok: true, error: null, username: 'yorin' }));
        emit();
      }, 8000);
    return t === 'simkl'
      ? { url: 'https://simkl.com/pin?user_code=AB12-CD34', userCode: 'AB12-CD34' }
      : { url: 'https://example.org/login', userCode: null };
  },
  loginPaste: async (t) => {
    logged.set(t, 'yorin');
    emit();
  },
  loginCancel: async () => {},
  loginPassword: async (t, u) => {
    logged.set(t, u);
    emit();
  },
  logout: async (t) => {
    logged.delete(t);
    emit();
  },
  get: async (o, id) => title(o, id),
  pull: async (o, id) => title(o, id),
  search: async (t, kind, q): Promise<SearchHit[]> =>
    [q || 'Pepper&Carrot', `${q || 'Pepper&Carrot'} (2nd season)`].map((name, i) => ({
      trackerId: IDS[t],
      remoteId: 100 + i,
      title: name,
      coverUrl: null,
      summary: null,
      format: kind === 'manga' ? 'Manga' : 'TV',
      year: 2020 + i,
      total: 12,
      status: 'Finished',
      url: 'https://example.org',
      ids: [],
    })),
  bind: async (o, id, t, hit) => {
    const key = `${o}:${id}`;
    const m = links.get(key) ?? new Map();
    m.set(t, {
      trackerId: IDS[t],
      remoteId: hit.remoteId,
      libraryId: 1,
      title: hit.title,
      progress: 0,
      total: hit.total,
      status: 5,
      score: 0,
      remoteUrl: hit.url,
      startDate: 0,
      finishDate: 0,
      private: false,
      remoteUpdatedAt: 0,
    });
    links.set(key, m);
    emit();
    return title(o, id);
  },
  update: async (o, id, entry) => {
    const t = (Object.keys(IDS) as TrackerId[]).find((k) => IDS[k] === entry.trackerId)!;
    links.get(`${o}:${id}`)?.set(t, entry);
    emit();
    return title(o, id);
  },
  unbind: async (o, id, t) => {
    links.get(`${o}:${id}`)?.delete(t);
    emit();
    return title(o, id);
  },
  undo: async () => true,
  retry: async (o, id) => title(o, id),
  retryAll: async () => {},
  catchUp: async () => 0,
  importLibrary: async (t) => ({ tracker: t, matched: 3, unmatched: ['Nothing Found Here'], listOnly: 12 }),
  importPreview: async () => ({
    items: [
      ['manga', 'Reading', 'Frieren: Beyond Journey’s End', 120],
      ['manga', 'Plan to read', 'Dandadan', 0],
      ['manga', 'Completed', 'Nothing Found Here', 50],
      ['anime', 'Watching', 'Frieren', 12],
      ['anime', 'Completed', 'Cowboy Bebop', 26],
      ['movie', 'Completed', 'Dune: Part Two', 1],
      ['tv', 'Watching', 'Severance', 1005],
    ].map(([kind, bucket, title, progress], i) => ({
      key: `${kind}:mock:${i}`,
      kind: kind as TrackKind,
      bucket: bucket as string,
      title: title as string,
      names: [title as string],
      coverUrl: null,
      progress: progress as number,
      ids: [],
      links: [],
    })),
    failed: [],
  }),
  importRun: async (items) => {
    const out = [];
    for (const [n, i] of items.entries()) {
      await new Promise((r) => setTimeout(r, 150));
      importListeners.forEach((f) => f({ done: n + 1, total: items.length, title: i.title }));
      out.push({
        key: i.key,
        title: i.title,
        kind: i.kind,
        outcome: i.title.startsWith('Nothing')
          ? ('notFound' as const)
          : n % 3
            ? ('added' as const)
            : ('linked' as const),
        owner: null,
        localId: null,
      });
    }
    return out;
  },
  onImportProgress: async (fn) => {
    importListeners.add(fn);
    return () => importListeners.delete(fn);
  },
  dashboard: async () => ({
    items: [...links].map(([key, m]) => {
      const [owner, id] = key.split(':');
      const t = title(owner!, Number(id));
      return {
        owner: owner!,
        localId: Number(id),
        kind: t.kind,
        title: [...m.values()][0]?.title ?? 'Title',
        cover: covers[key] ?? null,
        inLibrary: true,
        links: t.links,
        localProgress: 0,
        localLabel: t.kind === 'manga' ? 'Ch. 9' : t.kind === 'movie' ? 'Watched' : 'E2',
        behindBy: key === 'media:1' ? 1 : 0,
        lastActivity: Date.now(),
      };
    }),
    trackers: TRACKERS.map(info),
    queued: 1,
    failed: 0,
    activity: Array.from({ length: 56 }, (_, i) => [
      Date.now() - (55 - i) * 86_400_000,
      (i * 7) % 5,
      (i * 3) % 4,
    ]),
  }),
  discoverRows: async (mode) => {
    const kind: TrackKind = mode === 'manga' ? 'manga' : mode === 'anime' ? 'anime' : 'movie';
    const names = [
      'Pepper&Carrot',
      'Sintel',
      'Big Buck Bunny',
      'Tears of Steel',
      'Spring',
      'Agent 327',
      'Cosmos Laundromat',
    ];
    return [
      { id: 'trending', title: 'Trending now', caption: 'Mock', items: names.map((n) => card(n, kind)) },
      {
        id: 'top',
        title: 'All-time favourites',
        caption: 'Mock',
        items: [...names].reverse().map((n) => card(n, kind)),
      },
    ];
  },
  schedule: async (from) =>
    ['Spring', 'Sintel', 'Agent 327'].flatMap((n, i) =>
      [0, 1, 2, 3, 4, 5, 6].map((d) => ({
        at: from + d * 86_400_000 + (9 + i * 4) * 3_600_000,
        episode: d + 1,
        item: card(n, 'anime'),
      })),
    ),
  because: async (mode) =>
    ['Spring', 'Agent 327'].map((n) => card(n, mode === 'manga' ? 'manga' : 'anime', 'Sintel')),
  trending: async (mode, page) => {
    const names = ['Sintel', 'Spring', 'Agent 327', 'Cosmos Laundromat', 'Pepper&Carrot', 'Big Buck Bunny'];
    if (page > 3) return [];
    return names.map((n) => card(page > 1 ? `${n} ${page}` : n, mode === 'manga' ? 'manga' : 'anime'));
  },
  tmdbKeySet: async () => false,
  setTmdbKey: async () => {},
  // Made-up English titles for two of the mock library's series, so the switch shows something in the browser.
  titleAliases: async () => [
    { titleKey: 'caminandes', kind: 'anime', english: 'Caminandes: Llama Drama' },
    { titleKey: 'lanternfall station', kind: 'manga', english: 'The Lantern Station' },
  ],
  refreshTitleAliases: async () => {},
  onTitleAliases: async () => () => {},
  onChanged: async (fn) => (changed.add(fn), () => changed.delete(fn)),
  onToast: async (fn) => (toasts.add(fn), () => toasts.delete(fn)),
  onLogin: async (fn) => (logins.add(fn), () => logins.delete(fn)),
};
