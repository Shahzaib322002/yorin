/**
 * The only surface between host and reader. Host -> reader: `window.novelReader.receive(json)`.
 * Reader -> host: whichever transport exists (see `postToHost`). Protocol: README.md.
 */
import type { ChapterId, Locator } from './locator';
import type { Settings } from './settings';
import type { VoiceInfo } from './tts';

/** Read aloud, host to reader. `engine: 'web'` (desktop): the reader speaks with `speechSynthesis`. */
export type TtsAction =
  | { action: 'sentences' }
  | { action: 'speakFrom'; id?: number; engine?: 'web' | 'native' }
  | { action: 'highlight'; id: number | null }
  | { action: 'pause' }
  | { action: 'resume' }
  | { action: 'stop' }
  | { action: 'voices' };

/** A bookmark or highlight the host stores and sends back (`annotations`). */
export interface AnnotationIn {
  /** Opaque id, echoed in `annotate` and `bookmark` messages. */
  id: string | number;
  kind: 'bookmark' | 'highlight';
  /** Where it starts; a highlight's `locator.end` is where it ends. */
  locator: Locator;
  /** 0..3: yellow, green, blue, pink (highlights). */
  color: number;
  /** The quoted text. */
  text: string;
  note: string;
}

/** What `open` says about the neighbouring chapter, for the "Next" card at the end of a scrolled chapter. */
export interface NextCard {
  /** "6. Low Tide" */
  title: string;
  /** "11 min" */
  detail?: string;
}

/** A sentence as the host sees it: `id` (index in the chapter), text, and where it starts and ends. */
export interface SentenceOut {
  id: number;
  text: string;
  block: number;
  offset: number;
  end: number;
}

export type HostMessage =
  | {
      type: 'open';
      html: string;
      baseUrl?: string;
      chapter: ChapterId;
      title?: string;
      locator?: Locator | null;
      settings?: Partial<Settings>;
      /** EPUB only: the book's own stylesheet(s), applied (cut down) when `publisherStyles` is `on`. */
      css?: string;
      /** A small line above the chapter title ("Chapter 5", "Part two"). */
      kicker?: string;
      /** The book's title, for the running header of a two-page spread (right side). */
      book?: string;
      /** Words in every chapter of the book, in reading order (for book page numbers, percent and time left in the book), and the index of this chapter in it. */
      chapters?: number[];
      chapterIndex?: number;
      /** The counts are partly guessed (web novels: only the chapters the host knows); numbers show a `~`. */
      chaptersEstimated?: boolean;
      /** Scroll mode: a card at the end of the chapter that continues to the next one (a click posts `chapterEnd`). */
      next?: NextCard | null;
    }
  | { type: 'settings'; settings: Partial<Settings> }
  | { type: 'goto'; locator?: Locator; page?: number; progression?: number }
  | { type: 'next' }
  | { type: 'prev' }
  /** Mark every match of `query` (empty clears). `near`: start at the match nearest that point, else the first at or after the visible text. */
  | { type: 'search'; query: string; near?: { block: number; offset: number } }
  | { type: 'searchStep'; dir: 1 | -1 }
  /** The chapter's bookmarks and highlights; drawn (and redrawn on every message). */
  | { type: 'annotations'; items: AnnotationIn[] }
  /** Toggle the bookmark of the page on view: the reader answers with `bookmark` (add or remove). */
  | { type: 'toggleBookmark' }
  | { type: 'closePopups' }
  /** Continuous scroll (scroll mode only): `append` adds chapters below the open one; the reader posts `chapterActive` as the reading line crosses into one. */
  | { type: 'continuous'; on: boolean }
  | {
      type: 'append';
      html: string;
      baseUrl?: string;
      chapter: ChapterId;
      title?: string;
      kicker?: string;
      chapterIndex?: number;
      /** A small line under the chapter's title in the divider ("about 9 min"). */
      detail?: string;
      /** Put the chapter above the first one held instead of below the last, keeping what is on screen where it is. */
      before?: boolean;
    }
  /** Scroll to a chapter already held (appended) and make it the active one: `chapterActive` answers. */
  | { type: 'activateChapter'; chapter: ChapterId }
  /** The host's bars are shown: the running header and footer fade out so nothing reads through them. */
  | { type: 'chrome'; on: boolean }
  /** The host draws the selection actions itself (the system menu): the reader's own bar stays away. */
  | { type: 'hostSelection'; on: boolean }
  /** Highlight the current selection (colour 0..3) and clear it; answers `annotate`. */
  | { type: 'highlightSelection'; color?: number }
  /** "Read aloud from here" on the current selection: answers `readAloudHere`, as the reader's own bar does. */
  | { type: 'readAloudSelection' }
  | ({ type: 'tts' } & TtsAction);

export type ReaderMessage =
  | { type: 'ready' }
  | {
      type: 'position';
      locator: Locator;
      /** 0-based screen in the chapter and the number of screens (page x+1 of y). */
      page: number;
      pages: number;
      /** Chapter progress 0..1 (= locator.progression). */
      progress: number;
      /** Words left in the chapter after the first visible character. */
      wordsLeft: number;
      /** The measured reading pace, words per minute (seeded by `settings.wpm`, default 230). */
      wpm: number;
      /** Whole minutes left in the chapter at that pace (0 at the end). */
      minutesLeft: number;
      /** The page on view holds a bookmark. */
      bookmarked: boolean;
      /** Estimated page of the whole book (1-based) and pages in all, from this layout; `wordsPerPage` is the measure. */
      bookPage: number;
      bookPages: number;
      wordsPerPage: number;
    }
  | { type: 'chapterEnd'; chapter: ChapterId }
  /** Continuous scroll: the view is close to the end of the last chapter it holds (`chapter`); answer with `append`. */
  | { type: 'nearEnd'; chapter: ChapterId }
  | { type: 'chapterStart'; chapter: ChapterId }
  /** Continuous scroll: the reading line moved into this (already appended) chapter. */
  | { type: 'chapterActive'; chapter: ChapterId }
  | { type: 'tapCentre' }
  | { type: 'linkTapped'; href: string; external: boolean; chapter: ChapterId }
  | { type: 'ttsSentences'; chapter: ChapterId; sentences: SentenceOut[]; start: number }
  | { type: 'ttsSpeaking'; chapter: ChapterId; id: number; locator: Locator }
  | { type: 'ttsState'; state: 'playing' | 'paused' | 'stopped' | 'error'; error?: string }
  | { type: 'ttsChapterEnd'; chapter: ChapterId }
  | { type: 'ttsVoices'; voices: VoiceInfo[] }
  /** After `search`/`searchStep`: how many matches and which one (0-based, -1 when none) is current. */
  | { type: 'searchResult'; count: number; current: number; query: string }
  /** The reader's selection bar or highlight editor: the host stores, updates or deletes the annotation. */
  | {
      type: 'annotate';
      action: 'add' | 'update' | 'remove';
      /** update, remove */
      id?: string | number;
      /** add: the selection's start, with `end` */
      locator?: Locator;
      text?: string;
      color?: number;
      note?: string;
      chapter: ChapterId;
    }
  /** The bookmark toggle (or the ribbon): `add` with the page's locator and its first words, or `remove` by id. */
  | { type: 'bookmark'; action: 'add' | 'remove'; id?: string | number; locator?: Locator; text?: string; chapter: ChapterId }
  /** "Read aloud from here" on a selection: the sentence id to pass to `tts speakFrom`. */
  | { type: 'readAloudHere'; chapter: ChapterId; id: number };

interface HostWindow extends Window {
  webkit?: { messageHandlers?: { novel?: { postMessage(m: unknown): void } } };
  NovelHost?: { post(json: string): void };
  __TAURI__?: { event?: { emit(name: string, payload: unknown): unknown } };
}

export const EVENT_NAME = 'novel-reader';

/**
 * iOS: webkit.messageHandlers.novel.postMessage(object). Android: NovelHost.post(json string).
 * Otherwise (desktop, tests): window.__TAURI__.event.emit('novel-reader', msg) when present, and always a
 * CustomEvent('novel-reader', {detail: msg}) on window so an embedding page or test can listen.
 */
export function postToHost(msg: ReaderMessage, win: Window = window): void {
  const w = win as HostWindow;
  try {
    const wk = w.webkit?.messageHandlers?.novel;
    if (wk) return wk.postMessage(msg);
    if (w.NovelHost) return w.NovelHost.post(JSON.stringify(msg));
    w.__TAURI__?.event?.emit(EVENT_NAME, msg);
  } catch {
    // A broken host must not break reading.
  }
  win.dispatchEvent(new CustomEvent(EVENT_NAME, { detail: msg }));
}

const TYPES = new Set(['open', 'settings', 'goto', 'next', 'prev', 'tts', 'search', 'searchStep', 'annotations', 'toggleBookmark', 'closePopups', 'continuous', 'append', 'hostSelection', 'highlightSelection', 'activateChapter', 'chrome', 'readAloudSelection']);
const TTS_ACTIONS = new Set(['sentences', 'speakFrom', 'highlight', 'pause', 'resume', 'stop', 'voices']);

/** Parse and shape-check an incoming host message; null when it is not one. */
export function parseHostMessage(raw: unknown): HostMessage | null {
  let m: unknown = raw;
  if (typeof raw === 'string') {
    try {
      m = JSON.parse(raw);
    } catch {
      return null;
    }
  }
  if (typeof m !== 'object' || m === null) return null;
  const o = m as Record<string, unknown>;
  if (typeof o.type !== 'string' || !TYPES.has(o.type)) return null;
  if (o.type === 'open' && (typeof o.html !== 'string' || (typeof o.chapter !== 'number' && typeof o.chapter !== 'string'))) return null;
  if (o.type === 'activateChapter' && typeof o.chapter !== 'number' && typeof o.chapter !== 'string') return null;
  if (o.type === 'append' && (typeof o.html !== 'string' || (typeof o.chapter !== 'number' && typeof o.chapter !== 'string'))) return null;
  if ((o.type === 'continuous' || o.type === 'hostSelection' || o.type === 'chrome') && typeof o.on !== 'boolean') return null;
  if (o.type === 'tts' && (typeof o.action !== 'string' || !TTS_ACTIONS.has(o.action))) return null;
  if (o.type === 'tts' && o.action === 'highlight' && o.id !== null && typeof o.id !== 'number') return null;
  if (o.type === 'search' && typeof o.query !== 'string') return null;
  if (o.type === 'searchStep' && o.dir !== 1 && o.dir !== -1) return null;
  if (o.type === 'annotations' && !Array.isArray(o.items)) return null;
  return o as unknown as HostMessage;
}
