import type { MangaApi } from './api';
import { coverUrl, pageUrl } from './covers';
import type {
  ApiError,
  BackupPreview,
  BrowsePage,
  Category,
  Chapter,
  ExtensionInfo,
  ExtensionSource,
  FilterList,
  HistoryEntry,
  LibraryEntry,
  LibraryUpdateProgress,
  MangaCard,
  MangaDetails,
  ReaderChapterInfo,
  Repo,
  SourceInfo,
  UpdateEntry,
} from './types';

/**
 * The browser implementation of `MangaApi`: an invented, original catalogue held in memory so every action
 * visibly works (favourites, read state, categories, repos, the update job, backups). Nothing touches the
 * network. Titles, authors and descriptions are made up; covers are generated SVGs.
 */

const DAY = 86_400_000;
const HOUR = 3_600_000;
const T0 = Date.now();
const wait = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
const latency = (min = 90, spread = 220) => wait(min + Math.random() * spread);
const fail = (e: ApiError): never => {
  throw e;
};

function rng(seed: number) {
  let s = Math.abs(Math.floor(seed)) % 2147483647 || 1;
  return () => {
    s = (s * 48271) % 2147483647;
    return s / 2147483647;
  };
}

function hash(str: string): number {
  let h = 2166136261;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return Math.abs(h);
}

const slug = (s: string) =>
  s
    .toLowerCase()
    .normalize('NFD')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-|-$/g, '');

function iconUrl(letter: string, hue: number): string {
  const svg =
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="hsl(${hue} 55% 46%)"/>` +
    `<text x="32" y="43" text-anchor="middle" font-family="Outfit, system-ui, sans-serif" font-size="30" font-weight="800" fill="#fff">${letter}</text></svg>`;
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
}

// ── Repos and extensions ────────────────────────────────────────────────────────────────────────────────

const EXAMPLE_REPO_URL = 'https://example.com/index.json';
const KUMO = 'https://kumo-extensions.example/repo/index.json';
const COMMUNITY = 'https://community.example.org/yorin/index.json';

type ExtDef = Omit<ExtensionInfo, 'installed' | 'installedVersion' | 'hasUpdate' | 'broken' | 'repoUrl'>;

const SRC = {
  local: '0',
  moonleaf: '4871203394512287041',
  atlas: '6120558790013345312',
  kurofune: '2290017744560012238',
  paginasEs: '5004433221100998877',
  paginasPt: '5004433221100998878',
  lecture: '3317742290011223344',
  nightfall: '8801234455667788990',
  hanabi: '1209384756473829101',
  lantern: '7712093845512093846',
  paperboat: '6600118822334455667',
} as const;

const ext = (
  pkg: string,
  name: string,
  lang: string,
  versionCode: number,
  sources: ExtensionSource[],
  nsfw = false,
): ExtDef => ({
  pkg,
  name,
  lang,
  nsfw,
  versionCode,
  versionName: `1.${versionCode}.${versionCode % 3}`,
  iconUrl: iconUrl(name[0]!, hash(pkg) % 360),
  sources,
});

const repoCatalog: Record<string, { name: string; exts: ExtDef[] }> = {
  [KUMO]: {
    name: 'Kumo Extensions',
    exts: [
      ext('app.yorin.ext.en.moonleaf', 'Moonleaf Comics', 'en', 14, [
        { id: SRC.moonleaf, name: 'Moonleaf Comics', lang: 'en', baseUrl: 'https://moonleaf.example' },
      ]),
      ext('app.yorin.ext.en.atlas', 'Atlas Scans', 'en', 5, [
        { id: SRC.atlas, name: 'Atlas Scans', lang: 'en', baseUrl: 'https://atlas-scans.example' },
      ]),
      ext('app.yorin.ext.ja.kurofune', 'Kurofune', 'ja', 7, [
        { id: SRC.kurofune, name: 'Kurofune', lang: 'ja', baseUrl: 'https://kurofune.example' },
      ]),
      ext(
        'app.yorin.ext.en.nightfall',
        'Nightfall Archive',
        'en',
        3,
        [{ id: SRC.nightfall, name: 'Nightfall Archive', lang: 'en', baseUrl: 'https://nightfall.example' }],
        true,
      ),
    ],
  },
  [COMMUNITY]: {
    name: 'Community Mirror',
    exts: [
      ext('app.yorin.ext.all.paginas', 'Páginas', 'all', 3, [
        { id: SRC.paginasEs, name: 'Páginas', lang: 'es', baseUrl: 'https://paginas.example' },
        { id: SRC.paginasPt, name: 'Páginas', lang: 'pt-BR', baseUrl: 'https://paginas.example/br' },
      ]),
      ext('app.yorin.ext.fr.lecturelibre', 'Lecture Libre', 'fr', 2, [
        { id: SRC.lecture, name: 'Lecture Libre', lang: 'fr', baseUrl: 'https://lecture-libre.example' },
      ]),
      ext('app.yorin.ext.ko.hanabi', 'Hanabi Reader', 'ko', 4, [
        { id: SRC.hanabi, name: 'Hanabi Reader', lang: 'ko', baseUrl: 'https://hanabi.example' },
      ]),
    ],
  },
  [EXAMPLE_REPO_URL]: {
    name: 'Example Extensions',
    exts: [
      ext('app.yorin.ext.en.lanternlight', 'Lanternlight', 'en', 1, [
        { id: SRC.lantern, name: 'Lanternlight', lang: 'en', baseUrl: 'https://lanternlight.example' },
      ]),
      ext('app.yorin.ext.en.paperboat', 'Paperboat Scans', 'en', 2, [
        { id: SRC.paperboat, name: 'Paperboat Scans', lang: 'en', baseUrl: 'https://paperboat.example' },
      ]),
    ],
  },
};

let repos: Repo[] = [
  { url: KUMO, name: 'Kumo Extensions', extensionCount: 4, addedAt: T0 - 62 * DAY },
  { url: COMMUNITY, name: 'Community Mirror', extensionCount: 3, addedAt: T0 - 19 * DAY },
];

/** Installed packages: version and repo they came from, and why one can't run. */
const installed = new Map<string, { versionCode: number; repoUrl: string; broken: string | null }>([
  ['app.yorin.ext.en.moonleaf', { versionCode: 14, repoUrl: KUMO, broken: null }],
  ['app.yorin.ext.en.atlas', { versionCode: 3, repoUrl: KUMO, broken: null }],
  ['app.yorin.ext.ja.kurofune', { versionCode: 7, repoUrl: KUMO, broken: null }],
  ['app.yorin.ext.all.paginas', { versionCode: 3, repoUrl: COMMUNITY, broken: null }],
  [
    'app.yorin.ext.fr.lecturelibre',
    {
      versionCode: 2,
      repoUrl: COMMUNITY,
      broken: "The script changed since it was installed and no longer matches the repo's hash.",
    },
  ],
]);

function allExtDefs(): { def: ExtDef; repoUrl: string }[] {
  return Object.entries(repoCatalog).flatMap(([repoUrl, r]) => r.exts.map((def) => ({ def, repoUrl })));
}

function extensionList(): ExtensionInfo[] {
  const added = new Set(repos.map((r) => r.url));
  const out: ExtensionInfo[] = [];
  for (const { def, repoUrl } of allExtDefs()) {
    const inst = installed.get(def.pkg);
    if (!added.has(repoUrl) && !inst) continue;
    out.push({
      ...def,
      sources: def.sources.map((s) => ({ ...s })),
      repoUrl,
      installed: !!inst,
      installedVersion: inst?.versionCode ?? null,
      hasUpdate: !!inst && added.has(repoUrl) && def.versionCode > inst.versionCode,
      broken: inst?.broken ?? null,
    });
  }
  return out;
}

function sourceList(): SourceInfo[] {
  const out: SourceInfo[] = [
    {
      id: SRC.local,
      name: 'Local',
      lang: 'other',
      baseUrl: '',
      supportsLatest: true,
      pkg: 'local',
      iconUrl: null,
      nsfw: false,
      isLocal: true,
    },
  ];
  for (const { def } of allExtDefs()) {
    const inst = installed.get(def.pkg);
    if (!inst || inst.broken) continue;
    for (const s of def.sources) {
      out.push({
        id: s.id,
        name: s.name,
        lang: s.lang,
        baseUrl: s.baseUrl,
        supportsLatest: s.id !== SRC.kurofune,
        pkg: def.pkg,
        iconUrl: def.iconUrl,
        nsfw: def.nsfw,
        isLocal: false,
      });
    }
  }
  // The sample Suwayomi server's sources (`createMockSuwayomiApi`): listed under the server, browsable like any.
  for (const [id, name, lang, nsfw] of [
    ['1442498500541954510', 'Archive Scans', 'fr', true],
    ['1442498500541954511', 'Sample Comics', 'en', false],
  ] as const) {
    out.push({
      id,
      name,
      lang,
      baseUrl: 'http://192.168.1.20:4567',
      supportsLatest: true,
      pkg: `suwayomi:${id}`,
      iconUrl: null,
      nsfw,
      isLocal: false,
      serverId: '1205204917553230240',
      serverName: 'Home server',
    });
  }
  return out;
}

const sourceName = (id: string) =>
  id === SRC.local
    ? 'Local'
    : (allExtDefs()
        .flatMap((e) => e.def.sources)
        .find((s) => s.id === id)?.name ?? 'Unknown source');

// ── Catalogue ───────────────────────────────────────────────────────────────────────────────────────────

/** Original titles and invented authors (no real works). Some authors repeat, for Relations. */
const BASE: [title: string, author: string][] = [
  ['Lanternfall Station', 'Aoi Tsukimura'],
  ["The Clockmaker's Second Apprentice", 'Haru Wendel'],
  ['Saltwind Ledger', 'Mira Okonkwo'],
  ['Nine Bells Under Kessa', 'Ren Fujisaki'],
  ['Moth and Meridian', 'Sora Lindqvist'],
  ['Paper Crane Protocol', 'Ilse Marrow'],
  ['The Last Ferry to Ombra', 'Aoi Tsukimura'],
  ['Hollowpine Academy for Wayward Mages', 'Kaito Brenn'],
  ['Static Bloom', 'Yuna Halloway'],
  ['A Kitchen at the End of the Rail', 'Tomas Ekwueme'],
  ['Ashgrove Night Market', 'Nao Serrano'],
  ['The Cartographer Who Drew Rain', 'Emi Karasu'],
  ['Velvet Circuit', 'Juniper Vale'],
  ['Fourteen Snows in Arlen', 'Haru Wendel'],
  ['Swordsmith of the Tidal Shrine', 'Ren Fujisaki'],
  ['Borrowed Wings', 'Mira Okonkwo'],
  ['Glass Orchard', 'Sora Lindqvist'],
  ['Rust & Riverlight', 'Kaito Brenn'],
  ['The Quiet Floor of Tower Six', 'Aoi Tsukimura'],
  ['Ember Courier', 'Yuna Halloway'],
  ['A Lighthouse for Ghosts', 'Emi Karasu'],
  ['Marrow Street Detectives', 'Ilse Marrow'],
  ['Inkbound', 'Juniper Vale'],
  ['The Fox Who Kept Accounts', 'Nao Serrano'],
  ['Dawnward Expedition', 'Tomas Ekwueme'],
  ['Small Gods of the Laundromat', 'Haru Wendel'],
  ['Copper Moon Couriers', 'Ren Fujisaki'],
  ['Seventeen Ways to Leave Vellmoor', 'Mira Okonkwo'],
  ['Night Shift at the Star Archive', 'Aoi Tsukimura'],
  ['Thornveil', 'Kaito Brenn'],
  ["Wanderer's Almanac", 'Sora Lindqvist'],
  ['The Lamplit Duel', 'Yuna Halloway'],
  ['Starling Garage', 'Juniper Vale'],
  ['Under the Persimmon Tree', 'Emi Karasu'],
  ['Midnight Proofing', 'Nao Serrano'],
  ['Gearheart Pilgrims', 'Tomas Ekwueme'],
  ['Second Sun Over Halden', 'Ilse Marrow'],
  ['Tidewater Requiem', 'Ren Fujisaki'],
  ['Sketchbook, Volume Zero', 'Mika Sato'],
  ['Weekend Zine Collection', 'Mika Sato'],
  ['Cinder & Sable', 'Haru Wendel'],
  ['Orchid Signal', 'Sora Lindqvist'],
  ["The Monster Under Kei's Desk", 'Aoi Tsukimura'],
  ['Willowmere Postmasters', 'Mira Okonkwo'],
  ['Hush of the Eleventh Floor', 'Kaito Brenn'],
  ['Driftglass', 'Juniper Vale'],
  ['A Year of Borrowed Mornings', 'Emi Karasu'],
  ['The Silver Pickpocket of Lune', 'Nao Serrano'],
];

const ADJ = [
  'Hollow',
  'Velvet',
  'Crimson',
  'Silent',
  'Paper',
  'Gilded',
  'Northern',
  'Lantern',
  'Salt',
  'Ivory',
  'Last',
  'Winter',
];
const NOUN = [
  'Harbor',
  'Comet',
  'Garden',
  'Courier',
  'Oath',
  'Atlas',
  'Archive',
  'Tide',
  'Kingdom',
  'Signal',
  'Parade',
  'Hearth',
];

const HOOKS = [
  'When the last train stops running, a night-shift clerk inherits a station that only ghosts still use.',
  'A disgraced mapmaker takes one last commission: chart a city that rearranges itself every full moon.',
  'Two rival bakers share a single oven, a cramped shop, and an accidental talent for summoning.',
  'An apprentice who cannot cast a single spell is placed in charge of the academy’s most dangerous library.',
  'A courier who never reads the letters she carries finally opens one, and it is addressed to her.',
  'On an island where it always rains, a girl starts collecting the stories people forget.',
  'A retired swordsman opens a tea house, and trouble keeps ordering the house blend.',
  'The detective agency on Marrow Street takes any case, as long as it can be solved before dawn.',
  'A small-town mechanic repairs a robot that insists it came from next week.',
  'Five strangers inherit a lighthouse together, along with its very particular keeper.',
  'A shy illustrator moves into a share house where every neighbour is quietly a minor god.',
  'An expedition sets out to find where the sun goes at night, and the journey takes longer than planned.',
];
const FOLLOW = [
  'Gentle, funny and full of good food.',
  'Each chapter is a small, self-contained mystery.',
  'The art gets lusher with every volume.',
  'A slow-burn story about found family.',
  'Expect quiet moments, then very loud ones.',
  'Equal parts adventure and comfort read.',
  'It starts small and keeps widening.',
  'A love letter to old maps and late nights.',
];
const GENRES = [
  'Adventure',
  'Fantasy',
  'Slice of Life',
  'Mystery',
  'Romance',
  'Comedy',
  'Drama',
  'Sci-Fi',
  'Action',
  'Supernatural',
  'Historical',
  'Cooking',
  'Sports',
  'Horror',
];

const SCANLATORS = ['Night Owl Scans', 'Paper Lantern TL', 'Kumo Collective', 'Quiet Hours'];
const SUBTITLES = [
  'The First Lantern',
  'Rain on the Platform',
  'An Honest Map',
  'Tea for Three',
  'The Long Way Round',
  'What the Tide Left',
  'Small Hours',
  'A Door Without a House',
  'Borrowed Light',
  'The Night Market',
  'Second Helpings',
  'Under New Management',
];

type Rec = {
  d: MangaDetails;
  chapters: Chapter[] | null;
  seed: number;
  /** The author the source "returns" on refresh. */
  author: string | null;
  /** The reading plan for generated chapters: how many read, which partially. */
  plan: { total: number; read: number; partial: boolean; ongoing: boolean };
};

const recs = new Map<number, Rec>();
const byKey = new Map<string, number>();
let nextMangaId = 1;
let nextChapterId = 1;
const history = new Map<number, number>();
const pageBookmarks = new Map<number, number[]>();

let categories: Category[] = [
  { id: 1, name: 'Reading', sort: 0, flags: 0 },
  { id: 2, name: 'Plan to read', sort: 1, flags: 0 },
  { id: 3, name: 'On hold', sort: 2, flags: 0 },
  { id: 4, name: 'Completed', sort: 3, flags: 0 },
];
let nextCategoryId = 5;

function baseSource(i: number): string {
  if (i === 38 || i === 39 || i >= 46) return SRC.local;
  return [SRC.moonleaf, SRC.moonleaf, SRC.atlas, SRC.kurofune, SRC.paginasEs, SRC.moonleaf][i % 6]!;
}

function describe(seed: number): string {
  const r = rng(seed);
  return `${HOOKS[Math.floor(r() * HOOKS.length)]} ${FOLLOW[Math.floor(r() * FOLLOW.length)]}`;
}

function genresFor(seed: number): string[] {
  const r = rng(seed + 7);
  const out = new Set<string>();
  while (out.size < 3) out.add(GENRES[Math.floor(r() * GENRES.length)]!);
  return [...out];
}

function createRec(
  sourceId: string,
  title: string,
  author: string | null,
  opts: Partial<Rec['plan']> & { initialized?: boolean; inLibrary?: boolean; categoryIds?: number[] } = {},
): Rec {
  const url = `/title/${slug(title)}`;
  const key = `${sourceId}${url}`;
  const existing = byKey.get(key);
  if (existing) return recs.get(existing)!;
  const id = nextMangaId++;
  const seed = hash(key);
  const r = rng(seed);
  const total = opts.total ?? 12 + Math.floor(r() * 150);
  const ongoing = opts.ongoing ?? r() < 0.7;
  const status = ongoing ? (r() < 0.12 ? 6 : 1) : r() < 0.7 ? 2 : 4;
  const initialized = opts.initialized ?? false;
  const local = sourceId === SRC.local;
  const d: MangaDetails = {
    id,
    sourceId,
    sourceName: sourceName(sourceId),
    url,
    webUrl: local ? null : `https://${slug(sourceName(sourceId))}.example${url}`,
    title,
    author: initialized ? author : null,
    artist: initialized ? (r() < 0.3 ? 'Studio Hakumei' : author) : null,
    description: initialized ? describe(seed) : null,
    genres: initialized ? genresFor(seed) : [],
    status: initialized ? status : 0,
    thumbnailUrl: coverUrl(String(seed), title),
    inLibrary: opts.inLibrary ?? false,
    categoryIds: opts.categoryIds ?? [],
    initialized,
    lastUpdate: null,
    dateAdded: null,
  };
  const rec: Rec = {
    d,
    chapters: null,
    seed,
    author,
    plan: { total, read: opts.read ?? 0, partial: opts.partial ?? false, ongoing },
  };
  recs.set(id, rec);
  byKey.set(key, id);
  return rec;
}

function buildChapters(rec: Rec) {
  const r = rng(rec.seed + 3);
  const { total, read, partial, ongoing } = rec.plan;
  const newest = ongoing
    ? T0 - Math.floor(r() * 9 * DAY) - 2 * HOUR
    : T0 - (180 + Math.floor(r() * 400)) * DAY;
  const local = rec.d.sourceId === SRC.local;
  const added = rec.d.dateAdded ?? T0;
  const two = total > 60;
  const out: Chapter[] = [];
  for (let n = 1; n <= total; n++) {
    const upload = newest - (total - n) * (7 * DAY + Math.floor(r() * 2 * DAY));
    const isPartial = partial && n === read + 1;
    out.push({
      id: nextChapterId++,
      mangaId: rec.d.id,
      url: `${rec.d.url}/chapter-${n}`,
      name: n % 5 === 0 ? `Chapter ${n}: ${SUBTITLES[n % SUBTITLES.length]}` : `Chapter ${n}`,
      scanlator: local ? null : two && n > total * 0.55 ? SCANLATORS[1]! : SCANLATORS[0]!,
      read: n <= read,
      bookmark: r() < 0.035,
      lastPageRead: isPartial ? 11 : 0,
      pagesLeft: isPartial ? 8 : 0,
      chapterNumber: n,
      sourceOrder: total - n,
      dateUpload: upload,
      dateFetch: Math.max(upload + HOUR, added),
    });
  }
  out.sort((a, b) => a.sourceOrder - b.sourceOrder);
  rec.chapters = out;
  rec.d.lastUpdate = out[0]?.dateFetch ?? null;
}

function chaptersOf(rec: Rec): Chapter[] {
  if (!rec.chapters) buildChapters(rec);
  return rec.chapters!;
}

// The library: the first 40 titles, spread over sources and categories, with varied progress.
BASE.forEach(([title, author], i) => {
  const r = rng(i * 977 + 13);
  const inLibrary = i < 40;
  const slot = i % 10;
  const categoryIds = !inLibrary
    ? []
    : slot <= 4
      ? [1]
      : slot <= 6
        ? [2]
        : slot === 7
          ? [3]
          : slot === 8
            ? [4]
            : [];
  if (i === 3) categoryIds.push(3);
  const total = 10 + Math.floor(r() * 170);
  const completed = categoryIds.includes(4);
  const read = completed
    ? total
    : categoryIds.includes(2)
      ? 0
      : categoryIds.includes(1)
        ? Math.floor(total * (0.25 + r() * 0.7))
        : Math.floor(total * r() * 0.6);
  const rec = createRec(baseSource(i), title, author, {
    total,
    read,
    partial: categoryIds.includes(1) && i % 3 === 0,
    ongoing: !completed && r() < 0.8,
    initialized: inLibrary,
    inLibrary,
    categoryIds,
  });
  if (inLibrary) {
    rec.d.dateAdded = T0 - (12 + Math.floor(r() * 400)) * DAY;
    buildChapters(rec);
    // History: the last chapter or two read, recent for what you're reading.
    const reading = categoryIds.includes(1);
    if (read > 0 && (reading || r() < 0.4)) {
      const chs = chaptersOf(rec);
      const when = reading ? T0 - Math.floor(r() * 12 * DAY) - 20 * 60_000 : T0 - (20 + r() * 60) * DAY;
      const last = chs.find((c) => c.chapterNumber === read)!;
      history.set(last.id, when);
      const prev = chs.find((c) => c.chapterNumber === read - 1);
      if (prev && r() < 0.6) history.set(prev.id, when - (1 + r() * 30) * HOUR);
      const partialCh = chs.find((c) => c.lastPageRead > 0);
      if (partialCh) history.set(partialCh.id, when + 40 * 60_000);
    }
  }
});

/** A source's catalogue: its base titles, then generated ones for paging. 5 pages of 24. */
const catalogues = new Map<string, number[]>();
function catalogue(sourceId: string): number[] {
  let ids = catalogues.get(sourceId);
  if (ids) return ids;
  ids = [];
  BASE.forEach(([title, author], i) => {
    if (baseSource(i) === sourceId) ids!.push(createRec(sourceId, title, author).d.id);
  });
  const r = rng(hash(sourceId));
  let k = 0;
  while (ids.length < 120) {
    const t = `${ADJ[Math.floor(r() * ADJ.length)]} ${NOUN[Math.floor(r() * NOUN.length)]}${k % 4 === 3 ? ` ${['II', 'Zero', 'Diaries', 'Tales'][k % 4]}` : ''}`;
    k++;
    const rec = createRec(sourceId, t, BASE[Math.floor(r() * BASE.length)]![1]);
    if (!ids.includes(rec.d.id)) ids.push(rec.d.id);
  }
  catalogues.set(sourceId, ids);
  return ids;
}

const card = (id: number): MangaCard => {
  const d = recs.get(id)!.d;
  return {
    id,
    sourceId: d.sourceId,
    url: d.url,
    title: d.title,
    thumbnailUrl: d.thumbnailUrl,
    inLibrary: d.inLibrary,
  };
};

const PER_PAGE = 24;
function pageOf(ids: number[], page: number): BrowsePage {
  const start = (page - 1) * PER_PAGE;
  return { mangas: ids.slice(start, start + PER_PAGE).map(card), hasNextPage: start + PER_PAGE < ids.length };
}

let atlasCleared = false;
function guardSource(sourceId: string) {
  if (sourceId === SRC.atlas && !atlasCleared) {
    fail({
      kind: 'Challenge',
      message: { host: 'atlas-scans.example', url: 'https://atlas-scans.example/' },
    });
  }
  if (!sourceList().some((s) => s.id === sourceId)) {
    fail({ kind: 'NotFound', message: 'This source is not installed.' });
  }
}

const sampleFilters = (): FilterList => [
  { type: 'header', name: 'The text search ignores these on this site' },
  { type: 'select', name: 'Type', values: ['Any', 'Manga', 'Manhwa', 'Manhua', 'One-shot'], state: 0 },
  {
    type: 'sort',
    name: 'Order by',
    values: ['Popularity', 'Latest update', 'Title', 'Rating'],
    state: { index: 0, ascending: false },
  },
  { type: 'separator', name: '' },
  { type: 'text', name: 'Author', state: '' },
  { type: 'checkbox', name: 'Completed only', state: false },
  {
    type: 'group',
    name: 'Genres',
    state: GENRES.map((g) => ({ type: 'tristate', name: g, state: 0 })),
  },
  {
    type: 'group',
    name: 'Content',
    state: ['Hide adult titles', 'Colour only', 'Has an anime'].map((n, i) => ({
      type: 'checkbox',
      name: n,
      state: i === 0,
    })),
  },
];

// ── Library ─────────────────────────────────────────────────────────────────────────────────────────────

function entryOf(rec: Rec): LibraryEntry {
  const chs = chaptersOf(rec);
  let lastRead = 0;
  for (const c of chs) lastRead = Math.max(lastRead, history.get(c.id) ?? 0);
  return {
    id: rec.d.id,
    sourceId: rec.d.sourceId,
    sourceName: rec.d.sourceName,
    title: rec.d.title,
    author: rec.d.author,
    thumbnailUrl: rec.d.thumbnailUrl,
    status: rec.d.status,
    unread: chs.filter((c) => !c.read).length,
    readCount: chs.filter((c) => c.read).length,
    bookmarks: chs.filter((c) => c.bookmark).length,
    total: chs.length,
    lastRead,
    latestFetch: chs.reduce((m, c) => Math.max(m, c.dateFetch), 0),
    dateAdded: rec.d.dateAdded ?? 0,
    lastUpdate: rec.d.lastUpdate ?? 0,
    categoryIds: [...rec.d.categoryIds],
    genres: [...rec.d.genres],
    // AniList numbering (2 completed, 1 reading): finished titles are completed on a tracker, a few being read too.
    tracks: rec.d.categoryIds.includes(4)
      ? [{ syncId: 2, status: 2 }]
      : rec.d.categoryIds.includes(1) && rec.seed % 2 === 0
        ? [{ syncId: 2, status: 1 }]
        : [],
  };
}

function chapterById(id: number): { rec: Rec; ch: Chapter } | null {
  for (const rec of recs.values()) {
    const ch = rec.chapters?.find((c) => c.id === id);
    if (ch) return { rec, ch };
  }
  return null;
}

const changed = new Set<() => void>();
const updateListeners = new Set<(p: LibraryUpdateProgress) => void>();
function emitChanged() {
  for (const l of changed) l();
}

let progress: LibraryUpdateProgress = {
  running: false,
  done: 0,
  total: 0,
  current: null,
  newChapters: 0,
  skipped: 0,
  errors: [],
  finishedAt: T0 - 5 * HOUR,
};
/** Update schedules set in the preview ("Update frequency"), by manga id. */
const schedules = new Map<number, number>();
const snapshotProgress = (): LibraryUpdateProgress => ({
  ...progress,
  errors: progress.errors.map((e) => ({ ...e })),
});
function emitProgress() {
  const p = snapshotProgress();
  for (const l of updateListeners) l(p);
}

function addNewChapter(rec: Rec) {
  const chs = chaptersOf(rec);
  const top = chs[0];
  const n = (top?.chapterNumber ?? 0) + 1;
  for (const c of chs) c.sourceOrder += 1;
  const now = Date.now();
  chs.unshift({
    id: nextChapterId++,
    mangaId: rec.d.id,
    url: `${rec.d.url}/chapter-${n}`,
    name: `Chapter ${n}`,
    scanlator: top?.scanlator ?? null,
    read: false,
    bookmark: false,
    lastPageRead: 0,
    pagesLeft: 0,
    chapterNumber: n,
    sourceOrder: 0,
    dateUpload: now - 2 * HOUR,
    dateFetch: now,
  });
  rec.d.lastUpdate = now;
}

function readerInfo(rec: Rec, ch: Chapter): ReaderChapterInfo {
  return {
    id: String(ch.id),
    mangaId: String(rec.d.id),
    mangaTitle: rec.d.title,
    name: ch.name,
    number: ch.chapterNumber,
    scanlator: ch.scanlator,
    lastPageRead: ch.lastPageRead,
    read: ch.read,
    bookmarks: [...(pageBookmarks.get(ch.id) ?? [])],
  };
}

function backupPreview(): BackupPreview {
  return {
    mangas: 214,
    libraryMangas: 186,
    chapters: 15873,
    categories: 6,
    history: 1402,
    tracks: 97,
    sources: 9,
    anime: 38,
    episodes: 911,
    appId: 'app.yorin',
  };
}

function fileTitle(path: string): string {
  const name = path.split(/[\\/]/).filter(Boolean).pop() ?? path;
  return name
    .replace(/\.(cbz|zip)$/i, '')
    .replace(/[_-]+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

// ── The API ─────────────────────────────────────────────────────────────────────────────────────────────

export const mockApi: MangaApi = {
  async repos() {
    await latency();
    return repos.map((r) => ({ ...r }));
  },
  async addRepo(url) {
    await latency(400, 500);
    let parsed: URL;
    try {
      parsed = new URL(url);
    } catch {
      return fail({ kind: 'Source', message: 'That is not a valid URL.' });
    }
    if (repos.some((r) => r.url === url))
      return fail({ kind: 'Source', message: 'This repo is already added.' });
    const known = repoCatalog[url];
    if (!known) {
      return fail({
        kind: 'Network',
        message: `Could not load an extension index from ${parsed.host}.`,
      });
    }
    const repo: Repo = { url, name: known.name, extensionCount: known.exts.length, addedAt: Date.now() };
    repos = [...repos, repo];
    return { ...repo };
  },
  async removeRepo(url) {
    await latency();
    repos = repos.filter((r) => r.url !== url);
  },
  async extensions(refresh) {
    await latency(refresh ? 700 : 120, refresh ? 500 : 200);
    return extensionList();
  },
  async installExtension(pkg, repoUrl) {
    await latency(700, 700);
    const def = repoCatalog[repoUrl]?.exts.find((e) => e.pkg === pkg);
    if (!def) return fail({ kind: 'NotFound', message: 'That extension is no longer in the repo.' });
    installed.set(pkg, { versionCode: def.versionCode, repoUrl, broken: null });
    return extensionList().find((e) => e.pkg === pkg)!;
  },
  async uninstallExtension(pkg) {
    await latency(200, 300);
    installed.delete(pkg);
  },

  async sources() {
    await latency(60, 100);
    return sourceList();
  },
  async popular(sourceId, page) {
    await latency(250, 450);
    guardSource(sourceId);
    if (sourceId === SRC.local) {
      return pageOf(
        [...recs.values()].filter((r) => r.d.sourceId === SRC.local).map((r) => r.d.id),
        page,
      );
    }
    return pageOf(catalogue(sourceId), page);
  },
  async latest(sourceId, page) {
    await latency(250, 450);
    guardSource(sourceId);
    const ids = sourceId === SRC.local ? [] : [...catalogue(sourceId)];
    const r = rng(hash(sourceId) + 99);
    for (let i = ids.length - 1; i > 0; i--) {
      const j = Math.floor(r() * (i + 1));
      [ids[i], ids[j]] = [ids[j]!, ids[i]!];
    }
    return pageOf(ids, page);
  },
  async search(sourceId, page, query, filters) {
    await latency(300, 600);
    guardSource(sourceId);
    if (sourceId === SRC.paginasPt) {
      return fail({ kind: 'Network', message: 'Could not reach paginas.example (the DNS lookup failed).' });
    }
    const q = query.trim().toLowerCase();
    const completedOnly = (filters ?? []).some(
      (f) =>
        typeof f === 'object' &&
        f !== null &&
        (f as { name?: string }).name === 'Completed only' &&
        (f as { state?: unknown }).state === true,
    );
    const pool =
      sourceId === SRC.local
        ? [...recs.values()].filter((r) => r.d.sourceId === SRC.local).map((r) => r.d.id)
        : catalogue(sourceId);
    const ids = pool.filter((id) => {
      const rec = recs.get(id)!;
      if (q && !rec.d.title.toLowerCase().includes(q)) return false;
      if (completedOnly && rec.plan.ongoing) return false;
      return true;
    });
    return pageOf(ids, page);
  },
  async filters(sourceId) {
    await latency(60, 80);
    return sourceId === SRC.local ? [] : sampleFilters();
  },

  async manga(id) {
    await latency(60, 120);
    const rec = recs.get(id) ?? fail({ kind: 'NotFound', message: 'This title is not in the database.' });
    return { ...rec.d, genres: [...rec.d.genres], categoryIds: [...rec.d.categoryIds] };
  },
  async refreshManga(id) {
    await latency(600, 600);
    const rec = recs.get(id) ?? fail({ kind: 'NotFound', message: 'This title is not in the database.' });
    if (rec.d.sourceId === SRC.atlas && !atlasCleared) guardSource(rec.d.sourceId);
    if (!rec.d.initialized) {
      const author = rec.author;
      const r = rng(rec.seed);
      rec.d.author = author;
      rec.d.artist = r() < 0.3 ? 'Studio Hakumei' : author;
      rec.d.description = describe(rec.seed);
      rec.d.genres = genresFor(rec.seed);
      rec.d.status = rec.plan.ongoing ? 1 : 2;
      rec.d.initialized = true;
    }
    if (!rec.chapters) {
      buildChapters(rec);
      return rec.chapters!.length;
    }
    return 0;
  },
  async chapters(mangaId) {
    await latency(60, 120);
    const rec = recs.get(mangaId);
    if (!rec || !rec.chapters) return [];
    return rec.chapters.map((c) => ({ ...c }));
  },
  async setFavorite(mangaId, favorite, categoryIds) {
    await latency(40, 60);
    const rec = recs.get(mangaId) ?? fail({ kind: 'NotFound', message: 'Unknown title.' });
    rec.d.inLibrary = favorite;
    rec.d.categoryIds = favorite ? [...categoryIds] : [];
    rec.d.dateAdded = favorite ? Date.now() : null;
    if (favorite) chaptersOf(rec);
    emitChanged();
  },
  async setChaptersRead(chapterIds, read) {
    await latency(30, 50);
    for (const id of chapterIds) {
      const hit = chapterById(id);
      if (!hit) continue;
      hit.ch.read = read;
      if (!read) {
        hit.ch.lastPageRead = 0;
        hit.ch.pagesLeft = 0;
      }
    }
    emitChanged();
  },
  async setChaptersBookmark(chapterIds, bookmark) {
    await latency(30, 50);
    for (const id of chapterIds) {
      const hit = chapterById(id);
      if (hit) hit.ch.bookmark = bookmark;
    }
    emitChanged();
  },
  async markPreviousRead(chapterId) {
    await latency(30, 50);
    const hit = chapterById(chapterId);
    if (!hit) return;
    for (const c of hit.rec.chapters ?? []) if (c.sourceOrder > hit.ch.sourceOrder) c.read = true;
    emitChanged();
  },

  async library() {
    await latency(60, 120);
    return [...recs.values()].filter((r) => r.d.inLibrary).map(entryOf);
  },
  async searchLibrary(query) {
    await wait(20);
    const terms = query.toLowerCase().split(/\s+/).filter(Boolean);
    if (!terms.length) return [];
    const scored: [number, number][] = [];
    for (const rec of recs.values()) {
      if (!rec.d.inLibrary) continue;
      const d = rec.d;
      let score = 0;
      for (const t of terms) {
        let s = 0;
        if (d.title.toLowerCase().includes(t)) s += d.title.toLowerCase().startsWith(t) ? 5 : 3;
        if (d.author?.toLowerCase().includes(t)) s += 2;
        if (d.artist?.toLowerCase().includes(t)) s += 1;
        if (d.genres.some((g) => g.toLowerCase().includes(t))) s += 1;
        if (d.description?.toLowerCase().includes(t)) s += 0.5;
        if (!s) {
          score = 0;
          break;
        }
        score += s;
      }
      if (score > 0) scored.push([d.id, score]);
    }
    return scored.sort((a, b) => b[1] - a[1]).map(([id]) => id);
  },
  async categories() {
    await latency(30, 60);
    return categories.map((c) => ({ ...c })).sort((a, b) => a.sort - b.sort);
  },
  async createCategory(name) {
    await latency(30, 60);
    const trimmed = name.trim();
    if (!trimmed) return fail({ kind: 'Db', message: 'A category needs a name.' });
    if (categories.some((c) => c.name.toLowerCase() === trimmed.toLowerCase())) {
      return fail({ kind: 'Db', message: `There is already a category called “${trimmed}”.` });
    }
    const cat: Category = { id: nextCategoryId++, name: trimmed, sort: categories.length, flags: 0 };
    categories = [...categories, cat];
    emitChanged();
    return { ...cat };
  },
  async renameCategory(id, name) {
    await latency(30, 60);
    categories = categories.map((c) => (c.id === id ? { ...c, name: name.trim() || c.name } : c));
    emitChanged();
  },
  async deleteCategory(id) {
    await latency(30, 60);
    categories = categories.filter((c) => c.id !== id).map((c, i) => ({ ...c, sort: i }));
    for (const rec of recs.values()) rec.d.categoryIds = rec.d.categoryIds.filter((c) => c !== id);
    emitChanged();
  },
  async reorderCategories(ids) {
    await latency(30, 60);
    categories = ids
      .map((id) => categories.find((c) => c.id === id))
      .filter((c): c is Category => !!c)
      .map((c, i) => ({ ...c, sort: i }));
    emitChanged();
  },
  async setMangaCategories(mangaIds, categoryIds) {
    await latency(30, 60);
    for (const id of mangaIds) {
      const rec = recs.get(id);
      if (rec) rec.d.categoryIds = [...categoryIds];
    }
    emitChanged();
  },
  async removeFromLibrary(mangaIds) {
    await latency(30, 60);
    for (const id of mangaIds) {
      const rec = recs.get(id);
      if (rec) {
        rec.d.inLibrary = false;
        rec.d.categoryIds = [];
      }
    }
    emitChanged();
  },

  async openChapter(mangaId, chapterId) {
    await latency(150, 200);
    const rec = recs.get(mangaId) ?? fail({ kind: 'NotFound', message: 'Unknown title.' });
    const chs = chaptersOf(rec);
    const i = chs.findIndex((c) => c.id === chapterId);
    const ch = chs[i] ?? fail({ kind: 'NotFound', message: 'Unknown chapter.' });
    history.set(ch.id, Date.now());
    const count = 18;
    return {
      chapter: readerInfo(rec, ch),
      pages: Array.from({ length: count }, (_, p) => ({
        index: p,
        src: pageUrl(String(ch.id), p),
        width: 800,
        height: 1200,
      })),
      // Source order: 0 is newest, so the next chapter has a lower index.
      next: chs[i - 1] ? readerInfo(rec, chs[i - 1]!) : null,
      prev: chs[i + 1] ? readerInfo(rec, chs[i + 1]!) : null,
    };
  },
  async saveProgress(chapterId, page, total, read) {
    await wait(10);
    const hit = chapterById(chapterId);
    if (!hit) return;
    hit.ch.lastPageRead = page;
    hit.ch.pagesLeft = Math.max(0, total - page - 1);
    if (read) hit.ch.read = true;
    history.set(chapterId, Date.now());
    emitChanged();
  },
  async setPageBookmarks(chapterId, pages) {
    await wait(10);
    pageBookmarks.set(chapterId, [...pages]);
  },

  async history(limit, offset, query) {
    await latency(60, 120);
    const q = query.trim().toLowerCase();
    const rows: HistoryEntry[] = [];
    for (const [chapterId, lastRead] of history) {
      const hit = chapterById(chapterId);
      if (!hit) continue;
      if (q && !hit.rec.d.title.toLowerCase().includes(q)) continue;
      rows.push({
        chapterId,
        mangaId: hit.rec.d.id,
        mangaTitle: hit.rec.d.title,
        thumbnailUrl: hit.rec.d.thumbnailUrl,
        chapterName: hit.ch.name,
        chapterNumber: hit.ch.chapterNumber,
        lastPageRead: hit.ch.lastPageRead,
        lastRead,
      });
    }
    rows.sort((a, b) => b.lastRead - a.lastRead);
    return rows.slice(offset, offset + limit);
  },
  async removeHistory(chapterId) {
    await latency(20, 40);
    history.delete(chapterId);
    emitChanged();
  },
  async clearHistory() {
    await latency(60, 80);
    history.clear();
    emitChanged();
  },
  async updates(limit, offset) {
    await latency(80, 120);
    const since = Date.now() - 21 * DAY;
    const rows: UpdateEntry[] = [];
    for (const rec of recs.values()) {
      if (!rec.d.inLibrary || !rec.chapters) continue;
      for (const c of rec.chapters) {
        if (c.dateFetch < since || c.dateFetch <= (rec.d.dateAdded ?? 0)) continue;
        rows.push({
          chapterId: c.id,
          mangaId: rec.d.id,
          mangaTitle: rec.d.title,
          thumbnailUrl: rec.d.thumbnailUrl,
          chapterName: c.name,
          scanlator: c.scanlator,
          read: c.read,
          bookmark: c.bookmark,
          lastPageRead: c.lastPageRead,
          dateFetch: c.dateFetch,
          dateUpload: c.dateUpload,
        });
      }
    }
    rows.sort((a, b) => b.dateFetch - a.dateFetch);
    return rows.slice(offset, offset + limit);
  },
  async startLibraryUpdate(categoryId, everything) {
    await wait(30);
    if (progress.running) return;
    const inScope = [...recs.values()].filter(
      (r) =>
        r.d.inLibrary &&
        (categoryId === null ||
          (categoryId === 0 ? r.d.categoryIds.length === 0 : r.d.categoryIds.includes(categoryId))),
    );
    // The phone's default rules, roughly: completed series are skipped unless everything is updated.
    const targets = everything ? inScope : inScope.filter((r) => r.plan.ongoing);
    progress = {
      running: true,
      done: 0,
      total: targets.length,
      current: targets[0]?.d.title ?? null,
      newChapters: 0,
      skipped: inScope.length - targets.length,
      errors: [],
      finishedAt: null,
    };
    emitProgress();
    const step = Math.max(40, Math.floor(4000 / Math.max(1, targets.length)));
    const r = rng(Date.now());
    for (const rec of targets) {
      progress.current = rec.d.title;
      emitProgress();
      await wait(step);
      if (rec.d.sourceId === SRC.atlas && !atlasCleared) {
        progress.errors.push({
          mangaId: rec.d.id,
          title: rec.d.title,
          message: 'atlas-scans.example wants you to confirm you’re human. Open the source to continue.',
        });
      } else if (rec.d.sourceId === SRC.kurofune && r() < 0.25) {
        progress.errors.push({
          mangaId: rec.d.id,
          title: rec.d.title,
          message: 'Kurofune took longer than 20 s to answer.',
        });
      } else if (rec.d.sourceId !== SRC.local && rec.plan.ongoing && r() < 0.22) {
        addNewChapter(rec);
        progress.newChapters += 1;
      }
      progress.done += 1;
    }
    progress.running = false;
    progress.current = null;
    progress.finishedAt = Date.now();
    emitProgress();
    emitChanged();
  },
  async updateSchedule(mangaId) {
    await wait(20);
    const set = schedules.get(mangaId);
    const days = set ? -set : 7;
    return { fetchInterval: days, nextUpdate: Date.now() + Math.abs(days) * 86_400_000 };
  },
  async setFetchInterval(mangaId, days) {
    await wait(20);
    if (days > 0) schedules.set(mangaId, days);
    else schedules.delete(mangaId);
    return this.updateSchedule(mangaId);
  },
  async libraryUpdateStatus() {
    await wait(10);
    return snapshotProgress();
  },
  async onLibraryUpdate(listener) {
    updateListeners.add(listener);
    return () => updateListeners.delete(listener);
  },
  async onLibraryChanged(listener) {
    changed.add(listener);
    return () => changed.delete(listener);
  },

  async previewBackup(path) {
    await latency(600, 400);
    if (!/\.(tachibk|proto\.gz)$/i.test(path)) {
      return fail({ kind: 'Backup', message: 'This file isn’t a Yorin, Mihon or Aniyomi backup.' });
    }
    return backupPreview();
  },
  async restoreBackup(path, options) {
    await latency(1600, 600);
    if (!/\.(tachibk|proto\.gz)$/i.test(path)) {
      return fail({ kind: 'Backup', message: 'This file isn’t a Yorin, Mihon or Aniyomi backup.' });
    }
    const p = backupPreview();
    if (options.manga) {
      for (const i of [40, 41, 42]) {
        const [title, author] = BASE[i]!;
        const rec = createRec(baseSource(i), title, author, { initialized: true });
        if (!rec.d.initialized) {
          rec.d.initialized = true;
          rec.d.author = author;
          rec.d.description = describe(rec.seed);
          rec.d.genres = genresFor(rec.seed);
          rec.d.status = 1;
        }
        rec.d.inLibrary = true;
        rec.d.categoryIds = [2];
        rec.d.dateAdded = Date.now();
        chaptersOf(rec);
      }
      emitChanged();
    }
    return {
      mangas: options.manga ? p.mangas : 0,
      chapters: options.manga ? p.chapters : 0,
      categories: options.manga ? p.categories : 0,
      history: options.manga ? p.history : 0,
      tracks: options.manga ? p.tracks : 0,
      anime: options.media ? p.anime : 0,
      episodes: options.media ? p.episodes : 0,
    };
  },
  async exportBackup() {
    await latency(800, 500);
  },

  async importLocal(paths) {
    await latency(500, 400);
    const titles: string[] = [];
    const skipped: string[] = [];
    for (const path of paths) {
      const name = path.split(/[\\/]/).filter(Boolean).pop() ?? path;
      const isArchive = /\.(cbz|zip)$/i.test(name);
      const isFolder = !/\.[a-z0-9]{2,5}$/i.test(name);
      if (!isArchive && !isFolder) {
        skipped.push(name);
        continue;
      }
      const title = fileTitle(path) || 'Untitled';
      const rec = createRec(SRC.local, title, null, { initialized: true, total: isArchive ? 1 : 6 });
      rec.d.inLibrary = true;
      rec.d.dateAdded = Date.now();
      chaptersOf(rec);
      titles.push(title);
    }
    if (titles.length) emitChanged();
    return { added: titles.length, titles, skipped };
  },

  async pickFile(_title, extensions) {
    await wait(250);
    return extensions.includes('tachibk')
      ? '/Users/you/Downloads/yorin_2026-11-29_21-04.tachibk'
      : `/Users/you/Downloads/import.${extensions[0] ?? 'zip'}`;
  },
  async pickFolder() {
    await wait(250);
    return '/Users/you/Comics/Imports';
  },
  async saveFile(_title, defaultName) {
    await wait(250);
    return `/Users/you/Documents/${defaultName}`;
  },
  async openChallenge() {
    await wait(900);
    atlasCleared = true;
    return true;
  },
  async openExternal(url) {
    window.open(url, '_blank', 'noopener');
  },
};
