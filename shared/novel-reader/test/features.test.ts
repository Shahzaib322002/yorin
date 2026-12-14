import { describe, expect, it } from 'vitest';
import { parseHostMessage } from '../src/bridge';
import { footnoteText, fragmentOf, looksLikeMarker } from '../src/notes';
import { sanitize, sanitizeBlocks } from '../src/sanitize';
import { SCENE_BREAK, Reader } from '../src/reader';
import { findMatches, matchAtOrAfter, snippet } from '../src/search';
import { normalizeSettings, DEFAULT_SETTINGS } from '../src/settings';
import { clearMarks, markRange } from '../src/tts';

const parse = (html: string) => new DOMParser().parseFromString(html, 'text/html');

describe('scene breaks', () => {
  it('matches the usual ornaments', () => {
    for (const t of ['* * *', '***', '⁂', '*  *  *', '• • •', '---', '# # #']) expect(SCENE_BREAK.test(t), t).toBe(true);
  });
  it('does not match prose', () => {
    for (const t of ['* Note', 'Chapter 3', '--', '***Wow***', 'a * b * c']) expect(SCENE_BREAK.test(t), t).toBe(false);
  });
});

describe('footnotes', () => {
  const doc = parse(
    `<p>Text<a href="#fn1">1</a> and <a href="#sec">see</a>.</p>
     <aside epub:type="footnote" id="fn1"><p>1. A small note about it. <a href="#r1">↩</a></p></aside>
     <h2 id="sec">A section</h2><ol><li id="n3">Third note text</li></ol><p id="plain">Just a paragraph.</p>`,
  );
  it('reads a marked footnote and drops the marker and back-link', () => {
    expect(footnoteText(doc, 'fn1', '1')).toBe('A small note about it.');
  });
  it('reads an id that looks like a note', () => {
    expect(footnoteText(doc, 'n3', '3')).toBe('Third note text');
  });
  it('is no note for a heading or a plain paragraph with a word as the link', () => {
    expect(footnoteText(doc, 'sec', 'see')).toBeNull();
    expect(footnoteText(doc, 'plain', 'here')).toBeNull();
  });
  it('treats a numeric marker pointing at a short paragraph as a note', () => {
    expect(footnoteText(doc, 'plain', '[2]')).toBe('Just a paragraph.');
  });
  it('reads the fragment', () => {
    expect(fragmentOf('ch2.xhtml#fn%201')).toBe('fn 1');
    expect(fragmentOf('ch2.xhtml')).toBe('');
  });
});

describe('search', () => {
  const blocks = [
    { index: 0, tag: 'h1' as const, text: 'The Stair' },
    { index: 1, tag: 'p' as const, text: 'She climbed the stair; the Stairs were wet. Café au lait.' },
    { index: 2, tag: 'hr' as const, text: '' },
    { index: 3, tag: 'p' as const, text: 'No match here.' },
  ];
  it('finds every match, case and accent insensitive', () => {
    const m = findMatches(blocks, 'stair');
    const t = blocks[1].text;
    expect(m.map((x) => [x.block, x.start])).toEqual([[0, 4], [1, t.indexOf('stair')], [1, t.indexOf('Stairs')]]);
    expect(findMatches(blocks, 'CAFE')).toEqual([{ block: 1, start: t.indexOf('Café'), end: t.indexOf('Café') + 4 }]);
  });
  it('ignores one-character queries and blank ones', () => {
    expect(findMatches(blocks, 's')).toEqual([]);
    expect(findMatches(blocks, '  ')).toEqual([]);
  });
  it('picks the match at or after a point, wrapping', () => {
    const m = findMatches(blocks, 'stair');
    expect(matchAtOrAfter(m, 1, 0)).toBe(1);
    expect(matchAtOrAfter(m, 1, 200)).toBe(0);
    expect(matchAtOrAfter([], 0, 0)).toBe(-1);
  });
  it('cuts a snippet at word edges', () => {
    const t = 'one two three four five six seven eight nine ten eleven twelve';
    const s = snippet(t, 19, 23, 12);
    expect(s.hit).toBe('five');
    expect(s.before.startsWith('…')).toBe(true);
    expect(s.after.endsWith('…')).toBe(true);
  });
});

describe('marks', () => {
  it('wraps text across inline elements without changing the text, and clears again', () => {
    const doc = parse('<p>Hello <em>big</em> world</p>');
    const p = doc.querySelector('p')!;
    const spans = markRange(p, 3, 12, 'nr-hl', { id: '7', c: '2' });
    expect(spans.length).toBe(3);
    expect(p.textContent).toBe('Hello big world');
    expect(spans[0].getAttribute('data-id')).toBe('7');
    clearMarks(p, 'nr-hl');
    expect(p.querySelectorAll('span').length).toBe(0);
    expect(p.innerHTML).toBe('Hello <em>big</em> world');
  });
});

describe('bridge', () => {
  it('accepts the new host messages and rejects malformed ones', () => {
    expect(parseHostMessage({ type: 'search', query: 'a' })).not.toBeNull();
    expect(parseHostMessage({ type: 'search' })).toBeNull();
    expect(parseHostMessage({ type: 'searchStep', dir: -1 })).not.toBeNull();
    expect(parseHostMessage({ type: 'searchStep', dir: 2 })).toBeNull();
    expect(parseHostMessage({ type: 'annotations', items: [] })).not.toBeNull();
    expect(parseHostMessage({ type: 'annotations' })).toBeNull();
    expect(parseHostMessage({ type: 'toggleBookmark' })).not.toBeNull();
  });
});

describe('new settings keys', () => {
  it('validate and keep the previous value on bad input', () => {
    const s = normalizeSettings({ dropCap: 'on', showHeader: false, kind: 'book' });
    expect([s.dropCap, s.showHeader, s.showFooter, s.kind]).toEqual(['on', false, true, 'book']);
    const t = normalizeSettings({ dropCap: 'maybe', showHeader: 'x', kind: 'tome' }, s);
    expect([t.dropCap, t.showHeader, t.kind]).toEqual(['on', false, 'book']);
    expect(DEFAULT_SETTINGS.dropCap).toBe('auto');
  });
});

describe('reader features in a document', () => {
  const html =
    '<h1>Five</h1><p>There was a letter on the table, folded twice and left for him to find in the morning.</p><p>***</p>' +
    '<p>Later, the sea<a href="#fn1">1</a> was calm and grey and the harbour quiet.</p>' +
    '<aside epub:type="footnote" id="fn1"><p>A note about the sea.</p></aside>';
  function open(extra: Record<string, unknown> = {}, settings: Record<string, unknown> = {}) {
    const posted: any[] = [];
    document.body.innerHTML = '';
    const r = new Reader(window as never, document.body, (m) => posted.push(m));
    r.receive({ type: 'open', chapter: 1, title: 'Five', html, kicker: 'Chapter 5', settings: { kind: 'book', ...settings }, ...extra });
    return { r, posted };
  }
  it('opens a chapter with a kicker, a drop cap on the first paragraph and an ornament', () => {
    const { r } = open();
    expect(r.flow.querySelector('.nr-kicker')?.textContent).toBe('Chapter 5');
    expect(r.flow.querySelector('.nr-open')?.textContent).toBe('Five');
    expect(r.flow.querySelectorAll('.nr-dc').length).toBe(1);
    expect(r.flow.querySelector('.nr-dc')?.textContent).toContain('There was a letter');
    expect(r.flow.querySelectorAll('p.nr-sb').length).toBe(1);
  });
  it('drops the drop cap for web novels unless asked', () => {
    expect(open({}, { kind: 'web' }).r.flow.querySelectorAll('.nr-dc').length).toBe(0);
    expect(open({}, { kind: 'web', dropCap: 'on' }).r.flow.querySelectorAll('.nr-dc').length).toBe(1);
    expect(open({}, { kind: 'book', dropCap: 'off' }).r.flow.querySelectorAll('.nr-dc').length).toBe(0);
  });
  it('marks search matches and reports the count', () => {
    const { r, posted } = open();
    r.receive({ type: 'search', query: 'the' });
    const res = posted.filter((m) => m.type === 'searchResult').pop();
    expect(res.count).toBeGreaterThan(2);
    expect(r.flow.querySelectorAll('.nr-find').length).toBeGreaterThanOrEqual(res.count);
    expect(r.flow.querySelectorAll('.nr-find-cur').length).toBeGreaterThan(0);
    r.receive({ type: 'searchStep', dir: 1 });
    expect(posted.filter((m) => m.type === 'searchResult').pop().current).toBe((res.current + 1) % res.count);
    r.receive({ type: 'search', query: '' });
    expect(r.flow.querySelectorAll('.nr-find').length).toBe(0);
  });
  it('draws highlights from the host list and restores the text', () => {
    const { r } = open();
    const before = r.flow.textContent;
    r.receive({
      type: 'annotations',
      items: [{ id: 5, kind: 'highlight', color: 1, text: 'letter', note: 'n', locator: { chapter: 1, block: 1, offset: 12, progression: 0, end: { block: 1, offset: 18 } } }],
    });
    const hl = r.flow.querySelector('.nr-hl')!;
    expect(hl.textContent).toBe('letter');
    expect(hl.getAttribute('data-c')).toBe('1');
    expect(hl.hasAttribute('data-n')).toBe(true);
    expect(r.flow.textContent).toBe(before);
    r.receive({ type: 'annotations', items: [] });
    expect(r.flow.querySelectorAll('.nr-hl').length).toBe(0);
  });
  it('opens a footnote in a popover and posts no link message', () => {
    const { r, posted } = open();
    const a = r.flow.querySelector('a[href="#fn1"]') as HTMLElement;
    a.click();
    expect(r.root.querySelector('.nr-foot')?.textContent).toBe('A note about the sea.');
    expect(posted.some((m) => m.type === 'linkTapped')).toBe(false);
  });
  it('shows the next card only when the host sent one', () => {
    expect(open().r.flow.querySelector('.nr-next')).toBeNull();
    const { r, posted } = open({ next: { title: '6. Low Tide', detail: '11 min' } });
    (r.flow.querySelector('.nr-next') as HTMLElement).click();
    expect(posted.some((m) => m.type === 'chapterEnd')).toBe(true);
  });
});

describe('captions, tables and code', () => {
  it('marks a figcaption and a caption-class paragraph, and leaves the block contract alone', () => {
    const html = '<figure><img src="a.png"><figcaption>The <em>map</em>.</figcaption></figure><p>Body.</p><img src="b.png"><p class="photo-caption">Second</p>';
    const { blocks, roles } = sanitizeBlocks(html);
    expect(blocks.map((b) => b.tag)).toEqual(['img', 'p', 'p', 'img', 'p']);
    expect(roles).toEqual([undefined, 'caption', undefined, undefined, 'caption']);
    expect(blocks[1]!.html).toBe('The <em>map</em>.');
    expect(sanitize(html)).toEqual(blocks);
    expect(Object.keys(blocks[1]!)).not.toContain('role');
  });
  it('keeps lines and spaces of preformatted text, as one block', () => {
    const { blocks, roles } = sanitizeBlocks('<pre>a = 1\n  b = 2\n</pre>');
    expect(blocks).toHaveLength(1);
    expect(blocks[0]!.text).toBe('a = 1\n  b = 2');
    expect(roles).toEqual(['code']);
  });
  it('marks table rows', () => {
    const { roles } = sanitizeBlocks('<table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table><p>after</p>');
    expect(roles).toEqual(['row', 'row', undefined]);
  });
  it('renders an image with its caption as one unit, rows as one scroll box, code as a scroll box', () => {
    const posted: any[] = [];
    document.body.innerHTML = '';
    const r = new Reader(window as never, document.body, (m) => posted.push(m));
    r.receive({
      type: 'open',
      chapter: 1,
      html: '<p>One.</p><figure><img src="a.png"><figcaption>Cap.</figcaption></figure><table><tr><td>a</td><td>b</td></tr><tr><td>c</td><td>d</td></tr></table><pre>x  y</pre><p>End.</p>',
      settings: { kind: 'book' },
    });
    const unit = r.flow.querySelector('.nr-unit')!;
    expect(unit.children).toHaveLength(2);
    expect(unit.querySelector('.nr-img')).not.toBeNull();
    expect(unit.querySelector('.nr-cap')?.textContent).toBe('Cap.');
    expect(r.flow.querySelectorAll('.nr-table > .nr-b')).toHaveLength(2);
    expect(r.flow.querySelectorAll('.nr-table')).toHaveLength(1);
    expect(r.flow.querySelector('.nr-code.nr-scroll')?.textContent).toBe('x  y');
  });
});

describe('notes in another file of the book', () => {
  const base = `${location.protocol}//${location.host}/ch1.xhtml`;
  function open(files: Record<string, string>) {
    const posted: any[] = [];
    document.body.innerHTML = '';
    const win = window as any;
    const real = win.fetch;
    win.fetch = (u: string) => Promise.resolve(files[u] ? { ok: true, text: () => Promise.resolve(files[u]) } : { ok: false, text: () => Promise.resolve('') });
    const r = new Reader(window as never, document.body, (m) => posted.push(m));
    r.receive({
      type: 'open',
      chapter: 1,
      baseUrl: base,
      html: '<p>Text<a href="notes.xhtml#n1">1</a> more<a href="other.xhtml#top">top</a>.</p>',
      settings: { kind: 'book' },
    });
    return { r, posted, restore: () => (win.fetch = real) };
  }
  const notes = `${location.protocol}//${location.host}/notes.xhtml`;
  it('says whether a link text looks like a marker', () => {
    expect(['1', '[2]', '*', '†'].every(looksLikeMarker)).toBe(true);
    expect(['see', 'Chapter two', ''].some(looksLikeMarker)).toBe(false);
  });
  it('fetches the file once and opens the same popover', async () => {
    const { r, posted, restore } = open({ [notes]: '<aside epub:type="footnote" id="n1"><p>1. From the notes file.</p></aside>' });
    const a = r.flow.querySelector('a[href="notes.xhtml#n1"]') as HTMLElement;
    expect(a.classList.contains('nr-noteref')).toBe(true);
    a.click();
    await new Promise((res) => setTimeout(res, 10));
    expect(r.root.querySelector('.nr-foot')?.textContent).toBe('From the notes file.');
    expect(posted.some((m) => m.type === 'linkTapped')).toBe(false);
    restore();
  });
  it('taps the link as usual when the file has no such note, or cannot be fetched', async () => {
    const { r, posted, restore } = open({ [notes]: '<p id="n1">x</p><h2 id="n2">Section</h2>' });
    (r.flow.querySelector('a[href="other.xhtml#top"]') as HTMLElement).click();
    await new Promise((res) => setTimeout(res, 10));
    expect(r.root.querySelector('.nr-foot')).toBeNull();
    expect(posted.filter((m) => m.type === 'linkTapped')).toHaveLength(1);
    expect(posted.find((m) => m.type === 'linkTapped').href).toBe(`${location.protocol}//${location.host}/other.xhtml#top`);
    restore();
  });
});
