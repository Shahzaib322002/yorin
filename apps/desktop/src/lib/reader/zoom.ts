import type { FitMode, Size } from './types';

/**
 * Paged-viewer zoom and pan (plan §4.1). The page content is a box laid out at its fit size; the view scales
 * it by `s` (1…4) from its top-left corner and moves it by `(x, y)` inside the stage. Content smaller than the
 * stage centres; larger content can pan but never leaves a gap at an edge.
 */
export interface View {
  s: number;
  x: number;
  y: number;
}

export const MIN_ZOOM = 1;
export const MAX_ZOOM = 4;

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

/** The pages of a spread side by side at a common height, in natural pixels. */
export function spreadNatural(sizes: Size[]): Size {
  if (!sizes.length) return { w: 1, h: 1 };
  const h = Math.max(...sizes.map((s) => s.h));
  const w = sizes.reduce((sum, s) => sum + s.w * (h / s.h), 0);
  return { w, h };
}

/** The content's laid-out size in the stage for a fit mode (before zoom). */
export function fitContent(natural: Size, stage: Size, fit: FitMode): Size {
  // Fit to height never makes a page wider than the window (a banner-shaped title page fits whole instead).
  const k =
    fit === 'height'
      ? Math.min(stage.h / natural.h, stage.w / natural.w)
      : fit === 'width'
        ? stage.w / natural.w
        : 1;
  return { w: natural.w * k, h: natural.h * k };
}

function axis(pos: number, content: number, stage: number): number {
  if (content <= stage) return (stage - content) / 2;
  return clamp(pos, stage - content, 0);
}

export function clampView(v: View, content: Size, stage: Size): View {
  const s = clamp(v.s, MIN_ZOOM, MAX_ZOOM);
  return { s, x: axis(v.x, content.w * s, stage.w), y: axis(v.y, content.h * s, stage.h) };
}

/** The view a page opens with: unzoomed, centred, the top of a tall page (the right edge of a wide RTL one). */
export function initialView(content: Size, stage: Size, rtl = false): View {
  const x = content.w > stage.w && rtl ? stage.w - content.w : 0;
  return clampView({ s: 1, x, y: 0 }, content, stage);
}

/** Zooms by `factor` keeping the content point under `(px, py)` (stage coordinates) where it is. */
export function zoomAt(v: View, factor: number, px: number, py: number, content: Size, stage: Size): View {
  const s = clamp(v.s * factor, MIN_ZOOM, MAX_ZOOM);
  const k = s / v.s;
  return clampView({ s, x: px - (px - v.x) * k, y: py - (py - v.y) * k }, content, stage);
}

export function panBy(v: View, dx: number, dy: number, content: Size, stage: Size): View {
  return clampView({ s: v.s, x: v.x + dx, y: v.y + dy }, content, stage);
}

/** Whether the zoomed content can still move by `(dx, dy)` (some of the step is left to take). */
export function canPan(v: View, dx: number, dy: number, content: Size, stage: Size): boolean {
  const next = panBy(v, dx, dy, content, stage);
  return Math.abs(next.x - v.x) > 0.5 || Math.abs(next.y - v.y) > 0.5;
}

/** Double-click: back to fit when zoomed, else 2× around the pointer. */
export function toggleZoom(v: View, px: number, py: number, content: Size, stage: Size): View {
  if (v.s > 1.01) return clampView({ s: 1, x: 0, y: v.y / v.s }, content, stage);
  return zoomAt(v, 2 / v.s, px, py, content, stage);
}

/** The zoom factor for a ⌘/Ctrl+wheel or trackpad pinch delta (pinches send small deltas, wheels big ones). */
export function wheelZoomFactor(deltaY: number, deltaMode = 0): number {
  const px = deltaMode === 1 ? deltaY * 16 : deltaMode === 2 ? deltaY * 400 : deltaY;
  return Math.exp(-clamp(px, -60, 60) * 0.01);
}

/** Keyboard zoom steps: 1, 1.25, 1.5, 2, 3, 4. */
export const ZOOM_STEPS = [1, 1.25, 1.5, 2, 3, 4];

export function stepZoom(s: number, dir: 1 | -1): number {
  if (dir > 0) return ZOOM_STEPS.find((z) => z > s + 0.01) ?? MAX_ZOOM;
  return [...ZOOM_STEPS].reverse().find((z) => z < s - 0.01) ?? MIN_ZOOM;
}
