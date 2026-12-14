import { describe, expect, it, vi } from 'vitest';
import { Pace, countWords } from '../src/pace';
import { Reader, tapZone } from '../src/reader';
import { sanitize } from '../src/sanitize';
import { MAX_SENTENCE, chapterSentences, clearHighlight, highlightRange, splitSentences } from '../src/tts';

const texts = (t: string, seg = true) => splitSentences(t, 'en', seg).map(([s, e]) => t.slice(s, e));

describe('sentences', () => {
  for (const seg of [true, false]) {
    it(`splits English (${seg ? 'Intl.Segmenter' : 'regex fallback'})`, () => {
      expect(texts('One fish. Two fish! "Red fish?" Blue fish…  ', seg)).toEqual(['One fish.', 'Two fish!', '"Red fish?"', 'Blue fish…']);
      expect(texts('No ending', seg)).toEqual(['No ending']);
      expect(texts('   ', seg)).toEqual([]);
    });
  }
  it('splits CJK without spaces (fallback)', () => {
    expect(texts('今日は晴れ。明日は雨？「本当！」', false)).toEqual(['今日は晴れ。', '明日は雨？', '「本当！」']);
  });
  it('cuts very long sentences at a space', () => {
    const long = 'word '.repeat(200).trim() + '.';
    const parts = texts(long, false);
    expect(parts.length).toBeGreaterThan(2);
    for (const p of parts) expect(p.length).toBeLessThanOrEqual(MAX_SENTENCE);
    expect(parts.join(' ')).toBe(long);
  });
  it('chapter sentences carry block and offsets, skip images and rules', () => {
    const blocks = sanitize('<p>A one. A two.</p><hr><img src="x.png"><p>B<br>line two.</p>', { baseUrl: 'http://x.test/' });
    const s = chapterSentences(blocks, 'en', false);
    expect(s.map((x) => [x.id, x.block, x.start, x.end, x.text])).toEqual([
      [0, 0, 0, 6, 'A one.'],
      [1, 0, 7, 13, 'A two.'],
      [2, 3, 0, 11, 'B\nline two.'],
    ]);
  });
  it('highlights a range across a <br> and clears it', () => {
    const p = document.createElement('p');
    p.innerHTML = 'Ab <em>cd</em><br>ef';
    const spans = highlightRange(p, 1, 7);
    expect(spans.map((s) => s.textContent)).toEqual(['b ', 'cd', 'e']);
    clearHighlight(p);
    expect(p.innerHTML).toBe('Ab <em>cd</em><br>ef');
  });
});

describe('pace', () => {
  it('counts words and CJK characters', () => {
    expect(countWords("It's a well-known fact, 42 times.")).toBe(6);
    expect(countWords('今日は晴れ')).toBe(2.5);
  });
  it('starts at the seed and moves towards measured reading', () => {
    const p = new Pace();
    expect(p.wpm).toBe(230);
    p.sample('c1', 0, 0);
    p.sample('c1', 300, 60_000); // 300 wpm for a minute
    expect(p.wpm).toBe(Math.round((300 + 460) / 3));
    p.sample('c1', 5000, 61_000); // a jump: ignored
    p.sample('c2', 5100, 120_000); // another chapter: ignored
    expect(p.wpm).toBe(253);
    expect(new Pace(400).wpm).toBe(400);
  });
});

describe('tap zones', () => {
  it('edges, sides, off, inverted', () => {
    expect([0.1, 0.5, 0.9].map((x) => tapZone(x, 'edges', false))).toEqual([-1, 0, 1]);
    expect([0.35, 0.5, 0.65].map((x) => tapZone(x, 'sides', false))).toEqual([-1, 0, 1]);
    expect([0.35, 0.65].map((x) => tapZone(x, 'edges', false))).toEqual([0, 0]);
    expect([0.1, 0.9].map((x) => tapZone(x, 'off', false))).toEqual([0, 0]);
    expect([0.1, 0.5, 0.9].map((x) => tapZone(x, 'edges', true))).toEqual([1, 0, -1]);
  });
});

describe('reader: read aloud and settings (no layout engine)', () => {
  const setup = () => {
    const sent: Record<string, unknown>[] = [];
    const mount = document.createElement('div');
    document.body.appendChild(mount);
    const r = new Reader(window as never, mount, (m) => sent.push(m as never));
    r.receive({ type: 'open', chapter: 'c1', title: 'One', html: '<p>First one. Second one.</p><img src="a.png"><p>Third.</p>', baseUrl: 'http://x.test/' });
    return { r, sent, mount };
  };
  it('returns the sentence list with ids and a start', () => {
    const { r, sent } = setup();
    r.receive({ type: 'tts', action: 'sentences' });
    const m = sent.find((x) => x.type === 'ttsSentences') as { sentences: unknown[]; start: number; chapter: string };
    expect(m.chapter).toBe('c1');
    expect(m.sentences).toEqual([
      { id: 0, text: 'First one.', block: 0, offset: 0, end: 10 },
      { id: 1, text: 'Second one.', block: 0, offset: 11, end: 22 },
      { id: 2, text: 'Third.', block: 2, offset: 0, end: 6 },
    ]);
    expect(m.start).toBe(0);
  });
  it('highlights the sentence the host names, and clears on stop', () => {
    const { r, mount } = setup();
    r.receive({ type: 'tts', action: 'highlight', id: 1 });
    expect([...mount.querySelectorAll('.nr-tts')].map((e) => e.textContent).join('')).toBe('Second one.');
    r.receive({ type: 'tts', action: 'highlight', id: 2 });
    expect([...mount.querySelectorAll('.nr-tts')].map((e) => e.textContent).join('')).toBe('Third.');
    r.receive({ type: 'tts', action: 'stop' });
    expect(mount.querySelectorAll('.nr-tts')).toHaveLength(0);
    expect(mount.querySelector('[data-b="0"]')?.textContent).toBe('First one. Second one.');
  });
  it('speaks with the web engine sentence by sentence and reports the chapter end', () => {
    const spoken: { text: string; rate: number; onend?: () => void }[] = [];
    class Utterance {
      rate = 1;
      voice: unknown = null;
      lang = '';
      onend?: () => void;
      onerror?: () => void;
      constructor(public text: string) {}
    }
    const synth = { speak: (u: Utterance) => spoken.push(u), cancel: vi.fn(), pause: vi.fn(), resume: vi.fn(), getVoices: () => [] };
    const w = window as never as Record<string, unknown>;
    const old = [w.speechSynthesis, w.SpeechSynthesisUtterance];
    Object.defineProperty(window, 'speechSynthesis', { value: synth, configurable: true });
    Object.defineProperty(window, 'SpeechSynthesisUtterance', { value: Utterance, configurable: true });
    try {
      const { r, sent, mount } = setup();
      r.receive({ type: 'settings', settings: { ttsRate: 1.5 } });
      r.receive({ type: 'tts', action: 'speakFrom', engine: 'web', id: 1 });
      expect(spoken.map((u) => [u.text, u.rate])).toEqual([['Second one.', 1.5]]);
      expect(sent.find((x) => x.type === 'ttsSpeaking')).toMatchObject({ id: 1, chapter: 'c1', locator: { block: 0, offset: 11 } });
      expect(mount.querySelector('.nr-tts')?.textContent).toBe('Second one.');
      spoken[0].onend?.();
      expect(spoken[1].text).toBe('Third.');
      spoken[1].onend?.();
      expect(sent.some((x) => x.type === 'ttsChapterEnd')).toBe(true);
      expect(mount.querySelectorAll('.nr-tts')).toHaveLength(0);
      expect(sent.filter((x) => x.type === 'ttsState').map((x) => x.state)).toEqual(['playing']);
    } finally {
      Object.defineProperty(window, 'speechSynthesis', { value: old[0], configurable: true });
      Object.defineProperty(window, 'SpeechSynthesisUtterance', { value: old[1], configurable: true });
    }
  });
  it('position carries progress, words left and the pace', () => {
    vi.useFakeTimers();
    const { r, sent } = setup();
    r.emitPosition();
    expect(sent.find((x) => x.type === 'position')).toMatchObject({ page: 0, pages: 1, progress: 0, wordsLeft: 5, wpm: 230, minutesLeft: 1 });
    vi.useRealTimers();
  });
  it('chapterTitle off removes the header; images hide marks the root; publisher css only when on', () => {
    const { r, mount } = setup();
    expect(mount.querySelector('.nr-title')).not.toBeNull();
    r.receive({ type: 'settings', settings: { chapterTitle: false, images: 'hide' } });
    expect(mount.querySelector('.nr-title')).toBeNull();
    expect(mount.querySelector('#nr-root')?.getAttribute('data-images')).toBe('hide');
    r.receive({ type: 'open', chapter: 2, html: '<p>x</p>', css: 'p { text-indent: 2em }' });
    const styles = () => [...mount.querySelectorAll('style')].map((s) => s.textContent).join('\n');
    expect(styles()).toContain('.nr-flow p{text-indent:2em}');
    r.receive({ type: 'settings', settings: { publisherStyles: 'off' } });
    expect(styles()).not.toContain('text-indent');
  });
  it('rejects malformed tts messages', () => {
    const { r, sent } = setup();
    const n = sent.length;
    r.receive({ type: 'tts', action: 'dance' });
    r.receive({ type: 'tts', action: 'highlight', id: 'x' });
    expect(sent.length).toBe(n);
  });
});
