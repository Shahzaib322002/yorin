// Smoke test of the production build (run `pnpm build` first): serves build/ the way Cloudflare Pages does
// (`/download` → download.html, unknown paths → 404.html with status 404), opens every page at desktop and
// phone widths in dark and light, and fails on console errors, third-party requests, horizontal overflow,
// missing titles, broken or unsized images (lazy ones are scrolled into view) or any link to a social (Friends)
// build.
//   pnpm smoke                 checks only
//   pnpm smoke <dir>           also writes full-page screenshots into <dir>
// Uses Playwright's Chromium; set CHROMIUM_PATH to use a specific binary.
import { createReadStream, existsSync, mkdirSync, statSync } from 'node:fs';
import { createServer } from 'node:http';
import { homedir } from 'node:os';
import { extname, join, resolve } from 'node:path';
import { chromium } from 'playwright';

const buildDir = resolve(new URL('../build', import.meta.url).pathname);
const shotsDir = process.argv[2] ? resolve(process.argv[2]) : null;
const executablePath =
  process.env.CHROMIUM_PATH ??
  `${homedir()}/Library/Caches/ms-playwright/chromium_headless_shell-1228/chrome-headless-shell-mac-arm64/chrome-headless-shell`;

const types = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript',
  '.css': 'text/css',
  '.json': 'application/json',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.webp': 'image/webp',
  '.avif': 'image/avif',
  '.woff': 'font/woff',
  '.xml': 'application/xml',
  '.txt': 'text/plain',
  '.webmanifest': 'application/manifest+json',
};

function resolveFile(urlPath) {
  const p = decodeURIComponent(urlPath.split('?')[0]);
  const candidates = p.endsWith('/') ? [join(p, 'index.html')] : [p, `${p}.html`, join(p, 'index.html')];
  for (const c of candidates) {
    const f = join(buildDir, c);
    if (f.startsWith(buildDir) && existsSync(f) && statSync(f).isFile()) return f;
  }
  return null;
}

const server = createServer((req, res) => {
  const file = resolveFile(req.url ?? '/');
  const target = file ?? join(buildDir, '404.html');
  res.writeHead(file ? 200 : 404, { 'Content-Type': types[extname(target)] ?? 'application/octet-stream' });
  createReadStream(target).pipe(res);
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const addr = server.address();
const origin = `http://127.0.0.1:${typeof addr === 'object' && addr ? addr.port : 0}`;

const pages = [
  ['home', '/'],
  ['download', '/download'],
  ['changelog', '/changelog'],
  ['privacy', '/privacy'],
  ['legal', '/legal'],
  ['credits', '/credits'],
  ['404', '/no-such-page'],
];
const sizes = [
  ['desktop', { width: 1440, height: 900 }],
  ['phone', { width: 390, height: 844 }],
];
const failures = [];

if (shotsDir) mkdirSync(shotsDir, { recursive: true });
const browser = await chromium.launch({ executablePath });
try {
  for (const theme of ['dark', 'light']) {
    for (const [sizeName, viewport] of sizes) {
      const ctx = await browser.newContext({
        viewport,
        deviceScaleFactor: sizeName === 'phone' ? 2 : 1,
        colorScheme: theme,
        reducedMotion: 'reduce',
        isMobile: sizeName === 'phone',
        hasTouch: sizeName === 'phone',
      });
      for (const [name, path] of pages) {
        const page = await ctx.newPage();
        const tag = `${name} ${sizeName} ${theme}`;
        page.on('console', (m) => {
          // The 404 page's own document response is logged as an error by Chromium; that one is expected.
          if (m.type() !== 'error' || (name === '404' && m.text().includes('status of 404'))) return;
          failures.push(`${tag}: console error: ${m.text()}`);
        });
        page.on('pageerror', (e) => failures.push(`${tag}: page error: ${e.message}`));
        page.on('request', (r) => {
          if (!r.url().startsWith(origin) && !r.url().startsWith('data:')) {
            failures.push(`${tag}: third-party request ${r.url()}`);
          }
        });
        const res = await page.goto(origin + path, { waitUntil: 'networkidle' });
        const expected = name === '404' ? 404 : 200;
        if (res?.status() !== expected)
          failures.push(`${tag}: status ${res?.status()} (expected ${expected})`);
        await page.evaluate(async () => {
          for (let y = 0; y < document.body.scrollHeight; y += window.innerHeight / 2) {
            window.scrollTo(0, y);
            await new Promise((r) => setTimeout(r, 60));
          }
          window.scrollTo(0, 0);
          await Promise.all([...document.images].map((i) => i.decode().catch(() => {})));
        });
        const info = await page.evaluate(() => ({
          images: [...document.images]
            .filter(
              (i) => !i.complete || !i.naturalWidth || !i.getAttribute('width') || !i.getAttribute('height'),
            )
            .map((i) => i.currentSrc || i.src),
          title: document.title,
          overflow: document.documentElement.scrollWidth - window.innerWidth,
          h1: document.querySelectorAll('h1').length,
          social: [...document.querySelectorAll('a[href]')]
            .map((a) => a.getAttribute('href') ?? '')
            .filter((h) => /friends/i.test(h)),
        }));
        if (!info.title.includes('Yorin')) failures.push(`${tag}: title "${info.title}"`);
        if (info.overflow > 1) failures.push(`${tag}: horizontal overflow of ${info.overflow}px`);
        if (info.h1 !== 1) failures.push(`${tag}: ${info.h1} h1 elements`);
        if (info.images.length) failures.push(`${tag}: broken or unsized images: ${info.images.join(', ')}`);
        if (info.social.length) failures.push(`${tag}: links to social builds: ${info.social.join(', ')}`);
        if (shotsDir) {
          await page.screenshot({ path: join(shotsDir, `${name}-${sizeName}-${theme}.png`), fullPage: true });
        }
        await page.close();
      }
      await ctx.close();
    }
  }
} finally {
  await browser.close();
  server.close();
}

if (failures.length) {
  console.error(failures.join('\n'));
  process.exit(1);
}
console.log(
  `smoke ok: ${pages.length} pages × 2 widths × 2 themes${shotsDir ? `, screenshots in ${shotsDir}` : ''}`,
);
