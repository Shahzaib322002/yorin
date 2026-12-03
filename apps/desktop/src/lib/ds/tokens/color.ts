/** Small sRGB colour helpers, kept dependency-free so they run in the token generator, the app and tests. */

export type Rgb = { r: number; g: number; b: number; a: number };

export function parseHex(hex: string): Rgb {
  const clean = hex.replace('#', '');
  const full = clean.length === 3 ? [...clean].map((c) => c + c).join('') : clean;
  const n = parseInt(full.slice(0, 6), 16);
  const a = full.length === 8 ? parseInt(full.slice(6, 8), 16) / 255 : 1;
  return { r: (n >> 16) & 0xff, g: (n >> 8) & 0xff, b: n & 0xff, a };
}

export function toHex({ r, g, b }: Rgb): string {
  return (
    '#' +
    [r, g, b]
      .map((v) => Math.round(v).toString(16).padStart(2, '0'))
      .join('')
      .toUpperCase()
  );
}

export function toCss(c: Rgb): string {
  const [r, g, b] = [c.r, c.g, c.b].map(Math.round);
  return c.a >= 1 ? `rgb(${r} ${g} ${b})` : `rgb(${r} ${g} ${b} / ${+c.a.toFixed(3)})`;
}

/** Linear blend, as Android's `ColorUtils.blendARGB` and the iOS `Color.blended(with:ratio:)`. */
export function blend(a: string | Rgb, b: string | Rgb, ratio: number): Rgb {
  const x = typeof a === 'string' ? parseHex(a) : a;
  const y = typeof b === 'string' ? parseHex(b) : b;
  const mix = (p: number, q: number) => p * (1 - ratio) + q * ratio;
  return { r: mix(x.r, y.r), g: mix(x.g, y.g), b: mix(x.b, y.b), a: mix(x.a, y.a) };
}

export function withAlpha(c: string | Rgb, alpha: number): Rgb {
  const x = typeof c === 'string' ? parseHex(c) : c;
  return { ...x, a: alpha };
}

function channel(v: number): number {
  const s = v / 255;
  return s <= 0.03928 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
}

export function luminance(c: string | Rgb): number {
  const x = typeof c === 'string' ? parseHex(c) : c;
  return 0.2126 * channel(x.r) + 0.7152 * channel(x.g) + 0.0722 * channel(x.b);
}

/** WCAG contrast ratio, 1…21. */
export function contrast(a: string | Rgb, b: string | Rgb): number {
  const [hi, lo] = [luminance(a), luminance(b)].sort((p, q) => q - p) as [number, number];
  return (hi + 0.05) / (lo + 0.05);
}

/** FNV-1a over a string: the seed the iOS `MediaPlaceholder` uses for its gradient hue. */
export function seedHue(seed: string): number {
  let h = 1469598103n;
  for (const ch of seed) {
    h = ((h ^ BigInt(ch.codePointAt(0) ?? 0)) * 1099511628211n) & 0xffffffffffffffffn;
  }
  return Number(h % 10007n) / 10007;
}
