/**
 * Read aloud. The reader splits the chapter into sentences (ids are their index in the chapter), highlights the one
 * being spoken and keeps it in view. iOS and Android speak natively and only send `highlight`; desktop asks the
 * reader to speak with the web view's `speechSynthesis` (`engine: 'web'`). Protocol: README.md, "Read aloud".
 */
import type { Block } from './sanitize';

export interface Sentence {
  id: number;
  text: string;
  /** Block index and the UTF-16 range of `Block.text` (the locator's offsets). */
  block: number;
  start: number;
  end: number;
}

/** Longer sentences are cut at a space before this many characters (speech engines stall on very long input). */
export const MAX_SENTENCE = 400;

// A sentence ends at . ! ? … or their CJK forms, plus any closing quotes or brackets, then space or the end; the
// CJK enders need no space after them.
const ENDS = /[.!?…]+["'’”»)\]]*(?=\s|$)|[。！？]+[」』”’）)]*/g;

interface SegmenterLike {
  segment(text: string): Iterable<{ segment: string; index: number }>;
}

function segmenter(lang: string): SegmenterLike | null {
  const Seg = (Intl as unknown as { Segmenter?: new (l?: string, o?: object) => SegmenterLike }).Segmenter;
  if (typeof Seg !== 'function') return null;
  try {
    return new Seg(lang || undefined, { granularity: 'sentence' });
  } catch {
    return null;
  }
}

function regexRanges(text: string): [number, number][] {
  const out: [number, number][] = [];
  let from = 0;
  ENDS.lastIndex = 0;
  for (let m = ENDS.exec(text); m; m = ENDS.exec(text)) {
    const end = m.index + m[0].length;
    out.push([from, end]);
    from = end;
  }
  if (from < text.length) out.push([from, text.length]);
  return out;
}

/** Cut a range longer than `max` at the last space (or anywhere) before the limit. */
function cutLong(text: string, [s, e]: [number, number], max: number): [number, number][] {
  const out: [number, number][] = [];
  while (e - s > max) {
    const slice = text.slice(s, s + max);
    const sp = Math.max(slice.lastIndexOf(' '), slice.lastIndexOf('、'), slice.lastIndexOf('，'));
    const cut = sp > max / 2 ? s + sp + 1 : s + max;
    out.push([s, cut]);
    s = cut;
  }
  out.push([s, e]);
  return out;
}

/** Sentence ranges in `text`, trimmed of surrounding white space; empty ones dropped. */
export function splitSentences(text: string, lang = '', useSegmenter = true): [number, number][] {
  const seg = useSegmenter ? segmenter(lang) : null;
  let ranges: [number, number][];
  if (seg) {
    ranges = [];
    for (const s of seg.segment(text)) ranges.push([s.index, s.index + s.segment.length]);
  } else {
    ranges = regexRanges(text);
  }
  const out: [number, number][] = [];
  for (const r of ranges) {
    for (let [s, e] of cutLong(text, r, MAX_SENTENCE)) {
      while (s < e && /\s/.test(text[s])) s++;
      while (e > s && /\s/.test(text[e - 1])) e--;
      if (e > s) out.push([s, e]);
    }
  }
  return out;
}

/** Every sentence of the chapter, in order (images and rules have none). */
export function chapterSentences(blocks: Block[], lang = '', useSegmenter = true): Sentence[] {
  const out: Sentence[] = [];
  for (const b of blocks) {
    if (b.tag === 'img' || b.tag === 'hr' || !b.text) continue;
    for (const [start, end] of splitSentences(b.text, b.lang || lang, useSegmenter)) {
      out.push({ id: out.length, text: b.text.slice(start, end), block: b.index, start, end });
    }
  }
  return out;
}

/** The first sentence that ends after (block, offset): the one to start reading from. */
export function sentenceAt(sentences: Sentence[], block: number, offset: number): number {
  const i = sentences.findIndex((s) => s.block > block || (s.block === block && s.end > offset));
  return i < 0 ? Math.max(0, sentences.length - 1) : i;
}

// ---- highlighting ------------------------------------------------------------------------------------------

export const HIGHLIGHT_CLASS = 'nr-tts';

/** Wrap the characters [start, end) of a block (text nodes; each <br> counts one) in highlight spans. */
export function highlightRange(blockEl: Element, start: number, end: number): HTMLElement[] {
  return markRange(blockEl, start, end, HIGHLIGHT_CLASS);
}

/**
 * Wrap the characters [start, end) of a block in `<span class=cls>` (one span per text node touched; `data` become
 * data attributes). The text stays the same, so offsets stay valid. Search marks and user highlights use it too.
 */
export function markRange(blockEl: Element, start: number, end: number, cls: string, data: Record<string, string> = {}): HTMLElement[] {
  const doc = blockEl.ownerDocument;
  const pieces: { node: Text; from: number; to: number }[] = [];
  let pos = 0;
  const visit = (n: Node) => {
    if (n.nodeType === 3) {
      const t = n as Text;
      const len = t.data.length;
      const from = Math.max(start, pos);
      const to = Math.min(end, pos + len);
      if (to > from) pieces.push({ node: t, from: from - pos, to: to - pos });
      pos += len;
    } else if (n.nodeType === 1) {
      if ((n as Element).tagName === 'BR') pos += 1;
      else Array.from(n.childNodes).forEach(visit);
    }
  };
  Array.from(blockEl.childNodes).forEach(visit);
  const spans: HTMLElement[] = [];
  for (const p of pieces) {
    let node = p.node;
    if (p.from > 0) node = node.splitText(p.from);
    if (p.to - p.from < node.data.length) node.splitText(p.to - p.from);
    const span = doc.createElement('span');
    span.className = cls;
    for (const [k, v] of Object.entries(data)) span.setAttribute(`data-${k}`, v);
    node.parentNode?.insertBefore(span, node);
    span.appendChild(node);
    spans.push(span);
  }
  return spans;
}

/** Remove highlight spans and merge the text back. */
export function clearHighlight(root: Element) {
  clearMarks(root, HIGHLIGHT_CLASS);
}

/** Remove the spans `markRange` made with class `cls` (any class list starting with it) and merge the text back. */
export function clearMarks(root: Element, cls: string) {
  const parents = new Set<Node>();
  root.querySelectorAll(`span.${cls}`).forEach((span) => {
    const parent = span.parentNode;
    if (!parent) return;
    while (span.firstChild) parent.insertBefore(span.firstChild, span);
    parent.removeChild(span);
    parents.add(parent);
  });
  parents.forEach((p) => p.normalize());
}

// ---- the web view's speech (desktop) -----------------------------------------------------------------------

export interface VoiceInfo {
  id: string;
  name: string;
  lang: string;
  default: boolean;
}

interface WebSpeechHooks {
  onSentence(id: number): void;
  onEnd(): void;
  onState(state: 'playing' | 'paused' | 'stopped' | 'error', error?: string): void;
}

/** Speaks a sentence list with `speechSynthesis`, one utterance per sentence. */
export class WebSpeech {
  private gen = 0;
  private current: SpeechSynthesisUtterance | null = null;
  speaking = false;

  constructor(
    private win: Window & typeof globalThis,
    private hooks: WebSpeechHooks,
  ) {}

  get available(): boolean {
    return !!this.win.speechSynthesis && typeof this.win.SpeechSynthesisUtterance === 'function';
  }

  private findVoice(id: string): SpeechSynthesisVoice | null {
    if (!id) return null;
    return this.win.speechSynthesis.getVoices().find((v) => v.voiceURI === id || v.name === id) ?? null;
  }

  speak(sentences: Sentence[], from: number, opts: { rate: number; voice: string; lang: string }) {
    if (!this.available) return this.hooks.onState('error', 'unavailable');
    this.stop(false);
    const gen = ++this.gen;
    this.speaking = true;
    this.hooks.onState('playing');
    const next = (i: number) => {
      if (gen !== this.gen) return;
      if (i >= sentences.length) {
        this.speaking = false;
        this.current = null;
        return this.hooks.onEnd();
      }
      const s = sentences[i];
      const u = new this.win.SpeechSynthesisUtterance(s.text);
      u.rate = opts.rate;
      const v = this.findVoice(opts.voice);
      if (v) u.voice = v;
      if (opts.lang) u.lang = opts.lang;
      u.onend = () => next(i + 1);
      u.onerror = (e) => {
        if (gen !== this.gen || e.error === 'interrupted' || e.error === 'canceled') return;
        this.speaking = false;
        this.hooks.onState('error', e.error);
      };
      this.current = u; // kept: some engines drop the events of a collected utterance
      this.hooks.onSentence(s.id);
      this.win.speechSynthesis.speak(u);
    };
    next(Math.max(0, from));
  }

  pause() {
    if (!this.available || !this.speaking) return;
    this.win.speechSynthesis.pause();
    this.hooks.onState('paused');
  }

  resume() {
    if (!this.available || !this.speaking) return;
    this.win.speechSynthesis.resume();
    this.hooks.onState('playing');
  }

  stop(report = true) {
    this.gen++;
    const was = this.speaking;
    this.speaking = false;
    this.current = null;
    if (this.available) this.win.speechSynthesis.cancel();
    if (report && was) this.hooks.onState('stopped');
  }

  /** The voices, waiting up to a second for them to load (they arrive late in some engines). */
  voices(): Promise<VoiceInfo[]> {
    if (!this.available) return Promise.resolve([]);
    const synth = this.win.speechSynthesis;
    const read = () =>
      synth.getVoices().map((v) => ({ id: v.voiceURI, name: v.name, lang: v.lang, default: v.default }));
    const now = read();
    if (now.length) return Promise.resolve(now);
    return new Promise((resolve) => {
      const done = () => {
        synth.removeEventListener?.('voiceschanged', done);
        resolve(read());
      };
      synth.addEventListener?.('voiceschanged', done);
      setTimeout(done, 1000);
    });
  }
}
