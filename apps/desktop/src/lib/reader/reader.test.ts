import { afterEach, describe, expect, it, vi } from 'vitest';
import { MockReaderSource } from './mock';
import { chapterLabel, clickStep, keyStep, missingChapters, pageLabel, resumeIndex } from './navigation';
import { autoScrollPxPerSecond, cssFilter, readerDefaults, sanitizeReaderPrefs } from './prefs';
import { ProgressThrottle, ProgressWriter, type ProgressState } from './progress';
import {
  pairSpreads,
  screenOrder,
  showsSpreads,
  singleSpreads,
  spreadIndexOf,
  spreadTarget,
  type SpreadUnit,
} from './spreads';
import type { ReaderChapterInfo } from './types';
import {
  StripLayout,
  anchorScroll,
  computeOffsets,
  indexAt,
  isNotchedWheel,
  medianAspect,
  visibleRange,
} from './virtual';
import { clampView, fitContent, initialView, spreadNatural, stepZoom, toggleZoom, zoomAt } from './zoom';

const page = (i: number, wide = false, group: string | null = 'c'): SpreadUnit => ({
  id: `p${i}`,
  group,
  wide,
});
const ids = (s: { ids: string[] }[]) => s.map((x) => x.ids.join('+'));

describe('spread pairing (iOS ReaderSpreads)', () => {
  it('pairs pages in reading order', () => {
    expect(
      ids(
        pairSpreads(
          [0, 1, 2, 3].map((i) => page(i)),
          false,
        ),
      ),
    ).toEqual(['p0+p1', 'p2+p3']);
  });

  it('keeps wide pages alone and re-pairs after them', () => {
    const units = [page(0), page(1), page(2, true), page(3), page(4)];
    expect(ids(pairSpreads(units, false))).toEqual(['p0+p1', 'p2', 'p3+p4']);
    // A wide page right after an odd one leaves that one alone.
    expect(ids(pairSpreads([page(0), page(1, true), page(2)], false))).toEqual(['p0', 'p1', 'p2']);
  });

  it('shift puts the first page of each chapter alone (cover offset)', () => {
    const units = [page(0), page(1), page(2), page(3), page(4)];
    expect(ids(pairSpreads(units, true))).toEqual(['p0', 'p1+p2', 'p3+p4']);
  });

  it('transitions stand alone and never pair across chapters', () => {
    const units: SpreadUnit[] = [
      { id: 'tprev', group: null, wide: false },
      page(0),
      page(1),
      page(2),
      { id: 'tnext', group: null, wide: false },
      { id: 'q0', group: 'd', wide: false },
    ];
    expect(ids(pairSpreads(units, true))).toEqual(['tprev', 'p0', 'p1+p2', 'tnext', 'q0']);
    expect(ids(pairSpreads([page(0), { id: 'q0', group: 'd', wide: false }], false))).toEqual(['p0', 'q0']);
  });

  it('orders a spread on screen: RTL puts the first page on the right; invert swaps', () => {
    const s = { ids: ['p12', 'p13'] };
    expect(screenOrder(s, false)).toEqual(['p12', 'p13']);
    expect(screenOrder(s, true)).toEqual(['p13', 'p12']);
    expect(screenOrder(s, true, true)).toEqual(['p12', 'p13']);
    expect(screenOrder(s, false, true)).toEqual(['p13', 'p12']);
  });

  it('moves by spreads and lands on the target spread’s last item', () => {
    const spreads = pairSpreads(
      [0, 1, 2, 3, 4].map((i) => page(i)),
      true,
    );
    expect(spreadIndexOf('p2', spreads)).toBe(1);
    expect(spreadTarget('p0', 1, spreads)).toBe('p2');
    expect(spreadTarget('p1', 1, spreads)).toBe('p4');
    expect(spreadTarget('p3', -1, spreads)).toBe('p2');
    expect(spreadTarget('p4', 1, spreads)).toBeNull();
    expect(spreadTarget('p0', -1, spreads)).toBeNull();
    expect(ids(singleSpreads([page(0), page(1)]))).toEqual(['p0', 'p1']);
  });

  it('automatic layout pairs only on windows wider than 1.4× their height', () => {
    expect(showsSpreads('auto', 1440, 900)).toBe(true);
    expect(showsSpreads('auto', 1200, 900)).toBe(false);
    expect(showsSpreads('single', 3000, 900)).toBe(false);
    expect(showsSpreads('double', 600, 900)).toBe(true);
  });
});

describe('navigation', () => {
  it('click zones follow the direction; the middle is neutral', () => {
    expect(clickStep(0.1, 'ltr')).toBe(-1);
    expect(clickStep(0.9, 'ltr')).toBe(1);
    expect(clickStep(0.1, 'rtl')).toBe(1);
    expect(clickStep(0.9, 'rtl')).toBe(-1);
    expect(clickStep(0.5, 'ltr')).toBe(0);
    expect(clickStep(0.9, 'vertical')).toBe(1);
  });

  it('keys: arrows follow the direction, page keys and Space always read on', () => {
    expect(keyStep('ArrowRight', 'ltr')).toBe(1);
    expect(keyStep('ArrowLeft', 'ltr')).toBe(-1);
    expect(keyStep('ArrowRight', 'rtl')).toBe(-1);
    expect(keyStep('ArrowLeft', 'rtl')).toBe(1);
    expect(keyStep('PageDown', 'rtl')).toBe(1);
    expect(keyStep('ArrowUp', 'vertical')).toBe(-1);
    expect(keyStep(' ', 'rtl')).toBe(1);
    expect(keyStep(' ', 'rtl', true)).toBe(-1);
    expect(keyStep('x', 'ltr')).toBe(0);
  });

  const ch = (number: number | null, extra: Partial<ReaderChapterInfo> = {}): ReaderChapterInfo => ({
    id: String(number),
    mangaId: 'm',
    mangaTitle: 'M',
    name: 'Bath',
    number,
    lastPageRead: 0,
    read: false,
    bookmarks: [],
    ...extra,
  });

  it('missing chapters: whole numbers skipped, either way, none when unknown', () => {
    expect(missingChapters(ch(152), ch(154))).toBe(1);
    expect(missingChapters(ch(152), ch(153))).toBe(0);
    expect(missingChapters(ch(152), ch(152.5))).toBe(0);
    expect(missingChapters(ch(154), ch(150))).toBe(3);
    expect(missingChapters(ch(null), ch(10))).toBe(0);
    expect(missingChapters(ch(3), null)).toBe(0);
  });

  it('labels pages and chapters', () => {
    expect(pageLabel([11, 12], 21)).toBe('12–13 / 21');
    expect(pageLabel([4], 21)).toBe('5 / 21');
    expect(chapterLabel(ch(152))).toBe('Ch. 152 Bath');
    expect(chapterLabel(ch(152, { name: 'Chapter 152' }))).toBe('Chapter 152');
    expect(chapterLabel(ch(7, { name: '' }))).toBe('Ch. 7');
  });

  it('resumes at the last page read, from the start for a finished chapter', () => {
    expect(resumeIndex(ch(1, { lastPageRead: 11 }), 21)).toBe(11);
    expect(resumeIndex(ch(1, { lastPageRead: 40 }), 21)).toBe(20);
    expect(resumeIndex(ch(1, { lastPageRead: 20, read: true }), 21)).toBe(0);
    expect(resumeIndex(ch(1, { lastPageRead: 5, read: true }), 21)).toBe(5);
  });
});

describe('strip virtualiser', () => {
  it('computes offsets with gaps and no trailing gap', () => {
    expect([...computeOffsets([100, 200, 50], 10)]).toEqual([0, 110, 320, 370]);
    expect([...computeOffsets([], 10)]).toEqual([0]);
  });

  it('finds the item at a height (gaps belong to the item before) and the visible range', () => {
    const o = computeOffsets([100, 200, 50], 10);
    expect(indexAt(o, 0)).toBe(0);
    expect(indexAt(o, 105)).toBe(0);
    expect(indexAt(o, 110)).toBe(1);
    expect(indexAt(o, 9999)).toBe(2);
    expect(indexAt(o, -5)).toBe(0);
    expect(visibleRange(o, 50, 330)).toEqual({ start: 0, end: 2 });
    expect(visibleRange(o, 120, 300)).toEqual({ start: 1, end: 1 });
  });

  it('anchors the scroll position when heights change', () => {
    // Above the viewport: the whole difference.
    expect(anchorScroll(1000, 0, 500, 800)).toBe(1300);
    // Under the top edge: the same fraction of that page stays at the top.
    expect(anchorScroll(1000, 800, 400, 800)).toBe(1200);
    // Below the top edge: nothing moves.
    expect(anchorScroll(1000, 1000, 400, 800)).toBe(1000);
    expect(anchorScroll(1000, 1500, 400, 800)).toBe(1000);
  });

  it('estimates unknown pages from the median known aspect and measures them later', () => {
    expect(medianAspect([1, 2, null, 3])).toBe(2);
    expect(medianAspect([null])).toBe(1.45);
    const l = new StripLayout([{ aspect: 2 }, { aspect: null }, { aspect: 3 }, { fixed: 100 }], 100, 0);
    expect([...l.heights]).toEqual([200, 250, 300, 100]);
    expect(l.known(1)).toBe(false);
    expect(l.measure(1, 1)).toEqual({ before: 250, after: 100 });
    expect(l.known(1)).toBe(true);
    expect(l.total).toBe(700);
    expect(l.measure(3, 5)).toEqual({ before: 100, after: 100 });
    l.resize(200, 10);
    expect([...l.heights]).toEqual([400, 200, 600, 100]);
    expect(l.total).toBe(1330);
    expect(l.range(450, 700)).toEqual({ start: 1, end: 2 });
  });

  it('tells notched mouse wheels from trackpads', () => {
    expect(isNotchedWheel({ deltaMode: 1, deltaX: 0, deltaY: 3 })).toBe(true);
    expect(isNotchedWheel({ deltaMode: 0, deltaX: 0, deltaY: 100 })).toBe(true);
    expect(isNotchedWheel({ deltaMode: 0, deltaX: 0, deltaY: 4.5 })).toBe(false);
    expect(isNotchedWheel({ deltaMode: 0, deltaX: 2, deltaY: 120 })).toBe(false);
  });
});

describe('zoom', () => {
  const stage = { w: 1000, h: 800 };

  it('fits content by height, width or original size, spreads at a common height', () => {
    expect(
      spreadNatural([
        { w: 1000, h: 1500 },
        { w: 500, h: 750 },
      ]),
    ).toEqual({ w: 2000, h: 1500 });
    expect(fitContent({ w: 1000, h: 1600 }, stage, 'height')).toEqual({ w: 500, h: 800 });
    expect(fitContent({ w: 1000, h: 1600 }, stage, 'width')).toEqual({ w: 1000, h: 1600 });
    expect(fitContent({ w: 300, h: 400 }, stage, 'original')).toEqual({ w: 300, h: 400 });
  });

  it('centres small content and starts tall content at the top (wide RTL content at the right)', () => {
    expect(initialView({ w: 500, h: 800 }, stage)).toEqual({ s: 1, x: 250, y: 0 });
    expect(initialView({ w: 1000, h: 1600 }, stage)).toEqual({ s: 1, x: 0, y: 0 });
    expect(initialView({ w: 1500, h: 800 }, stage, true)).toEqual({ s: 1, x: -500, y: 0 });
  });

  it('zooms around the pointer and clamps to 1–4×', () => {
    const content = { w: 1000, h: 800 };
    const v = zoomAt({ s: 1, x: 0, y: 0 }, 2, 250, 200, content, stage);
    expect(v).toEqual({ s: 2, x: -250, y: -200 });
    // The content point under the pointer stays put: (250 - x) / s is still 250.
    expect((250 - v.x) / v.s).toBe(250);
    expect(zoomAt(v, 10, 0, 0, content, stage).s).toBe(4);
    expect(zoomAt(v, 0.1, 0, 0, content, stage)).toEqual({ s: 1, x: 0, y: 0 });
  });

  it('never pans past an edge', () => {
    const content = { w: 1000, h: 800 };
    expect(clampView({ s: 2, x: 100, y: -5000 }, content, stage)).toEqual({ s: 2, x: 0, y: -800 });
  });

  it('double-click toggles 2× and back; keyboard steps', () => {
    const content = { w: 1000, h: 800 };
    const z = toggleZoom({ s: 1, x: 0, y: 0 }, 500, 400, content, stage);
    expect(z.s).toBe(2);
    expect(toggleZoom(z, 500, 400, content, stage).s).toBe(1);
    expect(stepZoom(1, 1)).toBe(1.25);
    expect(stepZoom(1.25, 1)).toBe(1.5);
    expect(stepZoom(4, 1)).toBe(4);
    expect(stepZoom(1.5, -1)).toBe(1.25);
    expect(stepZoom(1, -1)).toBe(1);
  });
});

describe('progress throttle (iOS ProgressWriteThrottle)', () => {
  afterEach(() => vi.useRealTimers());

  it('writes at most once per interval, forced writes at once', () => {
    const t = new ProgressThrottle(3000);
    expect(t.decide(0)).toEqual({ kind: 'now' });
    expect(t.decide(1000)).toEqual({ kind: 'later', ms: 2000 });
    expect(t.decide(1500, true)).toEqual({ kind: 'now' });
    expect(t.decide(4600)).toEqual({ kind: 'now' });
    expect(t.decide(-1)).toEqual({ kind: 'now' });
  });

  it('writes the latest page once the interval is up, read at once, and flushes', () => {
    vi.useFakeTimers();
    let now = 0;
    const writes: ProgressState[] = [];
    const w = new ProgressWriter(
      (p) => void writes.push(p),
      3000,
      () => now,
    );
    const s = (page: number, read = false, chapterId = 'a'): ProgressState => ({
      chapterId,
      page,
      total: 10,
      read,
    });
    w.update(s(0));
    now = 500;
    w.update(s(1));
    now = 900;
    w.update(s(2));
    expect(writes.map((x) => x.page)).toEqual([0]);
    now = 3000;
    vi.advanceTimersByTime(2500);
    expect(writes.map((x) => x.page)).toEqual([0, 2]);
    // The same page again writes nothing.
    w.update(s(2));
    expect(writes).toHaveLength(2);
    // Reaching the last page marks it read at once.
    now = 3100;
    w.update(s(9, true));
    expect(writes.at(-1)).toEqual(s(9, true));
    // Going back keeps it read; a chapter switch flushes the pending page.
    now = 3200;
    w.update(s(5));
    w.update(s(0, false, 'b'));
    expect(writes.at(-1)).toEqual(s(5, true));
    now = 6200;
    vi.advanceTimersByTime(3000);
    expect(writes.at(-1)).toEqual(s(0, false, 'b'));
    w.dispose();
  });
});

describe('prefs and filters', () => {
  it('sanitises field by field', () => {
    expect(sanitizeReaderPrefs(null)).toEqual(readerDefaults);
    const p = sanitizeReaderPrefs({ fit: 'width', stripGap: 30, autoScrollSpeed: 2.5, warmth: 40 });
    expect(p.fit).toBe('width');
    expect(p.stripGap).toBe(readerDefaults.stripGap);
    expect(p.autoScrollSpeed).toBe(readerDefaults.autoScrollSpeed);
    expect(p.warmth).toBe(40);
  });

  it('builds the CSS filter only from non-neutral values', () => {
    expect(cssFilter(readerDefaults)).toBe('none');
    expect(cssFilter({ ...readerDefaults, brightness: 80, grayscale: true })).toBe(
      'brightness(80%) grayscale(1)',
    );
  });

  it('auto-scroll speeds follow iOS (20 px/s, ×1.35 a level)', () => {
    expect(autoScrollPxPerSecond(1)).toBe(20);
    expect(autoScrollPxPerSecond(2)).toBeCloseTo(27);
    expect(Math.round(autoScrollPxPerSecond(10))).toBe(298);
  });
});

describe('mock source', () => {
  it('serves paged chapters with spreads and a 200-page strip', async () => {
    const m = new MockReaderSource(0);
    const r = await m.open('mock', 'ch-152');
    expect(r.pages).toHaveLength(21);
    expect(r.pages[7]!.width).toBe(2000);
    expect(r.prev?.id).toBe('ch-151');
    expect(r.next?.id).toBe('ch-154');
    expect(r.pages[0]!.src.startsWith('data:image/svg+xml')).toBe(true);
    const s = await m.open('mock-strip', 'ep-1');
    expect(s.pages).toHaveLength(200);
    expect(s.pages[1]!.width).toBeUndefined();
    await m.saveProgress('ep-1', 50, 200, false);
    expect((await m.open('mock-strip', 'ep-1')).chapter.lastPageRead).toBe(50);
  });
});
