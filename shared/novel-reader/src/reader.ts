import { type AnnotationIn, type HostMessage, type NextCard, type ReaderMessage, parseHostMessage, postToHost } from './bridge';
import {
  type ChapterId,
  type Locator,
  type ViewInfo,
  domTextLength,
  firstVisible,
  fromProgression,
  makeLocator,
  offsetInBlock,
  scrollTargetFor,
} from './locator';
import { fragmentOf, footnoteText, looksLikeMarker } from './notes';
import { buildSheet, type Sheet, type SheetKind } from './sheet';
import { type Opening, splitHeading } from './opening';
import { Pace, countWords } from './pace';
import { Pager } from './paginate';
import { type Block, type BlockRole, sanitizeBlocks } from './sanitize';
import {
  DEFAULT_SETTINGS,
  HIGHLIGHT_NAMES,
  type Settings,
  type StatusItem,
  type TapAction,
  applySettings,
  normalizeSettings,
  parseTapGrid,
  prefersDark,
  hasDropCap,
  hasSmartQuotes,
  prefersReducedMotion,
  scopePublisherCss,
} from './settings';
import { type Match, findMatches, matchAtOrAfter } from './search';
import {
  type Sentence,
  WebSpeech,
  chapterSentences,
  clearHighlight,
  clearMarks,
  highlightRange,
  markRange,
  sentenceAt,
} from './tts';

/** Scroll mode: how far above a restored line it sits, in em. */
export const RESTORE_INSET_EM = 0.75;
const POSITION_DEBOUNCE_MS = 500;
const WHEEL_COOLDOWN_MS = 350;
const SWIPE_MIN_PX = 50;
/** A touch has to move this far before it is a drag of the page. */
const DRAG_SLOP_PX = 10;
/** A drag lets go past this share of the page width, or faster than this (px per ms), and the page turns. */
const DRAG_TURN_SHARE = 0.25;
const DRAG_TURN_SPEED = 0.4;
/** Auto-scroll in scroll mode: lines per second for each step of `autoScroll` (3 ≈ 220 words a minute). */
const AUTOSCROLL_LINES_PER_STEP = 0.12;

export type Poster = (msg: ReaderMessage) => void;

/** A paragraph that is only a scene break: "* * *", "***", "⁂", "---", "# # #" (drawn as a centred ⁂). */
export const SCENE_BREAK = /^(?:[*＊]\s*){3,}$|^⁂$|^(?:[•·]\s*){3,}$|^(?:[-–—_=~]\s*){3,}$|^(?:#\s*){3,}$/;
/** The first paragraph that can carry a drop cap: starts with a letter, after an opening quote or bracket. */
const DROP_CAP_START = /^["'“‘«„(\[]?\p{L}/u;
const MAX_NOTE_TEXT = 1000;
/** Room kept for the running header and footer, px. */
const RUN_SPACE = 26;
/** Scrolling this far past the end of a chapter (scroll mode) opens the next one. */
const OVERSCROLL_PX = 160;

function el<K extends keyof HTMLElementTagNameMap>(
  doc: Document,
  tag: K,
  cls?: string,
  attrs: Record<string, string> = {},
): HTMLElementTagNameMap[K] {
  const e = doc.createElement(tag);
  if (cls) e.className = cls;
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
  return e;
}

/** One chapter of a continuous scroll: the reader's per-chapter fields. */
interface Section {
  chapter: ChapterId;
  baseUrl: string;
  title: string;
  kicker: string;
  html: string;
  chapterIndex: number;
  blocks: Block[];
  roles: (BlockRole | undefined)[];
  lengths: number[];
  words: number[];
  wordsBefore: number[];
  wordsTotal: number;
  blockEls: HTMLElement[];
  flow: HTMLElement;
  noteDoc: Document | null;
  sentences: Sentence[] | null;
  nextCard: NextCard | null;
  ann: AnnotationIn[];
}

export class Reader {
  readonly root: HTMLElement;
  readonly view: HTMLElement;
  flow: HTMLElement;
  private baseFlow: HTMLElement;
  private bar: HTMLElement;
  private fonts: HTMLStyleElement;
  private publisher: HTMLStyleElement;
  private dimEl: HTMLElement;
  private pager: Pager;
  private doc: Document;

  settings: Settings = DEFAULT_SETTINGS;
  blocks: Block[] = [];
  private lengths: number[] = [];
  private chapter: ChapterId = 0;
  private baseUrl = '';
  private title = '';
  private css = '';
  private words: number[] = [];
  private wordsBefore: number[] = [];
  private wordsTotal = 0;
  private pace = new Pace();
  private sentences: Sentence[] | null = null;
  private spoken: number | null = null;
  private speech: WebSpeech;
  private autoTimer: ReturnType<typeof setInterval> | undefined;
  private autoFrame = 0;
  private autoEnded = false;
  private darkQuery: MediaQueryList | null = null;
  private blockEls: HTMLElement[] = [];
  private positionTimer: ReturnType<typeof setTimeout> | undefined;
  private rafPending = false;
  private wheelUntil = 0;
  private swipedAt = 0;
  private downX = 0;
  private downY = 0;
  private opened = false;
  /** Paged mode shows whole pages, so the exact character asked for may sit mid-page; kept while its page is shown. */
  private anchor: { block: number; offset: number } | null = null;
  /** The page the anchor was placed on (paged mode): the anchor is stale once the page differs. */
  private anchorPage = -1;
  private kicker = '';
  private bookTitle = '';
  private html = '';
  private bookWords: number[] = [];
  private chapterIndex = -1;
  private bookEstimated = false;
  /** Words on one page in the current layout (measured, kept while reading; 0 = not yet). */
  private wpp = 0;
  private wppKey = '';
  private turnAnims: Animation[] = [];
  private turnSeq = 0;
  /** Paged mode: the page strip is moving (a drag of the finger, or the glide to a page); scroll events are not reading. */
  private dragging = false;
  private glideFrame = 0;
  private glideTo = -1;
  private glideSeq = 0;
  /** A cover or curl turn in progress: the layer with the page that moves, over the real view (already on the other page). */
  private sheet: { s: Sheet; kind: SheetKind; from: number; to: number; p: number; go: boolean; frame: number } | null = null;
  private drag: { id: number; x0: number; y0: number; base: number; on: boolean; box: HTMLElement | null; boxX: number; samples: { t: number; x: number }[] } | null = null;
  private slots: { head: HTMLElement[]; foot: HTMLElement[] } = { head: [], foot: [] };
  private clockTimer: ReturnType<typeof setInterval> | undefined;
  private nextCard: NextCard | null = null;
  private noteDoc: Document | null = null;
  private roles: (BlockRole | undefined)[] = [];
  private runHead: HTMLElement;
  private runFoot: HTMLElement;
  private ribbon: HTMLButtonElement;
  private popup: HTMLElement | null = null;
  private query = '';
  private matches: Match[] = [];
  private matchSpans: HTMLElement[][] = [];
  private current = -1;
  private ann: AnnotationIn[] = [];
  private pending = 0;
  private overscroll = 0;
  private bookmarked = false;
  private selTimer: ReturnType<typeof setTimeout> | undefined;
  /** Continuous scroll: every chapter shown, in order (the live fields hold the active one), and which one is active. */
  private cont = false;
  private secs: Section[] = [];
  private activeSec = 0;
  /** The host draws the selection actions (the system menu): no bar of our own. */
  private hostSel = false;
  private touching = false;

  constructor(
    private win: Window & typeof globalThis,
    mount: HTMLElement,
    private post: Poster = (m) => postToHost(m, win),
  ) {
    const doc = (this.doc = win.document);
    this.fonts = el(doc, 'style');
    this.publisher = el(doc, 'style');
    this.dimEl = el(doc, 'div', 'nr-dim', { 'aria-hidden': 'true' });
    this.root = el(doc, 'div', 'nr', { id: 'nr-root' });
    this.view = el(doc, 'div', 'nr-view', { id: 'nr-view', tabindex: '0', role: 'document' });
    this.flow = this.baseFlow = el(doc, 'article', 'nr-flow', { id: 'nr-flow' });
    this.bar = el(doc, 'div', 'nr-progress', { 'aria-hidden': 'true' });
    this.bar.appendChild(el(doc, 'i'));
    this.view.appendChild(this.flow);
    this.runHead = el(doc, 'div', 'nr-run nr-run-head', { 'aria-hidden': 'true' });
    this.runFoot = el(doc, 'div', 'nr-run nr-run-foot', { 'aria-hidden': 'true' });
    for (const [bar, list] of [
      [this.runHead, this.slots.head],
      [this.runFoot, this.slots.foot],
    ] as const) {
      for (const k of ['l', 'c', 'r']) {
        const sp = el(doc, 'span', `nr-slot nr-slot-${k}`);
        bar.appendChild(sp);
        list.push(sp);
      }
    }
    this.clockTimer = setInterval(() => {
      if (this.opened && this.usesItem('clock')) this.updateRunning(this.currentLocator());
    }, 20000);
    this.ribbon = el(doc, 'button', 'nr-ribbon', { type: 'button', 'aria-label': 'Remove bookmark', hidden: '' });
    this.ribbon.addEventListener('click', (e) => {
      e.stopPropagation();
      this.toggleBookmark();
    });
    this.root.append(this.fonts, this.publisher, this.view, this.runHead, this.runFoot, this.ribbon, this.bar, this.dimEl);
    mount.appendChild(this.root);
    this.pager = new Pager(this.view, this.flow);
    this.speech = new WebSpeech(win, {
      onSentence: (id) => this.highlight(id, true),
      onEnd: () => {
        this.highlight(null);
        this.post({ type: 'ttsChapterEnd', chapter: this.chapter });
      },
      onState: (state, error) => this.post(error ? { type: 'ttsState', state, error } : { type: 'ttsState', state }),
    });
    this.settings = normalizeSettings({ reduceMotion: prefersReducedMotion(win) });
    this.apply();
    this.listen();
  }

  /** The app's appearance for `followSystem`: the host's `systemDark`, else the web view's colour scheme. */
  private get dark(): boolean {
    return this.settings.systemDark ?? prefersDark(this.win);
  }

  private apply() {
    applySettings(this.root, this.settings, this.fonts, this.dark);
    this.publisher.textContent = this.settings.publisherStyles === 'on' && this.css ? scopePublisherCss(this.css) : '';
  }

  private hidden = (i: number) => this.settings.images === 'hide' && this.blocks[i]?.tag === 'img';

  announceReady() {
    this.post({ type: 'ready' });
  }

  // ---- host -> reader -------------------------------------------------------------------------------------

  receive(raw: unknown): void {
    const msg = parseHostMessage(raw);
    if (!msg) return;
    this.handle(msg);
  }

  private handle(msg: HostMessage) {
    switch (msg.type) {
      case 'open':
        return this.open(msg);
      case 'settings':
        return this.updateSettings(msg.settings);
      case 'goto':
        return this.goto(msg);
      case 'next':
        return this.turn(1);
      case 'prev':
        return this.turn(-1);
      case 'tts':
        return this.tts(msg);
      case 'search':
        return this.search(msg.query, msg.near);
      case 'searchStep':
        return this.searchStep(msg.dir);
      case 'annotations':
        this.ann = msg.items.filter((a) => a && typeof a === 'object' && a.locator && Number.isFinite(a.locator.block));
        this.paintAnnotations();
        return this.afterMove();
      case 'toggleBookmark':
        return this.toggleBookmark();
      case 'closePopups':
        return this.closePopup();
      case 'continuous':
        this.cont = msg.on;
        if (!msg.on) this.resetSections();
        return;
      case 'append':
        return this.append(msg);
      case 'activateChapter':
        return this.activateChapter(msg.chapter);
      case 'chrome':
        this.root.toggleAttribute('data-chrome', msg.on);
        return;
      case 'hostSelection':
        this.hostSel = msg.on;
        return;
      case 'highlightSelection':
        return this.highlightSelection(msg.color);
      case 'readAloudSelection': {
        const info = this.selectionInfo();
        if (!info) return;
        this.post({ type: 'readAloudHere', chapter: this.chapter, id: info.sentence });
        this.win.getSelection?.()?.removeAllRanges();
        return;
      }
    }
  }

  private sanitized(html: string): Block[] {
    const r = sanitizeBlocks(html, { baseUrl: this.baseUrl, smart: hasSmartQuotes(this.settings) });
    this.roles = r.roles;
    return r.blocks;
  }

  private open(msg: Extract<HostMessage, { type: 'open' }>) {
    this.resetSections();
    this.speech.stop(false);
    this.sentences = null;
    this.spoken = null;
    this.autoEnded = false;
    this.chapter = msg.chapter;
    this.baseUrl = msg.baseUrl ?? '';
    this.title = msg.title ?? '';
    this.bookTitle = typeof msg.book === 'string' ? msg.book.slice(0, 120) : '';
    this.html = msg.html;
    this.bookWords = Array.isArray(msg.chapters)
      ? msg.chapters.slice(0, 20000).map((n) => (typeof n === 'number' && Number.isFinite(n) && n > 0 ? Math.round(n) : 0))
      : [];
    this.chapterIndex = typeof msg.chapterIndex === 'number' ? Math.trunc(msg.chapterIndex) : -1;
    if (this.chapterIndex < 0 || this.chapterIndex >= this.bookWords.length) this.bookWords = [];
    this.bookEstimated = msg.chaptersEstimated === true;
    this.kicker = typeof msg.kicker === 'string' ? msg.kicker.slice(0, 80) : '';
    this.nextCard = msg.next && typeof msg.next.title === 'string' ? msg.next : null;
    this.overscroll = 0;
    this.closePopup();
    this.query = '';
    this.matches = [];
    this.matchSpans = [];
    this.current = -1;
    this.ann = [];
    this.css = typeof msg.css === 'string' ? msg.css : '';
    if (msg.settings) this.settings = normalizeSettings(msg.settings, this.settings);
    this.pace.seed = this.settings.wpm;
    this.loadBlocks(msg.html);
    this.render();
    this.apply();
    this.opened = true;
    this.layoutAndRestore(msg.locator ?? null, true);
    this.view.focus({ preventScroll: true });
    this.win.document.fonts?.ready.then(() => this.relayoutAtAnchor());
    this.schedulePosition(0);
    this.restartAuto();
  }

  private loadBlocks(html: string) {
    this.blocks = this.sanitized(html);
    try {
      this.noteDoc = new DOMParser().parseFromString(html, 'text/html');
    } catch {
      this.noteDoc = null;
    }
    this.lengths = this.blocks.map((b) => b.text.length);
    this.words = this.blocks.map((b) => countWords(b.text));
    this.wordsBefore = [];
    let sum = 0;
    for (const w of this.words) {
      this.wordsBefore.push(sum);
      sum += w;
    }
    this.wordsTotal = sum;
  }

  private updateSettings(partial: Partial<Settings>) {
    const before = this.settings;
    this.settings = normalizeSettings(partial, this.settings);
    this.pace.seed = this.settings.wpm;
    // The host sends the whole settings again for a battery tick or a repeated message: nothing to lay out then.
    const changed = (Object.keys(this.settings) as (keyof Settings)[]).filter((k) => !Object.is(before[k], this.settings[k]) && JSON.stringify(before[k]) !== JSON.stringify(this.settings[k]));
    if (this.opened && changed.every((k) => k === 'batteryLevel' || k === 'wpm')) {
      if (changed.length > 0) this.updateProgress();
      return;
    }
    if (this.opened && hasSmartQuotes(before) !== hasSmartQuotes(this.settings)) {
      // The text itself changes (curly quotes, dashes), so the blocks are made again; the place is kept by progression.
      const loc = this.currentLocator();
      this.blocks = this.sanitized(this.html);
      this.lengths = this.blocks.map((b) => b.text.length);
      this.words = this.blocks.map((b) => countWords(b.text));
      let sum = 0;
      this.wordsBefore = this.words.map((w) => (sum += w) - w);
      this.wordsTotal = sum;
      this.sentences = null;
      this.render();
      this.apply();
      const at = fromProgression(this.lengths, loc.progression);
      this.layoutAndRestore({ chapter: this.chapter, block: at.block, offset: at.offset, progression: loc.progression }, false);
      this.schedulePosition();
    } else if (this.opened && before.chapterTitle !== this.settings.chapterTitle) {
      const loc = this.currentLocator();
      this.render();
      if (this.spoken !== null) this.highlight(this.spoken, false);
      this.apply();
      this.layoutAndRestore(loc, false);
      this.schedulePosition();
    } else {
      if (before.dropCap !== this.settings.dropCap || before.kind !== this.settings.kind) this.decorate();
      this.relayout(true);
    }
    if (before.autoScroll !== this.settings.autoScroll || before.autoPageSeconds !== this.settings.autoPageSeconds || before.mode !== this.settings.mode) {
      this.restartAuto();
    }
  }

  private goto(msg: Extract<HostMessage, { type: 'goto' }>) {
    if (!this.opened) return;
    if (msg.locator) {
      this.restore(msg.locator);
    } else if (typeof msg.page === 'number') {
      this.anchor = null;
      this.pager.goToPage(msg.page);
    } else if (typeof msg.progression === 'number') {
      const at = fromProgression(this.lengths, msg.progression);
      this.restore({ chapter: this.chapter, block: at.block, offset: at.offset, progression: msg.progression });
    }
    this.afterMove();
  }

  // ---- rendering ------------------------------------------------------------------------------------------

  private render() {
    const title = this.settings.chapterTitle ? this.title : '';
    const doc = this.doc;
    this.flow.replaceChildren();
    this.blockEls = [];
    // A chapter that opens with its own title heading (EPUB parts and chapters) doesn't get the header twice.
    // The heading may say a little more or less than the title ("Chapter 4" over "Chapter 4: Tide", or a part
    // heading before it), so one of the first two blocks counts when either text contains the other in whole words
    // (a heading "1" doesn't swallow the title "Chapter 12").
    const norm = (t: string) => ` ${t.toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim()} `;
    const want = norm(title);
    const repeating =
      want.trim().length > 0
        ? this.blocks.slice(0, 2).findIndex((b) => {
            if (!/^h[1-6]$/.test(b.tag)) return false;
            const got = norm(b.text ?? '');
            return got.trim().length > 0 && (got.includes(want) || want.includes(got));
          })
        : -1;
    // The heading that opens the chapter: the one repeating the title, else the first of the first two that reads
    // like "Chapter 2: The Stair" or "4. A Letter".
    let opening = repeating;
    let split: Opening | null = null;
    if (opening < 0) {
      // Only a heading that numbers the chapter the same way as its title (or a title without a number).
      const ts = title ? splitHeading(title) : null;
      const tk = ts ? ts.kicker + ts.title : undefined;
      opening = this.blocks
        .slice(0, 2)
        .findIndex((b) => /^h[1-6]$/.test(b.tag) && !!splitHeading(b.text) && (!tk || ((x) => x.kicker + x.title === tk)(splitHeading(b.text)!)));
      if (opening >= 0 && title && !tk) opening = -1;
    }
    if (opening >= 0) split = splitHeading(this.blocks[opening]!.text);
    // The chapter opening: a small kicker ("Chapter two") over the title, centred, with room above.
    if (title && repeating < 0 && !(opening >= 0 && split)) {
      const sp = this.kicker ? null : splitHeading(title);
      const h = el(doc, 'header', 'nr-title');
      const kicker = this.kicker || sp?.kicker || '';
      if (kicker) h.appendChild(el(doc, 'p', 'nr-kicker')).textContent = kicker;
      const h1 = el(doc, 'h1');
      h1.textContent = sp ? sp.title : title;
      if (sp?.numeral) h1.className = 'nr-numeral';
      h.appendChild(h1);
      this.flow.appendChild(h);
    }
    // An image and its caption stay together (one unit, never split over two pages); the rows of a table are one box
    // that scrolls sideways.
    let table: HTMLElement | null = null;
    let unit: HTMLElement | null = null;
    for (const b of this.blocks) {
      let e: HTMLElement;
      const role = this.roles[b.index];
      let host: HTMLElement = this.flow;
      if (role === 'row') {
        if (!table) {
          table = el(doc, 'div', 'nr-scroll nr-table');
          this.flow.appendChild(table);
        }
        host = table;
      } else table = null;
      if (unit && role === 'caption') {
        host = unit;
        unit = null;
      } else if (b.tag === 'img' && this.roles[b.index + 1] === 'caption') {
        unit = el(doc, 'div', 'nr-unit');
        this.flow.appendChild(unit);
        host = unit;
      } else unit = null;
      if (b.tag === 'hr') {
        e = el(doc, 'hr', 'nr-b');
      } else if (b.tag === 'img') {
        e = el(doc, 'figure', 'nr-b nr-img');
        const img = el(doc, 'img', undefined, { src: b.src ?? '', alt: b.alt ?? '' });
        img.draggable = false;
        e.appendChild(img);
      } else {
        e = el(doc, b.tag, 'nr-b');
        e.innerHTML = b.html; // built by sanitize(): escaped text and a fixed tag set
        if (b.tag === 'li') e.setAttribute('data-marker', b.marker ?? '');
        if (b.tag === 'p' && SCENE_BREAK.test(b.text.trim())) e.classList.add('nr-sb');
        if (role === 'caption') e.classList.add('nr-cap');
        if (role === 'code') e.classList.add('nr-code', 'nr-scroll');
      }
      e.dataset.b = String(b.index);
      if (b.dir) e.setAttribute('dir', b.dir);
      if (b.lang) e.setAttribute('lang', b.lang);
      if (b.index === opening) {
        e.classList.add('nr-open');
        const kicker = split ? split.kicker : this.kicker;
        if (split) {
          // The leading "Chapter 2: " stays in the text (offsets, search, read aloud) but is not drawn.
          if (split.prefix > 0) markRange(e, 0, split.prefix, 'nr-pre');
          if (split.numeral) e.classList.add('nr-numeral');
        }
        if (kicker) {
          const k = el(doc, 'p', 'nr-kicker');
          k.textContent = kicker;
          this.flow.appendChild(k);
        }
      }
      host.appendChild(e);
      this.blockEls.push(e);
    }
    if (this.nextCard) {
      const c = el(doc, 'div', 'nr-next', { role: 'button', tabindex: '0' });
      const k = el(doc, 'span', 'nr-next-k');
      k.textContent = 'Next';
      const t = el(doc, 'strong');
      t.textContent = this.nextCard.title;
      c.append(k, t);
      if (this.nextCard.detail) {
        const d = el(doc, 'span', 'nr-next-d');
        d.textContent = this.nextCard.detail;
        c.appendChild(d);
      }
      c.addEventListener('keydown', (ev) => {
        if (ev.key === 'Enter' || ev.key === ' ') {
          ev.preventDefault();
          ev.stopPropagation();
          this.post({ type: 'chapterEnd', chapter: this.chapter });
        }
      });
      this.flow.appendChild(c);
    }
    this.markNoterefs();
    this.decorate();
    this.refreshMarks();
  }

  /** Links that point at a footnote get a small raised look (their text is not touched). */
  private markNoterefs() {
    const doc = this.noteDoc;
    if (!doc) return;
    this.flow.querySelectorAll('a[href]').forEach((a) => {
      const text = (a.textContent ?? '').trim();
      if (text.length > 4) return;
      const href = a.getAttribute('href') ?? '';
      // A marker that points into another file of the book is taken for a note too (its file is fetched when tapped).
      if (footnoteText(doc, fragmentOf(href), text) || (this.otherFile(href) && fragmentOf(href) && looksLikeMarker(text))) a.classList.add('nr-noteref');
    });
  }

  /** Drop cap and small-caps first line on the chapter's first paragraph (pure CSS: the text is not touched). */
  private decorate() {
    this.flow.querySelectorAll('.nr-dc').forEach((n) => n.classList.remove('nr-dc'));
    if (!hasDropCap(this.settings)) return;
    for (let i = 0; i < Math.min(this.blocks.length, 8); i++) {
      const b = this.blocks[i];
      if (b.tag !== 'p' || SCENE_BREAK.test(b.text.trim())) continue;
      if (b.text.length >= 40 && DROP_CAP_START.test(b.text)) this.blockEls[i]?.classList.add('nr-dc');
      break;
    }
  }

  // ---- layout and positions -------------------------------------------------------------------------------

  private info(): ViewInfo {
    return { mode: this.pager.mode, view: this.view, pageSize: this.pager.pageSize, hidden: this.hidden };
  }

  /** Re-layout (settings change, resize, fonts loaded), keeping the first visible character in place. */
  relayout(keep = true) {
    if (!this.opened) return;
    const loc = keep ? this.currentLocator() : null;
    this.apply();
    this.layoutAndRestore(loc, false);
    this.schedulePosition();
  }

  /**
   * Late layout changes (fonts and images finishing loading) shift the pages after a restore. In paged mode the
   * restored character is the truth until the reader turns a page, so it is restored again, not re-derived from
   * whatever is now on the page (that would drift towards the start of the chapter).
   */
  private relayoutAtAnchor() {
    if (!this.opened) return;
    const a = this.anchor;
    if (a && this.pager.mode === 'paged' && this.anchorPage === this.pager.page && this.blockEls[a.block]) {
      const len = domTextLength(this.blockEls[a.block]);
      this.apply();
      this.layoutAndRestore(makeLocator(this.chapter, this.lengths, a.block, Math.min(a.offset, len)), false);
      this.schedulePosition();
    } else {
      this.relayout();
    }
  }

  /** The appended chapters take the base flow's layout styles. */
  private styleExtras() {
    for (const c of this.secs) if (c.flow !== this.baseFlow) c.flow.style.cssText = this.baseFlow.style.cssText;
    // Held chapters run into each other: only the first keeps the room above and the last the room below.
    const last = this.secs.length - 1;
    this.secs.forEach((c, i) => {
      c.flow.classList.toggle('nr-extra', i > 0);
      if (this.pager.mode === 'paged') return;
      if (i > 0) c.flow.style.paddingTop = '0';
      if (i < last) c.flow.style.paddingBottom = '0';
    });
  }

  private layoutOptions() {
    const s = this.settings;
    return {
      mode: s.mode,
      marginH: s.marginH,
      marginV: s.marginV,
      maxWidth: s.maxWidth,
      columns: s.columns,
      runTop: s.showHeader && this.hasItems('head') ? RUN_SPACE : 0,
      runBottom: s.showFooter && this.hasItems('foot') ? RUN_SPACE : 0,
    };
  }

  private layoutAndRestore(loc: Locator | null, initial: boolean) {
    this.endTurn();
    const opts = this.layoutOptions();
    this.pager.layout(opts);
    this.styleExtras();
    // A spread draws its chapter opening without the room above (both pages start on the same line).
    const cols = String(this.pager.columns);
    if (this.root.dataset.cols !== cols) {
      this.root.dataset.cols = cols;
      this.pager.layout(opts);
    }
    this.measurePage();
    if (loc) this.restore(loc);
    else if (initial) this.pager.goToPage(0);
    this.updateProgress();
  }

  private restore(loc: Locator) {
    let i = Math.min(Math.max(loc.block, 0), this.blockEls.length - 1);
    let offset = loc.offset;
    // A hidden image sits where the next shown block starts.
    if (this.hidden(i)) {
      let j = i;
      while (j < this.blockEls.length && this.hidden(j)) j++;
      if (j < this.blockEls.length) {
        i = j;
        offset = 0;
      } else {
        while (i > 0 && this.hidden(i)) i--;
        offset = this.lengths[i] ?? 0;
      }
    }
    const blockEl = this.blockEls[i];
    if (!blockEl) return;
    // The very start of the chapter includes the title header above block 0.
    const target = i === 0 && offset <= 0 ? 0 : scrollTargetFor(blockEl, offset, this.info());
    if (target === null) return;
    this.anchor = { block: i, offset };
    if (this.pager.mode === 'paged') {
      this.pager.goToPage(target);
      this.anchorPage = this.pager.page;
    } else {
      // A little air above the restored line (about one line) rather than its very top edge; the line stays the
      // first one whose top is in view, so the saved locator does not drift. Paged mode lands on the page itself.
      const inset = target > 0 ? Math.round(RESTORE_INSET_EM * (parseFloat(getComputedStyle(this.view).fontSize) || 16)) : 0;
      this.pager.scrollToY(Math.max(0, target - inset));
    }
  }

  currentLocator(): Locator {
    if (this.blockEls.length === 0) return { chapter: this.chapter, block: 0, offset: 0, progression: 0 };
    const a = this.anchor;
    if (a && this.pager.mode === 'paged' && this.blockEls[a.block]) {
      const t = scrollTargetFor(this.blockEls[a.block], a.offset, this.info());
      if (t === this.pager.page) {
        return makeLocator(this.chapter, this.lengths, a.block, Math.min(a.offset, domTextLength(this.blockEls[a.block])));
      }
    }
    this.anchor = null;
    if (a && this.hidden(a.block)) this.anchor = null;
    const at = firstVisible(this.blockEls, this.info());
    const len = domTextLength(this.blockEls[at.block]);
    return makeLocator(this.chapter, this.lengths, at.block, Math.min(at.offset, len));
  }

  // ---- reader -> host -------------------------------------------------------------------------------------

  private updateProgress() {
    const loc = this.currentLocator();
    const bar = this.bar.firstElementChild as HTMLElement | null;
    if (bar) bar.style.width = `${Math.round(loc.progression * 1000) / 10}%`;
    this.updateRunning(loc);
    this.updateRibbon();
  }

  /** Words left and whole minutes left at the measured pace, from a locator. */
  private timeLeft(loc: Locator): { wordsLeft: number; minutes: number; wpm: number } {
    const read = this.wordsAt(loc.block, loc.offset);
    const wordsLeft = Math.max(0, Math.round(this.wordsTotal - read));
    const wpm = this.pace.wpm;
    return { wordsLeft, wpm, minutes: wordsLeft > 0 ? Math.max(1, Math.round(wordsLeft / wpm)) : 0 };
  }

  private hasItems(bar: 'head' | 'foot'): boolean {
    const s = this.settings;
    const v = bar === 'head' ? [s.headerLeft, s.headerCentre, s.headerRight] : [s.footerLeft, s.footerCentre, s.footerRight];
    return v.some((x) => x !== 'none');
  }

  private usesItem(item: StatusItem): boolean {
    const s = this.settings;
    return [s.headerLeft, s.headerCentre, s.headerRight, s.footerLeft, s.footerCentre, s.footerRight].includes(item);
  }

  /** Words per page of this layout, measured on the open chapter. Kept while the layout (and chapter) stays the same
   * kind of page, so "page 142 of 356" does not wobble from one chapter to the next; a chapter of three screens or
   * fewer is too short to measure and keeps the last value. */
  private measurePage() {
    const s = this.settings;
    const key = [s.fontSize, s.fontWeight, s.lineSpacing, s.paragraphSpacing, s.paragraphIndent, s.letterSpacing, s.wordSpacing, s.font, s.customFontName, s.marginH, s.marginV, s.maxWidth, s.mode, this.pager.columns, this.view.clientWidth, this.view.clientHeight, s.showHeader, s.showFooter].join('|');
    const screens = this.pager.pages * (this.pager.mode === 'paged' ? this.pager.columns : 1);
    if (key === this.wppKey && this.wpp > 0) return;
    if (screens >= 4 && this.wordsTotal > 0) {
      // The last page is part-full: count it as half.
      this.wpp = Math.max(20, this.wordsTotal / (screens - 0.5));
      this.wppKey = key;
    } else if (this.wpp === 0 && this.wordsTotal > 0) {
      this.wpp = Math.max(20, this.wordsTotal / Math.max(1, screens - 0.5));
    }
  }

  /** The book's numbers at a locator: estimated page, pages, percent and minutes left. `~` when guessed. */
  private bookStats(loc: Locator): { page: number; pages: number; percent: number; minutes: number; guessed: boolean } {
    const read = this.wordsAt(loc.block, loc.offset);
    const known = this.bookWords.length > 0;
    let before = 0;
    let total = this.wordsTotal;
    if (known) {
      before = this.bookWords.slice(0, this.chapterIndex).reduce((a, b) => a + b, 0);
      const rest = this.bookWords.slice(this.chapterIndex + 1).reduce((a, b) => a + b, 0);
      total = before + this.wordsTotal + rest;
    }
    const wpp = this.wpp || 250;
    const done = before + read;
    const left = Math.max(0, total - done);
    return {
      page: Math.floor(done / wpp) + 1,
      pages: Math.max(1, Math.ceil(total / wpp)),
      percent: total > 0 ? Math.min(1, done / total) : 0,
      minutes: left > 0 ? Math.max(1, Math.round(left / this.pace.wpm)) : 0,
      guessed: this.bookEstimated || !known || this.settings.kind === 'web',
    };
  }

  private slotText(item: StatusItem, loc: Locator, right: boolean): string {
    const s = this.settings;
    const cols = this.pager.mode === 'paged' ? this.pager.columns : 1;
    const side = right && cols === 2 ? 1 : 0;
    const minutes = (m: number) => (m <= 0 ? '' : m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min left` : `${m} min left`);
    switch (item) {
      case 'chapterTitle':
        return this.title;
      case 'bookTitle':
        return this.bookTitle;
      case 'pageChapter':
        return `${this.pager.page * cols + 1 + side} / ${this.pager.pages * cols} in chapter`;
      case 'pageBook': {
        const b = this.bookStats(loc);
        const at = Math.min(b.pages, b.page + side);
        return `Page ${b.guessed ? '~' : ''}${at} of ${b.pages}`;
      }
      case 'percentBook': {
        const b = this.bookStats(loc);
        return `${b.guessed ? '~' : ''}${Math.round(b.percent * 100)}%`;
      }
      case 'percentChapter':
        return `${Math.round(loc.progression * 100)}%`;
      case 'timeLeftChapter':
        return minutes(this.timeLeft(loc).minutes);
      case 'timeLeftBook': {
        const b = this.bookStats(loc);
        return b.minutes > 0 && b.guessed ? `~${minutes(b.minutes)}` : minutes(b.minutes);
      }
      case 'clock':
        try {
          return new Date().toLocaleTimeString(s.lang || undefined, { hour: 'numeric', minute: '2-digit' });
        } catch {
          return '';
        }
      case 'battery':
        return s.batteryLevel === null ? '' : `${Math.round(s.batteryLevel * 100)}%`;
      default:
        return '';
    }
  }

  /** The status header and footer: three slots each (left, centre, right), in the page margins (paged) or as a quiet
   * bar over the text (scroll). A spread numbers each page: the left slot the left page, the others the right one. */
  private updateRunning(loc: Locator) {
    const s = this.settings;
    this.root.style.setProperty('--nr-padx', `${this.pager.padX}px`);
    for (const [bar, el, list, items] of [
      ['head', this.runHead, this.slots.head, [s.headerLeft, s.headerCentre, s.headerRight]],
      ['foot', this.runFoot, this.slots.foot, [s.footerLeft, s.footerCentre, s.footerRight]],
    ] as const) {
      const on = this.opened && (bar === 'head' ? s.showHeader : s.showFooter) && items.some((x) => x !== 'none');
      el.hidden = !on;
      if (!on) continue;
      items.forEach((item, i) => {
        const t = this.slotText(item, loc, i > 0);
        if (list[i]!.textContent !== t) list[i]!.textContent = t;
      });
    }
  }

  private schedulePosition(delay = POSITION_DEBOUNCE_MS) {
    if (this.positionTimer !== undefined) clearTimeout(this.positionTimer);
    this.positionTimer = setTimeout(() => this.emitPosition(), delay);
  }

  emitPosition() {
    if (this.positionTimer !== undefined) clearTimeout(this.positionTimer);
    this.positionTimer = undefined;
    if (!this.opened) return;
    this.trackSections();
    const locator = this.currentLocator();
    const read = this.wordsAt(locator.block, locator.offset);
    this.pace.sample(String(this.chapter), read, Date.now());
    const { wpm, wordsLeft } = this.timeLeft(locator);
    const { page, pages } = this.sectionPages();
    this.post({
      type: 'position',
      locator,
      page,
      pages,
      progress: locator.progression,
      wordsLeft,
      wpm,
      minutesLeft: wordsLeft > 0 ? Math.max(1, Math.round(wordsLeft / wpm)) : 0,
      bookmarked: this.bookmarked,
      bookPage: this.bookStats(locator).page,
      bookPages: this.bookStats(locator).pages,
      wordsPerPage: Math.round(this.wpp || 250),
    });
  }

  /** Page x of y for the chapter on screen: with several chapters held (continuous scroll) the pager counts them all. */
  private sectionPages(): { page: number; pages: number } {
    const size = this.pager.pageSize;
    if (this.secs.length < 2 || this.pager.mode === 'paged' || size <= 0) return { page: this.pager.page, pages: this.pager.pages };
    const vr = this.view.getBoundingClientRect();
    const r = this.secs[this.activeSec].flow.getBoundingClientRect();
    const pages = Math.max(1, Math.ceil((r.height - 1) / size));
    const at = Math.round((vr.top - r.top) / size);
    return { page: Math.min(pages - 1, Math.max(0, at)), pages };
  }

  /** Words before (block, offset). */
  private wordsAt(block: number, offset: number): number {
    const b = this.blocks[block];
    if (!b) return this.wordsTotal;
    return (this.wordsBefore[block] ?? 0) + (offset > 0 ? countWords(b.text.slice(0, offset)) : 0);
  }

  private afterMove() {
    this.trackSections();
    this.schedulePosition();
    if (!this.rafPending) {
      this.rafPending = true;
      const raf = this.win.requestAnimationFrame?.bind(this.win) ?? ((f: FrameRequestCallback) => setTimeout(f, 16));
      raf(() => {
        this.rafPending = false;
        this.updateProgress();
      });
    }
  }

  /** The animation for a turn, or 'none' (also when motion is reduced, or the web view cannot animate). */
  private turnKind(): Settings['pageTurn'] {
    if (this.settings.reduceMotion || prefersReducedMotion(this.win) || typeof this.view.animate !== 'function') return 'none';
    const k = this.settings.pageTurn;
    return k;
  }

  /** Cover and curl: the page that moves is a layer made of only the blocks on that page (sheet.ts), not of the chapter. */
  private startSheet(kind: SheetKind, dir: 1 | -1, from: number, to: number) {
    const view = this.view;
    view.scrollLeft = dir === 1 ? from : to;
    const s = buildSheet(this.root, this.runHead, view, this.flow, this.pager.pageSize, kind, dir);
    view.scrollLeft = dir === 1 ? to : from;
    this.sheet = { s, kind, from, to, p: 0, go: true, frame: 0 };
  }

  /** Moves the sheet to progress `toP` (1: the turn completes, 0: it is given up) and then lands. */
  private runSheet(toP: number, ms: number) {
    const sh = this.sheet;
    if (!sh) return;
    this.dragging = false;
    if (sh.frame) this.win.cancelAnimationFrame?.(sh.frame);
    sh.frame = 0;
    sh.go = toP >= 1;
    const raf = this.win.requestAnimationFrame?.bind(this.win);
    const from = sh.p;
    if (ms <= 0 || !raf || Math.abs(from - toP) < 0.01) {
      this.finishSheet();
      return;
    }
    let t0 = -1;
    const step = (now: number) => {
      if (this.sheet !== sh) return;
      if (t0 < 0) t0 = now;
      const k = Math.min(1, Math.max(0, (now - t0) / ms));
      if (k >= 1) {
        sh.frame = 0;
        this.finishSheet();
        return;
      }
      sh.p = from + (toP - from) * (1 - (1 - k) ** 3);
      sh.s.set(sh.p);
      sh.frame = raf(step);
    };
    sh.frame = raf(step);
    // No frames (a hidden page) must not leave the layer over the page.
    setTimeout(() => {
      if (this.sheet === sh) this.finishSheet();
    }, ms + 150);
  }

  /** Takes the layer away and lands the view on the page the turn went to (or came from, when given up). */
  private finishSheet() {
    const sh = this.sheet;
    if (!sh) return;
    this.sheet = null;
    if (sh.frame) this.win.cancelAnimationFrame?.(sh.frame);
    this.view.scrollLeft = sh.go ? sh.to : sh.from;
    sh.s.remove();
    this.afterMove();
  }

  /** A finger drag in cover or curl: the layer follows it; going the other way swaps the page underneath. */
  private dragSheet(d: NonNullable<Reader['drag']>, dx: number, kind: SheetKind) {
    const W = this.pager.pageSize;
    const dir: 1 | -1 = dx < 0 ? 1 : -1;
    if (this.sheet && this.sheet.s.dir !== dir) {
      this.view.scrollLeft = this.sheet.from;
      this.sheet.s.remove();
      this.sheet = null;
    }
    if (!this.sheet) {
      const target = d.base + dir;
      if (target < 0 || target >= this.pager.pages) return;
      this.startSheet(kind, dir, d.base * W, target * W);
      this.sheet!.go = false;
    }
    const sh = this.sheet!;
    sh.p = Math.min(1, Math.abs(dx) / (W || 1));
    sh.s.set(sh.p);
  }

  private turnMs(base: number): number {
    return Math.round(base * ({ fast: 0.55, normal: 1, slow: 1.8 }[this.settings.pageTurnSpeed] ?? 1));
  }

  /** Ends a turn animation that is still running (a new turn, a relayout). */
  private endTurn() {
    this.turnSeq++;
    for (const a of this.turnAnims) a.cancel();
    this.turnAnims = [];
    this.finishSheet();
    this.endGlide(true);
  }

  /** Stops a glide or drag of the page strip, landing on the page it was heading for. */
  private endGlide(land: boolean) {
    if (this.glideFrame) this.win.cancelAnimationFrame?.(this.glideFrame);
    this.glideFrame = 0;
    if (this.glideTo >= 0 && land) this.view.scrollLeft = this.glideTo;
    this.glideTo = -1;
    this.glideSeq++;
    this.dragging = false;
    this.drag = null;
  }

  /**
   * Slides the page strip to scrollLeft `to`: only the scroll offset changes, so a frame costs one repaint of the
   * visible text (no copy of the chapter, no extra layer), and a finger drag uses the very same strip.
   */
  private glide(to: number, ms: number) {
    const view = this.view;
    const from = view.scrollLeft;
    const raf = this.win.requestAnimationFrame?.bind(this.win);
    this.endGlide(false);
    if (ms <= 0 || Math.abs(from - to) < 1 || !raf) {
      view.scrollLeft = to;
      this.afterMove();
      return;
    }
    this.glideTo = to;
    let t0 = -1;
    const step = (now: number) => {
      if (t0 < 0) t0 = now;
      const k = Math.min(1, Math.max(0, (now - t0) / ms));
      if (k >= 1) {
        this.glideFrame = 0;
        this.glideTo = -1;
        view.scrollLeft = to;
        this.afterMove();
        return;
      }
      view.scrollLeft = from + (to - from) * (1 - (1 - k) ** 3);
      this.glideFrame = raf(step);
    };
    this.glideFrame = raf(step);
    // No frames (a hidden page) must not leave the strip short of its page.
    const token = ++this.glideSeq;
    setTimeout(() => {
      if (token === this.glideSeq && this.glideTo >= 0) {
        this.endGlide(true);
        this.afterMove();
      }
    }, ms + 150);
  }

  private get moving(): boolean {
    return this.dragging || this.glideTo >= 0 || this.sheet !== null;
  }

  /** The page-turn animation, after the move (`from`: the scroll offset before it). Only offsets and the opacity of the
   * viewport-sized page move: nothing is copied and no layer is as wide as the chapter. */
  private animateTurn(dir: 1 | -1, kind: Settings['pageTurn'], from: number) {
    if (kind === 'slide') {
      const to = this.view.scrollLeft;
      this.view.scrollLeft = from;
      this.glide(to, this.turnMs(240));
      return;
    }
    if (kind === 'cover' || kind === 'curl') {
      this.startSheet(kind, dir, from, this.view.scrollLeft);
      this.runSheet(1, this.turnMs(kind === 'curl' ? 320 : 260));
      return;
    }
    const frames: Keyframe[] =
      kind === 'fade'
        ? [{ opacity: 0.35 }, { opacity: 1 }]
        : kind === 'scroll'
          ? [{ transform: `translateY(${dir * Math.round(this.view.clientHeight * 0.2)}px)`, opacity: 0.3 }, { transform: 'translateY(0)', opacity: 1 }]
          : null!;
    if (!frames) return;
    const ms = this.turnMs(kind === 'fade' ? 180 : 260);
    const a = this.view.animate(frames, { duration: ms, easing: 'cubic-bezier(.2,.8,.2,1)', fill: 'both' });
    this.turnAnims.push(a);
    const token = ++this.turnSeq;
    const done = () => {
      if (token === this.turnSeq) this.endTurn();
    };
    a.onfinish = done;
    setTimeout(done, ms + 120);
  }

  private turn(dir: 1 | -1) {
    if (!this.opened) return;
    const paged = this.pager.mode === 'paged';
    this.endTurn();
    const kind = paged ? this.turnKind() : 'none';
    const from = this.view.scrollLeft;
    const moved = dir === 1 ? this.pager.next() : this.pager.prev();
    if (moved) {
      if (paged) this.animateTurn(dir, kind, from);
      if (!this.moving) this.afterMove();
    } else {
      this.post(dir === 1 ? { type: 'chapterEnd', chapter: this.chapter } : { type: 'chapterStart', chapter: this.chapter });
    }
  }

  // ---- input ----------------------------------------------------------------------------------------------

  private listen() {
    const { win, view } = this;
    win.addEventListener('resize', () => this.relayout());
    if (typeof win.ResizeObserver === 'function') {
      let last = '';
      new win.ResizeObserver(() => {
        const k = `${view.clientWidth}x${view.clientHeight}`;
        if (k !== last) {
          const first = last === '';
          last = k;
          if (!first) this.relayout();
        }
      }).observe(view);
    }
    // Images change the layout when they arrive (`load` does not bubble: capture it).
    view.addEventListener('load', () => this.relayoutAtAnchor(), true);
    view.addEventListener('error', () => this.relayoutAtAnchor(), true);
    view.addEventListener('scroll', () => this.opened && !this.moving && this.afterMove(), { passive: true });
    win.document.addEventListener('visibilitychange', () => {
      if (win.document.visibilityState === 'hidden') this.emitPosition();
      this.restartAuto();
    });
    this.darkQuery = win.matchMedia?.('(prefers-color-scheme: dark)') ?? null;
    const onScheme = () => {
      if (this.settings.followSystem && this.settings.systemDark === null) this.apply();
    };
    this.darkQuery?.addEventListener?.('change', onScheme);
    win.addEventListener('pagehide', () => this.emitPosition());

    // Auto-scroll waits while a finger or the pointer is down.
    const release = () => (this.touching = false);
    win.addEventListener('pointerup', release);
    view.addEventListener('touchstart', () => (this.touching = true), { passive: true });
    win.addEventListener('touchend', release);
    win.addEventListener('touchcancel', release);
    view.addEventListener('pointerdown', (e) => {
      this.touching = true;
      this.downX = e.clientX;
      this.downY = e.clientY;
      if (e.pointerType === 'mouse' || !this.opened || this.pager.mode !== 'paged' || this.settings.pageTurn === 'scroll') return;
      this.endGlide(true);
      this.finishSheet();
      // A table or code box that is wider than the page scrolls under the finger instead of turning the page.
      const box = (e.target as Element | null)?.closest?.('.nr-scroll') as HTMLElement | null;
      const wide = box && box.scrollWidth > box.clientWidth + 1 ? box : null;
      this.drag = { id: e.pointerId, x0: e.clientX, y0: e.clientY, base: this.pager.page, on: false, box: wide, boxX: wide?.scrollLeft ?? 0, samples: [] };
    });
    view.addEventListener('pointermove', (e) => this.onDragMove(e));
    view.addEventListener('pointercancel', (e) => {
      if (this.drag?.on && this.drag.id === e.pointerId) this.finishDrag(this.drag, e.clientX, true);
      else if (this.drag?.id === e.pointerId) this.drag = null;
    });
    view.addEventListener('pointerup', (e) => {
      const d = this.drag;
      if (d && d.id === e.pointerId) {
        this.drag = null;
        if (d.on) return this.finishDrag(d, e.clientX, false);
      }
      const dx = e.clientX - this.downX;
      const dy = e.clientY - this.downY;
      // A swipe is a touch or pen gesture; a mouse drag selects text (and a selection is never a page turn).
      if (e.pointerType === 'mouse' || !this.win.getSelection?.()?.isCollapsed) return;
      // Only the vertical turn is left to this: the others follow the finger (onDragMove).
      if (this.pager.mode === 'paged' && this.settings.pageTurn === 'scroll' && Math.abs(dy) > SWIPE_MIN_PX && Math.abs(dy) > Math.abs(dx) * 1.5) {
        this.swipedAt = Date.now();
        this.turn(dy < 0 ? 1 : -1);
      }
    });
    view.addEventListener('click', (e) => this.onClick(e));
    this.view.addEventListener('mouseup', () => {
      // The selection is final once the mouse is up (and a double click has selected the word).
      if (this.selTimer !== undefined) clearTimeout(this.selTimer);
      this.selTimer = setTimeout(() => {
        const sel = this.win.getSelection?.();
        if (sel && !sel.isCollapsed && this.opened && !this.hostSel && !this.popup?.classList.contains('nr-note')) this.showSelectionBar();
      }, 30);
    });
    win.document.addEventListener('selectionchange', () => {
      const sel = win.getSelection?.();
      if ((!sel || sel.isCollapsed) && this.popup?.classList.contains('nr-sel')) this.closePopup();
    });
    view.addEventListener(
      'wheel',
      (e) => {
        if (this.pager.mode !== 'paged') {
          // Scrolling on past the end of the chapter continues to the next one.
          if (this.nextCard && e.deltaY > 0 && this.pager.atEnd) {
            this.overscroll += e.deltaY;
            if (this.overscroll >= OVERSCROLL_PX) {
              this.overscroll = 0;
              this.post({ type: 'chapterEnd', chapter: this.chapter });
            }
          } else if (e.deltaY < 0) this.overscroll = 0;
          return;
        }
        const box = (e.target as Element | null)?.closest?.('.nr-scroll') as HTMLElement | null;
        if (box && box.scrollWidth > box.clientWidth + 1 && Math.abs(e.deltaX) > Math.abs(e.deltaY)) {
          e.preventDefault();
          box.scrollLeft += e.deltaX;
          return;
        }
        e.preventDefault();
        const now = Date.now();
        const d = Math.abs(e.deltaY) >= Math.abs(e.deltaX) ? e.deltaY : e.deltaX;
        if (now < this.wheelUntil || Math.abs(d) < 4) return;
        this.wheelUntil = now + WHEEL_COOLDOWN_MS;
        this.turn(d > 0 ? 1 : -1);
      },
      { passive: false },
    );
    win.document.addEventListener('keydown', (e) => {
      this.root.dataset.keys = '1';
      this.onKey(e);
    });
    win.document.addEventListener('pointerdown', () => delete this.root.dataset.keys);
  }

  /** A touch or pen moving sideways in paged mode: the page follows the finger. A long press that selects text, or a
   * mostly vertical move, is not a drag. */
  private onDragMove(e: PointerEvent) {
    const d = this.drag;
    if (!d || d.id !== e.pointerId) return;
    const dx = e.clientX - d.x0;
    const dy = e.clientY - d.y0;
    if (!d.on) {
      if (Math.abs(dx) < DRAG_SLOP_PX && Math.abs(dy) < DRAG_SLOP_PX) return;
      if (Math.abs(dx) < Math.abs(dy) * 1.2 || !this.win.getSelection?.()?.isCollapsed) {
        this.drag = null;
        return;
      }
      d.on = true;
      this.dragging = true;
      this.closePopup();
      try {
        this.view.setPointerCapture(e.pointerId);
      } catch {
        /* the pointer is already gone */
      }
    }
    d.samples.push({ t: e.timeStamp, x: e.clientX });
    if (d.samples.length > 6) d.samples.shift();
    const max = Math.max(0, (this.pager.pages - 1) * this.pager.pageSize);
    if (d.box) {
      d.box.scrollLeft = d.boxX - dx;
      return;
    }
    const kind = this.turnKind();
    if (kind === 'cover' || kind === 'curl') return this.dragSheet(d, dx, kind);
    this.view.scrollLeft = Math.min(max, Math.max(0, d.base * this.pager.pageSize - dx));
  }

  /** The finger is up: the page settles on the next or previous one (far enough or fast enough) or snaps back. */
  private finishDrag(d: NonNullable<Reader['drag']>, x: number, cancelled: boolean) {
    this.swipedAt = Date.now();
    this.drag = null;
    if (d.box) {
      this.dragging = false;
      return;
    }
    const W = this.pager.pageSize;
    const dx = x - d.x0;
    const first = d.samples[0];
    const last = d.samples[d.samples.length - 1];
    const v = first && last && last.t > first.t ? (last.x - first.x) / (last.t - first.t) : 0;
    const fast = Math.abs(v) > DRAG_TURN_SPEED;
    const go = !cancelled && (fast || Math.abs(dx) > W * DRAG_TURN_SHARE);
    const dir: 1 | -1 = (fast ? v : dx) < 0 ? 1 : -1;
    let target = d.base;
    if (go) {
      const next = d.base + dir;
      if (next < 0 || next >= this.pager.pages) {
        this.post(dir === 1 ? { type: 'chapterEnd', chapter: this.chapter } : { type: 'chapterStart', chapter: this.chapter });
      } else {
        target = next;
      }
    }
    const sh = this.sheet;
    if (sh) {
      const ok = go && dir === sh.s.dir;
      this.runSheet(ok ? 1 : 0, Math.max(90, Math.round(this.turnMs(240) * (ok ? 1 - sh.p : sh.p))));
      return;
    }
    const kind = this.turnKind();
    const left = Math.abs(this.view.scrollLeft - target * W) / (W || 1);
    this.glide(target * W, kind === 'none' ? 0 : Math.max(90, Math.round(this.turnMs(240) * left)));
  }

  private onClick(e: MouseEvent) {
    if (Date.now() - this.swipedAt < 400) return;
    const target = e.target as Element | null;
    if (this.popup) {
      this.closePopup();
      return;
    }
    if (target?.closest?.('.nr-next')) {
      this.post({ type: 'chapterEnd', chapter: this.chapter });
      return;
    }
    const sel0 = this.win.getSelection?.();
    const hl = target?.closest?.('.nr-hl') as HTMLElement | null;
    if (hl?.dataset.id && (!sel0 || sel0.isCollapsed)) {
      this.editHighlight(hl.dataset.id, hl.getBoundingClientRect());
      return;
    }
    const link = target?.closest?.('a[href], .ext[data-href]') as HTMLElement | null;
    if (link) {
      e.preventDefault();
      const external = !link.hasAttribute('href');
      const raw = link.getAttribute(external ? 'data-href' : 'href') ?? '';
      if (!external && this.noteDoc) {
        // A footnote opens in a popover; the page never jumps.
        const note = footnoteText(this.noteDoc, fragmentOf(raw), link.textContent ?? '');
        if (note) {
          this.showFootnote(note, link.getBoundingClientRect());
          return;
        }
        const other = this.otherFile(raw);
        if (other && fragmentOf(raw)) {
          void this.crossNote(other, raw, link);
          return;
        }
      }
      this.tapLink(raw, external);
      return;
    }
    const sel = this.win.getSelection?.();
    if (sel && !sel.isCollapsed) return;
    const r = this.view.getBoundingClientRect();
    const s = this.settings;
    const action = tapAction((e.clientX - r.left) / (r.width || 1), (e.clientY - r.top) / (r.height || 1), s.tapZones, s.tapGrid, s.invertTaps);
    if (action === 'none') return;
    if (action === 'bookmark') return this.toggleBookmark();
    // In scroll mode taps do not turn pages: every one is a tap on the centre.
    if ((action === 'prev' || action === 'next') && this.pager.mode === 'paged') return this.turn(action === 'next' ? 1 : -1);
    this.post({ type: 'tapCentre' });
  }

  private tapLink(raw: string, external: boolean) {
    let href = raw;
    if (!external && this.baseUrl) {
      try {
        href = new URL(raw, this.baseUrl).href;
      } catch {
        /* keep raw */
      }
    }
    this.post({ type: 'linkTapped', href, external, chapter: this.chapter });
  }

  /** The URL (without fragment) of another file of the book that `raw` points into, or null (same file, or not a file this page can fetch). */
  private otherFile(raw: string): string | null {
    if (!this.baseUrl || !raw || raw.startsWith('#')) return null;
    try {
      const u = new URL(raw, this.baseUrl);
      const here = new URL(this.baseUrl);
      const loc = this.win.location;
      // Only the host's own scheme serves book files (a web novel's pages are remote: no fetch from here).
      if (u.protocol !== loc.protocol || u.host !== loc.host) return null;
      u.hash = '';
      here.hash = '';
      return u.href === here.href ? null : u.href;
    } catch {
      return null;
    }
  }

  private noteFiles = new Map<string, Promise<Document | null>>();

  private noteFile(url: string): Promise<Document | null> {
    let p = this.noteFiles.get(url);
    if (!p) {
      if (this.noteFiles.size >= 6) this.noteFiles.delete(this.noteFiles.keys().next().value!);
      const fetcher = this.win.fetch?.bind(this.win);
      p = (fetcher ? fetcher(url) : Promise.reject(new Error('no fetch')))
        .then((r) => (r.ok ? r.text() : null))
        .then((t) => (t ? new DOMParser().parseFromString(t, 'text/html') : null))
        .catch(() => null);
      this.noteFiles.set(url, p);
      void p.then((d) => d ?? this.noteFiles.delete(url));
    }
    return p;
  }

  /** A note in another file of the book (`notes.xhtml#n1`): same popover as a note in this file; a link that is no note is tapped as usual. */
  private async crossNote(url: string, raw: string, link: HTMLElement) {
    const chapter = this.chapter;
    const rect = link.getBoundingClientRect();
    const doc = await this.noteFile(url);
    if (chapter !== this.chapter || !this.opened) return;
    const note = doc ? footnoteText(doc, fragmentOf(raw), link.textContent ?? '', link.classList.contains('nr-noteref')) : null;
    if (note) this.showFootnote(note, rect);
    else this.tapLink(raw, false);
  }

  // ---- auto-scroll ----------------------------------------------------------------------------------------

  private stopAuto() {
    if (this.autoTimer !== undefined) clearInterval(this.autoTimer);
    this.autoTimer = undefined;
    if (this.autoFrame) this.win.cancelAnimationFrame?.(this.autoFrame);
    this.autoFrame = 0;
  }

  /** Paged: turn every `autoPageSeconds`. Scroll: scroll smoothly at `autoScroll` speed. Posts chapterEnd once. */
  private restartAuto() {
    this.stopAuto();
    const s = this.settings;
    if (!this.opened || s.autoScroll <= 0 || this.win.document.visibilityState === 'hidden') return;
    if (s.mode === 'paged') {
      this.autoTimer = setInterval(() => {
        if (this.autoEnded) return;
        if (this.pager.atEnd) this.autoEnded = true;
        this.turn(1);
      }, s.autoPageSeconds * 1000);
      return;
    }
    if (typeof this.win.requestAnimationFrame !== 'function') return;
    let last = 0;
    let carry = 0;
    const tick = (t: number) => {
      if (last && !this.touching) {
        const lineH = (parseFloat(getComputedStyle(this.view).fontSize) || 16) * this.settings.lineSpacing;
        carry += ((t - last) / 1000) * lineH * AUTOSCROLL_LINES_PER_STEP * this.settings.autoScroll;
        const px = Math.floor(carry);
        if (px >= 1) {
          carry -= px;
          if (this.pager.atEnd) {
            if (!this.autoEnded) {
              this.autoEnded = true;
              this.post({ type: 'chapterEnd', chapter: this.chapter });
            }
          } else {
            this.anchor = null;
            this.view.scrollTop += px;
          }
        }
      }
      last = t;
      this.autoFrame = this.win.requestAnimationFrame(tick);
    };
    this.autoFrame = this.win.requestAnimationFrame(tick);
  }

  // ---- read aloud -----------------------------------------------------------------------------------------

  private ensureSentences(): Sentence[] {
    if (!this.sentences) this.sentences = chapterSentences(this.blocks, this.settings.lang);
    return this.sentences;
  }

  /** The sentence at the first visible character. */
  private visibleSentence(): number {
    const loc = this.currentLocator();
    return sentenceAt(this.ensureSentences(), loc.block, loc.offset);
  }

  private tts(msg: Extract<HostMessage, { type: 'tts' }>) {
    if (msg.action === 'voices') {
      void this.speech.voices().then((voices) => this.post({ type: 'ttsVoices', voices }));
      return;
    }
    if (!this.opened) return;
    switch (msg.action) {
      case 'sentences': {
        const list = this.ensureSentences();
        this.post({
          type: 'ttsSentences',
          chapter: this.chapter,
          sentences: list.map((x) => ({ id: x.id, text: x.text, block: x.block, offset: x.start, end: x.end })),
          start: this.visibleSentence(),
        });
        return;
      }
      case 'speakFrom': {
        const list = this.ensureSentences();
        const from = typeof msg.id === 'number' ? Math.max(0, Math.trunc(msg.id)) : this.visibleSentence();
        if (msg.engine === 'web') {
          if (!list.length || from >= list.length) {
            this.post({ type: 'ttsChapterEnd', chapter: this.chapter });
            return;
          }
          this.speech.speak(list, from, { rate: this.settings.ttsRate, voice: this.settings.ttsVoice, lang: this.settings.lang });
        } else {
          this.highlight(list.length ? Math.min(from, list.length - 1) : null, false);
        }
        return;
      }
      case 'highlight':
        return this.highlight(msg.id, false);
      case 'pause':
        return this.speech.pause();
      case 'resume':
        return this.speech.resume();
      case 'stop':
        this.speech.stop();
        return this.highlight(null);
    }
  }

  /** Highlight a sentence (null clears) and bring it into view. `report`: post `ttsSpeaking` (web engine). */
  private highlight(id: number | null, report = false) {
    clearHighlight(this.flow);
    const s = id === null ? undefined : this.ensureSentences()[id];
    this.spoken = s ? s.id : null;
    if (!s) return;
    const blockEl = this.blockEls[s.block];
    if (!blockEl) return;
    const spans = highlightRange(blockEl, s.start, s.end);
    this.keepInView(s, spans[0] ?? blockEl);
    if (report) {
      this.post({
        type: 'ttsSpeaking',
        chapter: this.chapter,
        id: s.id,
        locator: makeLocator(this.chapter, this.lengths, s.block, s.start),
      });
    }
  }

  private keepInView(s: Sentence, first: Element) {
    if (this.pager.mode === 'paged') {
      const page = scrollTargetFor(this.blockEls[s.block], s.start, this.info());
      if (page !== null && page !== this.pager.page) {
        this.pager.goToPage(page);
        this.anchor = { block: s.block, offset: s.start };
        this.afterMove();
      }
      return;
    }
    const r = first.getBoundingClientRect();
    const vr = this.view.getBoundingClientRect();
    if (r.width === 0 && r.height === 0) return;
    const pad = vr.height * 0.15;
    if (r.top < vr.top + pad / 2 || r.bottom > vr.bottom - pad) {
      this.anchor = null;
      this.view.scrollTop += Math.round(r.top - vr.top - vr.height / 3);
      this.afterMove();
    }
  }

  // ---- search ---------------------------------------------------------------------------------------------

  private search(query: string, near?: { block: number; offset: number }) {
    if (!this.opened) return;
    this.query = query;
    this.matches = findMatches(this.blocks, query);
    this.paintMatches();
    if (this.matches.length === 0) {
      this.current = -1;
    } else {
      const at = near ?? this.currentLocator();
      this.current = matchAtOrAfter(this.matches, at.block, at.offset);
      if (near) {
        // The match nearest the point, not the one after it.
        const exact = this.matches.findIndex((m) => m.block === near.block && Math.abs(m.start - near.offset) <= 1);
        if (exact >= 0) this.current = exact;
      }
    }
    this.focusMatch(true);
  }

  private searchStep(dir: 1 | -1) {
    if (!this.opened || this.matches.length === 0) return;
    this.current = (this.current + dir + this.matches.length) % this.matches.length;
    this.focusMatch(true);
  }

  /** Redraw the marks after the DOM was rebuilt. */
  private refreshMarks() {
    if (this.query) this.paintMatches();
    this.paintAnnotations();
  }

  private paintMatches() {
    clearMarks(this.flow, 'nr-find');
    this.matchSpans = [];
    if (!this.query) return;
    // Wrapping splits text nodes but never changes the offsets, so matches can be marked in any order.
    for (const m of this.matches) {
      const blockEl = this.blockEls[m.block];
      this.matchSpans.push(blockEl ? markRange(blockEl, m.start, m.end, 'nr-find') : []);
    }
  }

  private focusMatch(report: boolean) {
    this.flow.querySelectorAll('.nr-find-cur').forEach((n) => n.classList.remove('nr-find-cur'));
    const m = this.matches[this.current];
    if (m) {
      for (const sp of this.matchSpans[this.current] ?? []) sp.classList.add('nr-find-cur');
      this.reveal(m.block, m.start, this.matchSpans[this.current]?.[0]);
    }
    if (report) this.post({ type: 'searchResult', count: this.matches.length, current: m ? this.current : -1, query: this.query });
  }

  /** Bring (block, offset) into view: its page (paged) or a third of the way down (scroll). */
  private reveal(block: number, offset: number, first?: Element) {
    const blockEl = this.blockEls[block];
    if (!blockEl) return;
    if (this.pager.mode === 'paged') {
      const page = scrollTargetFor(blockEl, offset, this.info());
      if (page !== null && page !== this.pager.page) {
        this.pager.goToPage(page);
        this.anchor = { block, offset };
        this.anchorPage = this.pager.page;
        this.afterMove();
      }
      return;
    }
    const r = (first ?? blockEl).getBoundingClientRect();
    const vr = this.view.getBoundingClientRect();
    if (r.top < vr.top + vr.height * 0.1 || r.bottom > vr.bottom - vr.height * 0.15) {
      this.anchor = null;
      this.view.scrollTop += Math.round(r.top - vr.top - vr.height / 3);
      this.afterMove();
    }
  }

  // ---- bookmarks and highlights ---------------------------------------------------------------------------

  private paintAnnotations() {
    clearMarks(this.flow, 'nr-hl');
    for (const a of this.ann) {
      const end = a.locator.end;
      if (a.kind !== 'highlight' || !end) continue;
      const color = Math.min(3, Math.max(0, Math.trunc(a.color) || 0));
      for (let b = a.locator.block; b <= end.block && b < this.blockEls.length; b++) {
        const blockEl = this.blockEls[b];
        if (!blockEl || this.blocks[b]?.tag === 'img' || this.blocks[b]?.tag === 'hr') continue;
        const from = b === a.locator.block ? a.locator.offset : 0;
        const to = b === end.block ? end.offset : domTextLength(blockEl);
        if (to > from) markRange(blockEl, from, to, 'nr-hl', { id: String(a.id), c: String(color), ...(a.note ? { n: '1' } : {}) });
      }
    }
    this.updateRibbon();
  }

  /** The bookmarks whose position is on the page (paged) or the screen (scroll). */
  private bookmarksOnView(): AnnotationIn[] {
    const out: AnnotationIn[] = [];
    for (const a of this.ann) {
      if (a.kind !== 'bookmark') continue;
      const blockEl = this.blockEls[a.locator.block];
      if (!blockEl) continue;
      const t = scrollTargetFor(blockEl, a.locator.offset, this.info());
      if (t === null) continue;
      const on =
        this.pager.mode === 'paged'
          ? t === this.pager.page
          : t >= this.view.scrollTop - 2 && t < this.view.scrollTop + this.view.clientHeight - 2;
      if (on) out.push(a);
    }
    return out;
  }

  private updateRibbon() {
    this.bookmarked = this.opened && this.bookmarksOnView().length > 0;
    this.ribbon.hidden = !this.bookmarked;
  }

  /** A line of the page's first words, for the bookmark list. */
  private snippetAt(loc: Locator): string {
    let text = '';
    for (let b = loc.block; b < this.blocks.length && text.length < 140; b++) {
      const t = this.blocks[b].text;
      if (!t) continue;
      text += `${text ? ' ' : ''}${b === loc.block ? t.slice(loc.offset) : t}`;
    }
    return text.replace(/\s+/g, ' ').trim().slice(0, 140);
  }

  private toggleBookmark() {
    if (!this.opened) return;
    const here = this.bookmarksOnView();
    if (here.length > 0) {
      for (const a of here) this.post({ type: 'bookmark', action: 'remove', id: a.id, chapter: this.chapter });
      this.ann = this.ann.filter((a) => !here.includes(a));
    } else {
      const locator = this.currentLocator();
      const text = this.snippetAt(locator);
      this.post({ type: 'bookmark', action: 'add', locator, text, chapter: this.chapter });
      this.ann = [...this.ann, { id: `pending-${++this.pending}`, kind: 'bookmark', locator, color: 0, text, note: '' }];
    }
    this.updateRibbon();
    this.afterMove();
  }

  // ---- popups: selection bar, highlight editor, footnotes ----------------------------------------------------

  private closePopup() {
    this.popup?.remove();
    this.popup = null;
  }

  private openPopup(cls: string, anchor: DOMRect): HTMLElement {
    this.closePopup();
    const pop = el(this.doc, 'div', `nr-pop ${cls}`);
    pop.addEventListener('mousedown', (e) => {
      // Keep the text selection while the bar is used (inputs need their focus).
      if (!(e.target as Element).closest('textarea, input')) e.preventDefault();
    });
    pop.addEventListener('click', (e) => e.stopPropagation());
    this.root.appendChild(pop);
    this.popup = pop;
    this.placePopup(pop, anchor);
    return pop;
  }

  private placePopup(pop: HTMLElement, anchor: DOMRect) {
    const vw = this.root.clientWidth;
    const vh = this.root.clientHeight;
    const w = pop.offsetWidth;
    const h = pop.offsetHeight;
    const left = Math.min(Math.max(8, anchor.left + anchor.width / 2 - w / 2), Math.max(8, vw - w - 8));
    let top = anchor.top - h - 10;
    if (top < 8) top = Math.min(anchor.bottom + 10, Math.max(8, vh - h - 8));
    pop.style.left = `${Math.round(left)}px`;
    pop.style.top = `${Math.round(top)}px`;
  }

  private colourDots(pop: HTMLElement, active: number | null, pick: (c: number) => void) {
    HIGHLIGHT_NAMES.forEach((name, i) => {
      const b = el(this.doc, 'button', `nr-dot${active === i ? ' on' : ''}`, { type: 'button', 'aria-label': name, title: name });
      b.style.setProperty('--c', `var(--nr-hl${i})`);
      b.addEventListener('click', () => pick(i));
      pop.appendChild(b);
    });
  }

  private textButton(pop: HTMLElement, label: string, run: () => void, cls = ''): HTMLButtonElement {
    const b = el(this.doc, 'button', `nr-tb ${cls}`.trim(), { type: 'button' });
    b.textContent = label;
    b.addEventListener('click', run);
    pop.appendChild(b);
    return b;
  }

  /** The selection as a locator with an end, its text and the sentence it starts in; null when it is not text of the chapter. */
  private selectionInfo(): { locator: Locator; text: string; rect: DOMRect; sentence: number } | null {
    const sel = this.win.getSelection?.();
    if (!sel || sel.isCollapsed || sel.rangeCount === 0) return null;
    const range = sel.getRangeAt(0);
    this.activateFor(range.commonAncestorContainer);
    if (!this.flow.contains(range.commonAncestorContainer)) return null;
    const point = (node: Node, off: number): { block: number; offset: number } | null => {
      let n: Node = node;
      let o = off;
      if (n === this.flow) {
        const child = this.flow.childNodes[Math.min(o, this.flow.childNodes.length - 1)];
        if (!child) return null;
        n = child;
        o = 0;
      }
      const holder = (n.nodeType === 3 ? n.parentElement : (n as Element))?.closest?.('[data-b]') as HTMLElement | null;
      if (!holder) return null;
      return { block: Number(holder.dataset.b), offset: offsetInBlock(holder, n, o) };
    };
    const a = point(range.startContainer, range.startOffset);
    let b = point(range.endContainer, range.endOffset);
    if (!a || !b) return null;
    // A selection that ends at the very start of a later block ends at the end of the one before.
    if (b.offset === 0 && b.block > a.block) {
      const prev = b.block - 1;
      b = { block: prev, offset: domTextLength(this.blockEls[prev]) };
    }
    if (b.block < a.block || (b.block === a.block && b.offset <= a.offset)) return null;
    const parts: string[] = [];
    for (let i = a.block; i <= b.block; i++) {
      const t = this.blocks[i]?.text ?? '';
      if (!t) continue;
      parts.push(t.slice(i === a.block ? a.offset : 0, i === b.block ? b.offset : t.length));
    }
    const text = parts.join(' ').replace(/\s+/g, ' ').trim();
    if (!text) return null;
    const locator = { ...makeLocator(this.chapter, this.lengths, a.block, a.offset), end: b };
    const rects = range.getClientRects();
    const rect = rects.length ? rects[0] : range.getBoundingClientRect();
    return { locator, text: text.slice(0, MAX_NOTE_TEXT), rect, sentence: sentenceAt(this.ensureSentences(), a.block, a.offset) };
  }

  /** Highlights the selection in a colour (the host's "Highlight" action) and clears it. */
  private highlightSelection(color = 0) {
    const info = this.selectionInfo();
    if (!info) return;
    const c = Math.min(3, Math.max(0, Math.trunc(color) || 0));
    this.post({ type: 'annotate', action: 'add', chapter: this.chapter, locator: info.locator, text: info.text, color: c, note: '' });
    this.ann = [...this.ann, { id: `pending-${++this.pending}`, kind: 'highlight', locator: info.locator, color: c, text: info.text, note: '' }];
    this.paintAnnotations();
    this.win.getSelection?.()?.removeAllRanges();
    this.closePopup();
  }

  // ---- continuous scroll ----------------------------------------------------------------------------------

  /** The live per-chapter fields, kept while another chapter is the active one. */
  private capture(): Section {
    return {
      chapter: this.chapter,
      baseUrl: this.baseUrl,
      title: this.title,
      kicker: this.kicker,
      html: this.html,
      chapterIndex: this.chapterIndex,
      blocks: this.blocks,
      roles: this.roles,
      lengths: this.lengths,
      words: this.words,
      wordsBefore: this.wordsBefore,
      wordsTotal: this.wordsTotal,
      blockEls: this.blockEls,
      flow: this.flow,
      noteDoc: this.noteDoc,
      sentences: this.sentences,
      nextCard: this.nextCard,
      ann: this.ann,
    };
  }

  private adopt(c: Section) {
    this.chapter = c.chapter;
    this.baseUrl = c.baseUrl;
    this.title = c.title;
    this.kicker = c.kicker;
    this.html = c.html;
    this.chapterIndex = c.chapterIndex;
    this.blocks = c.blocks;
    this.roles = c.roles;
    this.lengths = c.lengths;
    this.words = c.words;
    this.wordsBefore = c.wordsBefore;
    this.wordsTotal = c.wordsTotal;
    this.blockEls = c.blockEls;
    this.flow = c.flow;
    this.noteDoc = c.noteDoc;
    this.sentences = c.sentences;
    this.nextCard = c.nextCard;
    this.ann = c.ann;
  }

  /** Back to one chapter: the appended ones leave the page. */
  private resetSections() {
    if (this.secs.length === 0) return;
    this.adopt(this.secs.find((c) => c.flow === this.baseFlow) ?? this.secs[0]);
    for (const c of this.secs) if (c.flow !== this.baseFlow) c.flow.remove();
    this.flow = this.baseFlow;
    this.baseFlow.classList.remove('nr-extra');
    this.secs = [];
    this.activeSec = 0;
  }

  /** Adds a chapter below the last one held (or above the first, `before`), with rules around its opening. */
  private append(msg: Extract<HostMessage, { type: 'append' }>) {
    if (!this.opened || !this.cont || this.pager.mode === 'paged') return;
    if (this.secs.length === 0) this.secs = [this.capture()];
    else this.secs[this.activeSec] = this.capture();
    if (this.secs.some((c) => String(c.chapter) === String(msg.chapter))) return;
    const before = msg.before === true;
    const top = this.secs[0].flow;
    const topY = top.getBoundingClientRect().top;
    const flow = el(this.doc, 'article', 'nr-flow');
    flow.style.cssText = this.baseFlow.style.cssText;
    if (before) this.view.insertBefore(flow, top);
    else this.view.appendChild(flow);
    this.flow = flow;
    this.chapter = msg.chapter;
    this.baseUrl = msg.baseUrl ?? this.baseUrl;
    this.title = msg.title ?? '';
    this.kicker = typeof msg.kicker === 'string' ? msg.kicker.slice(0, 80) : '';
    this.html = msg.html;
    this.chapterIndex = typeof msg.chapterIndex === 'number' ? Math.trunc(msg.chapterIndex) : -1;
    this.nextCard = null;
    this.ann = [];
    this.sentences = null;
    this.loadBlocks(msg.html);
    this.render();
    if (typeof msg.detail === 'string' && msg.detail) {
      const head = this.flow.querySelector('.nr-title, .nr-open');
      if (head) {
        const d = el(this.doc, 'p', 'nr-detail');
        d.textContent = msg.detail.slice(0, 80);
        head.after(d);
      }
    }
    if (before) {
      this.secs.unshift(this.capture());
      this.activeSec++;
    } else {
      this.secs.push(this.capture());
    }
    this.adopt(this.secs[this.activeSec]);
    this.autoEnded = false;
    this.pager.layout(this.layoutOptions());
    this.styleExtras();
    // What was on screen stays where it was, whether or not the web view anchored the scroll position itself.
    if (before) this.view.scrollTop += top.getBoundingClientRect().top - topY;
    this.afterMove();
  }

  private activateChapter(chapter: ChapterId) {
    const i = this.secs.findIndex((c) => String(c.chapter) === String(chapter));
    if (i < 0 || this.pager.mode === 'paged') return;
    const vr = this.view.getBoundingClientRect();
    // The chapter's heading sits where the first chapter's does, under the room the first flow keeps above it.
    const room = i > 0 ? parseFloat(this.secs[0].flow.style.paddingTop) || 0 : 0;
    this.view.scrollTop += this.secs[i].flow.getBoundingClientRect().top - vr.top - room;
    if (i !== this.activeSec) this.activate(i);
    this.afterMove();
  }

  /** The chapter under the reading line (a quarter down the screen) becomes the active one. */
  private trackSections() {
    if (this.secs.length < 2 || !this.opened) return;
    const vr = this.view.getBoundingClientRect();
    const y = vr.top + this.view.clientHeight * 0.25;
    for (let i = 0; i < this.secs.length; i++) {
      const r = this.secs[i].flow.getBoundingClientRect();
      if (r.top <= y && r.bottom > y) {
        if (i !== this.activeSec) this.activate(i);
        return;
      }
    }
  }

  private activate(i: number) {
    this.secs[this.activeSec] = this.capture();
    this.adopt(this.secs[i]);
    this.activeSec = i;
    this.anchor = null;
    this.overscroll = 0;
    this.closePopup();
    this.post({ type: 'chapterActive', chapter: this.chapter });
    this.schedulePosition(0);
  }

  private activateFor(node: Node) {
    for (let i = 0; i < this.secs.length; i++) {
      if (i !== this.activeSec && this.secs[i].flow.contains(node)) return this.activate(i);
    }
  }

  /** After a drag or a double click: the small bar above the selection. */
  private showSelectionBar() {
    const info = this.selectionInfo();
    if (!info) return this.closePopup();
    const pop = this.openPopup('nr-sel', info.rect);
    pop.setAttribute('role', 'toolbar');
    pop.setAttribute('aria-label', 'Selected text');
    const done = () => {
      this.win.getSelection?.()?.removeAllRanges();
      this.closePopup();
    };
    const add = (color: number, note: string) => {
      this.post({ type: 'annotate', action: 'add', chapter: this.chapter, locator: info.locator, text: info.text, color, note });
      this.ann = [
        ...this.ann,
        { id: `pending-${++this.pending}`, kind: 'highlight', locator: info.locator, color, text: info.text, note },
      ];
      this.paintAnnotations();
      done();
    };
    this.colourDots(pop, null, (c) => add(c, ''));
    pop.appendChild(el(this.doc, 'i', 'nr-sep'));
    this.textButton(pop, 'Note', () => this.noteEditor(info.rect, '', (note) => add(0, note)));
    this.textButton(pop, 'Copy', () => {
      let ok = false;
      try {
        ok = this.doc.execCommand('copy');
      } catch {
        ok = false;
      }
      if (!ok) void this.win.navigator.clipboard?.writeText(info.text).catch(() => {});
      done();
    });
    this.textButton(pop, 'Read aloud', () => {
      this.post({ type: 'readAloudHere', chapter: this.chapter, id: info.sentence });
      done();
    });
    this.placePopup(pop, info.rect);
  }

  /** A small note box under `rect`; `save` gets the text. */
  private noteEditor(rect: DOMRect, text: string, save: (note: string) => void, extra?: (pop: HTMLElement) => void) {
    const pop = this.openPopup('nr-note', rect);
    const area = el(this.doc, 'textarea', undefined, { rows: '3', placeholder: 'Write a note…', 'aria-label': 'Note', maxlength: '2000' });
    area.value = text;
    pop.appendChild(area);
    const row = el(this.doc, 'div', 'nr-row');
    pop.appendChild(row);
    const finish = () => {
      save(area.value.trim());
      this.closePopup();
    };
    this.textButton(row, 'Cancel', () => {
      this.closePopup();
      this.win.getSelection?.()?.removeAllRanges();
    });
    extra?.(row);
    this.textButton(row, 'Save', finish, 'primary');
    area.addEventListener('keydown', (e) => {
      e.stopPropagation();
      if (e.key === 'Escape') this.closePopup();
      else if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) finish();
    });
    this.placePopup(pop, rect);
    area.focus();
  }

  /** A tapped highlight: change its colour, edit the note, delete it. */
  private editHighlight(id: string, rect: DOMRect) {
    const a = this.ann.find((x) => String(x.id) === id);
    if (!a) return;
    const pop = this.openPopup('nr-edit', rect);
    const update = (patch: { color?: number; note?: string }) => {
      Object.assign(a, patch);
      this.post({ type: 'annotate', action: 'update', chapter: this.chapter, id: a.id, ...patch });
      this.paintAnnotations();
    };
    this.colourDots(pop, a.color, (c) => {
      update({ color: c });
      this.editHighlight(id, rect);
    });
    this.textButton(pop, a.note ? 'Edit note' : 'Note', () => this.noteEditor(rect, a.note, (note) => update({ note })));
    this.textButton(pop, 'Delete', () => {
      this.post({ type: 'annotate', action: 'remove', chapter: this.chapter, id: a.id });
      this.ann = this.ann.filter((x) => x !== a);
      this.paintAnnotations();
      this.closePopup();
    }, 'danger');
    if (a.note) {
      const n = el(this.doc, 'p', 'nr-notetext');
      n.textContent = a.note;
      pop.appendChild(n);
    }
    this.placePopup(pop, rect);
  }

  /** A footnote in a popover under its marker. */
  private showFootnote(text: string, rect: DOMRect) {
    const pop = this.openPopup('nr-foot', rect);
    const p = el(this.doc, 'p');
    p.textContent = text;
    pop.appendChild(p);
    this.placePopup(pop, rect);
  }

  private onKey(e: KeyboardEvent) {
    if (e.defaultPrevented || e.ctrlKey || e.metaKey || e.altKey || !this.opened) return;
    const paged = this.pager.mode === 'paged';
    const go = (fn: () => void) => {
      e.preventDefault();
      fn();
    };
    switch (e.key) {
      case 'ArrowRight':
        if (paged) go(() => this.turn(1));
        break;
      case 'ArrowLeft':
        if (paged) go(() => this.turn(-1));
        break;
      case ' ':
        go(() => this.turn(e.shiftKey ? -1 : 1));
        break;
      case 'PageDown':
        go(() => this.turn(1));
        break;
      case 'PageUp':
        go(() => this.turn(-1));
        break;
      case 'Home':
        go(() => {
          this.pager.goToPage(0);
          this.afterMove();
        });
        break;
      case 'End':
        go(() => {
          this.pager.goToPage(this.pager.pages - 1);
          if (!paged) this.view.scrollTop = this.view.scrollHeight;
          this.afterMove();
        });
        break;
      case 'Escape':
        go(() => {
          if (this.popup) this.closePopup();
          else this.post({ type: 'tapCentre' });
        });
        break;
    }
  }
}

/**
 * Which way a tap at `x` (0..1 across the page) turns: -1 back, 1 forward, 0 the centre (`tapCentre`).
 * `edges`: left and right thirds. `sides`: left and right halves, with a centre strip (40–60 %) for the chrome.
 * `off`: every tap is the centre. `invert` swaps back and forward.
 */
export function tapZone(x: number, zones: Settings['tapZones'], invert: boolean): -1 | 0 | 1 {
  let z: -1 | 0 | 1 = 0;
  if (zones === 'edges') z = x < 1 / 3 ? -1 : x > 2 / 3 ? 1 : 0;
  else if (zones === 'sides') z = x < 0.4 ? -1 : x > 0.6 ? 1 : 0;
  return (invert && z !== 0 ? -z : z) as -1 | 0 | 1;
}

/**
 * What a tap at (`x`, `y`) (0..1 across the page) does. `edges`: left and right thirds turn. `sides`: halves, with a
 * centre strip. `bottom`: the bottom half goes forward; above it the sides go back and the centre is the menu.
 * `grid`: the nine cells of `tapGrid`. `off`: every tap is the menu. `invert` swaps back and forward.
 */
export function tapAction(x: number, y: number, zones: Settings['tapZones'], grid: string, invert: boolean): TapAction {
  let a: TapAction = 'menu';
  if (zones === 'edges' || zones === 'sides') {
    const z = tapZone(x, zones, false);
    a = z < 0 ? 'prev' : z > 0 ? 'next' : 'menu';
  } else if (zones === 'bottom') {
    a = y >= 0.5 ? 'next' : x >= 1 / 3 && x <= 2 / 3 ? 'menu' : 'prev';
  } else if (zones === 'grid') {
    const col = Math.min(2, Math.max(0, Math.floor(x * 3)));
    const row = Math.min(2, Math.max(0, Math.floor(y * 3)));
    a = (parseTapGrid(grid).split(',')[row * 3 + col] ?? 'menu') as TapAction;
  }
  if (invert) return a === 'prev' ? 'next' : a === 'next' ? 'prev' : a;
  return a;
}
