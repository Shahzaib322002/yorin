import { coverUrl } from '$lib/api/covers';
import type { ApiError } from '$lib/api/types';
import { isWatched } from '$lib/player/logic';
import type { MediaApi, MediaMode } from './api';
import type {
  DownloadSource,
  CastMember,
  ContinueItem,
  Episode,
  MediaCard,
  MediaCategory,
  MediaDetails,
  MediaExtension,
  MediaKind,
  MediaLibraryEntry,
  MediaRepo,
  MediaSettingDef,
  PlaybackSession,
  PluginProvider,
  PluginRepo,
  SkipSegment,
  StreamList,
  StreamOption,
  StreamProvider,
  StreamTags,
  StremioAddon,
  SubtitleOption,
  AudioPreference,
} from './types';
import { langName as langNameOf } from './languages';
import { audioMatchFor, matchOrder } from './streams';

/**
 * The browser implementation of `MediaApi`. The catalogue is only public-domain / Creative Commons work (the
 * Blender open movies, Caminandes, Pepper & Carrot), artwork is generated, and the streams are public test
 * streams, so screenshots never show anyone's copyrighted titles or posters. Everything lives in memory.
 */

const MIN = 60_000;
const DAY = 86_400_000;
const T0 = Date.now();
const wait = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
const latency = (min = 80, spread = 200) => wait(min + Math.random() * spread);
const fail = (e: ApiError): never => {
  throw e;
};
const notFound = (what: string) => fail({ kind: 'NotFound', message: `${what} isn't here any more` });

const MUX = 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8';
const GTV = 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample';
const MP4: Record<string, string> = {
  sintel: `${GTV}/Sintel.mp4`,
  tears: `${GTV}/TearsOfSteel.mp4`,
  bunny: `${GTV}/BigBuckBunny.mp4`,
  dream: `${GTV}/ElephantsDream.mp4`,
};

type Seed = {
  key: string;
  kind: MediaKind;
  title: string;
  year: number;
  yearRange?: string;
  genres: string[];
  description: string;
  director?: string;
  studio?: string;
  runtime: number;
  rating?: number;
  status?: string;
  cast?: CastMember[];
  /** Episodes per season (series only): [season, title, minutes][] */
  episodes?: [number, string, number][];
  stream: string;
  provider: string;
  favorite?: boolean;
  category?: string;
  extraCategories?: string[];
};

const person = (name: string, role: string | null = null): CastMember => ({
  name,
  role,
  photoUrl: role ? coverUrl(`person-${name}`, '', 120, 120) : null,
});

/** A transparent title logo, like Cinemeta's (`meta.logo`), for the browser preview. */
function mockLogo(title: string): string {
  const esc = title.replace(/&/g, '&amp;').replace(/</g, '&lt;');
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="600" height="180" viewBox="0 0 600 180"><text x="300" y="118" text-anchor="middle" textLength="${Math.min(560, title.length * 52)}" lengthAdjust="spacingAndGlyphs" font-family="Georgia, serif" font-size="84" font-weight="700" fill="#fff" stroke="#000" stroke-opacity=".25" stroke-width="2" letter-spacing="2">${esc.toUpperCase()}</text></svg>`;
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
}

const seeds: Seed[] = [
  {
    key: 'caminandes',
    kind: 'anime',
    title: 'Caminandes',
    year: 2013,
    yearRange: '2013–2016',
    genres: ['Comedy', 'Family', 'Short'],
    description:
      'Koro the llama tries to get to the grass on the other side of every fence in Patagonia, with mixed results and one very patient penguin.',
    studio: 'Blender Institute',
    director: 'Pablo Vazquez',
    runtime: 3,
    rating: 7.6,
    status: 'Finished',
    cast: [person('Koro', 'Main'), person('Oti', 'Supporting')],
    episodes: [
      [1, 'Llama Drama', 2],
      [1, 'Gran Dillama', 3],
      [1, 'Llamigos', 3],
    ],
    stream: 'mux',
    provider: 'source:7001',
    favorite: true,
    category: 'Watching',
  },
  {
    key: 'pepper',
    kind: 'anime',
    title: 'Pepper & Carrot',
    year: 2017,
    genres: ['Fantasy', 'Comedy'],
    description:
      'A young witch of the chaotic school of Chaosah and her cat brew potions that never quite do what the book says.',
    studio: 'Morevna Project',
    runtime: 4,
    rating: 7.9,
    status: 'Airing',
    cast: [person('Pepper', 'Main'), person('Carrot', 'Main'), person('Saffron', 'Supporting')],
    episodes: [
      [1, 'The Potion of Flight', 4],
      [1, 'Rainbow Potions', 4],
      [1, 'The Secret Ingredients', 5],
      [1, 'Stroke of Genius', 4],
      [1, 'Special Holiday Episode', 3],
      [1, 'The Potion Contest', 6],
    ],
    stream: 'mux',
    provider: 'source:7001',
    favorite: true,
    category: 'Watching',
    extraCategories: ['Seasonal'],
  },
  ...(
    [
      ['coffee-run', 'Coffee Run', 'Airing', ['Seasonal'], 8],
      ['hero', 'Hero', 'Finished', ['Comfort rewatch'], 12],
      ['daily-dweebs', 'Daily Dweebs', 'Airing', ['Seasonal', 'Favourites'], 10],
      ['glass-half', 'Glass Half', 'Finished', [], 6],
      ['the-boar', 'The Boar Hunt', 'Finished', ['Comfort rewatch'], 4],
    ] as const
  ).map(([key, title, status, extra, n]): Seed => ({
    key,
    kind: 'anime',
    title,
    year: 2020,
    genres: ['Comedy'],
    description: `${title}, a short open animated series.`,
    runtime: 4,
    status,
    episodes: Array.from({ length: n }, (_, i) => [1, `Episode ${i + 1}`, 4] as [number, string, number]),
    stream: 'mux',
    provider: 'source:7001',
    favorite: true,
    extraCategories: [...extra],
  })),
  {
    key: 'open-movies',
    kind: 'tv',
    title: 'Open Movie Nights',
    year: 2006,
    yearRange: '2006–2021',
    genres: ['Animation', 'Anthology'],
    description:
      'An anthology of the Blender open movies, from a dream inside a machine to a forest that bites back.',
    studio: 'Blender Studio',
    runtime: 12,
    rating: 7.8,
    status: 'Finished',
    cast: [person('Cas Jansen', 'Proog'), person('Tygo Gernandt', 'Emo')],
    episodes: [
      [1, 'Elephants Dream', 11],
      [1, 'Big Buck Bunny', 10],
      [1, 'Sintel', 15],
      [2, 'Tears of Steel', 12],
      [2, 'Cosmos Laundromat', 12],
      [2, 'Spring', 8],
      [2, 'Sprite Fright', 10],
      [0, 'Behind the Scenes', 22],
    ],
    stream: 'dream',
    provider: 'stremio',
    favorite: true,
    category: 'Watching',
  },
  {
    key: 'agent-327',
    kind: 'tv',
    title: 'Agent 327',
    year: 2017,
    genres: ['Action', 'Comedy', 'Spy'],
    description:
      'Europe’s most underpaid secret agent goes undercover in a barbershop that hides far more than combs.',
    studio: 'Blender Animation Studio',
    director: 'Colin Levy',
    runtime: 4,
    rating: 7.4,
    status: 'Upcoming',
    episodes: [[1, 'Operation Barbershop', 4]],
    stream: 'mux',
    provider: 'stremio',
    favorite: true,
    category: 'Plan to watch',
  },
  {
    key: 'sintel',
    kind: 'movie',
    title: 'Sintel',
    year: 2010,
    genres: ['Fantasy', 'Adventure', 'Short'],
    description:
      'A lonely girl searches the wide world for the baby dragon she once saved, and finds more than she was looking for.',
    director: 'Colin Levy',
    runtime: 15,
    rating: 7.4,
    cast: [person('Halina Reijn', 'Sintel'), person('Thom Hoffman', 'Shaman')],
    stream: 'sintel',
    provider: 'stremio',
    favorite: true,
    category: 'Watching',
  },
  {
    key: 'tears-of-steel',
    kind: 'movie',
    title: 'Tears of Steel',
    year: 2012,
    genres: ['Science fiction', 'Short'],
    description:
      'In a future Amsterdam, a group of scientists try to save the world by replaying the moment a relationship broke.',
    director: 'Ian Hubert',
    runtime: 12,
    rating: 6.4,
    cast: [
      person('Derek de Lint', 'Old Thom'),
      person('Sergio Hasselbaink', 'Captain'),
      person('Vanja Rukavina', 'Barley'),
    ],
    stream: 'tears',
    provider: 'stremio',
    favorite: true,
    category: 'Watching',
  },
  {
    key: 'big-buck-bunny',
    kind: 'movie',
    title: 'Big Buck Bunny',
    year: 2008,
    genres: ['Comedy', 'Family', 'Short'],
    description:
      'A gentle giant of a rabbit has had enough of three bullies of the forest, and plans a fitting reply.',
    director: 'Sacha Goedegebure',
    runtime: 10,
    rating: 6.5,
    stream: 'bunny',
    provider: 'stremio',
    favorite: true,
    category: 'Plan to watch',
  },
  {
    key: 'spring',
    kind: 'movie',
    title: 'Spring',
    year: 2019,
    genres: ['Fantasy', 'Short'],
    description:
      'A shepherd girl and her dog face ancient spirits to bring the cycle of life back to the mountain.',
    director: 'Andy Goralczyk',
    runtime: 8,
    rating: 7.2,
    stream: 'mux',
    provider: 'stremio',
    favorite: true,
    category: 'Plan to watch',
  },
  {
    key: 'sprite-fright',
    kind: 'movie',
    title: 'Sprite Fright',
    year: 2021,
    genres: ['Horror', 'Comedy', 'Short'],
    description:
      'Teenagers on a woodland trip in Britain meet the mushroom sprites who live there. Manners matter.',
    director: 'Matthew Luhn',
    runtime: 10,
    rating: 7.1,
    stream: 'mux',
    provider: 'stremio',
  },
  {
    key: 'elephants-dream',
    kind: 'movie',
    title: 'Elephants Dream',
    year: 2006,
    genres: ['Science fiction', 'Short'],
    description:
      'Two men explore a vast, strange machine whose rooms and rules only one of them believes in.',
    director: 'Bassam Kurdali',
    runtime: 11,
    rating: 6.3,
    stream: 'dream',
    provider: 'stremio',
  },
  {
    key: 'cosmos-laundromat',
    kind: 'movie',
    title: 'Cosmos Laundromat',
    year: 2015,
    genres: ['Comedy', 'Drama', 'Short'],
    description:
      'On a desolate island, a suicidal sheep meets a salesman who offers him the gift of a lifetime.',
    director: 'Mathieu Auvray',
    runtime: 12,
    rating: 7.0,
    stream: 'mux',
    provider: 'stremio',
  },
  {
    key: 'charge',
    kind: 'movie',
    title: 'Charge',
    year: 2022,
    genres: ['Action', 'Short'],
    description:
      'In a dark future, an old man risks everything for the last drop of energy in a robot factory.',
    director: 'Hjalti Hjálmarsson',
    runtime: 4,
    rating: 6.9,
    stream: 'mux',
    provider: 'stremio',
  },
  {
    key: 'wing-it',
    kind: 'movie',
    title: 'Wing It!',
    year: 2023,
    genres: ['Comedy', 'Family', 'Short'],
    description:
      'A rooster and a cat on a farm try to build a rocket out of whatever is lying around the barn.',
    director: 'Rik Schutte',
    runtime: 4,
    rating: 7.0,
    stream: 'mux',
    provider: 'stremio',
  },
];

type Row = {
  id: number;
  seed: Seed;
  favorite: boolean;
  categoryIds: number[];
  dateAdded: number;
  initialized: boolean;
};

let nextId = 1;
let nextEpisodeId = 1;
const rows = new Map<number, Row>();
const episodes = new Map<number, Episode[]>();
const lastSeen = new Map<number, number>();
const remembered = new Map<number, string>();
let categories: MediaCategory[] = [
  { id: 1, name: 'Watching', sort: 0, section: null },
  { id: 2, name: 'Plan to watch', sort: 1, section: null },
  { id: 3, name: 'Favourites', sort: 2, section: null },
  { id: 4, name: 'Seasonal', sort: 3, section: 'anime' },
  { id: 5, name: 'Comfort rewatch', sort: 4, section: 'anime' },
  { id: 6, name: 'Shorts', sort: 5, section: 'movies' },
];
let nextCategory = 7;

const art = (seed: string, title: string, w = 200, h = 300) => coverUrl(seed, title, w, h);
const still = (seed: string) => coverUrl(seed, '', 320, 180);

function seedEpisodes(row: Row) {
  const s = row.seed;
  const list = s.episodes ?? [[0, s.title, s.runtime] as [number, string, number]];
  const perSeason = new Map<number, number>();
  episodes.set(
    row.id,
    list.map(([season, name, minutes], i) => {
      const n = (perSeason.get(season) ?? 0) + 1;
      perSeason.set(season, n);
      return {
        id: nextEpisodeId++,
        mediaId: row.id,
        url: `${s.key}/${season}/${n}`,
        name,
        number: s.kind === 'movie' ? 1 : n,
        season: s.kind === 'movie' ? -1 : season,
        seen: false,
        bookmark: false,
        filler: s.key === 'pepper' && n === 5,
        positionMs: 0,
        durationMs: minutes * MIN,
        summary: s.kind === 'movie' ? null : `${s.title}, episode ${n}.`,
        previewUrl: still(`${s.key}-e${i}`),
        dateUpload: T0 - (list.length - i) * 7 * DAY,
        rating: s.rating ? Math.round((s.rating + ((i % 3) - 1) * 0.3) * 10) / 10 : null,
      };
    }),
  );
}

for (const s of seeds) {
  const row: Row = {
    id: nextId++,
    seed: s,
    favorite: !!s.favorite,
    categoryIds: [
      ...(s.category ? [categories.find((c) => c.name === s.category)!.id] : []),
      ...(s.extraCategories ?? []).map((n) => categories.find((c) => c.name === n)!.id),
    ],
    dateAdded: T0 - nextId * DAY,
    initialized: true,
  };
  rows.set(row.id, row);
  seedEpisodes(row);
}

// Some history so Continue watching and progress show up.
function progress(key: string, index: number, fraction: number, ago: number, seenBefore = true) {
  const row = [...rows.values()].find((r) => r.seed.key === key)!;
  const list = episodes.get(row.id)!;
  list.forEach((e, i) => {
    if (seenBefore && i < index) e.seen = true;
  });
  const e = list[index]!;
  e.positionMs = Math.round(e.durationMs * fraction);
  lastSeen.set(e.id, T0 - ago);
}
progress('caminandes', 1, 0.42, 2 * 3_600_000);
progress('pepper', 3, 0.66, DAY);
progress('open-movies', 2, 0.3, 3 * DAY);
progress('sintel', 0, 0.55, 5 * 3_600_000);
progress('tears-of-steel', 0, 0.2, 2 * DAY);

const providerName = (p: string) => (p === 'stremio' ? 'Cinemeta' : 'Open Movie Archive');

function rowOf(id: number): Row {
  return rows.get(id) ?? notFound('This title');
}

function card(row: Row): MediaCard {
  const s = row.seed;
  return {
    provider: s.provider,
    url: s.key,
    title: s.title,
    kind: s.kind,
    thumbnailUrl: art(s.key, s.title),
    year: s.year,
    mediaId: row.id,
    inLibrary: row.favorite,
    caption: [String(s.year), s.rating ? `★ ${s.rating.toFixed(1)}` : null].filter(Boolean).join(' · '),
  };
}

const inMode = (kind: MediaKind, mode: MediaMode) => (mode === 'anime' ? kind === 'anime' : kind !== 'anime');

function episodeLabel(row: Row, e: Episode): string | null {
  if (row.seed.kind === 'movie') return null;
  return row.seed.kind === 'tv' ? `S${e.season}·E${e.number} · ${e.name}` : `E${e.number} · ${e.name}`;
}

function findEpisode(id: number): { row: Row; e: Episode; list: Episode[] } {
  for (const [mediaId, list] of episodes) {
    const e = list.find((x) => x.id === id);
    if (e) return { row: rowOf(mediaId), e, list };
  }
  return notFound('This episode');
}

// ── Extensions, repos, add-ons ──

const EXAMPLE_MEDIA_REPO = 'https://example.com/media.json';
let repos: MediaRepo[] = [{ url: EXAMPLE_MEDIA_REPO, name: 'Example media', kind: 'shiori' }];
let extensions: MediaExtension[] = [
  {
    id: 'openmovies',
    sourceId: '7001',
    repoUrl: EXAMPLE_MEDIA_REPO,
    name: 'Open Movie Archive',
    lang: 'en',
    types: ['anime'],
    versionName: '1.2',
    iconUrl: null,
    nsfw: false,
    verified: true,
    supported: true,
    installed: true,
    hasUpdate: true,
    broken: null,
    hasSettings: true,
  },
  {
    id: 'pdanime',
    sourceId: '7002',
    repoUrl: EXAMPLE_MEDIA_REPO,
    name: 'Public Domain Toons',
    lang: 'en',
    types: ['anime'],
    versionName: '1.0',
    iconUrl: null,
    nsfw: false,
    verified: true,
    supported: true,
    installed: false,
    hasUpdate: false,
    broken: null,
    hasSettings: false,
  },
  {
    id: 'oldreels',
    sourceId: '7003',
    repoUrl: 'https://example.org/zangetsu/sources.json',
    name: 'Old Reels',
    lang: 'en',
    types: ['anime', 'movie'],
    versionName: '0.4.1',
    iconUrl: null,
    nsfw: false,
    verified: false,
    supported: true,
    installed: false,
    hasUpdate: false,
    broken: null,
    hasSettings: false,
  },
];
const settingDefs: MediaSettingDef[] = [
  {
    key: 'baseUrl',
    label: 'Site address (default https://archive.example)',
    type: 'text',
    default: '',
    options: [],
  },
  {
    key: 'quality',
    label: 'Preferred server',
    type: 'enum',
    default: 'auto',
    options: [
      { value: 'auto', label: 'Automatic' },
      { value: 'hd1', label: 'HD-1' },
      { value: 'hd2', label: 'HD-2' },
    ],
  },
  { key: 'skipFiller', label: 'Hide filler episodes', type: 'bool', default: false, options: [] },
  { key: 'token', label: 'Account token', type: 'secret', default: '', options: [] },
];
const settingValues = new Map<string, Record<string, unknown>>();

let addons: StremioAddon[] = [
  {
    key: 'https://v3-cinemeta.strem.io/manifest.json',
    manifestId: 'com.linvo.cinemeta',
    name: 'Cinemeta',
    version: '3.0.13',
    description: 'The official add-on for movie and series catalogs',
    logo: null,
    host: 'v3-cinemeta.strem.io',
    types: ['movie', 'series'],
    resources: ['catalog', 'meta'],
    enabled: true,
    builtIn: true,
    configurable: false,
    needsSetup: false,
    position: 0,
    returnsTorrents: false,
    anime: 'none',
  },
  {
    key: 'https://opensubtitles-v3.strem.io/manifest.json',
    manifestId: 'org.stremio.opensubtitlesv3',
    name: 'OpenSubtitles v3',
    version: '1.0.0',
    description: 'OpenSubtitles v3 Addon for Stremio',
    logo: null,
    host: 'opensubtitles-v3.strem.io',
    types: ['movie', 'series'],
    resources: ['subtitles'],
    enabled: true,
    builtIn: true,
    configurable: false,
    needsSetup: false,
    position: 1,
    returnsTorrents: false,
    anime: 'none',
  },
  {
    key: 'https://fixture.yorin.invalid/manifest.json',
    manifestId: 'app.yorin.fixture',
    name: 'Test Streams',
    version: '0.1.0',
    description: 'Public test streams for any title (debug builds).',
    logo: null,
    host: 'fixture.yorin.invalid',
    types: ['movie', 'series', 'anime'],
    resources: ['stream'],
    enabled: true,
    builtIn: false,
    configurable: false,
    needsSetup: false,
    position: 2,
    returnsTorrents: true,
    anime: 'kitsu',
  },
  {
    key: 'stremio-secret://debrid.example/3fa2c0d14b7e9a61',
    manifestId: 'org.example.debrid',
    name: 'Debrid Example',
    version: '2.4.0',
    description: 'A configured add-on restored from a backup.',
    logo: null,
    host: 'debrid.example',
    types: ['movie', 'series'],
    resources: ['stream'],
    enabled: false,
    builtIn: false,
    configurable: true,
    needsSetup: true,
    position: 3,
    returnsTorrents: false,
    anime: 'kitsu',
  },
];

function normalizeLink(link: string): string {
  let url = link.trim();
  if (!url) fail({ kind: 'Source', message: 'Paste an add-on link' });
  url = url.replace(/^stremio:\/\//, 'https://');
  if (!/^https?:\/\//.test(url)) url = `https://${url}`;
  try {
    const u = new URL(url);
    if (!u.pathname.endsWith('/manifest.json')) u.pathname = u.pathname.replace(/\/$/, '') + '/manifest.json';
    return u.toString();
  } catch {
    return fail({ kind: 'Source', message: 'That is not an add-on link' });
  }
}

// ── Plugin repositories (synthetic: example.test hosts only) ──

function mockPluginRepo(url: string): PluginRepo {
  const host = new URL(url).host;
  const provider = (id: string, name: string, extra: Partial<PluginProvider> = {}): PluginProvider => ({
    repoUrl: url,
    id,
    name,
    description: null,
    version: '1.0.0',
    types: ['movie', 'tv'],
    languages: ['en'],
    logo: null,
    enabled: true,
    offByRepository: false,
    unsupported: false,
    ready: true,
    error: null,
    hasSettings: false,
    ...extra,
  });
  return {
    url,
    host,
    format: url.endsWith('/repo.json') ? 'skystream' : 'nuvio',
    name: 'Example Plugins',
    version: '1.0.0',
    description: 'Synthetic providers for the browser preview.',
    author: 'Yorin',
    providers: [
      provider('example-json', 'Example JSON', { description: 'A JSON API.' }),
      provider('example-html', 'Example HTML', { types: ['movie'] }),
      provider('example-off', 'Example Off', { enabled: false, offByRepository: true }),
      provider('example-mobile', 'Example Mobile Only', { enabled: false, unsupported: true }),
    ],
    updatedAt: Date.now(),
  };
}

let pluginRepos: PluginRepo[] = [];

function pluginManifestUrl(link: string): string {
  let url = link.trim();
  if (!url) fail({ kind: 'Source', message: 'Paste a repository link' });
  if (/^cloudstreamrepo:/i.test(url)) {
    fail({
      kind: 'Source',
      message:
        "This is a CloudStream repository. CloudStream extensions are Android code made for the CloudStream app, and Yorin can't run them. Yorin runs Nuvio and SkyStream plugins.",
    });
  }
  if (!/^https?:\/\//.test(url)) url = `https://${url}`;
  try {
    const u = new URL(url);
    u.hash = '';
    if (!u.pathname.endsWith('.json')) u.pathname = u.pathname.replace(/\/$/, '') + '/manifest.json';
    return u.toString();
  } catch {
    return fail({ kind: 'Source', message: 'That is not a repository link' });
  }
}

// ── Streams ──

type MockStream = StreamOption & { url: string; headers: Record<string, string> };
const streamsById = new Map<string, MockStream>();
const sessions = new Map<string, { episodeId: number; stream: MockStream }>();
let nextSession = 1;

const GiB = 1024 ** 3;
const noTags: StreamTags = {
  resolution: null,
  hdr: [],
  sizeBytes: null,
  source: 'http',
  debrid: null,
  cached: null,
  codec: null,
  audioFormat: null,
  release: null,
  audioLangs: [],
  multiAudio: false,
  dualAudio: false,
  subLangs: [],
  seeders: null,
};
const tags = (t: Partial<StreamTags>): StreamTags => ({ ...noTags, ...t });

type Draft = Omit<MockStream, 'id' | 'audioMatch' | 'rank' | 'p2p' | 'blocked'>;

/**
 * Torrent-addon-shaped add-on streams for movies and TV, with the release text those add-ons write (the
 * title is the open movie's own; the files are the public test streams). Parsed tags are filled in as the core
 * would parse them.
 */
function addonStreams(row: Row, main: string): Draft[] {
  const t = row.seed.title.replace(/[^A-Za-z0-9]+/g, '.');
  const y = row.seed.year;
  const tio = { providerId: 'addon:example.mock', providerName: 'Example Streams', kind: 'raw' as const };
  const mf = { providerId: 'addon:mediafusion.mock', providerName: 'MediaFusion', kind: 'raw' as const };
  const base = { subtitles: 0, bingeGroup: null, headers: {}, audioLang: null, label: null };
  return [
    {
      ...tio,
      ...base,
      quality: '2160p',
      container: 'mkv',
      url: MUX,
      raw: `[RD+] Example Streams\n4k DV | HDR\n${t}.${y}.2160p.WEB-DL.DDP5.1.DV.HDR.H.265-Grp\n👤 152 💾 7.85 GB ⚙️ ExampleSite`,
      tags: tags({
        resolution: '2160p',
        hdr: ['DV', 'HDR'],
        sizeBytes: 7.85 * GiB,
        source: 'debrid',
        debrid: 'RD',
        cached: true,
        codec: 'HEVC',
        audioFormat: 'DD+ 5.1',
        release: 'WEB-DL',
        seeders: 152,
      }),
    },
    {
      ...tio,
      ...base,
      quality: '1080p',
      container: 'mkv',
      url: MUX,
      raw: `[RD+] Example Streams\n1080p\n${row.seed.title} ${y} [1080p WEB-DL][Castellano AC3 5.1]\n👤 23 💾 2.1 GB ⚙️ ExampleSite\n🇪🇸`,
      tags: tags({
        resolution: '1080p',
        sizeBytes: 2.1 * GiB,
        source: 'debrid',
        debrid: 'RD',
        cached: true,
        audioFormat: 'DD 5.1',
        release: 'WEB-DL',
        audioLangs: ['es'],
        seeders: 23,
      }),
    },
    {
      ...tio,
      ...base,
      quality: '1080p',
      container: 'mkv',
      url: MUX,
      raw: `[RD+] Example Streams\n1080p\n${t}.${y}.1080p.WEB-DL.Dual.Latino.DDP5.1.H.264\n👤 8 💾 3.4 GB ⚙️ ExampleSite\nDual Audio / 🇲🇽`,
      tags: tags({
        resolution: '1080p',
        sizeBytes: 3.4 * GiB,
        source: 'debrid',
        debrid: 'RD',
        cached: true,
        codec: 'AVC',
        audioFormat: 'DD+ 5.1',
        release: 'WEB-DL',
        audioLangs: ['es-419'],
        dualAudio: true,
        seeders: 8,
      }),
    },
    {
      ...tio,
      ...base,
      quality: '1080p',
      container: 'mkv',
      url: MUX,
      raw: `[RD download] Example Streams\n1080p\n${t}.${y}.1080p.BluRay.x264-Grp\n👤 61 💾 9.3 GB ⚙️ ExampleSite`,
      tags: tags({
        resolution: '1080p',
        sizeBytes: 9.3 * GiB,
        source: 'debrid',
        debrid: 'RD',
        cached: false,
        codec: 'AVC',
        release: 'BluRay',
        seeders: 61,
      }),
    },
    {
      ...tio,
      ...base,
      quality: '720p',
      container: 'mp4',
      url: main,
      subtitles: 1,
      raw: `[RD+] Example Streams\n720p\n${t}.${y}.720p.WEBRip.x264.AAC\n👤 40 💾 1.1 GB ⚙️ ExampleSite\n🇬🇧`,
      tags: tags({
        resolution: '720p',
        sizeBytes: 1.1 * GiB,
        source: 'debrid',
        debrid: 'RD',
        cached: true,
        codec: 'AVC',
        audioFormat: 'AAC',
        release: 'WEBRip',
        audioLangs: ['en'],
        subLangs: ['en'],
        seeders: 40,
      }),
    },
    {
      ...mf,
      ...base,
      quality: '2160p',
      container: 'mkv',
      url: MUX,
      raw: `Sample Addon | ExampleHost RD ⚡️\n4K HDR\n${row.seed.title} ${y} 2160p\n💾 12.4 GB 👤 45\n🔊 Atmos | DD+ 🌐 English, Italian\n🔗 Example Streams`,
      tags: tags({
        resolution: '2160p',
        hdr: ['HDR'],
        sizeBytes: 12.4 * GiB,
        source: 'debrid',
        debrid: 'RD',
        cached: true,
        audioFormat: 'Atmos',
        audioLangs: ['en', 'it'],
        multiAudio: true,
        seeders: 45,
      }),
    },
    {
      ...mf,
      ...base,
      quality: '1080p',
      container: 'mkv',
      url: MUX,
      raw: `Sample Addon | ExampleHost RD ⚡️\n1080p\n${t}.${y}.iTA.1080p.WEB-DL.DDP5.1.H.264\n💾 2.6 GB 👤 12\n🌐 Italian`,
      tags: tags({
        resolution: '1080p',
        sizeBytes: 2.6 * GiB,
        source: 'debrid',
        debrid: 'RD',
        cached: true,
        codec: 'AVC',
        audioFormat: 'DD+ 5.1',
        release: 'WEB-DL',
        audioLangs: ['it'],
        seeders: 12,
      }),
    },
  ];
}

function streamsFor(
  row: Row,
  e: Episode,
  category: 'sub' | 'dub' | null,
  audio: AudioPreference | null | undefined,
): MockStream[] {
  const main = row.seed.stream === 'mux' ? MUX : (MP4[row.seed.stream] ?? MUX);
  const kind = category ?? 'sub';
  const drafts: Draft[] = [];
  if (row.seed.kind === 'anime') {
    for (const [quality, label] of [
      ['auto', 'HD-1'],
      ['1080p', 'HD-2'],
    ] as const)
      drafts.push({
        providerId: 'source:7001',
        providerName: 'Open Movie Archive',
        quality,
        container: 'hls',
        kind,
        audioLang: kind === 'dub' ? 'en' : 'ja',
        label,
        subtitles: 1,
        bingeGroup: null,
        url: MUX,
        headers: { Referer: 'https://archive.example/' },
        raw: label,
        tags: tags({
          resolution: quality === 'auto' ? null : quality,
          audioLangs: [kind === 'dub' ? 'en' : 'ja'],
          subLangs: kind === 'dub' ? [] : ['en'],
        }),
      });
  } else {
    drafts.push(...addonStreams(row, main));
  }
  drafts.push(
    {
      providerId: 'addon:https://fixture.yorin.invalid/manifest.json',
      providerName: 'Test Streams',
      quality: '1080p',
      container: 'hls',
      kind: 'raw',
      audioLang: 'en',
      label: 'Mux test stream · 1080p · HLS',
      subtitles: 0,
      bingeGroup: 'yorin-fixture-mux',
      url: MUX,
      headers: {},
      raw: 'Test Streams\nMux test stream · 1080p · HLS',
      tags: tags({ resolution: '1080p', audioLangs: ['en'] }),
    },
    {
      providerId: 'addon:https://fixture.yorin.invalid/manifest.json',
      providerName: 'Test Streams',
      quality: '720p',
      container: 'mp4',
      kind: 'raw',
      audioLang: 'en',
      label: `${row.seed.title} · 158 MB`,
      subtitles: 1,
      bingeGroup: null,
      url: main,
      headers: {},
      raw: `Test Streams\n${row.seed.title} · 158 MB`,
      tags: tags({ resolution: '720p', sizeBytes: 158 * 1024 ** 2, audioLangs: ['en'] }),
    },
  );
  // Play's order, as the core keys it: other languages last, the remembered add-on, the language bucket, cached
  // before uncached, then quality.
  const pref = row.seed.kind === 'anime' ? null : audio;
  const remember = remembered.get(row.id);
  const keyed = drafts.map((d, i) => {
    const match = audioMatchFor(d.tags, pref);
    const key = [
      match === 'other' ? 1 : 0,
      remember && d.providerId !== remember ? 1 : 0,
      matchOrder(match),
      d.tags.cached === false ? 1 : 0,
      -(parseInt(d.quality, 10) || 100_000),
      i,
    ];
    return { d, match, key };
  });
  const order = [...keyed].sort((a, b) => {
    for (let k = 0; k < a.key.length; k++) if (a.key[k] !== b.key[k]) return a.key[k]! - b.key[k]!;
    return 0;
  });
  return keyed.map(({ d, match }, i) => {
    const id = `${d.providerId}|${e.id}|${d.quality}|${d.kind}|${i}`;
    const rank = order.findIndex((x) => x.d === d);
    const full: MockStream = { ...d, id, audioMatch: match, rank, p2p: false, blocked: null };
    streamsById.set(id, full);
    return full;
  });
}

const qualityRank = (q: string) => (q === 'auto' ? 10_000 : parseInt(q, 10) || 0);
const byQuality = (a: StreamOption, b: StreamOption) => qualityRank(b.quality) - qualityRank(a.quality);

function skipsFor(row: Row, e: Episode): SkipSegment[] {
  if (row.seed.kind !== 'anime') return [];
  return [
    { kind: 'intro', startMs: 5_000, endMs: 25_000 },
    { kind: 'outro', startMs: e.durationMs > 0 ? 570_000 : 570_000, endMs: 634_000 },
  ];
}

function subtitlesFor(row: Row): SubtitleOption[] {
  return [
    {
      id: 'sub-en',
      label: 'English',
      lang: 'en',
      url:
        'data:text/vtt;charset=utf-8,' +
        encodeURIComponent(`WEBVTT\n\n00:00:01.000 --> 00:00:04.000\n${row.seed.title}\n`),
      format: 'vtt',
      isDefault: true,
    },
  ];
}

const listeners = new Set<() => void>();
const hiddenContinue = new Map<number, number>();
const downloadSources = new Map<number, DownloadSource>();
const changed = () => listeners.forEach((l) => l());

function makeSession(row: Row, e: Episode, stream: MockStream, all: MockStream[]): PlaybackSession {
  const sessionId = `s${nextSession++}`;
  sessions.set(sessionId, { episodeId: e.id, stream });
  const list = episodes.get(row.id)!;
  const ordered = [...list].sort((a, b) => a.season - b.season || a.number - b.number);
  const idx = ordered.findIndex((x) => x.id === e.id);
  const next = row.seed.kind === 'movie' ? null : ordered[idx + 1];
  const resume = e.positionMs > 30_000 && !e.seen ? e.positionMs : null;
  const { url, headers, ...option } = stream;
  return {
    sessionId,
    mediaId: row.id,
    episodeId: e.id,
    kind: row.seed.kind,
    title: row.seed.title,
    episodeLabel: episodeLabel(row, e),
    stream: option,
    mpv: { url, headers, userAgent: null, referrer: headers.Referer ?? null },
    proxyUrl: url,
    subtitles: subtitlesFor(row),
    skips: skipsFor(row, e),
    resumeMs: resume,
    next: next ? { episodeId: next.id, label: episodeLabel(row, next) ?? next.name } : null,
    alternatives: all
      .filter((s) => s.id !== stream.id)
      .sort((a, b) => a.rank - b.rank)
      .map(({ url: _u, headers: _h, ...o }) => o),
    thumbnailUrl: art(row.seed.key, row.seed.title),
  };
}

// ── The API ──

export const mockMediaApi: MediaApi = {
  async repos() {
    await latency();
    return [...repos];
  },
  async addRepo(url) {
    await latency(300);
    if (!/^https?:\/\//.test(url)) fail({ kind: 'Source', message: 'That is not a repository link' });
    if (url.endsWith('index.json'))
      fail({ kind: 'Source', message: 'This is a manga repository. Add it under Manga.' });
    const repo: MediaRepo = {
      url,
      name: new URL(url).host,
      kind: url.endsWith('media.json') ? 'shiori' : 'zangetsu',
    };
    repos = [...repos.filter((r) => r.url !== url), repo];
    return repo;
  },
  async removeRepo(url) {
    await latency();
    repos = repos.filter((r) => r.url !== url);
  },
  async extensions(refresh) {
    await latency(refresh ? 600 : 120);
    return extensions
      .filter((e) => e.installed || repos.some((r) => r.url === e.repoUrl))
      .map((e) => ({ ...e }));
  },
  async installExtension(repoUrl, id) {
    await latency(500);
    const e = extensions.find((x) => x.repoUrl === repoUrl && x.id === id) ?? notFound('This source');
    extensions = extensions.map((x) => (x === e ? { ...x, installed: true, hasUpdate: false } : x));
    return { ...e, installed: true, hasUpdate: false };
  },
  async uninstallExtension(sourceId) {
    await latency();
    extensions = extensions.map((x) =>
      x.sourceId === sourceId ? { ...x, installed: false, hasUpdate: false } : x,
    );
  },
  async sourceSettings(sourceId) {
    await latency();
    const values = { ...settingValues.get(sourceId) };
    for (const d of settingDefs)
      if (!(d.key in values)) values[d.key] = d.type === 'secret' ? null : d.default;
    return { definitions: settingDefs, values };
  },
  async setSourceSetting(sourceId, key, value) {
    await latency(40);
    settingValues.set(sourceId, {
      ...settingValues.get(sourceId),
      [key]: settingDefs.find((d) => d.key === key)?.type === 'secret' ? (value ? '' : null) : value,
    });
  },

  async sourceHome(provider) {
    await latency(200);
    const all = [...rows.values()].filter((r) =>
      provider === 'stremio' ? r.seed.kind !== 'anime' : r.seed.kind === 'anime',
    );
    if (provider === 'stremio')
      return [
        {
          id: 'catalog:com.linvo.cinemeta/movie/top',
          title: 'Popular movies',
          caption: 'Movies · Cinemeta',
          items: all.filter((r) => r.seed.kind === 'movie').map(card),
        },
        {
          id: 'catalog:com.linvo.cinemeta/series/top',
          title: 'Popular shows',
          caption: 'Shows · Cinemeta',
          items: all.filter((r) => r.seed.kind === 'tv').map(card),
        },
      ];
    return [
      { id: 'latest', title: 'Latest episodes', caption: providerName(provider), items: all.map(card) },
    ];
  },
  async catalogPage(rowId, skip) {
    await latency(300);
    const kind = rowId.includes('/movie/') ? 'movie' : 'tv';
    if (skip >= 40) return [];
    return [...rows.values()]
      .filter((r) => r.seed.kind === kind)
      .map((r) => ({ ...card(r), url: `${card(r).url}#${skip}`, mediaId: null }));
  },
  async search(provider, query) {
    await latency(250);
    const q = query.trim().toLowerCase();
    return [...rows.values()]
      .filter((r) => (provider === 'stremio' ? r.seed.kind !== 'anime' : r.seed.kind === 'anime'))
      .filter((r) => !q || r.seed.title.toLowerCase().includes(q))
      .map(card);
  },
  async searchAll(mode, query) {
    await latency(300);
    const q = query.trim().toLowerCase();
    const hits = [...rows.values()].filter(
      (r) => inMode(r.seed.kind, mode) && (!q || r.seed.title.toLowerCase().includes(q)),
    );
    if (mode === 'anime')
      return hits.length
        ? [{ id: 'source:7001', title: 'Open Movie Archive', caption: 'Anime', items: hits.map(card) }]
        : [];
    const movies = hits.filter((r) => r.seed.kind === 'movie').map(card);
    const shows = hits.filter((r) => r.seed.kind === 'tv').map(card);
    return [
      ...(movies.length
        ? [{ id: 'cinemeta/movie', title: 'Movies', caption: 'Movies · Cinemeta', items: movies }]
        : []),
      ...(shows.length
        ? [{ id: 'cinemeta/series', title: 'Shows', caption: 'Shows · Cinemeta', items: shows }]
        : []),
    ];
  },

  async addons() {
    await latency();
    return [...addons].sort((a, b) => a.position - b.position).map((a) => ({ ...a }));
  },
  async previewAddon(link) {
    await latency(400);
    const url = normalizeLink(link);
    const host = new URL(url).host;
    if (host.endsWith('.invalid') && !url.includes('fixture'))
      fail({ kind: 'Network', message: `${host} did not answer` });
    const same = addons.find((a) => a.host === host);
    return {
      manifestId: same?.manifestId ?? `org.example.${host.split('.')[0]}`,
      name: same?.name ?? host.split('.')[0]!.replace(/^\w/, (c) => c.toUpperCase()),
      version: '1.0.0',
      host,
      description: 'Streams and subtitles from a community add-on. Torrent results are hidden.',
      logo: null,
      types: ['movie', 'series'],
      resources: ['stream', 'subtitles'],
      configurationRequired: false,
      replaces: same?.key ?? null,
    };
  },
  async installAddon(link) {
    const p = await mockMediaApi.previewAddon(link);
    const url = normalizeLink(link);
    const prev = p.replaces ? addons.find((a) => a.key === p.replaces) : null;
    const secret = new URL(url).search.length > 0;
    const addon: StremioAddon = {
      key: secret ? `stremio-secret://${p.host}/${Math.random().toString(16).slice(2, 18)}` : url,
      manifestId: p.manifestId,
      name: p.name,
      version: p.version,
      description: p.description,
      logo: null,
      host: p.host,
      types: p.types,
      resources: p.resources,
      enabled: prev?.enabled ?? true,
      builtIn: false,
      configurable: secret,
      needsSetup: false,
      position: prev?.position ?? addons.length,
      returnsTorrents: /torrent/i.test(`${p.name} ${p.description ?? ''}`),
      anime: p.resources.includes('stream') ? 'kitsu' : 'none',
    };
    addons = [...addons.filter((a) => a !== prev), addon];
    return { ...addon };
  },
  async removeAddon(key) {
    await latency();
    addons = addons.filter((a) => a.key !== key).map((a, i) => ({ ...a, position: i }));
  },
  async setAddonEnabled(key, enabled) {
    await latency(40);
    addons = addons.map((a) => (a.key === key ? { ...a, enabled } : a));
  },
  async reorderAddons(keys) {
    await latency(40);
    addons = addons.map((a) => ({ ...a, position: keys.indexOf(a.key) < 0 ? 99 : keys.indexOf(a.key) }));
  },

  async pluginRepos() {
    await latency();
    return pluginRepos.map((r) => ({ ...r, providers: r.providers.map((p) => ({ ...p })) }));
  },
  async previewPluginRepo(link) {
    await latency(300);
    const url = pluginManifestUrl(link);
    if (!new URL(url).host.endsWith('example.test'))
      fail({ kind: 'Network', message: `${new URL(url).host} did not answer` });
    return { ...mockPluginRepo(url), added: pluginRepos.some((r) => r.url === url), bundle: [] };
  },
  async addPluginRepo(link) {
    const preview = await mockMediaApi.previewPluginRepo(link);
    const repo = { ...mockPluginRepo(preview.url) };
    pluginRepos = [...pluginRepos.filter((r) => r.url !== repo.url), repo];
    return [repo];
  },
  async updatePluginRepo(url) {
    await latency(300);
    const repo = pluginRepos.find((r) => r.url === url);
    if (!repo) return fail({ kind: 'NotFound', message: 'plugin repository' });
    repo.updatedAt = Date.now();
    return { ...repo };
  },
  async removePluginRepo(url) {
    await latency();
    pluginRepos = pluginRepos.filter((r) => r.url !== url);
  },
  async setPluginEnabled(repoUrl, id, enabled) {
    await latency(40);
    pluginRepos = pluginRepos.map((r) =>
      r.url !== repoUrl
        ? r
        : { ...r, providers: r.providers.map((p) => (p.id === id ? { ...p, enabled } : p)) },
    );
  },

  async open(c) {
    await latency(60);
    const existing = [...rows.values()].find((r) => r.seed.key === c.url);
    if (existing) return existing.id;
    const row: Row = {
      id: nextId++,
      seed: {
        key: c.url,
        kind: c.kind,
        title: c.title,
        year: 2024,
        genres: [],
        description: '',
        runtime: 10,
        stream: 'mux',
        provider: c.provider,
      },
      favorite: false,
      categoryIds: [],
      dateAdded: Date.now(),
      initialized: false,
    };
    rows.set(row.id, row);
    episodes.set(row.id, []);
    return row.id;
  },
  async details(id) {
    await latency();
    const row = rowOf(id);
    const s = row.seed;
    const facts: { label: string; value: string }[] = [];
    if (s.kind === 'anime') {
      facts.push({ label: 'Watching on', value: providerName(s.provider) });
      facts.push({ label: 'Format', value: 'TV' });
      facts.push({ label: 'Episodes', value: String(episodes.get(id)?.length ?? 0) });
      facts.push({ label: 'Episode length', value: `${s.runtime} min` });
      if (s.status) facts.push({ label: 'Status', value: s.status });
      if (s.studio) facts.push({ label: 'Studios', value: s.studio });
    } else {
      facts.push({ label: 'Released', value: String(s.year) });
      facts.push({ label: 'Runtime', value: `${s.runtime} min` });
      if (s.director) facts.push({ label: 'Director', value: s.director });
      facts.push({ label: 'Country', value: 'Netherlands' });
      if (s.rating) facts.push({ label: 'IMDb rating', value: s.rating.toFixed(1) });
    }
    const details: MediaDetails = {
      id,
      kind: s.kind,
      provider: s.provider,
      sourceName: providerName(s.provider),
      url: s.key,
      webUrl: `https://studio.blender.org/films/${s.key}/`,
      title: s.title,
      description: s.description || null,
      genres: s.genres,
      status: s.kind === 'movie' ? null : (s.status ?? null),
      year: s.year,
      yearRange: s.yearRange ?? null,
      thumbnailUrl: art(s.key, s.title),
      backgroundUrl: coverUrl(`${s.key}-bg`, '', 640, 360),
      studio: s.studio ?? null,
      director: s.director ?? null,
      runtimeMinutes: s.runtime,
      certification: s.kind === 'anime' ? null : 'PG',
      rating: s.rating ? { value: s.rating, source: s.kind === 'anime' ? 'AniList' : 'IMDb' } : null,
      cast: s.cast ?? [],
      facts,
      links: [{ label: 'Blender Studio', url: `https://studio.blender.org/films/${s.key}/` }],
      trailerUrl: s.kind === 'anime' ? null : 'https://www.youtube.com/@BlenderStudio',
      externalIds: s.kind === 'anime' ? {} : { imdb: 'tt0000000' },
      favorite: row.favorite,
      categoryIds: [...row.categoryIds],
      hasDub: s.kind === 'anime',
      initialized: row.initialized,
      logoUrl: s.provider === 'stremio' ? mockLogo(s.title) : null,
      directors: s.director ? [s.director] : [],
      writers: s.kind === 'anime' ? [] : ['Esther Wouda', 'Ton Roosendaal'],
      seasons:
        s.kind === 'tv'
          ? [1, 2].map((n) => ({
              number: n,
              name: null,
              posterUrl: coverUrl(`${s.key}-s${n}`, `Season ${n}`),
            }))
          : [],
      metaStale: false,
    };
    return details;
  },
  async refresh(id) {
    await latency(500);
    const row = rowOf(id);
    row.initialized = true;
    return 0;
  },
  async episodes(id) {
    await latency();
    rowOf(id);
    return (episodes.get(id) ?? []).map((e) => ({ ...e }));
  },
  async similar(id) {
    await latency(300);
    const row = rowOf(id);
    return [...rows.values()]
      .filter(
        (r) =>
          r.id !== id && r.seed.kind !== 'anime' && r.seed.genres.some((g) => row.seed.genres.includes(g)),
      )
      .slice(0, 9)
      .map(card);
  },
  async setFavorite(id, favorite, categoryIds) {
    await latency(60);
    const row = rowOf(id);
    row.favorite = favorite;
    row.categoryIds = favorite ? categoryIds : [];
    if (favorite) row.dateAdded = Date.now();
    changed();
  },
  async setEpisodesSeen(ids, seen) {
    await latency(40);
    for (const list of episodes.values())
      for (const e of list)
        if (ids.includes(e.id)) {
          e.seen = seen;
          if (!seen) e.positionMs = 0;
        }
    changed();
  },
  async markPreviousSeen(episodeId) {
    await latency(40);
    const { list, e } = findEpisode(episodeId);
    for (const x of list)
      if (x.season < e.season || (x.season === e.season && x.number < e.number)) x.seen = true;
    changed();
  },

  async library(mode) {
    await latency();
    return [...rows.values()]
      .filter((r) => r.favorite && inMode(r.seed.kind, mode))
      .map((r): MediaLibraryEntry => {
        const list = episodes.get(r.id) ?? [];
        return {
          id: r.id,
          kind: r.seed.kind,
          title: r.seed.title,
          thumbnailUrl: art(r.seed.key, r.seed.title),
          year: r.seed.year,
          sourceName: providerName(r.seed.provider),
          sourceId: r.seed.provider.split(':')[1] ?? '0',
          categoryIds: [...r.categoryIds],
          totalEpisodes: list.length,
          seenEpisodes: list.filter((e) => e.seen).length,
          newEpisodes: r.seed.key === 'pepper' ? 1 : 0,
          dateAdded: r.dateAdded,
          lastSeenAt: Math.max(0, ...list.map((e) => lastSeen.get(e.id) ?? 0)),
          status: r.seed.status === 'Airing' ? 1 : r.seed.status === 'Finished' ? 2 : 0,
          trackStatuses: r.seed.key === 'caminandes' ? [2] : [],
          language: r.seed.kind === 'anime' ? (r.seed.key === 'pepper' ? 'dub' : 'sub') : null,
        };
      });
  },
  async continueWatching(mode, limit) {
    await latency();
    const out: ContinueItem[] = [];
    for (const r of rows.values()) {
      if (!inMode(r.seed.kind, mode)) continue;
      const list = episodes.get(r.id) ?? [];
      const e = [...list]
        .filter((x) => lastSeen.has(x.id))
        .sort((a, b) => lastSeen.get(b.id)! - lastSeen.get(a.id)!)[0];
      if (!e || e.seen || e.positionMs <= 0) continue;
      out.push({
        mediaId: r.id,
        episodeId: e.id,
        kind: r.seed.kind,
        title: r.seed.title,
        episodeLabel: episodeLabel(r, e),
        stillUrl: e.previewUrl,
        thumbnailUrl: art(r.seed.key, r.seed.title),
        positionMs: e.positionMs,
        durationMs: e.durationMs,
        lastSeenAt: lastSeen.get(e.id)!,
      });
    }
    return out
      .filter((c) => !((hiddenContinue.get(c.mediaId) ?? -1) >= c.lastSeenAt))
      .sort((a, b) => b.lastSeenAt - a.lastSeenAt)
      .slice(0, limit);
  },
  async hideContinue(mediaId) {
    hiddenContinue.set(mediaId, Date.now());
    changed();
  },
  async unhideContinue(mediaId) {
    hiddenContinue.delete(mediaId);
    changed();
  },
  async categories() {
    await latency(40);
    return [...categories].sort((a, b) => a.sort - b.sort);
  },
  async createCategory(name, section) {
    await latency(40);
    const n = name.trim();
    if (
      categories.some(
        (c) => c.name.toLowerCase() === n.toLowerCase() && (!section || !c.section || c.section === section),
      )
    )
      fail({ kind: 'Db', message: `A category called “${n}” already exists` });
    const c: MediaCategory = {
      id: nextCategory++,
      name: n,
      sort: categories.length,
      section: section ?? null,
    };
    categories = [...categories, c];
    changed();
    return c;
  },
  async setCategorySection(id, section) {
    await latency(40);
    categories = categories.map((c) => (c.id === id ? { ...c, section } : c));
    changed();
  },
  async renameCategory(id, name) {
    await latency(40);
    categories = categories.map((c) => (c.id === id ? { ...c, name } : c));
    changed();
  },
  async deleteCategory(id) {
    await latency(40);
    categories = categories.filter((c) => c.id !== id);
    for (const r of rows.values()) r.categoryIds = r.categoryIds.filter((c) => c !== id);
    changed();
  },
  async reorderCategories(ids) {
    await latency(40);
    categories = categories.map((c) => ({ ...c, sort: ids.indexOf(c.id) }));
    changed();
  },
  async setCategories(mediaIds, categoryIds) {
    await latency(40);
    for (const id of mediaIds) rowOf(id).categoryIds = [...categoryIds];
    changed();
  },
  async removeFromLibrary(mediaIds) {
    await latency(40);
    for (const id of mediaIds) {
      const r = rowOf(id);
      r.favorite = false;
      r.categoryIds = [];
    }
    changed();
  },
  async onLibraryChanged(listener) {
    listeners.add(listener);
    return () => listeners.delete(listener);
  },

  async streams(episodeId, category, audio) {
    await latency(500, 400);
    const { row, e } = findEpisode(episodeId);
    const all = streamsFor(row, e, category, audio);
    const providers = new Map<string, StreamProvider>();
    for (const s of all) {
      const p = providers.get(s.providerId) ?? {
        id: s.providerId,
        name: s.providerName,
        iconUrl: null,
        qualities: [],
        matchedTitle: s.providerId.startsWith('source:') ? row.seed.title : null,
        count: 0,
        error: null,
        remembered: remembered.get(row.id) === s.providerId,
        p2p: false,
        timedOut: false,
      };
      p.count++;
      if (!p.qualities.includes(s.quality)) p.qualities.push(s.quality);
      providers.set(s.providerId, p);
    }
    const list: StreamList = {
      providers: [
        ...providers.values(),
        ...(row.seed.kind !== 'anime'
          ? [
              {
                id: 'addon:stremio-secret://debrid.example/3fa2c0d14b7e9a61',
                name: 'Debrid Example',
                iconUrl: null,
                qualities: [],
                matchedTitle: null,
                count: 0,
                error: 'Needs setting up again',
                remembered: false,
                p2p: false,
                timedOut: false,
              },
            ]
          : []),
      ],
      streams: all.map(({ url: _u, headers: _h, ...o }) => o).sort(byQuality),
      hiddenTorrents: row.seed.kind === 'anime' ? 0 : 3,
      links:
        row.seed.kind === 'anime'
          ? []
          : [
              {
                label: 'Trailer · Test Streams · opens YouTube',
                url: 'https://www.youtube.com/@BlenderStudio',
              },
            ],
      matches:
        row.seed.kind === 'anime'
          ? [...providers.values()]
              .filter((p) => p.id.startsWith('source:'))
              .map((p) => ({
                providerId: p.id,
                sourceName: p.name,
                title: row.seed.title,
                note: 'Verified by MAL id',
                fallback: false,
              }))
          : [],
      pending: [],
      complete: true,
      rememberedProvider: remembered.get(row.id) ?? null,
    };
    return list;
  },
  async streamsLive(episodeId, category, audio, onList) {
    // Providers answer one by one, as the core's live lookup does.
    const full = await mockMediaApi.streams(episodeId, category, audio);
    const order = full.providers.map((p) => p.id);
    for (let n = 0; n <= order.length; n++) {
      const done = new Set(order.slice(0, n));
      onList({
        ...full,
        providers: full.providers.filter((p) => done.has(p.id)),
        streams: full.streams.filter((s) => done.has(s.providerId)),
        pending: full.providers.filter((p) => !done.has(p.id)).map((p) => ({ id: p.id, name: p.name })),
        complete: n === order.length,
      });
      if (n < order.length) await latency(250, 200);
    }
  },
  async playIntro(episodeId) {
    await latency(120);
    const { row } = findEpisode(episodeId);
    // No logo art offline: the screen shows the title in large type.
    return {
      title: row.seed.title,
      logoUrl: null,
      backdropUrl: coverUrl(`${row.seed.key}-bg`, '', 640, 360),
    };
  },
  async play(episodeId, streamId, category, _online, audio) {
    await latency(300);
    const { row, e } = findEpisode(episodeId);
    const all = streamsFor(row, e, category, audio);
    const picked = streamId ? streamsById.get(streamId) : undefined;
    const stream = picked ?? [...all].sort((a, b) => a.rank - b.rank)[0]!;
    // As the core: the source a session starts from is the title's last source.
    remembered.set(row.id, stream.providerId);
    lastSeen.set(e.id, Date.now());
    changed();
    const session = makeSession(row, e, stream, all);
    // The core's notice rule: Play had to pick another language because nothing else was there.
    if (
      !picked &&
      audio?.preferred &&
      stream.audioMatch === 'other' &&
      all.every((s) => s.audioMatch === 'other')
    )
      session.languageNotice = `Playing in ${stream.tags.audioLangs.map(langNameOf).join(' / ')} — no ${langNameOf(audio.preferred)} stream found`;
    return session;
  },
  async reportProgress(r) {
    const s = sessions.get(r.sessionId);
    if (!s) return;
    const { e } = findEpisode(s.episodeId);
    e.positionMs = Math.round(r.positionMs);
    if (r.durationMs > 0) e.durationMs = Math.round(r.durationMs);
    // As the core (`accept_progress`): only the player's own watched mark, and the rule must agree.
    if (r.watched && isWatched(e.positionMs, e.durationMs)) e.seen = true;
    lastSeen.set(e.id, Date.now());
    if (r.reason !== 'tick') changed();
  },
  async moreSubtitles(sessionId) {
    await latency(700);
    if (!sessions.has(sessionId)) notFound('This session');
    const vtt = (text: string) =>
      'data:text/vtt;charset=utf-8,' +
      encodeURIComponent(`WEBVTT\n\n00:00:02.000 --> 00:00:06.000\n${text}\n`);
    return [
      {
        id: 'os-en-2',
        label: 'English 2',
        lang: 'en',
        url: vtt('OpenSubtitles (English)'),
        format: 'vtt',
        isDefault: false,
      },
      {
        id: 'os-nl-1',
        label: 'Dutch',
        lang: 'nl',
        url: vtt('OpenSubtitles (Nederlands)'),
        format: 'vtt',
        isDefault: false,
      },
      {
        id: 'os-fr-1',
        label: 'French',
        lang: 'fr',
        url: vtt('OpenSubtitles (Français)'),
        format: 'vtt',
        isDefault: false,
      },
    ];
  },
  async endSession(sessionId) {
    sessions.delete(sessionId);
  },
  async loadSubtitleFile(_sessionId, path) {
    await latency(120);
    const name = path
      .split(/[\\/]/)
      .pop()!
      .replace(/\.[^.]+$/, '');
    return {
      id: `c${Date.now() % 100000}`,
      label: `Custom · ${name}`,
      lang: null,
      url: 'data:text/vtt,WEBVTT%0A%0A00:00:01.000 --> 00:00:30.000%0ALoaded from your file',
      format: 'vtt',
      isDefault: false,
    };
  },
  async subtitleCatSearch(_sessionId, query) {
    await latency(500);
    const t = query ?? 'Sintel';
    return [
      {
        url: 'https://www.subtitlecat.com/subs/1/a.html',
        title: `${t}.2010.1080p.BluRay`,
        original: 'English',
        size: '84 KB',
        downloads: 1022,
        languages: 22,
      },
      {
        url: 'https://www.subtitlecat.com/subs/2/b.html',
        title: `${t} (2010)`,
        original: 'French',
        size: '80 KB',
        downloads: 12,
        languages: 4,
      },
    ];
  },
  async subtitleCatFiles(url) {
    await latency(400);
    return ['en', 'es', 'de', 'fr', 'pt-BR', 'ja'].map((lang) => ({
      lang,
      name: langNameOf(lang),
      url: url.replace('.html', `-${lang}.srt`),
    }));
  },
  async subtitleCatLoad(_sessionId, f) {
    await latency(200);
    return {
      id: `c${Date.now() % 100000}`,
      label: `SubtitleCat · ${f.name}`,
      lang: f.lang,
      url: 'data:text/vtt,WEBVTT%0A%0A00:00:01.000 --> 00:00:30.000%0AFrom SubtitleCat',
      format: 'vtt',
      isDefault: false,
    };
  },
  async rememberStream(mediaId, providerId) {
    remembered.set(mediaId, providerId);
  },
  async pickDownloadStream(episodeId, streamId, remember) {
    await latency(60);
    if (!remember) return;
    const { row } = findEpisode(episodeId);
    const name = streamId.includes('torbox') ? 'TorBox' : 'Mock add-on';
    downloadSources.set(row.id, { providerId: `addon:${name}`, providerName: name, quality: '1080p' });
  },
  async downloadSource(mediaId) {
    return downloadSources.get(mediaId) ?? null;
  },
  async forgetDownloadSource(mediaId) {
    downloadSources.delete(mediaId);
  },

  async matchCandidates(mediaId) {
    await latency(400);
    const row = rowOf(mediaId);
    return [card(row)];
  },
  async setMatch() {
    await latency(60);
  },

  async anilistCandidates() {
    await latency(300);
    return [];
  },
  async linkAniList() {
    await latency(60);
  },
  async detectAnime() {
    await latency(200);
    return { anime: false, moved: false, offerMove: false };
  },
  async moveToAnime() {
    await latency(60);
  },
  async watchChoices() {
    return { current: null, choices: [], anilistLinked: true };
  },
  async switchSource() {
    await latency(200);
  },
};
