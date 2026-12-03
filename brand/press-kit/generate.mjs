// Renders the Yorin press kit (brand/press-kit) from the brand sources in the repo. Re-run after a brand change:
//   PATH=/opt/homebrew/bin:$PATH node brand/press-kit/generate.mjs
// Needs: apps/web's node_modules (Playwright 1.65.1 + its headless Chromium, as apps/web/scripts/gen-images.mjs),
// a python3 with fontTools ($PYTHON, default /usr/bin/python3; outlines the 夜輪 subtitle so the SVGs need no font), /usr/bin/zip.
// Sources (never redrawn by hand):
//   mark      apps/desktop/src/lib/ds/brand/CrescentO.svelte (100-unit box)
//   wordmark  apps/desktop/src/lib/ds/brand/Wordmark.svelte (= iOS YorinWordmarkLetters/Star.imageset)
//   icon      apps/web/scripts/brand/icon-fullbleed.svg (square app icon, = iOS AppIcon.png),
//             apps/web/scripts/brand/icon-small.svg (squircle + optically thickened mark for tiny sizes)
//   og card   the template in apps/web/scripts/gen-images.mjs
//   fonts     apps/web/static/fonts (Outfit, Zen Kaku Gothic New subset)
import { execFileSync } from 'node:child_process';
import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { homedir } from 'node:os';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const kit = dirname(fileURLToPath(import.meta.url));
const repo = join(kit, '../..');
const web = join(repo, 'apps/web');
const desktopBrand = join(repo, 'apps/desktop/src/lib/ds/brand');
const { chromium } = createRequire(join(web, 'package.json'))('playwright');
const executablePath =
  process.env.CHROMIUM_PATH ??
  `${homedir()}/Library/Caches/ms-playwright/chromium_headless_shell-1228/chrome-headless-shell-mac-arm64/chrome-headless-shell`;

// ---------- Brand constants (apps/web/src/lib/styles/tokens.css, docs/brand-launch-animation.md) ----------
const C = {
  night: '#0F1030',
  navy: '#1E1F55',
  cream: '#F6F1E6',
  moon: '#F3EAD3',
  star: '#FFC27A',
  starDeep: '#F2A54E', // star on cream backgrounds
  white: '#FFFFFF',
  tileTop: '#2A2B6E',
  tileBottom: '#121338',
};

// ---------- Geometry, read from the source components ----------
const paths = (file) => [...readFileSync(file, 'utf8').matchAll(/\sd="([^"]+)"/g)].map((m) => m[1]);
const [RING, STAR] = paths(join(desktopBrand, 'CrescentO.svelte'));
const wm = paths(join(desktopBrand, 'Wordmark.svelte')); // Y, o, r, ı, star, n
const WM_STAR = wm[4];
const WM_LETTERS = [wm[0], wm[1], wm[2], wm[3], wm[5]];
const iconSmall = readFileSync(join(web, 'scripts/brand/icon-small.svg'), 'utf8');
const [SQUIRCLE, , RING_SMALL, STAR_SMALL] = paths(join(web, 'scripts/brand/icon-small.svg'));
if (!RING || !STAR || WM_LETTERS.length !== 5 || !WM_STAR || !SQUIRCLE || !STAR_SMALL) {
  throw new Error('brand sources changed shape; update generate.mjs');
}
const evenodd = (d) => d === RING || d === RING_SMALL || d === WM_LETTERS[1];

// The 夜輪 · YOH-rin subtitle as outlines (em = 1000 units, baseline y = 0).
const subtitle = JSON.parse(
  execFileSync(process.env.PYTHON ?? '/usr/bin/python3', [join(kit, 'tools/text2path.py'), join(web, 'static/fonts')], { encoding: 'utf8' }),
);

// ---------- SVG builders ----------
const p = (d, fill) => `<path d="${d}" fill="${fill}"${evenodd(d) ? ' fill-rule="evenodd"' : ''}/>`;
const markG = (moon, star, small = false) => p(small ? RING_SMALL : RING, moon) + p(small ? STAR_SMALL : STAR, star);
const wordG = (letters, star) => WM_LETTERS.map((d) => p(d, letters)).join('') + p(WM_STAR, star);
const tileGrad = `<linearGradient id="tile" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="${C.tileTop}"/><stop offset="1" stop-color="${C.tileBottom}"/></linearGradient>`;

// Lockups, in wordmark units (cap height 70). Horizontal: the mark's box is 80 units (about 1.15× the cap
// height, as in the site header), centred on the cap height, 32 units before the Y.
const MARK_BOX = [19.2, 16.38, 64.42]; // the mark's bounding box in its 100-unit space (x, y, size)
const placeMark = (x, y, size, inner) =>
  `<g transform="translate(${x} ${y}) scale(${size / MARK_BOX[2]}) translate(${-MARK_BOX[0]} ${-MARK_BOX[1]})">${inner}</g>`;
const horizontal = (letters, moon, star) =>
  placeMark(0, -75, 80, markG(moon, star)) + `<g transform="translate(${80 + 32 - 2.2} 0)">${wordG(letters, star)}</g>`;
// Stacked: mark 150 units, centred over the wordmark, 36 units above the star tip.
const WM_CX = (2.2 + 224.6) / 2;
const stacked = (letters, moon, star) => placeMark(WM_CX - 75, -77.6 - 36 - 150, 150, markG(moon, star)) + wordG(letters, star);
const SUB_EM = 22;
const withSubtitle = (letters, moon, star, subColor) =>
  stacked(letters, moon, star) +
  `<g transform="translate(${WM_CX - (subtitle.width * SUB_EM) / 2000} ${2.18 + 30 + (700 * SUB_EM) / 1000}) scale(${SUB_EM / 1000})"><path d="${subtitle.d}" fill="${subColor}"/></g>`;

// ---------- Page + rendering ----------
const outfit = readFileSync(join(web, 'static/fonts/Outfit-Variable.woff')).toString('base64');
const zen = readFileSync(join(web, 'static/fonts/ZenKakuGothicNew-Medium-subset.woff')).toString('base64');
const page = (body, w, h) => `<!doctype html><html><head><style>
  @font-face { font-family: Outfit; src: url(data:font/woff;base64,${outfit}) format('woff'); font-weight: 100 900; }
  @font-face { font-family: Zen; src: url(data:font/woff;base64,${zen}) format('woff'); }
  html, body { margin: 0; width: ${w}px; height: ${h}px; overflow: hidden; background: transparent; }
  body > svg { display: block; width: 100%; height: 100%; }
</style></head><body>${body}</body></html>`;

const written = [];
const out = (rel) => {
  const f = join(kit, rel);
  mkdirSync(dirname(f), { recursive: true });
  written.push(rel);
  return f;
};
const svgDoc = (viewBox, inner, w, h, defs = '') =>
  `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${viewBox.join(' ')}" width="${w}" height="${h}" role="img" aria-label="Yorin">${defs ? `<defs>${defs}</defs>` : ''}${inner}</svg>\n`;

const browser = await chromium.launch({ executablePath });
const ctx = await browser.newContext({ deviceScaleFactor: 1 });
const pg = await ctx.newPage();

const shot = async (html, w, h, rel, transparent = true) => {
  await pg.setViewportSize({ width: w, height: h });
  await pg.setContent(page(html, w, h), { waitUntil: 'load' });
  await pg.evaluate(() => document.fonts.ready);
  await pg.screenshot({ path: out(rel), omitBackground: transparent });
};
// Tight bounds of some SVG content (geometry only), padded by `pad` × the larger side.
const bounds = async (inner, pad = 0.02) => {
  await pg.setViewportSize({ width: 400, height: 400 });
  await pg.setContent(page(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="-1000 -1000 2000 2000"><g id="c">${inner}</g></svg>`, 400, 400));
  const b = await pg.evaluate(() => {
    const r = document.getElementById('c').getBBox();
    return [r.x, r.y, r.width, r.height];
  });
  const e = Math.max(b[2], b[3]) * pad;
  return [b[0] - e, b[1] - e, b[2] + 2 * e, b[3] + 2 * e].map((v) => +v.toFixed(2));
};
// Writes name.svg and PNGs; sizes are heights (or squares when the box is square).
const asset = async (dir, name, inner, sizes, { pad, defs = '', svgHeight = 256 } = {}) => {
  const vb = await bounds(inner, pad);
  const ratio = vb[2] / vb[3];
  writeFileSync(out(`${dir}/${name}.svg`), svgDoc(vb, inner, Math.round(svgHeight * ratio), svgHeight, defs));
  for (const h of sizes) {
    const w = Math.round(h * ratio);
    await shot(svgDoc(vb, inner, w, h, defs), w, h, `${dir}/${name}-${h}.png`);
  }
};

try {
  rmSync(join(kit, 'app-icon'), { recursive: true, force: true });
  for (const d of ['mark', 'wordmark', 'lockup', 'social']) rmSync(join(kit, d), { recursive: true, force: true });

  // ---------- 1. App icon ----------
  // Square = the app icon artwork full-bleed (stores and OS apply their own mask). 16–48 px use the
  // optically thickened mark from icon-small.svg so the crescent survives the downscale.
  const square = (small) =>
    svgDoc([0, 0, 100, 100], `<rect width="100" height="100" fill="url(#tile)"/>${markG(C.moon, C.star, small)}`, 1024, 1024, tileGrad);
  writeFileSync(out('app-icon/app-icon.svg'), square(false));
  for (const s of [16, 32, 48, 64, 120, 128, 180, 192, 256, 512, 1024]) {
    await shot(square(s <= 48), s, s, `app-icon/app-icon-${s}.png`, false);
  }
  // Rounded = the same artwork inside the brand squircle (continuous corners), transparent outside it.
  const rounded = svgDoc(
    [0, 0, 100, 100],
    `<path d="${SQUIRCLE}" fill="url(#tile)"/><path d="${SQUIRCLE}" fill="none" stroke="#fff" stroke-opacity=".06" stroke-width=".6"/>${markG(C.moon, C.star)}`,
    1024,
    1024,
    tileGrad,
  );
  writeFileSync(out('app-icon/app-icon-rounded.svg'), rounded);
  for (const s of [512, 1024]) await shot(rounded, s, s, `app-icon/app-icon-rounded-${s}.png`);

  // ---------- 2. Mark ----------
  const MARK_SIZES = [64, 128, 256, 512, 1024];
  const markWays = {
    'mark-color': [C.moon, C.star], // on dark backgrounds, as in the apps
    'mark-color-light': [C.navy, C.starDeep], // on light backgrounds (launch screen, light theme)
    'mark-gold': [C.star, C.star],
    'mark-white': [C.white, C.white],
    'mark-night': [C.night, C.night],
  };
  for (const [name, [moon, star]] of Object.entries(markWays)) {
    await asset('mark', name, markG(moon, star), MARK_SIZES, { pad: 0.03 });
  }
  // On a night square: the mark at the app icon's proportions on flat night.
  const onNight = svgDoc([0, 0, 100, 100], `<rect width="100" height="100" fill="${C.night}"/>${markG(C.moon, C.star)}`, 1024, 1024);
  writeFileSync(out('mark/mark-on-night.svg'), onNight);
  for (const s of MARK_SIZES) await shot(onNight, s, s, `mark/mark-on-night-${s}.png`, false);

  // ---------- 3. Wordmark ----------
  const WM_SIZES = [128, 256, 512];
  const wordWays = {
    'wordmark-cream': [C.cream, C.cream],
    'wordmark-white': [C.white, C.white],
    'wordmark-night': [C.night, C.night],
    'wordmark-gold': [C.star, C.star],
    'wordmark-cream-star': [C.cream, C.star],
    'wordmark-white-star': [C.white, C.star],
    'wordmark-night-star': [C.night, C.starDeep],
  };
  for (const [name, [letters, star]] of Object.entries(wordWays)) {
    await asset('wordmark', name, wordG(letters, star), WM_SIZES, { pad: 0.02, svgHeight: 128 });
  }

  // ---------- 4. Lockups ----------
  const dark = [C.cream, C.moon, C.star];
  const light = [C.night, C.navy, C.starDeep];
  await asset('lockup', 'lockup-horizontal-dark', horizontal(...dark), [128, 256, 512], { svgHeight: 128 });
  await asset('lockup', 'lockup-horizontal-light', horizontal(...light), [128, 256, 512], { svgHeight: 128 });
  await asset('lockup', 'lockup-stacked-dark', stacked(...dark), [256, 512, 1024], { svgHeight: 512 });
  await asset('lockup', 'lockup-stacked-light', stacked(...light), [256, 512, 1024], { svgHeight: 512 });
  await asset('lockup', 'lockup-stacked-jp-dark', withSubtitle(...dark, C.star), [256, 512, 1024], { svgHeight: 512 });
  await asset('lockup', 'lockup-stacked-jp-light', withSubtitle(...light, '#3436A0'), [256, 512, 1024], { svgHeight: 512 });

  // ---------- 5. Social ----------
  const glows = `<div style="position:absolute;inset:0;background:
    radial-gradient(55% 70% at 20% 10%, rgb(80 82 220 / .38), transparent 70%),
    radial-gradient(40% 50% at 88% 20%, rgb(255 194 122 / .16), transparent 70%),
    radial-gradient(45% 50% at 70% 100%, rgb(255 92 138 / .14), transparent 70%)"></div>`;
  const inlineSvg = (inner, vb, style) =>
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${vb.join(' ')}" style="${style}">${inner}</svg>`;

  // OG card: the site's og.png template (apps/web/scripts/gen-images.mjs), unchanged.
  const ogIcon = iconSmall.replace('width="1024" height="1024"', 'width="220" height="220"');
  const og = `
<div style="position:relative;width:1200px;height:630px;background:${C.night};font-family:Outfit;color:${C.cream};overflow:hidden">
  ${glows}
  <svg viewBox="0 0 1200 630" style="position:absolute;inset:0">
    <circle cx="930" cy="315" r="250" fill="none" stroke="#F6F1E6" stroke-opacity=".14" stroke-width="1.5"/>
    <circle cx="930" cy="315" r="180" fill="none" stroke="#F6F1E6" stroke-opacity=".1" stroke-dasharray="2 8"/>
    <circle cx="757" cy="135" r="7" fill="#FFC27A"/>
    <circle cx="1170" cy="380" r="7" fill="#FF5C8A"/>
    <circle cx="840" cy="545" r="7" fill="#FFB547"/>
  </svg>
  <div style="position:absolute;left:820px;top:205px;width:220px;height:220px;filter:drop-shadow(0 30px 60px rgb(0 0 0 / .45))">${ogIcon}</div>
  <div style="position:absolute;left:84px;top:150px;width:640px">
    <div style="font-size:26px;letter-spacing:.2em;color:#FFC27A;font-weight:600"><span style="font-family:Zen">夜輪</span>&nbsp;&nbsp;·&nbsp;&nbsp;YOH-RIN</div>
    <div style="margin-top:26px;font-size:96px;line-height:.98;font-weight:650;letter-spacing:-.04em">Your nights,<br>in one ring.</div>
    <div style="margin-top:34px;font-size:30px;color:rgb(246 241 230 / .7)">Manga · Anime · Movies &amp; TV</div>
    <div style="margin-top:42px;font-size:24px;color:rgb(246 241 230 / .5);font-weight:500">yorin.app</div>
  </div>
</div>`;
  await shot(og, 1200, 630, 'social/og-1200x630.png', false);

  // Square post: the stacked lockup with the subtitle, tagline below.
  const stackedJp = withSubtitle(...dark, C.star);
  const vbJp = await bounds(stackedJp, 0);
  const post = `
<div style="position:relative;width:1080px;height:1080px;background:${C.night};font-family:Outfit;color:${C.cream};overflow:hidden">
  ${glows}
  <svg viewBox="0 0 1080 1080" style="position:absolute;inset:0">
    <circle cx="540" cy="470" r="330" fill="none" stroke="#F6F1E6" stroke-opacity=".12" stroke-width="1.5"/>
    <circle cx="540" cy="470" r="250" fill="none" stroke="#F6F1E6" stroke-opacity=".08" stroke-dasharray="2 8"/>
  </svg>
  <div style="position:absolute;left:0;right:0;top:250px;display:flex;justify-content:center">
    ${inlineSvg(stackedJp, vbJp, `height:420px;width:${Math.round((420 * vbJp[2]) / vbJp[3])}px`)}
  </div>
  <div style="position:absolute;left:0;right:0;top:760px;text-align:center;font-size:48px;font-weight:600;letter-spacing:-.02em">Your nights, in one ring.</div>
  <div style="position:absolute;left:0;right:0;top:836px;text-align:center;font-size:28px;color:rgb(246 241 230 / .7)">Manga · Anime · Movies &amp; TV</div>
  <div style="position:absolute;left:0;right:0;top:960px;text-align:center;font-size:26px;color:rgb(246 241 230 / .5);font-weight:500">yorin.app</div>
</div>`;
  await shot(post, 1080, 1080, 'social/post-1080x1080.png', false);

  // Banner (X/Twitter, Discord server, GitHub): horizontal lockup centred; the bottom-left corner stays
  // quiet because profile pictures overlap it.
  const horiz = horizontal(...dark);
  const vbH = await bounds(horiz, 0);
  const banner = `
<div style="position:relative;width:1500px;height:500px;background:${C.night};font-family:Outfit;color:${C.cream};overflow:hidden">
  ${glows}
  <svg viewBox="0 0 1500 500" style="position:absolute;inset:0">
    <circle cx="1240" cy="250" r="300" fill="none" stroke="#F6F1E6" stroke-opacity=".12" stroke-width="1.5"/>
    <circle cx="1240" cy="250" r="220" fill="none" stroke="#F6F1E6" stroke-opacity=".08" stroke-dasharray="2 8"/>
    <circle cx="1068" cy="92" r="6" fill="#FFC27A"/>
    <circle cx="1470" cy="330" r="6" fill="#FF5C8A"/>
  </svg>
  <div style="position:absolute;left:0;right:0;top:150px;display:flex;justify-content:center">
    ${inlineSvg(horiz, vbH, `height:130px;width:${Math.round((130 * vbH[2]) / vbH[3])}px`)}
  </div>
  <div style="position:absolute;left:0;right:0;top:318px;text-align:center;font-size:34px;font-weight:500;color:rgb(246 241 230 / .78)">Your nights, in one ring.</div>
</div>`;
  await shot(banner, 1500, 500, 'social/banner-1500x500.png', false);

  // Avatar (Discord app icon, OAuth logo, profile pictures): the mark centred on night, inside the circle
  // crop that Discord and most profiles apply.
  const avInner = markG(C.moon, C.star);
  const avatar = `
<div style="position:relative;width:512px;height:512px;background:${C.night};overflow:hidden">
  <div style="position:absolute;inset:0;background:radial-gradient(60% 60% at 45% 55%, rgb(80 82 220 / .30), transparent 75%)"></div>
  <div style="position:absolute;left:106px;top:106px;width:300px;height:300px">
    ${inlineSvg(avInner, [MARK_BOX[0], MARK_BOX[1], MARK_BOX[2], MARK_BOX[2]], 'width:300px;height:300px')}
  </div>
</div>`;
  await shot(avatar, 512, 512, 'social/avatar-512.png', false);

  // ---------- Checks: transparent files really are transparent, opaque ones opaque ----------
  const checks = [
    ['mark/mark-color-512.png', true],
    ['mark/mark-white-512.png', true],
    ['wordmark/wordmark-night-256.png', true],
    ['lockup/lockup-horizontal-dark-256.png', true],
    ['app-icon/app-icon-rounded-512.png', true],
    ['app-icon/app-icon-512.png', false],
    ['app-icon/app-icon-120.png', false],
    ['social/avatar-512.png', false],
  ];
  for (const [rel, transparent] of checks) {
    const b64 = readFileSync(join(kit, rel)).toString('base64');
    const alpha = await pg.evaluate(async (src) => {
      const img = new Image();
      img.src = src;
      await img.decode();
      const c = document.createElement('canvas');
      c.width = img.width;
      c.height = img.height;
      const x = c.getContext('2d');
      x.drawImage(img, 0, 0);
      return x.getImageData(0, 0, 1, 1).data[3];
    }, `data:image/png;base64,${b64}`);
    if ((alpha === 0) !== transparent) throw new Error(`${rel}: corner alpha ${alpha}, expected ${transparent ? 0 : 255}`);
  }
} finally {
  await browser.close();
}

// ---------- Zip (assets + docs, not the generator) ----------
const zip = join(kit, 'yorin-press-kit.zip');
rmSync(zip, { force: true });
execFileSync('zip', ['-rqX', zip, 'README.md', 'colors.md', 'app-icon', 'mark', 'wordmark', 'lockup', 'social'], { cwd: kit });
console.log(`wrote ${written.length} files + yorin-press-kit.zip in ${relative(process.cwd(), kit) || '.'}`);
