// Renders the site's raster images into static/: the Open Graph card (og.png) and the PNG app icons, from the
// brand pack's Crescent O (scripts/brand) and the self-hosted Outfit font. Run after changing the brand:
//   pnpm images            (uses Playwright's Chromium; set CHROMIUM_PATH to use a specific binary)
// The outputs are committed, so a normal build needs no browser.
import { readFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { chromium } from 'playwright';

const root = new URL('../', import.meta.url);
const out = (f) => new URL(`static/${f}`, root).pathname;
const executablePath =
  process.env.CHROMIUM_PATH ??
  `${homedir()}/Library/Caches/ms-playwright/chromium_headless_shell-1228/chrome-headless-shell-mac-arm64/chrome-headless-shell`;

const iconSmall = readFileSync(new URL('scripts/brand/icon-small.svg', root), 'utf8');
const font = readFileSync(new URL('static/fonts/Outfit-Variable.woff', root)).toString('base64');
const jpFont = readFileSync(new URL('static/fonts/ZenKakuGothicNew-Medium-subset.woff', root)).toString(
  'base64',
);

// The Crescent O mark without its tile (same paths as src/lib/brand/CrescentO.svelte).
const mark = (scale = 1) => `
  <g transform="translate(${50 - 50 * scale} ${50 - 50 * scale}) scale(${scale})">
    <path d="M19.2,51.8a29,29 0 1,0 58,0a29,29 0 1,0 -58,0ZM32,47.2a20.8,20.8 0 1,0 41.6,0a20.8,20.8 0 1,0 -41.6,0Z" fill="#F3EAD3" fill-rule="evenodd"/>
    <path d="M75.42,16.38C76.74,23.26 76.74,23.26 83.62,24.58C76.74,25.89 76.74,25.89 75.42,32.78C74.11,25.89 74.11,25.89 67.22,24.58C74.11,23.26 74.11,23.26 75.42,16.38Z" fill="#FFC27A"/>
  </g>`;
const tileBg = `<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#2A2B6E"/><stop offset="1" stop-color="#121338"/></linearGradient></defs><rect width="100" height="100" fill="url(#g)"/>`;
const fullBleed = (scale) =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">${tileBg}${mark(scale)}</svg>`;

const page = (body, w, h) => `<!doctype html><html><head><style>
  @font-face { font-family: Outfit; src: url(data:font/woff;base64,${font}) format('woff'); font-weight: 100 900; }
  @font-face { font-family: Zen; src: url(data:font/woff;base64,${jpFont}) format('woff'); }
  html, body { margin: 0; width: ${w}px; height: ${h}px; overflow: hidden; background: transparent; }
  svg { display: block; width: 100%; height: 100%; }
</style></head><body>${body}</body></html>`;

const og = `
<div style="position:relative;width:1200px;height:630px;background:#0F1030;font-family:Outfit;color:#F6F1E6;overflow:hidden">
  <div style="position:absolute;inset:0;background:
    radial-gradient(55% 70% at 20% 10%, rgb(80 82 220 / .38), transparent 70%),
    radial-gradient(40% 50% at 88% 20%, rgb(255 194 122 / .16), transparent 70%),
    radial-gradient(45% 50% at 70% 100%, rgb(255 92 138 / .14), transparent 70%)"></div>
  <svg viewBox="0 0 1200 630" style="position:absolute;inset:0">
    <circle cx="930" cy="315" r="250" fill="none" stroke="#F6F1E6" stroke-opacity=".14" stroke-width="1.5"/>
    <circle cx="930" cy="315" r="180" fill="none" stroke="#F6F1E6" stroke-opacity=".1" stroke-dasharray="2 8"/>
    <circle cx="757" cy="135" r="7" fill="#FFC27A"/>
    <circle cx="1170" cy="380" r="7" fill="#FF5C8A"/>
    <circle cx="840" cy="545" r="7" fill="#FFB547"/>
  </svg>
  <div style="position:absolute;left:820px;top:205px;width:220px;height:220px;filter:drop-shadow(0 30px 60px rgb(0 0 0 / .45))">${iconSmall.replace('width="1024" height="1024"', 'width="220" height="220"')}</div>
  <div style="position:absolute;left:84px;top:150px;width:640px">
    <div style="font-size:26px;letter-spacing:.2em;color:#FFC27A;font-weight:600"><span style="font-family:Zen">夜輪</span>&nbsp;&nbsp;·&nbsp;&nbsp;YOH-RIN</div>
    <div style="margin-top:26px;font-size:96px;line-height:.98;font-weight:650;letter-spacing:-.04em">Your nights,<br>in one ring.</div>
    <div style="margin-top:34px;font-size:30px;color:rgb(246 241 230 / .7)">Manga · Anime · Movies &amp; TV</div>
    <div style="margin-top:42px;font-size:24px;color:rgb(246 241 230 / .5);font-weight:500">yorin.app</div>
  </div>
</div>`;

const browser = await chromium.launch({ executablePath });
try {
  const ctx = await browser.newContext({ deviceScaleFactor: 1 });
  const p = await ctx.newPage();
  const shot = async (html, w, h, file, transparent = true) => {
    await p.setViewportSize({ width: w, height: h });
    await p.setContent(page(html, w, h), { waitUntil: 'load' });
    await p.evaluate(() => document.fonts.ready);
    await p.screenshot({ path: out(file), omitBackground: transparent });
    console.log('wrote static/' + file);
  };
  await shot(og, 1200, 630, 'og.png', false);
  for (const s of [32, 192, 512]) {
    await shot(iconSmall, s, s, s === 32 ? 'favicon-32.png' : `icon-${s}.png`);
  }
  // iOS rounds the corners itself; maskable icons keep the mark inside the 80% safe zone.
  await shot(fullBleed(1), 180, 180, 'apple-touch-icon.png', false);
  await shot(fullBleed(0.78), 512, 512, 'icon-maskable-512.png', false);
} finally {
  await browser.close();
}
