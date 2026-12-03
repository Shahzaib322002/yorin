// Builds the site's app screenshots (static/shots/*.avif|webp|jpg and src/lib/shots.json) from raw captures:
//   pnpm shots <captures dir>
// <captures dir> holds android/*.png (1080×2400 phone, 2400×1080 player) and desktop/*.png (2880×1800) as
// described in README.md. Every capture shows only public-domain or CC-licensed works (see /credits). Resizing,
// cropping, WebP and JPEG run in Playwright's Chromium; AVIF uses macOS `sips` (skipped elsewhere, so run this
// on a Mac). The outputs are committed; normal builds need neither.
import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { chromium } from 'playwright';

const src = process.argv[2] ? resolve(process.argv[2]) : null;
if (!src) {
  console.error('usage: pnpm shots <captures dir>');
  process.exit(1);
}
const root = new URL('../', import.meta.url).pathname;
const outDir = join(root, 'static/shots');
const executablePath =
  process.env.CHROMIUM_PATH ??
  `${homedir()}/Library/Caches/ms-playwright/chromium_headless_shell-1228/chrome-headless-shell-mac-arm64/chrome-headless-shell`;

const phone = [360, 720];
const wide = [800, 1600];
/** name → capture, optional crop [x, y, w, h] in capture pixels, output widths, alt text. */
const shots = {
  'android-library-manga': {
    file: 'android/library-manga-dark.png',
    widths: phone,
    alt: 'Yorin on Android: the manga library with Pepper&Carrot and Little Nemo in Slumberland',
  },
  'android-library-movies': {
    file: 'android/library-movies-light.png',
    widths: phone,
    alt: 'Yorin on Android: the Movies & TV library with Continue watching and Blender open movies',
  },
  'android-manga': {
    file: 'android/manga-page-dark.png',
    widths: phone,
    alt: 'Yorin on Android: the Pepper&Carrot series page with chapters',
  },
  'android-reader-strip': {
    file: 'android/reader-longstrip-ep2.png',
    widths: phone,
    alt: 'Yorin on Android: reading Pepper&Carrot episode 2 in long-strip mode',
  },
  'android-reader-paged': {
    file: 'android/reader-paged-menu.png',
    widths: phone,
    alt: 'Yorin on Android: the paged reader with its page slider and tools',
  },
  'android-movie': {
    file: 'android/movie-sintel-dark.png',
    widths: phone,
    alt: 'Yorin on Android: the movie page for Sintel with Play, tracking and details',
  },
  'android-player': {
    file: 'android/player-subtitles-landscape.png',
    widths: [640, 1280],
    alt: 'Yorin’s player on Android playing Big Buck Bunny with subtitles',
  },
  'android-tracking': {
    file: 'android/tracking-movie-loggedout-dark.png',
    crop: [0, 1130, 1080, 1200],
    widths: [480, 960],
    alt: 'Tracking on a movie page: sign in to Trakt or Simkl to track it',
  },
  'android-addons': {
    file: 'android/addons-dark.png',
    crop: [0, 430, 1080, 850],
    widths: [480, 960],
    alt: 'Stremio add-ons in Yorin: Cinemeta, OpenSubtitles and a test add-on, each with a switch',
  },
  'android-backups': {
    file: 'android/backups-dark.png',
    crop: [0, 830, 1080, 900],
    widths: [480, 960],
    alt: 'Backup and restore in Yorin’s settings, with automatic backups',
  },
  'desktop-home': {
    file: 'desktop/home-anime-dark.png',
    widths: wide,
    alt: 'Yorin for desktop (in development): Home with Spring and a Continue row across modes',
  },
  'desktop-continue': {
    file: 'desktop/home-anime-dark.png',
    crop: [540, 880, 2340, 560],
    widths: [640, 1280],
    alt: 'Continue across all modes: Spring, Little Nemo in Slumberland, Caminandes and Sprite Fright',
  },
  'desktop-anime': {
    file: 'desktop/home-anime-dark.png',
    crop: [472, 0, 2408, 1000],
    widths: [480, 960],
    alt: 'Anime mode on desktop: Spring, a Blender open movie, ready to resume',
  },
  'desktop-manga': {
    file: 'desktop/manga-page-light.png',
    widths: wide,
    alt: 'Yorin for desktop (in development): the Pepper&Carrot page in the light theme',
  },
};

mkdirSync(outDir, { recursive: true });
const tmp = join(tmpdir(), `yorin-shots-${process.pid}`);
mkdirSync(tmp, { recursive: true });
const hasSips = process.platform === 'darwin';
const browser = await chromium.launch({ executablePath });
const page = await browser.newPage();
const manifest = {};
try {
  for (const [name, s] of Object.entries(shots)) {
    const dataUrl = 'data:image/png;base64,' + readFileSync(join(src, s.file)).toString('base64');
    const info = await page.evaluate(
      async ({ dataUrl, crop, widths }) => {
        const img = new Image();
        img.src = dataUrl;
        await img.decode();
        const [x, y, w, h] = crop ?? [0, 0, img.naturalWidth, img.naturalHeight];
        const out = [];
        for (const width of widths) {
          const height = Math.round((h * width) / w);
          const c = document.createElement('canvas');
          c.width = width;
          c.height = height;
          const g = c.getContext('2d');
          g.imageSmoothingQuality = 'high';
          g.drawImage(img, x, y, w, h, 0, 0, width, height);
          out.push({
            width,
            height,
            png: c.toDataURL('image/png'),
            webp: c.toDataURL('image/webp', 0.8),
            jpg: c.toDataURL('image/jpeg', 0.8),
          });
        }
        return { w, h, out };
      },
      { dataUrl, crop: s.crop ?? null, widths: s.widths },
    );
    for (const o of info.out) {
      const base = join(outDir, `${name}-${o.width}`);
      const bin = (d) => Buffer.from(d.slice(d.indexOf(',') + 1), 'base64');
      writeFileSync(`${base}.webp`, bin(o.webp));
      writeFileSync(`${base}.jpg`, bin(o.jpg));
      if (hasSips) {
        const png = join(tmp, `${name}-${o.width}.png`);
        writeFileSync(png, bin(o.png));
        execFileSync(
          'sips',
          ['-s', 'format', 'avif', '-s', 'formatOptions', '55', png, '--out', `${base}.avif`],
          {
            stdio: 'ignore',
          },
        );
      }
    }
    manifest[name] = { width: info.w, height: info.h, widths: s.widths, alt: s.alt };
    console.log(name);
  }
} finally {
  await browser.close();
  rmSync(tmp, { recursive: true, force: true });
}
writeFileSync(join(root, 'src/lib/shots.json'), JSON.stringify(manifest, null, 2) + '\n');
