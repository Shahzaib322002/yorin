import { seedHue } from '../tokens/color.ts';

/** Deterministic generative artwork parameters from a seed (stand-in for covers and stills in M0). */
export type Art = {
  hue: number;
  hue2: number;
  sat: number;
  sunX: number;
  sunY: number;
  sunR: number;
  ridges: string[];
  motif: 'sun' | 'moon' | 'rings' | 'stripes';
};

function rng(seed: string) {
  let s = Math.floor(seedHue(seed) * 2 ** 31) || 1;
  return () => {
    s = (s * 48271) % 2147483647;
    return s / 2147483647;
  };
}

export function artFor(seed: string, w = 200, h = 300): Art {
  const r = rng(seed);
  const hue = Math.round(seedHue(seed) * 360);
  const ridges: string[] = [];
  const layers = 3;
  for (let l = 0; l < layers; l++) {
    const base = h * (0.58 + l * 0.13);
    const amp = h * (0.07 - l * 0.012);
    const steps = 6;
    let d = `M0 ${h} L0 ${base}`;
    for (let i = 1; i <= steps; i++) {
      const x = (w / steps) * i;
      const y = base - amp * (0.4 + r() * 0.9) * (i % 2 ? 1 : 0.35);
      const cx = x - w / steps / 2;
      d += ` Q${cx.toFixed(1)} ${(y - amp * r()).toFixed(1)} ${x.toFixed(1)} ${y.toFixed(1)}`;
    }
    d += ` L${w} ${h} Z`;
    ridges.push(d);
  }
  const motifs: Art['motif'][] = ['sun', 'moon', 'rings', 'stripes'];
  return {
    hue,
    hue2: (hue + 25 + Math.round(r() * 30)) % 360,
    sat: 45 + Math.round(r() * 25),
    sunX: w * (0.25 + r() * 0.5),
    sunY: h * (0.22 + r() * 0.2),
    sunR: Math.min(w, h) * (0.16 + r() * 0.12),
    ridges,
    motif: motifs[Math.floor(r() * motifs.length)]!,
  };
}
