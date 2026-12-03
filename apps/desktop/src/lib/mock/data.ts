import type { ModeId } from '$lib/ds/tokens/tokens.ts';
import { modeKinds, type Title } from '$lib/types/title';

export type { Kind, Title } from '$lib/types/title';
export { formatLeft, modeKinds, modeOf, progressLabel, progressValue } from '$lib/types/title';

/**
 * Mock catalogue for the M0 UI pass. Titles are real so the layouts can be judged with realistic lengths;
 * the descriptions are our own one-liners and all artwork is generated (`Artwork.svelte`). No network.
 */
const t = (x: Partial<Title> & Pick<Title, 'id' | 'kind' | 'title' | 'year' | 'by' | 'synopsis'>): Title => ({
  genres: [],
  status: 'Ongoing',
  score: 8.2,
  total: 0,
  progress: 0,
  fresh: 0,
  inLibrary: true,
  category: 'Reading',
  source: 'MangaDex',
  ...x,
});

export const titles: Title[] = [
  // Manga
  t({
    id: 'dungeon-meshi',
    kind: 'manga',
    title: 'Delicious in Dungeon',
    native: 'ダンジョン飯',
    year: 2014,
    by: 'Ryoko Kui',
    genres: ['Adventure', 'Fantasy', 'Comedy'],
    status: 'Finished',
    score: 9.0,
    total: 97,
    progress: 61,
    synopsis:
      'A party dives back into a dungeon to rescue a friend, cooking whatever monsters they meet along the way.',
    category: 'Reading',
    updatedAgo: '2d',
  }),
  t({
    id: 'witch-hat',
    kind: 'manga',
    title: 'Witch Hat Atelier',
    native: 'とんがり帽子のアトリエ',
    year: 2016,
    by: 'Kamome Shirahama',
    genres: ['Fantasy', 'Drama'],
    score: 9.1,
    total: 78,
    progress: 74,
    fresh: 2,
    synopsis:
      'A village girl who dreams of magic learns that spells are drawn, not born, and that the art has rules worth breaking.',
    category: 'Reading',
    updatedAgo: '5h',
  }),
  t({
    id: 'blue-period',
    kind: 'manga',
    title: 'Blue Period',
    native: 'ブルーピリオド',
    year: 2017,
    by: 'Tsubasa Yamaguchi',
    genres: ['Drama', 'Slice of life'],
    score: 8.6,
    total: 80,
    progress: 80,
    fresh: 1,
    synopsis:
      'A bored honour student finds the one thing he cannot fake: painting, and the entrance exam for Japan’s hardest art school.',
    category: 'Reading',
    updatedAgo: '1d',
  }),
  t({
    id: 'sakamoto',
    kind: 'manga',
    title: 'Sakamoto Days',
    native: 'SAKAMOTO DAYS',
    year: 2020,
    by: 'Yuto Suzuki',
    genres: ['Action', 'Comedy'],
    score: 8.4,
    total: 196,
    progress: 150,
    fresh: 3,
    synopsis:
      'The greatest hitman retired, got married and now runs a corner shop. His past keeps walking in through the door.',
    category: 'Reading',
    updatedAgo: '3h',
  }),
  t({
    id: 'hirayasumi',
    kind: 'manga',
    title: 'Hirayasumi',
    native: 'ひらやすみ',
    year: 2021,
    by: 'Keigo Shinzō',
    genres: ['Slice of life'],
    score: 8.8,
    total: 60,
    progress: 12,
    synopsis:
      'A gentle thirty-year-old inherits an old house in Asagaya and a quiet life that slowly fills with people.',
    category: 'Plan to read',
  }),
  t({
    id: 'look-back',
    kind: 'manga',
    title: 'Look Back',
    native: 'ルックバック',
    year: 2021,
    by: 'Tatsuki Fujimoto',
    genres: ['Drama'],
    status: 'Finished',
    score: 9.2,
    total: 1,
    progress: 1,
    synopsis:
      'Two girls who draw manga, a rivalry that becomes a friendship, and a long look back at the years between.',
    category: 'Completed',
  }),
  t({
    id: 'kaiju-8',
    kind: 'manga',
    title: 'Kaiju No. 8',
    native: '怪獣8号',
    year: 2020,
    by: 'Naoya Matsumoto',
    genres: ['Action', 'Sci-fi'],
    score: 8.1,
    total: 129,
    progress: 90,
    synopsis:
      'A kaiju-corpse cleaner gets a second shot at joining the Defense Force, right after turning into a kaiju himself.',
    category: 'On hold',
  }),
  t({
    id: 'hikaru',
    kind: 'manga',
    title: 'The Summer Hikaru Died',
    native: '光が死んだ夏',
    year: 2021,
    by: 'Mokumokuren',
    genres: ['Horror', 'Mystery'],
    score: 8.7,
    total: 34,
    progress: 30,
    fresh: 1,
    synopsis: 'Yoshiki knows the boy next to him is not really his best friend. He decides he does not care.',
    category: 'Reading',
    updatedAgo: '6d',
  }),
  t({
    id: 'vagabond',
    kind: 'manga',
    title: 'Vagabond',
    native: 'バガボンド',
    year: 1998,
    by: 'Takehiko Inoue',
    genres: ['Historical', 'Action'],
    status: 'Ongoing',
    score: 9.2,
    total: 327,
    progress: 327,
    synopsis: 'Musashi Miyamoto walks the road of the sword and slowly learns what strength is actually for.',
    category: 'Completed',
  }),
  t({
    id: 'blame',
    kind: 'manga',
    title: 'BLAME!',
    year: 1997,
    by: 'Tsutomu Nihei',
    genres: ['Sci-fi'],
    status: 'Finished',
    score: 8.5,
    total: 65,
    progress: 0,
    inLibrary: false,
    synopsis:
      'A silent wanderer climbs through an endless megastructure looking for a gene that could stop it growing.',
    category: 'Plan to read',
  }),

  // Anime
  t({
    id: 'frieren',
    kind: 'anime',
    title: 'Caminandes',
    year: 2023,
    by: 'Blender Institute',
    genres: ['Adventure', 'Drama', 'Fantasy'],
    status: 'Airing',
    score: 9.3,
    total: 28,
    progress: 4,
    fresh: 1,
    runtime: 24,
    left: 751,
    synopsis: 'Koro the llama keeps trying to reach the grass on the other side of the fence.',
    category: 'Watching',
    source: 'Open Movie Archive',
    updatedAgo: '2h',
  }),
  t({
    id: 'dandadan',
    kind: 'anime',
    title: 'Pepper & Carrot',
    year: 2024,
    by: 'Morevna Project',
    genres: ['Action', 'Comedy', 'Supernatural'],
    status: 'Airing',
    score: 8.6,
    total: 24,
    progress: 11,
    fresh: 1,
    runtime: 24,
    left: 182,
    synopsis: 'A young witch and her cat brew potions that never quite do what the book says.',
    category: 'Watching',
    source: 'Open Movie Archive',
    updatedAgo: '1d',
  }),
  t({
    id: 'apothecary',
    kind: 'anime',
    title: 'Morevna',
    year: 2023,
    by: 'Morevna Project',
    genres: ['Mystery', 'Drama', 'Historical'],
    status: 'Airing',
    score: 8.9,
    total: 48,
    progress: 30,
    runtime: 24,
    left: 1220,
    synopsis: 'An open-source anime retelling of a Russian folk tale, made with free software.',
    category: 'Watching',
    source: 'Open Movie Archive',
  }),
  t({
    id: 'orb',
    kind: 'anime',
    title: 'Big Buck Bunny',
    year: 2024,
    by: 'Blender Institute',
    genres: ['Drama', 'Historical'],
    status: 'Finished',
    score: 8.8,
    total: 25,
    progress: 25,
    runtime: 24,
    synopsis: 'A gentle giant rabbit gets even with three bullies of the forest.',
    category: 'Completed',
    source: 'Open Movie Archive',
  }),
  t({
    id: 'bocchi',
    kind: 'anime',
    title: 'Sprite Fright',
    year: 2022,
    by: 'Blender Studio',
    genres: ['Comedy', 'Music'],
    status: 'Finished',
    score: 8.8,
    total: 12,
    progress: 12,
    runtime: 24,
    synopsis: 'Teenagers on a woodland trip meet the mushroom sprites who live there.',
    category: 'Completed',
    source: 'Open Movie Archive',
  }),
  t({
    id: 'mushishi',
    kind: 'anime',
    title: 'Spring',
    year: 2005,
    by: 'Blender Studio',
    genres: ['Mystery', 'Slice of life'],
    status: 'Finished',
    score: 8.7,
    total: 26,
    progress: 9,
    runtime: 25,
    synopsis: 'A shepherd girl and her dog face ancient spirits to bring spring back.',
    category: 'On hold',
    source: 'Open Movie Archive',
  }),
  t({
    id: 'blue-box',
    kind: 'anime',
    title: 'Wing It!',
    year: 2024,
    by: 'Blender Studio',
    genres: ['Romance', 'Sports'],
    status: 'Airing',
    score: 8.0,
    total: 25,
    progress: 0,
    runtime: 24,
    synopsis: 'A rooster and a cat build a rocket out of whatever is in the barn.',
    category: 'Plan to watch',
    source: 'Open Movie Archive',
  }),
  t({
    id: 'pluto',
    kind: 'anime',
    title: 'Charge',
    year: 2023,
    by: 'Blender Studio',
    genres: ['Sci-fi', 'Mystery'],
    status: 'Finished',
    score: 8.6,
    total: 8,
    progress: 0,
    runtime: 60,
    inLibrary: false,
    synopsis: 'An old man risks everything for the last drop of energy in a robot factory.',
    category: 'Plan to watch',
    source: 'Open Movie Archive',
  }),

  // Movies & TV
  t({
    id: 'perfect-days',
    kind: 'movie',
    title: 'Sintel',
    year: 2023,
    by: 'Colin Levy',
    genres: ['Drama'],
    status: 'Released',
    score: 8.0,
    runtime: 124,
    left: 2880,
    synopsis: 'A lonely girl searches the world for the baby dragon she once saved.',
    category: 'Watching',
    source: 'Cinemeta',
  }),
  t({
    id: 'shogun',
    kind: 'tv',
    title: 'Open Movie Nights',
    year: 2024,
    by: 'Blender Studio',
    genres: ['Drama', 'Historical'],
    status: 'Airing',
    score: 8.7,
    total: 10,
    progress: 6,
    fresh: 0,
    runtime: 58,
    left: 2410,
    synopsis: 'An anthology of the Blender open movies.',
    category: 'Watching',
    source: 'Cinemeta',
  }),
  t({
    id: 'severance',
    kind: 'tv',
    title: 'Agent 327',
    year: 2022,
    by: 'Blender Animation Studio',
    genres: ['Thriller', 'Sci-fi'],
    status: 'Airing',
    score: 8.7,
    total: 19,
    progress: 14,
    fresh: 2,
    runtime: 50,
    left: 600,
    synopsis: 'Europe’s most underpaid secret agent goes undercover in a barbershop.',
    category: 'Watching',
    source: 'Cinemeta',
    updatedAgo: '4d',
  }),
  t({
    id: 'past-lives',
    kind: 'movie',
    title: 'Tears of Steel',
    year: 2023,
    by: 'Ian Hubert',
    genres: ['Romance', 'Drama'],
    status: 'Released',
    score: 7.9,
    runtime: 106,
    synopsis: 'Scientists in a future Amsterdam replay the moment a relationship broke.',
    category: 'Plan to watch',
  }),
  t({
    id: 'the-bear',
    kind: 'tv',
    title: 'Elephants Dream Stories',
    year: 2022,
    by: 'Blender Foundation',
    genres: ['Drama', 'Comedy'],
    status: 'Airing',
    score: 8.5,
    total: 38,
    progress: 18,
    runtime: 30,
    synopsis: 'Two men explore a strange machine, one room at a time.',
    category: 'On hold',
  }),
  t({
    id: 'dune-2',
    kind: 'movie',
    title: 'Cosmos Laundromat',
    year: 2024,
    by: 'Mathieu Auvray',
    genres: ['Sci-fi', 'Adventure'],
    status: 'Released',
    score: 8.5,
    runtime: 166,
    synopsis: 'A sheep on a desolate island meets a salesman with the gift of a lifetime.',
    category: 'Completed',
  }),
  t({
    id: 'aftersun',
    kind: 'movie',
    title: 'Elephants Dream',
    year: 2022,
    by: 'Bassam Kurdali',
    genres: ['Drama'],
    status: 'Released',
    score: 7.7,
    runtime: 101,
    synopsis: 'Two men explore a vast machine whose rules only one of them believes in.',
    category: 'Plan to watch',
  }),
  t({
    id: 'arcane',
    kind: 'tv',
    title: 'Hero',
    year: 2021,
    by: 'Daniel M. Lara',
    genres: ['Animation', 'Action'],
    status: 'Finished',
    score: 9.0,
    total: 18,
    progress: 18,
    runtime: 40,
    synopsis: 'A Grease Pencil short about a hero, a kingdom and a very big creature.',
    category: 'Completed',
  }),
  t({
    id: 'drive-my-car',
    kind: 'movie',
    title: 'Big Buck Bunny',
    year: 2021,
    by: 'Sacha Goedegebure',
    genres: ['Drama'],
    status: 'Released',
    score: 7.6,
    runtime: 179,
    inLibrary: false,
    synopsis: 'A gentle giant rabbit gets even with three bullies of the forest.',
    category: 'Plan to watch',
  }),
];

export function byMode(mode: ModeId): Title[] {
  return titles.filter((x) => modeKinds[mode].includes(x.kind));
}

export function findTitle(id: string): Title | undefined {
  return titles.find((x) => x.id === id);
}

/** The library's category tabs per mode, as the mobile libraries name them. */
export const categories: Record<ModeId, string[]> = {
  manga: ['Reading', 'Plan to read', 'On hold', 'Completed'],
  anime: ['Watching', 'Plan to watch', 'On hold', 'Completed'],
  movies: ['Watching', 'Plan to watch', 'On hold', 'Completed'],
};

export function continueItems(): Title[] {
  const order = [
    'frieren',
    'witch-hat',
    'severance',
    'dandadan',
    'sakamoto',
    'perfect-days',
    'shogun',
    'hikaru',
  ];
  return order.map((id) => findTitle(id)!).filter(Boolean);
}

export type Chapter = {
  id: string;
  number: number;
  name: string;
  date: string;
  read: boolean;
  scanlator: string;
  pages?: number;
  downloaded?: boolean;
  bookmarked?: boolean;
};

export function chaptersFor(x: Title): Chapter[] {
  const count = Math.min(x.total || 24, 40);
  return Array.from({ length: count }, (_, i) => {
    const n = x.total - i;
    const daysAgo = i * 7 + 2;
    return {
      id: `${x.id}-c${n}`,
      number: n,
      name:
        i % 5 === 0
          ? `Chapter ${n} · ${['The long road', 'Bread and salt', 'A quiet room', 'First snow', 'Lanterns'][i % 5]}`
          : `Chapter ${n}`,
      date:
        daysAgo < 7
          ? `${daysAgo} days ago`
          : new Date(2026, 10, 27 - daysAgo).toLocaleDateString('en-GB', {
              day: 'numeric',
              month: 'short',
              year: 'numeric',
            }),
      read: n <= x.progress,
      scanlator: i % 3 === 0 ? 'Official' : 'Night Owls',
      downloaded: i > 3 && i < 9,
      bookmarked: i === 6,
    };
  });
}

export type Episode = {
  id: string;
  number: number;
  season: number;
  name: string;
  runtime: number;
  aired: string;
  watched: boolean;
  progress: number;
  filler?: boolean;
  upcoming?: string;
};

const episodeNames = [
  'Llama Drama',
  'Gran Dillama',
  'Llamigos',
  'The Potion of Flight',
  'Rainbow Potions',
  'The Secret Ingredients',
  'Stroke of Genius',
  'The Potion Contest',
  'Operation Barbershop',
  'The Dragon’s Cave',
  'Winter on the Mountain',
  'The Last Fence',
];

export function episodesFor(x: Title): Episode[] {
  const count = Math.min(x.total || 12, 28);
  return Array.from({ length: count }, (_, i) => {
    const n = i + 1;
    return {
      id: `${x.id}-e${n}`,
      number: n,
      season: 1,
      name: episodeNames[i % episodeNames.length]!,
      runtime: x.runtime ?? 24,
      aired: new Date(2026, 8, 26 + i * 7).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' }),
      watched: n <= x.progress,
      progress: n === x.progress + 1 && x.left ? 1 - x.left / ((x.runtime ?? 24) * 60) : 0,
      upcoming: n > x.progress + 2 && x.status === 'Airing' && n === count ? 'in 2d 4h' : undefined,
    };
  });
}

export type CastMember = { name: string; role: string; native?: string };

export const sampleCast: CastMember[] = [
  { name: 'Koro', role: 'Lead' },
  { name: 'Pepper', role: 'Main' },
  { name: 'Carrot', role: 'Main' },
  { name: 'Saffron', role: 'Supporting' },
  { name: 'Oti', role: 'Supporting' },
  { name: 'Agent 327', role: 'Supporting' },
];

export const schedule: {
  day: string;
  date: number;
  today?: boolean;
  items: { id: string; time: string; episode: number }[];
}[] = [
  { day: 'Mon', date: 23, items: [{ id: 'apothecary', time: '17:00', episode: 31 }] },
  { day: 'Tue', date: 24, items: [] },
  { day: 'Wed', date: 25, items: [{ id: 'blue-box', time: '18:30', episode: 9 }] },
  { day: 'Thu', date: 26, items: [{ id: 'dandadan', time: '16:25', episode: 12 }] },
  {
    day: 'Fri',
    date: 27,
    items: [
      { id: 'frieren', time: '15:00', episode: 5 },
      { id: 'apothecary', time: '17:00', episode: 32 },
    ],
  },
  { day: 'Sat', date: 28, items: [] },
  {
    day: 'Sun',
    date: 29,
    today: true,
    items: [
      { id: 'frieren', time: '23:00', episode: 6 },
      { id: 'blue-box', time: '23:30', episode: 10 },
    ],
  },
];

export type Download = {
  id: string;
  titleId: string;
  label: string;
  progress: number;
  size: string;
  state: 'downloading' | 'queued' | 'paused' | 'done' | 'failed';
};

export const downloads: Download[] = [
  {
    id: 'd1',
    titleId: 'frieren',
    label: 'Episode 5 · 1080p',
    progress: 0.62,
    size: '412 MB',
    state: 'downloading',
  },
  {
    id: 'd2',
    titleId: 'witch-hat',
    label: 'Chapters 75–78',
    progress: 0.3,
    size: '86 MB',
    state: 'downloading',
  },
  {
    id: 'd3',
    titleId: 'dandadan',
    label: 'Episode 12 · 1080p',
    progress: 0,
    size: '398 MB',
    state: 'queued',
  },
  {
    id: 'd4',
    titleId: 'severance',
    label: 'S2 · E6 · 1080p',
    progress: 0.12,
    size: '1.4 GB',
    state: 'paused',
  },
  { id: 'd5', titleId: 'sakamoto', label: 'Chapters 151–153', progress: 1, size: '52 MB', state: 'done' },
  { id: 'd6', titleId: 'hikaru', label: 'Chapter 31', progress: 1, size: '18 MB', state: 'done' },
];

export type UpdateItem = {
  titleId: string;
  label: string;
  when: string;
  group: 'Today' | 'Yesterday' | 'This week';
};

export const updates: UpdateItem[] = [
  { titleId: 'frieren', label: 'Episode 5', when: '2 h ago', group: 'Today' },
  { titleId: 'sakamoto', label: 'Chapters 194–196', when: '3 h ago', group: 'Today' },
  { titleId: 'witch-hat', label: 'Chapters 77–78', when: '5 h ago', group: 'Today' },
  { titleId: 'dandadan', label: 'Episode 12', when: 'Yesterday, 16:40', group: 'Yesterday' },
  { titleId: 'blue-period', label: 'Chapter 80', when: 'Yesterday, 09:12', group: 'Yesterday' },
  { titleId: 'severance', label: 'S2 · Episodes 5–6', when: 'Wednesday', group: 'This week' },
  { titleId: 'hikaru', label: 'Chapter 34', when: 'Monday', group: 'This week' },
];

export const genres = [
  'Action',
  'Adventure',
  'Comedy',
  'Drama',
  'Fantasy',
  'Horror',
  'Mystery',
  'Romance',
  'Sci-fi',
  'Slice of life',
  'Sports',
  'Supernatural',
  'Thriller',
  'Historical',
  'Music',
];
