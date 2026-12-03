import { artFor } from '$lib/ds/components/art';

const esc = (s: string) =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

/** Splits a title into at most three short lines for the cover. */
function lines(title: string, max = 15): string[] {
  const out: string[] = [];
  let cur = '';
  for (const word of title.split(/\s+/)) {
    if (cur && (cur + ' ' + word).length > max) {
      out.push(cur);
      cur = word;
    } else cur = cur ? `${cur} ${word}` : word;
  }
  if (cur) out.push(cur);
  return out.length > 3
    ? [
        ...out.slice(0, 2),
        out
          .slice(2)
          .join(' ')
          .slice(0, max - 1) + '…',
      ]
    : out;
}

/**
 * A generated cover as an SVG data URL (mock catalogue and the browser build): the `Artwork` dusk scene with
 * the title set on it, so grids read like real covers without shipping anyone's art.
 */
export function coverUrl(seed: string, title: string, w = 200, h = 300): string {
  const a = artFor(seed, w, h);
  const ls = lines(title);
  const top = h * 0.7 - (ls.length - 1) * 11;
  const text = ls
    .map(
      (l, i) =>
        `<text x="14" y="${(top + i * 22).toFixed(0)}" font-family="Outfit, system-ui, sans-serif" font-size="19" font-weight="800" fill="#fff" letter-spacing="-0.4">${esc(l)}</text>`,
    )
    .join('');
  const ridges = a.ridges
    .map(
      (d, i) =>
        `<path d="${d}" fill="hsl(${a.hue2} ${a.sat - 5}% ${30 - i * 8}%)" opacity="${0.75 + i * 0.12}"/>`,
    )
    .join('');
  const svg =
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}">` +
    `<defs><linearGradient id="s" x1="0" y1="0" x2="0.4" y2="1">` +
    `<stop offset="0" stop-color="hsl(${a.hue} ${a.sat}% 58%)"/>` +
    `<stop offset="0.55" stop-color="hsl(${a.hue2} ${a.sat + 10}% 36%)"/>` +
    `<stop offset="1" stop-color="hsl(${a.hue2} ${a.sat}% 14%)"/></linearGradient>` +
    `<radialGradient id="g"><stop offset="0" stop-color="hsl(${(a.hue + 40) % 360} 100% 86%)" stop-opacity="0.95"/>` +
    `<stop offset="1" stop-color="hsl(${a.hue} 80% 60%)" stop-opacity="0"/></radialGradient>` +
    `<linearGradient id="f" x1="0" y1="0" x2="0" y2="1"><stop offset="0.45" stop-color="#000" stop-opacity="0"/>` +
    `<stop offset="1" stop-color="#000" stop-opacity="0.55"/></linearGradient></defs>` +
    `<rect width="${w}" height="${h}" fill="url(#s)"/>` +
    `<circle cx="${a.sunX}" cy="${a.sunY}" r="${a.sunR * 2.4}" fill="url(#g)"/>` +
    `<circle cx="${a.sunX}" cy="${a.sunY}" r="${a.sunR}" fill="hsl(${(a.hue + 45) % 360} 95% 84%)"/>` +
    ridges +
    `<rect width="${w}" height="${h}" fill="url(#f)"/>` +
    text +
    `</svg>`;
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
}

/** A plain page for the mock reader: a few panels and the page number. */
export function pageUrl(seed: string, index: number, w = 800, h = 1200): string {
  const a = artFor(`${seed}-${index}`, w, h);
  const panels = [
    [40, 40, w - 80, h * 0.3],
    [40, h * 0.3 + 60, w * 0.5 - 50, h * 0.35],
    [w * 0.5 + 10, h * 0.3 + 60, w * 0.5 - 50, h * 0.35],
    [40, h * 0.65 + 80, w - 80, h * 0.35 - 120],
  ]
    .map(
      ([x, y, pw, ph]) =>
        `<rect x="${x}" y="${y}" width="${pw}" height="${ph}" rx="6" fill="hsl(${a.hue} 20% 92%)" stroke="#111" stroke-width="4"/>`,
    )
    .join('');
  const svg =
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}">` +
    `<rect width="${w}" height="${h}" fill="#fbfaf7"/>${panels}` +
    `<text x="${w / 2}" y="${h - 30}" text-anchor="middle" font-family="system-ui" font-size="28" fill="#555">${index + 1}</text></svg>`;
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
}
