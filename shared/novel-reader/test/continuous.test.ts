import { describe, expect, it } from 'vitest';
import { Reader } from '../src/reader';

function setup() {
  const posted: any[] = [];
  document.body.innerHTML = '';
  const r = new Reader(window as never, document.body, (m) => posted.push(m));
  r.receive({ type: 'open', chapter: 1, title: 'One', html: '<p>First chapter text here.</p>', settings: { mode: 'scroll' } });
  return { r, posted };
}

describe('continuous scroll', () => {
  it('appends chapters in order below the open one, once each', () => {
    const { r } = setup();
    r.receive({ type: 'continuous', on: true });
    r.receive({ type: 'append', chapter: 2, title: 'Two', kicker: 'Chapter 2', html: '<p>Second.</p>' });
    r.receive({ type: 'append', chapter: 3, title: 'Three', html: '<p>Third.</p>' });
    r.receive({ type: 'append', chapter: 2, title: 'Two', html: '<p>Again.</p>' });
    const flows = [...r.view.querySelectorAll('article.nr-flow')];
    expect(flows.map((f) => f.textContent?.includes('Second') || f.textContent?.includes('Third') || f.textContent?.includes('First'))).toEqual([true, true, true]);
    expect(flows[1].classList.contains('nr-extra')).toBe(true);
    expect(flows[1].querySelector('.nr-kicker')?.textContent).toBe('Chapter 2');
    expect(flows).toHaveLength(3);
    expect(r.flow).toBe(flows[0]);
  });
  it('ignores append when continuous is off and drops the extras on a new open', () => {
    const { r } = setup();
    r.receive({ type: 'append', chapter: 2, html: '<p>Second.</p>' });
    expect(r.view.querySelectorAll('article.nr-flow')).toHaveLength(1);
    r.receive({ type: 'continuous', on: true });
    r.receive({ type: 'append', chapter: 2, html: '<p>Second.</p>' });
    r.receive({ type: 'open', chapter: 5, html: '<p>Other.</p>', settings: { mode: 'scroll' } });
    expect(r.view.querySelectorAll('article.nr-flow')).toHaveLength(1);
  });
  it('posts chapterActive when a later chapter is activated by a selection in it', () => {
    const { r, posted } = setup();
    r.receive({ type: 'continuous', on: true });
    r.receive({ type: 'append', chapter: 2, html: '<p>Second chapter words.</p>' });
    const p = r.view.querySelectorAll('article.nr-flow')[1].querySelector('p')!;
    const range = document.createRange();
    range.setStart(p.firstChild!, 0);
    range.setEnd(p.firstChild!, 6);
    window.getSelection()!.removeAllRanges();
    window.getSelection()!.addRange(range);
    r.receive({ type: 'highlightSelection', color: 1 });
    expect(posted.some((m) => m.type === 'chapterActive' && m.chapter === 2)).toBe(true);
    const add = posted.find((m) => m.type === 'annotate');
    expect(add).toMatchObject({ action: 'add', chapter: 2, color: 1, text: 'Second' });
  });
  it('prepends a chapter above the first and keeps the first one the only plain opening', () => {
    const { r } = setup();
    r.receive({ type: 'continuous', on: true });
    r.receive({ type: 'append', chapter: 2, html: '<p>Second.</p>' });
    r.receive({ type: 'append', chapter: 0, before: true, html: '<p>Zeroth.</p>' });
    r.receive({ type: 'append', chapter: 0, before: true, html: '<p>Again.</p>' });
    const flows = [...r.view.querySelectorAll('article.nr-flow')];
    expect(flows.map((f) => f.textContent)).toEqual([expect.stringContaining('Zeroth'), expect.stringContaining('First'), expect.stringContaining('Second')]);
    expect(flows.map((f) => f.classList.contains('nr-extra'))).toEqual([false, true, true]);
  });
  it('activates a held chapter on request and posts chapterActive', () => {
    const { r, posted } = setup();
    r.receive({ type: 'continuous', on: true });
    r.receive({ type: 'append', chapter: 2, html: '<p>Second.</p>' });
    posted.length = 0;
    r.receive({ type: 'activateChapter', chapter: 2 });
    expect(posted.some((m) => m.type === 'chapterActive' && m.chapter === 2)).toBe(true);
  });
  it('marks the root while the host bars are up', () => {
    const { r } = setup();
    r.receive({ type: 'chrome', on: true });
    expect(r.root.hasAttribute('data-chrome')).toBe(true);
    r.receive({ type: 'chrome', on: false });
    expect(r.root.hasAttribute('data-chrome')).toBe(false);
  });
});
