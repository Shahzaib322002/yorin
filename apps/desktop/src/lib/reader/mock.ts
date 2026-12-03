import type { ReaderChapterInfo, ReaderDataSource, ReaderOpenResult, ReaderPage } from './types';

/**
 * The browser mock (no network): generated pages as SVG data URLs in a calm palette. `mock` is a paged series
 * (21-page chapters with a cover and two double-width spreads, chapter 153 missing so the gap warning shows);
 * `mock-strip` is a webtoon with 200-page chapters of varied heights, half of them without a size so the strip
 * has to measure them as they load.
 */
export type MockVariant = 'paged' | 'strip';

const PAPER = '#f4f1ea';
const INK = '#26252b';
const TINTS = ['#d9e4ec', '#e8dccf', '#dfe6d6', '#e6d9e3', '#d6dfe6', '#ece3cf', '#dde0ea'];
const SKIES = [
  ['#cfe0ea', '#f2e6d8'],
  ['#d9d4ea', '#f0e2e4'],
  ['#d4e6dc', '#efe9d6'],
  ['#e9dccf', '#d7dfe9'],
];

function rng(seed: number) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const url = (svg: string) => `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;

function pagedSvg(n: number, total: number, w: number, h: number, seed: number, cover: boolean): string {
  const r = rng(seed);
  const m = 56;
  let body = '';
  if (cover) {
    body += `<rect x="0" y="0" width="${w}" height="${h}" fill="#2f3a4a"/>
      <circle cx="${w * 0.62}" cy="${h * 0.36}" r="${w * 0.26}" fill="#e9c9a0" opacity="0.9"/>
      <circle cx="${w * 0.7}" cy="${h * 0.32}" r="${w * 0.24}" fill="#2f3a4a"/>
      <text x="${m}" y="${h - 220}" font-family="Georgia, serif" font-size="96" fill="${PAPER}">Mock Manga</text>
      <text x="${m}" y="${h - 150}" font-family="Helvetica, Arial" font-size="34" fill="#c9d3df" letter-spacing="6">VOLUME 16</text>`;
  } else {
    // A simple panel grid: rows of one to three panels.
    let y = m;
    const rows = 2 + Math.floor(r() * 3);
    const rowH = (h - m * 2 - (rows - 1) * 24) / rows;
    for (let row = 0; row < rows; row++) {
      const cols = 1 + Math.floor(r() * (w > h ? 4 : 3));
      const colW = (w - m * 2 - (cols - 1) * 20) / cols;
      for (let c = 0; c < cols; c++) {
        const x = m + c * (colW + 20);
        const tint = TINTS[Math.floor(r() * TINTS.length)]!;
        body += `<rect x="${x}" y="${y}" width="${colW}" height="${rowH}" fill="${tint}" stroke="${INK}" stroke-width="5"/>`;
        if (r() > 0.45) {
          const bw = Math.min(colW * 0.6, 260);
          body += `<ellipse cx="${x + colW * 0.3 + r() * colW * 0.4}" cy="${y + 40 + r() * rowH * 0.3}" rx="${bw / 2}" ry="${bw / 4}" fill="#fff" stroke="${INK}" stroke-width="3"/>`;
        }
        if (r() > 0.5) {
          body += `<path d="M${x + 10} ${y + rowH - 10} Q ${x + colW / 2} ${y + rowH * (0.3 + r() * 0.4)} ${x + colW - 10} ${y + rowH - 10}" fill="none" stroke="${INK}" stroke-opacity="0.35" stroke-width="4"/>`;
        }
      }
      y += rowH + 24;
    }
  }
  const label = cover
    ? ''
    : `<text x="${w / 2}" y="${h / 2 + 70}" text-anchor="middle" font-family="Helvetica, Arial" font-weight="700" font-size="${w > h ? 260 : 200}" fill="${INK}" fill-opacity="0.13">${n}</text>`;
  const folio = `<text x="${w - m}" y="${h - 22}" text-anchor="end" font-family="Helvetica, Arial" font-size="24" fill="${cover ? '#c9d3df' : INK}" fill-opacity="0.6">${n} / ${total}${w > h ? ' · spread' : ''}</text>`;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}"><rect width="${w}" height="${h}" fill="${PAPER}"/>${body}${label}${folio}</svg>`;
}

function stripSvg(n: number, w: number, h: number, seed: number, chapter: number): string {
  const r = rng(seed);
  const [a, b] = SKIES[chapter % SKIES.length]!;
  let body = '';
  const panels = Math.max(1, Math.round(h / 900));
  for (let i = 0; i < panels; i++) {
    const ph = (h / panels) * (0.55 + r() * 0.25);
    const py = (h / panels) * i + (h / panels - ph) / 2;
    const px = 60 + r() * 40;
    body += `<rect x="${px}" y="${py}" width="${w - px * 2}" height="${ph}" rx="6" fill="#fff" fill-opacity="0.55" stroke="${INK}" stroke-opacity="0.5" stroke-width="3"/>`;
    if (r() > 0.4) {
      body += `<ellipse cx="${w * (0.3 + r() * 0.4)}" cy="${py + 70}" rx="130" ry="52" fill="#fff" stroke="${INK}" stroke-opacity="0.6" stroke-width="3"/>`;
    }
  }
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}"><defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient></defs><rect width="${w}" height="${h}" fill="url(#g)"/>${body}<text x="${w / 2}" y="${Math.min(h - 40, 150)}" text-anchor="middle" font-family="Helvetica, Arial" font-weight="700" font-size="88" fill="${INK}" fill-opacity="0.2">${n}</text><text x="${w - 30}" y="${h - 24}" text-anchor="end" font-family="Helvetica, Arial" font-size="22" fill="${INK}" fill-opacity="0.5">${n} · ${w}×${h}</text></svg>`;
}

type MockChapter = { id: string; number: number; name: string; scanlator: string; pages: number };

const series: Record<string, { title: string; variant: MockVariant; chapters: MockChapter[] }> = {
  mock: {
    title: 'Mock Manga',
    variant: 'paged',
    chapters: [
      { id: 'ch-150', number: 150, name: 'Lanterns', scanlator: 'Quiet Scans', pages: 21 },
      { id: 'ch-151', number: 151, name: 'The Long Way', scanlator: 'Quiet Scans', pages: 21 },
      { id: 'ch-152', number: 152, name: 'Bath', scanlator: 'Quiet Scans', pages: 21 },
      { id: 'ch-154', number: 154, name: 'After the Rain', scanlator: 'Night Owl', pages: 19 },
    ],
  },
  'mock-strip': {
    title: 'Mock Webtoon',
    variant: 'strip',
    chapters: [
      { id: 'ep-1', number: 1, name: 'Spring', scanlator: 'Official', pages: 200 },
      { id: 'ep-2', number: 2, name: 'Summer', scanlator: 'Official', pages: 200 },
      { id: 'ep-3', number: 3, name: 'Autumn', scanlator: 'Official', pages: 200 },
    ],
  },
};

export class MockReaderSource implements ReaderDataSource {
  #progress = new Map<string, { page: number; read: boolean }>();
  #bookmarks = new Map<string, number[]>([['ch-152', [4]]]);
  latency: number;

  constructor(latency = 120) {
    this.latency = latency;
  }

  /** The default manga and chapter for a variant (the route's `?mock` without ids). */
  static start(variant: MockVariant): { mangaId: string; chapterId: string } {
    return variant === 'strip'
      ? { mangaId: 'mock-strip', chapterId: 'ep-1' }
      : { mangaId: 'mock', chapterId: 'ch-152' };
  }

  async open(mangaId: string, chapterId: string): Promise<ReaderOpenResult> {
    await new Promise((r) => setTimeout(r, this.latency));
    const s = series[mangaId] ?? series.mock!;
    const id = s === series[mangaId] ? mangaId : 'mock';
    const i = Math.max(
      0,
      s.chapters.findIndex((c) => c.id === chapterId),
    );
    const c = s.chapters[i]!;
    const info = (ch: MockChapter): ReaderChapterInfo => {
      const p = this.#progress.get(ch.id);
      return {
        id: ch.id,
        mangaId: id,
        mangaTitle: s.title,
        name: ch.name,
        number: ch.number,
        scanlator: ch.scanlator,
        lastPageRead: p?.page ?? (ch.id === 'ch-152' ? 11 : 0),
        read: p?.read ?? false,
        bookmarks: this.#bookmarks.get(ch.id) ?? [],
      };
    };
    const pages: ReaderPage[] = [];
    for (let n = 0; n < c.pages; n++) {
      const seed = (c.number * 1000 + n) * 7919;
      if (s.variant === 'strip') {
        const h = 600 + Math.round(rng(seed)() * 2600);
        const known = n % 2 === 0;
        pages.push({
          index: n,
          src: url(stripSvg(n + 1, 800, h, seed, c.number)),
          ...(known ? { width: 800, height: h } : {}),
        });
      } else {
        const wide = n === 7 || n === 14;
        const w = wide ? 2000 : 1000;
        pages.push({
          index: n,
          src: url(pagedSvg(n + 1, c.pages, w, 1500, seed, n === 0)),
          width: w,
          height: 1500,
        });
      }
    }
    const prev = s.chapters[i - 1];
    const next = s.chapters[i + 1];
    return { chapter: info(c), pages, prev: prev ? info(prev) : null, next: next ? info(next) : null };
  }

  async saveProgress(chapterId: string, page: number, total: number, read: boolean): Promise<void> {
    this.#progress.set(chapterId, { page, read });
    console.debug(`[reader mock] progress ${chapterId} ${page + 1}/${total}${read ? ' read' : ''}`);
  }

  async setBookmarks(chapterId: string, pages: number[]): Promise<void> {
    this.#bookmarks.set(chapterId, [...pages]);
  }
}
