// @ts-nocheck -- a dev script; Playwright types are not worth the noise here.
// Screenshots of every screen in light and dark against the Vite dev server: `pnpm shots [outDir] [filter]`.
// Uses Playwright's Chromium; the browser build mocks Tauri, so no network or Rust is needed.
import { mkdirSync } from 'node:fs';
import { chromium } from 'playwright';

const base = process.env.YORIN_URL ?? 'http://localhost:5174';
const out = process.argv[2] ?? 'shots';
const filter = process.argv[3];
mkdirSync(out, { recursive: true });

const settings = (scheme, extra = {}) => ({
  version: 1,
  themeMode: scheme,
  onboarded: true,
  seenRelease: '2026-11-desktop-m0',
  checkUpdates: true,
  ...extra,
});

/** [name, path, settings overrides, optional action] */
const screens = [
  ['home-manga', '/', { mode: 'manga' }],
  ['home-anime', '/', { mode: 'anime' }],
  ['home-movies', '/', { mode: 'movies' }],
  ['library-manga', '/library', { mode: 'manga' }],
  ['library-movies', '/library', { mode: 'movies' }],
  ['manga-page', '/title/manga/witch-hat', { mode: 'manga' }],
  ['anime-page', '/title/anime/1', { mode: 'anime' }],
  ['movie-page', '/title/movie/5', { mode: 'movies' }],
  [
    'watch-episode',
    '/watch?episode=2',
    { mode: 'anime' },
    async (p) => {
      await p.waitForTimeout(4000);
    },
  ],
  ['tv-page', '/title/tv/3', { mode: 'movies' }],
  ['sources-addons', '/sources?tab=addons', { mode: 'movies' }],
  ['library-anime', '/library', { mode: 'anime' }],
  ['discover-anime', '/discover', { mode: 'anime' }],
  [
    'search',
    '/search',
    { mode: 'manga' },
    async (p) => {
      await p.keyboard.type('blue');
    },
  ],
  ['updates', '/updates', {}],
  ['downloads', '/downloads', {}],
  ['settings-appearance', '/settings/appearance', {}],
  ['settings-general', '/settings/general', {}],
  ['settings-about', '/settings/about', {}],
  ['settings-player', '/settings/player', {}],
  [
    'settings-subtitles',
    '/settings/player',
    {
      player: {
        subtitles: {
          size: 26,
          weight: 'bold',
          color: 'yellow',
          background: 0.55,
          edge: 'shadow',
          position: 0.1,
          overrideAss: true,
        },
      },
    },
    async (p) => {
      await p.getByRole('button', { name: 'Reset to default' }).scrollIntoViewIfNeeded();
    },
  ],
  [
    'watch-subtitle-style',
    '/watch?episode=2',
    { mode: 'anime' },
    async (p) => {
      await p.waitForTimeout(3000);
      await p.getByRole('button', { name: 'Audio and subtitles' }).click();
      await p.waitForTimeout(400);
      await p.getByRole('button', { name: /Style…/ }).click();
      await p.waitForTimeout(500);
    },
  ],
  [
    'palette',
    '/',
    { mode: 'anime' },
    async (p) => {
      await p.keyboard.press('Meta+k');
      await p.keyboard.type('fri');
    },
  ],
  [
    'context-menu',
    '/library',
    { mode: 'manga' },
    async (p) => {
      await p.locator('[data-grid-item]').nth(1).click({ button: 'right' });
    },
  ],
  ['whatsnew-1', '/', { seenRelease: '' }],
  [
    'whatsnew-2',
    '/',
    { seenRelease: '' },
    async (p) => {
      await p.getByRole('button', { name: 'Continue' }).click();
      await p.waitForTimeout(700);
    },
  ],
  [
    'whatsnew-3',
    '/',
    { seenRelease: '' },
    async (p) => {
      for (let i = 0; i < 2; i++) {
        await p.getByRole('button', { name: 'Continue' }).click();
        await p.waitForTimeout(500);
      }
    },
  ],
  [
    'whatsnew-4',
    '/',
    { seenRelease: '' },
    async (p) => {
      for (let i = 0; i < 3; i++) {
        await p.getByRole('button', { name: 'Continue' }).click();
        await p.waitForTimeout(500);
      }
    },
  ],
  [
    'update-available',
    '/',
    {},
    async (p) => {
      await p.waitForTimeout(2600);
      await p.getByRole('button', { name: /Update available/ }).click();
    },
  ],
  [
    'update-progress',
    '/',
    {},
    async (p) => {
      await p.waitForTimeout(2600);
      await p.getByRole('button', { name: /Update available/ }).click();
      await p.getByRole('button', { name: 'Install update' }).click();
      await p.waitForTimeout(1000);
    },
  ],
  ['welcome-1', '/welcome', { onboarded: false }],
  [
    'welcome-2',
    '/welcome',
    { onboarded: false },
    async (p) => {
      await p.getByRole('button', { name: 'Get started' }).click();
      await p.waitForTimeout(600);
    },
  ],
  [
    'welcome-3',
    '/welcome',
    { onboarded: false },
    async (p) => {
      await p.getByRole('button', { name: 'Get started' }).click();
      await p.waitForTimeout(400);
      await p.getByRole('button', { name: 'Continue' }).click();
      await p.waitForTimeout(600);
    },
  ],
  [
    'welcome-4',
    '/welcome',
    { onboarded: false },
    async (p) => {
      await p.getByRole('button', { name: 'Get started' }).click();
      for (let i = 0; i < 2; i++) {
        await p.waitForTimeout(400);
        await p.getByRole('button', { name: 'Continue' }).click();
      }
      await p.waitForTimeout(600);
    },
  ],
  [
    'welcome-5',
    '/welcome',
    { onboarded: false },
    async (p) => {
      await p.getByRole('button', { name: 'Get started' }).click();
      for (let i = 0; i < 3; i++) {
        await p.waitForTimeout(400);
        await p.getByRole('button', { name: 'Continue' }).click();
      }
      await p.waitForTimeout(600);
    },
  ],
  [
    'welcome-6',
    '/welcome',
    { onboarded: false },
    async (p) => {
      await p.getByRole('button', { name: 'Get started' }).click();
      for (let i = 0; i < 4; i++) {
        await p.waitForTimeout(400);
        await p
          .getByRole('button', { name: /Continue|Skip for now/ })
          .first()
          .click();
      }
      await p.waitForTimeout(700);
    },
  ],
  ['ds', '/dev/ds', {}],
  ['home-narrow', '/', { mode: 'anime' }, null, { width: 980, height: 640 }],
  ['home-ultrawide', '/', { mode: 'movies' }, null, { width: 2560, height: 1080 }],
  ['home-windows', '/?platform=windows', { mode: 'manga' }],
];

// PLAYWRIGHT_CHROMIUM lets an already-downloaded Chromium be reused (`npx playwright install chromium` otherwise).
const browser = await chromium.launch(
  process.env.PLAYWRIGHT_CHROMIUM ? { executablePath: process.env.PLAYWRIGHT_CHROMIUM } : {},
);
for (const scheme of ['light', 'dark']) {
  for (const [name, path, extra, action, viewport] of screens) {
    if (filter && !name.includes(filter)) continue;
    const context = await browser.newContext({
      viewport: viewport ?? { width: 1440, height: 900 },
      deviceScaleFactor: 1,
      colorScheme: scheme,
    });
    const page = await context.newPage();
    page.on('pageerror', (e) => console.error(`[${name}] pageerror:`, e.message));
    await page.addInitScript(
      (s) => localStorage.setItem('yorin.settings', JSON.stringify(s)),
      settings(scheme, extra),
    );
    await page.goto(base + path, { waitUntil: 'networkidle' });
    await page.waitForTimeout(name.startsWith('whatsnew') ? 1500 : 900);
    if (action) await action(page);
    await page.waitForTimeout(500);
    await page.screenshot({ path: `${out}/${name}-${scheme}.png` });
    await context.close();
  }
}
await browser.close();
console.log('screenshots written to', out);
