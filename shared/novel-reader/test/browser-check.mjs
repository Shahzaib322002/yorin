// Real-browser layout check for the reader: goto, restore after settings changes and resize, screenshots.
// Runs headless Chrome when it exists and skips (exit 0) otherwise. Not part of `vitest`.
//   node test/browser-check.mjs [--shots <dir>]      (build first: node build.mjs)
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const dist = resolve(here, '../dist');
const candidates = [
  process.env.CHROME,
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/usr/bin/google-chrome',
  '/usr/bin/google-chrome-stable',
  '/usr/bin/chromium',
  '/usr/bin/chromium-browser',
  'C:/Program Files/Google/Chrome/Application/chrome.exe',
].filter(Boolean);
const chrome = candidates.find((p) => existsSync(p));
if (!chrome) {
  console.log('browser-check: no Chrome found (set CHROME=...), skipped');
  process.exit(0);
}
if (!existsSync(join(dist, 'novel-reader.js'))) {
  console.error('browser-check: dist missing, run `node build.mjs` first');
  process.exit(1);
}
const shotsIdx = process.argv.indexOf('--shots');
const shotsDir = shotsIdx > 0 ? resolve(process.argv[shotsIdx + 1]) : null;

const work = mkdtempSync(join(tmpdir(), 'novel-reader-check-'));
for (const f of ['novel-reader.js', 'novel-reader.css']) copyFileSync(join(dist, f), join(work, f));

const page = `<!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" href="novel-reader.css"></head><body>
<script src="novel-reader.js"></script>
<script>
const q = new URLSearchParams(location.search);
const para = (i) => '<p>Paragraph ' + i + '. ' + 'The quick brown fox jumps over the lazy dog near the quiet river bank. '.repeat(5 + (i % 4)) + '</p>';
const html = '<h2>A heading</h2>' + Array.from({ length: 120 }, (_, i) => para(i)).join('');
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const send = (m) => novelReader.receive(JSON.stringify(m));
const out = [];
const check = (name, ok, detail) => out.push({ name, ok: !!ok, detail });
const finish = () => {
  const pre = document.createElement('pre'); pre.id = 'out'; pre.textContent = JSON.stringify(out); document.body.appendChild(pre);
};
const loc = () => novelReader.reader.currentLocator();
const chPx = (n) => {
  const probe = document.createElement('div'); probe.style.cssText = 'position:absolute;visibility:hidden;width:' + n + 'ch';
  document.querySelector('.nr-flow').appendChild(probe);
  const w = probe.getBoundingClientRect().width; probe.remove(); return w;
};
const events = [];
addEventListener('novel-reader', (e) => events.push(e.detail));
const view = () => document.querySelector('.nr-view');
const pager = () => novelReader.reader.pager;
/** Text fragments (line boxes) of every block, in page coordinates of the scrolled flow. */
function fragments() {
  const v = view(), vr = v.getBoundingClientRect(), out = [];
  for (const b of document.querySelectorAll('.nr-flow .nr-b')) for (const r of b.getClientRects()) {
    if (r.width === 0 && r.height === 0) continue;
    out.push({ left: r.left - vr.left + v.scrollLeft, right: r.right - vr.left + v.scrollLeft, top: r.top - vr.top, bottom: r.bottom - vr.top });
  }
  return out;
}
const lum = (c) => { const m = c.match(/\\d+(\\.\\d+)?/g).slice(0, 3).map(Number).map((x) => { x /= 255; return x <= 0.03928 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4; }); return 0.2126 * m[0] + 0.7152 * m[1] + 0.0722 * m[2]; };
const ratio = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };

async function columnsCheck() {
  send({ type: 'open', chapter: 'c1', title: 'Chapter 1', baseUrl: 'http://x.test/', html, settings: { mode: 'paged', columns: '1', maxWidth: 70, theme: 'paper' } });
  await wait(300);
  const pages1 = pager().pages;
  const w1 = document.querySelector('.nr-flow p').getBoundingClientRect().width;
  send({ type: 'goto', progression: 0.5 });
  await wait(200);
  const a = loc();
  send({ type: 'settings', settings: { columns: '2' } });
  await wait(300);
  const W = view().clientWidth, H = view().clientHeight;
  const pages2 = pager().pages;
  check('2 columns: pager uses two columns', pager().columns === 2, String(pager().columns));
  // Text per page grows with the total column width: pages2 ≈ pages1 × w1 / (2 × w2).
  const w2 = document.querySelector('.nr-flow p').getBoundingClientRect().width;
  const want = (pages1 * w1) / (2 * w2);
  check('2 columns: pages follow the column widths', Math.abs(pages2 - want) <= 1.5, pages1 + ' -> ' + pages2 + ' (about ' + want.toFixed(1) + ')');
  check('2 columns: keeps position', sameLine(a, loc()), JSON.stringify({ a, b: loc() }));
  const frags = fragments();
  const cross = frags.filter((f) => Math.floor(f.left / W) !== Math.floor((f.right - 1) / W));
  check('2 columns: no line crosses a page edge', cross.length === 0, JSON.stringify(cross.slice(0, 3)));
  const outside = frags.filter((f) => f.bottom > H + 1 || f.top < -1);
  check('2 columns: no line below or above the page', outside.length === 0, JSON.stringify(outside.slice(0, 3)));
  // Page 0 holds two columns of text side by side.
  send({ type: 'goto', page: 0 }); await wait(150);
  const lefts = new Set(fragments().filter((f) => f.left < W).map((f) => Math.round(f.left / 10)));
  const firstHalf = fragments().some((f) => f.right <= W / 2 + 1), secondHalf = fragments().some((f) => f.left >= W / 2 - 1 && f.right <= W);
  check('2 columns: page 0 has a left and a right column', firstHalf && secondHalf, JSON.stringify([...lefts].slice(0, 6)));
  send({ type: 'settings', settings: { pageTurn: 'none' } });
  // Walk every page: strictly forward, page n at scrollLeft n * W, then chapterEnd.
  let ok = true, prev = loc().progression, turns = 0, detail = '';
  events.length = 0;
  for (let i = 0; i < pages2 + 2; i++) {
    send({ type: 'next' }); await wait(40);
    if (events.some((e) => e.type === 'chapterEnd')) break;
    turns++;
    const p = loc().progression;
    if (!(p > prev) || Math.abs(view().scrollLeft - pager().page * W) > 1) { ok = false; detail = JSON.stringify({ i, p, prev, sl: view().scrollLeft, page: pager().page }); break; }
    prev = p;
  }
  check('2 columns: every next moves forward one page, then chapterEnd', ok && turns === pages2 - 1 && events.some((e) => e.type === 'chapterEnd'), detail || (turns + ' turns of ' + pages2 + ' pages'));
  // Auto: 1 column at this width with 70ch, 2 with 40ch.
  send({ type: 'settings', settings: { columns: 'auto' } }); await wait(200);
  const auto70 = pager().columns;
  send({ type: 'settings', settings: { maxWidth: 40 } }); await wait(200);
  const auto40 = pager().columns;
  check('auto columns: 1 at 70ch, 2 at 40ch on a 900px page', auto70 === 1 && auto40 === 2, auto70 + ', ' + auto40);
  send({ type: 'settings', settings: { mode: 'scroll' } }); await wait(200);
  check('auto columns: scroll mode is one column', pager().columns === 1, String(pager().columns));
  send({ type: 'settings', settings: { mode: 'paged', columns: '1', maxWidth: 70 } }); await wait(200);
}

async function looksCheck() {
  send({ type: 'settings', settings: { theme: 'custom', customBg: '#777777', customFg: '#888888', customLink: '#7A7A7A' } });
  await wait(150);
  const root = document.getElementById('nr-root');
  const cs = getComputedStyle(root);
  check('custom colours: background as chosen', cs.backgroundColor === 'rgb(119, 119, 119)', cs.backgroundColor);
  check('custom colours: text kept at 4.5:1', ratio(cs.color, cs.backgroundColor) >= 4.5, cs.color + ' on ' + cs.backgroundColor);
  send({ type: 'settings', settings: { theme: 'paper', dim: 40, paragraphIndent: 2, paragraphSpacing: 0.5, fontWeight: 600, letterSpacing: 0.05, align: 'justify' } });
  await wait(150);
  const p = document.querySelector('.nr-flow p.nr-b'), ps = getComputedStyle(p), fs = parseFloat(ps.fontSize);
  check('dim overlay at 40 %', getComputedStyle(document.querySelector('.nr-dim')).opacity === '0.4', getComputedStyle(document.querySelector('.nr-dim')).opacity);
  check('paragraph indent 2em', Math.abs(parseFloat(ps.textIndent) - 2 * fs) < 0.5, ps.textIndent);
  check('paragraph spacing 0.5em', Math.abs(parseFloat(ps.marginBottom) - 0.5 * fs) < 0.5, ps.marginBottom);
  check('font weight 600', ps.fontWeight === '600', ps.fontWeight);
  check('letter spacing 0.05em', Math.abs(parseFloat(ps.letterSpacing) - 0.05 * fs) < 0.2, ps.letterSpacing);
  check('justified with hyphens', ps.textAlign === 'justify' && ps.hyphens === 'auto', ps.textAlign + ' ' + ps.hyphens);
  send({ type: 'settings', settings: { followSystem: true, systemDark: true, nightTheme: 'black' } });
  await wait(100);
  check('follow system: night theme when dark', root.dataset.theme === 'black' && getComputedStyle(root).backgroundColor === 'rgb(0, 0, 0)', root.dataset.theme);
  send({ type: 'settings', settings: { followSystem: false, systemDark: null, dim: 0, paragraphIndent: 0, paragraphSpacing: 1, fontWeight: 400, letterSpacing: 0, align: 'start', marginH: 32, marginV: 24 } });
  await wait(100);
  send({ type: 'settings', settings: { marginV: 100 } }); await wait(200);
  send({ type: 'goto', page: 2 }); await wait(100);
  const x0 = view().scrollLeft, x1 = x0 + view().clientWidth;
  const top = fragments().filter((f) => f.left >= x0 && f.right <= x1).reduce((m, f) => Math.min(m, f.top), 1e9);
  check('marginV 100: text starts about 104px down', top >= 100 && top < 140, String(top));
  send({ type: 'settings', settings: { marginV: 24 } }); await wait(150);
}

async function imagesCheck() {
  const img = '<p><img src="http://x.test/pic.png" alt="" width="300" height="200" style="width:300px;height:200px"></p>';
  const ihtml = Array.from({ length: 60 }, (_, i) => (i % 5 === 2 ? img : para(i))).join('');
  for (const mode of ['paged', 'scroll']) {
    send({ type: 'open', chapter: 'c2', title: 'Images', baseUrl: 'http://x.test/', html: ihtml, settings: { mode, images: 'show', columns: '1' } });
    await wait(300);
    send({ type: 'goto', progression: 0.5 }); await wait(200);
    const a = loc();
    send({ type: 'settings', settings: { images: 'hide' } }); await wait(250);
    const imgs = [...document.querySelectorAll('.nr-img')];
    check(mode + ' hide images: none shown', imgs.length > 0 && imgs.every((e) => e.getClientRects().length === 0), String(imgs.length));
    const b = loc();
    check(mode + ' hide images: keeps position', sameLine(a, b), JSON.stringify({ a, b }));
    const blocks = novelReader.reader.blocks;
    let onImg = false;
    for (const pr of [0.1, 0.3, 0.6, 0.9]) {
      send({ type: 'goto', progression: pr }); await wait(80);
      if (blocks[loc().block].tag === 'img') onImg = true;
    }
    check(mode + ' hide images: the locator never lands on a hidden image', !onImg, '');
    send({ type: 'settings', settings: { images: 'show' } }); await wait(200);
  }
}
// A book's images arrive after the restore: the restored line stays put in paged mode (the saved place must not drift).
async function lateImagesCheck() {
  const img = '<p><img src="http://x.test/pic.png" alt="" style="width:300px;height:0"></p>';
  const ihtml = Array.from({ length: 60 }, (_, i) => (i % 4 === 1 ? img : para(i))).join('');
  send({ type: 'open', chapter: 'c3', title: 'Late', baseUrl: 'http://x.test/', html: ihtml, settings: { mode: 'paged', images: 'show', columns: '1' } });
  await wait(300);
  send({ type: 'goto', progression: 0.6 }); await wait(200);
  const a = loc();
  send({ type: 'open', chapter: 'c3', title: 'Late', baseUrl: 'http://x.test/', html: ihtml, locator: a, settings: { mode: 'paged', images: 'show', columns: '1' } });
  await wait(300);
  const before = loc();
  check('paged reopen restores the saved locator', sameLine(a, before), JSON.stringify({ a, before }));
  const imgs = [...document.querySelectorAll('.nr-img img')];
  imgs.forEach((i) => { i.style.width = '300px'; i.style.height = '260px'; i.dispatchEvent(new Event('load')); });
  await wait(250);
  const after = loc();
  check('paged: images loading after the restore keep the restored line', sameLine(a, after), JSON.stringify({ a, after }));
}
const sameLine = (a, b) => a.block === b.block && Math.abs(a.offset - b.offset) <= 100;

async function run() {
  const settings = { mode: q.get('mode') || 'paged', theme: q.get('theme') || 'paper', fontSize: 18, columns: q.get('columns') || '1' };
  if (q.get('shot')) {
    send({ type: 'open', chapter: 'c1', title: 'Chapter 1: The Quiet River', baseUrl: 'http://x.test/', html, settings });
    await wait(300);
    document.title = 'DONE'; finish(); return;
  }
  for (const mode of ['paged', 'scroll']) {
    send({ type: 'open', chapter: 'c1', title: 'Chapter 1', baseUrl: 'http://x.test/', html, settings: { ...settings, mode } });
    await wait(300);
    const first = loc();
    check(mode + ' open: chapter id kept as given', first.chapter === 'c1', JSON.stringify(first));
    check(mode + ' open: starts at the top', first.block === 0 && first.progression < 0.02, JSON.stringify(first));
    send({ type: 'goto', progression: 0.5 });
    await wait(300);
    const a = loc();
    check(mode + ' goto 0.5 lands near the middle', Math.abs(a.progression - 0.5) < 0.05, JSON.stringify(a));
    for (const s of [{ fontSize: 26, lineSpacing: 1.9, margin: 'l' }, { fontSize: 14, lineSpacing: 1.3, margin: 's' }, { justify: true, font: 'system-sans', margin: 'm' }]) {
      send({ type: 'settings', settings: s });
      await wait(300);
      const b = loc();
      check(mode + ' keeps position after ' + JSON.stringify(s), sameLine(a, b), JSON.stringify({ a, b }));
    }
    {
      // Restoring a locator leaves about a line of air above it in scroll mode; paged mode lands on its page.
      send({ type: 'goto', locator: a });
      await wait(300);
      const view = document.querySelector('.nr-view');
      const c = loc();
      check(mode + ' restore keeps the same line', sameLine(a, c), JSON.stringify({ a, c }));
      if (mode === 'scroll') {
        const el = novelReader.reader.blockEls[c.block];
        const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
        let top = null, left = c.offset;
        for (let n = w.nextNode(); n && top === null; n = w.nextNode()) {
          if (left < n.length) { const r = document.createRange(); r.setStart(n, left); r.setEnd(n, Math.min(n.length, left + 1)); top = r.getBoundingClientRect().top; } else left -= n.length;
        }
        const fs = parseFloat(getComputedStyle(view).fontSize);
        const gap = top === null ? NaN : top - view.getBoundingClientRect().top;
        check(mode + ' restore leaves ~0.75em above the line', gap > 0.4 * fs && gap < 1.2 * fs, JSON.stringify({ gap, fs }));
      }
    }
    const root = document.getElementById('nr-root');
    for (const right of ['260px', '0px', '420px']) {
      root.style.right = right;
      await wait(400);
      const b = loc();
      check(mode + ' keeps position after resize (right ' + right + ')', sameLine(a, b), JSON.stringify({ a, b }));
    }
    root.style.right = '';
    await wait(300);
    // measure: text column never wider than maxWidth (default 70ch)
    for (const mw of [70, 40]) {
      send({ type: 'settings', settings: { maxWidth: mw } });
      await wait(200);
      const p = document.querySelector('.nr-flow p');
      const pw = p.getBoundingClientRect().width;
      check(mode + ' measure <= ' + mw + 'ch', pw <= chPx(mw) + 1 && pw > chPx(mw) * 0.8, pw + ' vs ' + chPx(mw));
    }
    send({ type: 'settings', settings: { maxWidth: 0 } });
    await wait(200);
    {
      const pw = document.querySelector('.nr-flow p').getBoundingClientRect().width;
      const W = document.querySelector('.nr-view').clientWidth;
      check(mode + ' maxWidth 0: the margins decide', Math.abs(pw - (W - 2 * 32)) <= 1, pw + ' vs ' + (W - 64));
    }
    send({ type: 'settings', settings: { maxWidth: 70 } });
    await wait(200);
  }
  await columnsCheck();
  await looksCheck();
  await imagesCheck();
  await lateImagesCheck();
  // paged turns
  send({ type: 'settings', settings: { mode: 'paged', pageTurn: 'none' } });
  send({ type: 'goto', page: 0 });
  await wait(200);
  const l0 = loc();
  send({ type: 'next' }); await wait(100);
  const l1 = loc();
  check('paged next moves forward', l1.progression > l0.progression, JSON.stringify({ l0, l1 }));
  send({ type: 'prev' }); await wait(100);
  check('paged prev returns to the first page', loc().progression === l0.progression, JSON.stringify(loc()));
  // turn animations: slide glides the scroll offset; cover and curl move a layer of only the blocks on the page; then they land on the next page
  for (const kind of ['slide', 'cover', 'curl', 'fade', 'scroll']) {
    send({ type: 'settings', settings: { pageTurn: kind, pageTurnSpeed: 'fast' } });
    send({ type: 'goto', page: 0 });
    await wait(200);
    send({ type: 'next' }); await wait(30);
    check('turn ' + kind + ': no copy of the chapter', !document.querySelector('.nr-turn'), '');
    const sh = document.querySelector('.nr-sheet');
    if (kind === 'cover' || kind === 'curl') {
      check('turn ' + kind + ': a layer of the page only', sh && sh.querySelectorAll('.nr-frag').length > 0 && sh.querySelectorAll('.nr-frag').length < 60, sh ? String(sh.querySelectorAll('.nr-frag').length) : 'no sheet');
      check('turn ' + kind + ': the layer shows the old page text', sh && sh.textContent.includes('Paragraph 0.'), sh ? sh.textContent.slice(0, 60) : '');
    } else check('turn ' + kind + ': no layer', !sh, '');
    await wait(700);
    check('turn ' + kind + ': layer gone', !document.querySelector('.nr-sheet'), '');
    check('turn ' + kind + ': lands on page 1', pager().page === 1 && view().scrollLeft === pager().pageSize, JSON.stringify({ page: pager().page, sl: view().scrollLeft }));
  }
  // dragging: the page follows a touch sideways, then settles by distance or speed, or snaps back
  {
    send({ type: 'settings', settings: { pageTurn: 'slide', pageTurnSpeed: 'fast' } });
    const v = view(), W = pager().pageSize;
    const ev = (type, x, y, t) => new PointerEvent(type, { pointerId: 7, pointerType: 'touch', clientX: x, clientY: y, bubbles: true, cancelable: true });
    const drag = async (dx, steps, pause) => {
      v.dispatchEvent(ev('pointerdown', 200, 300));
      let mid = 0;
      for (let i = 1; i <= steps; i++) { v.dispatchEvent(ev('pointermove', 200 + (dx * i) / steps, 300 + 2)); if (pause) await wait(pause); if (i === Math.ceil(steps / 2)) mid = v.scrollLeft; }
      v.dispatchEvent(ev('pointerup', 200 + dx, 302));
      await wait(500);
      return mid;
    };
    send({ type: 'goto', page: 3 }); await wait(200);
    const mid = await drag(-150, 6, 40);
    check('drag: the page follows the finger', mid > 3 * W + 30 && mid < 3 * W + 150, String(mid - 3 * W));
    check('drag: far enough turns to the next page', pager().page === 4 && v.scrollLeft === 4 * W, JSON.stringify({ page: pager().page, sl: v.scrollLeft }));
    await drag(60, 6, 60);
    check('drag: short and slow snaps back', pager().page === 4 && v.scrollLeft === 4 * W, JSON.stringify({ page: pager().page, sl: v.scrollLeft }));
    await drag(80, 4, 8);
    check('drag: a quick flick turns back', pager().page === 3 && v.scrollLeft === 3 * W, JSON.stringify({ page: pager().page, sl: v.scrollLeft }));
    v.dispatchEvent(ev('pointerdown', 200, 300)); v.dispatchEvent(ev('pointermove', 200, 420)); v.dispatchEvent(ev('pointermove', 100, 430)); v.dispatchEvent(ev('pointerup', 100, 430));
    await wait(100);
    check('drag: a mostly vertical move does not drag', pager().page === 3 && v.scrollLeft === 3 * W, String(v.scrollLeft));
  }
  // cover and curl follow the finger too: a layer over the next page; it leaves, or comes back
  for (const kind of ['cover', 'curl']) {
    send({ type: 'settings', settings: { pageTurn: kind, pageTurnSpeed: 'fast' } });
    const v = view(), W = pager().pageSize;
    const ev = (type, x, y) => new PointerEvent(type, { pointerId: 9, pointerType: 'touch', clientX: x, clientY: y, bubbles: true, cancelable: true });
    const drag = async (dx, steps, pause) => {
      v.dispatchEvent(ev('pointerdown', 300, 300));
      let mid = null;
      for (let i = 1; i <= steps; i++) {
        v.dispatchEvent(ev('pointermove', 300 + (dx * i) / steps, 302));
        if (pause) await wait(pause);
        if (i === steps) { const sh = document.querySelector('.nr-sheet'); mid = sh ? { x: new DOMMatrix(getComputedStyle(sh).transform).m41, sl: v.scrollLeft } : null; }
      }
      v.dispatchEvent(ev('pointerup', 300 + dx, 302));
      await wait(600);
      return mid;
    };
    send({ type: 'goto', page: 3 }); await wait(200);
    const mid = await drag(-200, 5, 30);
    check(kind + ' drag: the layer follows the finger', mid && Math.abs(mid.x + 200) < 8 && mid.sl === 4 * W, JSON.stringify(mid));
    check(kind + ' drag: far enough turns', pager().page === 4 && v.scrollLeft === 4 * W && !document.querySelector('.nr-sheet'), JSON.stringify({ page: pager().page, sl: v.scrollLeft }));
    const back = await drag(70, 4, 60);
    check(kind + ' drag back: the previous page comes in from the left', back && Math.abs(back.x + (W - 70)) < 8, JSON.stringify(back));
    check(kind + ' drag: short and slow snaps back', pager().page === 4 && v.scrollLeft === 4 * W && !document.querySelector('.nr-sheet'), JSON.stringify({ page: pager().page, sl: v.scrollLeft }));
    await drag(250, 5, 30);
    check(kind + ' drag: far enough turns back', pager().page === 3 && v.scrollLeft === 3 * W && !document.querySelector('.nr-sheet'), JSON.stringify({ page: pager().page, sl: v.scrollLeft }));
  }
  // images with captions, wide tables, code, and notes in another file
  {
    send({ type: 'settings', settings: { pageTurn: 'none', mode: 'paged', columns: '1' } });
    const filler = Array.from({ length: 40 }, (_, i) => para(i)).join('');
    const png = 'data:image/svg+xml,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" width="2400" height="3200"><rect width="2400" height="3200" fill="#888"/></svg>');
    const wideRow = (n) => '<tr><td>' + Array.from({ length: 14 }, (_, c) => 'cell ' + n + '-' + c + ' with some words').join('</td><td>') + '</td></tr>';
    const sample = '<p>Intro<a href="notes.xhtml#n1">1</a> and<a href="other.xhtml#x">2</a>.</p>' + filler +
      '<figure><img src="' + png + '" alt="big"><figcaption>The big picture.</figcaption></figure>' +
      '<p>Between.</p><img src="' + png + '" alt="b2"><p class="caption">Second caption</p>' + filler +
      '<table>' + wideRow(1) + wideRow(2) + wideRow(3) + '</table>' +
      '<pre>line one\\n    indented  two\\n' + 'x'.repeat(300) + '</pre>' + filler;
    const origin = location.protocol + '//' + location.host;
    const files = { [origin + '/notes.xhtml']: '<html><body><aside epub:type="footnote" id="n1"><p>1. The cross-file note.</p></aside></body></html>' };
    const realFetch = window.fetch;
    window.fetch = (u) => files[u] ? Promise.resolve({ ok: true, text: () => Promise.resolve(files[u]) }) : Promise.resolve({ ok: false, text: () => Promise.resolve('') });
    send({ type: 'open', chapter: 'cx', title: 'X', baseUrl: origin + '/ch1.xhtml', html: sample, settings: { pageTurn: 'none', mode: 'paged', columns: '1', theme: 'paper' } });
    await wait(500);
    const capEls = document.querySelectorAll('.nr-unit');
    check('caption: figure and caption are one unit', capEls.length === 2 && [...capEls].every((u) => u.querySelector('.nr-img') && u.querySelector('.nr-cap')), String(capEls.length));
    const W = pager().pageSize, vr = view().getBoundingClientRect();
    for (const u of capEls) {
      const rs = [...u.querySelectorAll('.nr-img img, .nr-cap')].map((e) => e.getBoundingClientRect());
      const pg = (r) => Math.floor((r.left - vr.left + view().scrollLeft + 1) / W);
      check('caption: image and caption on one page', pg(rs[0]) === pg(rs[1]), JSON.stringify(rs.map(pg)));
      const img = u.querySelector('img').getBoundingClientRect();
      check('caption: the large image fits the page', img.height <= view().clientHeight && img.width <= W, JSON.stringify([img.width, img.height]));
    }
    const c1 = document.querySelector('.nr-cap');
    check('caption: centred, small, muted', getComputedStyle(c1).textAlign === 'center' && parseFloat(getComputedStyle(c1).fontSize) < parseFloat(getComputedStyle(document.querySelector('.nr-b:not(.nr-cap)')).fontSize), getComputedStyle(c1).fontSize);
    const tb = document.querySelector('.nr-table');
    check('table: its own box that scrolls sideways', tb && tb.scrollWidth > tb.clientWidth && getComputedStyle(tb).overflowX !== 'visible' && tb.getBoundingClientRect().width <= W, tb ? JSON.stringify([tb.scrollWidth, tb.clientWidth]) : 'no table');
    const pre = document.querySelector('.nr-code');
    check('code: keeps lines and spaces, scrolls sideways', pre && pre.scrollWidth > pre.clientWidth && getComputedStyle(pre).whiteSpace === 'pre' && pre.textContent.includes('    indented  two'), pre ? pre.textContent.slice(0, 40) : 'no pre');
    check('paged mode still has whole pages', pager().pages > 3 && document.querySelector('.nr-view').scrollWidth <= pager().pages * W + 1, String(pager().pages));
    // a swipe that starts on a wide table scrolls the table, not the page
    send({ type: 'goto', page: Math.floor((tb.getBoundingClientRect().left - vr.left + view().scrollLeft + 1) / W) });
    await wait(300);
    const page0 = pager().page;
    const tb2 = document.querySelector('.nr-table');
    const ev = (type, x, y, target) => target.dispatchEvent(new PointerEvent(type, { pointerId: 11, pointerType: 'touch', clientX: x, clientY: y, bubbles: true, cancelable: true }));
    const r2 = tb2.firstElementChild.getBoundingClientRect();
    ev('pointerdown', r2.left + 200, r2.top + 5, tb2.firstElementChild);
    for (let i = 1; i <= 5; i++) { ev('pointermove', r2.left + 200 - i * 30, r2.top + 7, tb2.firstElementChild); await wait(20); }
    ev('pointerup', r2.left + 50, r2.top + 7, tb2.firstElementChild);
    await wait(400);
    check('table: a swipe on it scrolls it, the page stays', tb2.scrollLeft > 50 && pager().page === page0, JSON.stringify({ sl: tb2.scrollLeft, page: pager().page, page0 }));
    // notes: same file, other file (fetched through the resource URL), and a link that is no note
    const links = [...document.querySelectorAll('.nr-flow a')];
    check('note: a marker pointing into another file looks like a note', links[0] && links[0].classList.contains('nr-noteref'), links.map((a) => a.className).join('|'));
    send({ type: 'goto', page: 0 }); await wait(200);
    links[0].click();
    await wait(300);
    const pop = document.querySelector('.nr-foot');
    check('note: another file opens the footnote popover', pop && pop.textContent.includes('The cross-file note.'), pop ? pop.textContent : 'no popover');
    window.fetch = realFetch;
  }
  // status slots and book pages
  send({ type: 'settings', settings: { pageTurn: 'none', showFooter: true, footerLeft: 'pageChapter', footerCentre: 'pageBook', footerRight: 'percentBook' } });
  await wait(200);
  const foot = [...document.querySelectorAll('.nr-run-foot .nr-slot')].map((e) => e.textContent);
  check('footer slots filled', foot.length === 3 && foot[0].endsWith(' in chapter') && foot[1].startsWith('Page ') && foot[2].endsWith('%'), JSON.stringify(foot));
  document.title = 'DONE'; finish();
}
setTimeout(() => run().catch((e) => { out.push({ name: 'exception', ok: false, detail: String(e.stack) }); finish(); }), 200);
</script></body></html>`;
const file = join(work, 'check.html');
writeFileSync(file, page);

const base = ['--headless=new', '--disable-gpu', '--no-sandbox', '--hide-scrollbars', '--allow-file-access-from-files',
  '--virtual-time-budget=40000', '--window-size=900,1200'];
const url = (query) => `file://${file}${query}`;

const r = spawnSync(chrome, [...base, '--dump-dom', url('')], { encoding: 'utf8', timeout: 90000 });
const m = /<pre id="out">([\s\S]*?)<\/pre>/.exec(r.stdout ?? '');
if (!m) {
  console.error('browser-check: no result from Chrome\n', (r.stderr ?? '').slice(-500));
  process.exit(1);
}
const results = JSON.parse(m[1].replace(/&quot;/g, '"').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&amp;/g, '&'));
let failed = 0;
for (const c of results) {
  if (!c.ok) failed++;
  console.log(`${c.ok ? 'ok  ' : 'FAIL'} ${c.name}${c.ok ? '' : '  ' + c.detail}`);
}

if (shotsDir) {
  mkdirSync(shotsDir, { recursive: true });
  for (const mode of ['paged', 'scroll'])
    for (const theme of ['paper', 'night']) {
      const png = join(shotsDir, `${mode}-${theme}.png`);
      spawnSync(chrome, [...base, `--screenshot=${png}`, url(`?shot=1&mode=${mode}&theme=${theme}`)], { timeout: 60000 });
      console.log('screenshot', png);
    }
}
console.log(failed ? `browser-check: ${failed} failed` : `browser-check: ${results.length} passed`);
process.exit(failed ? 1 : 0);
