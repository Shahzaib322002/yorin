import type { Size } from './types';

/**
 * Page prefetch: loads and decodes images off the critical path (`img.decode()`) so a page turn only swaps a
 * decoded image (plan §2.13: < 50 ms with 3-page prefetch). Keeps the most recent `LIMIT` images referenced so
 * the decoded bitmaps stay warm; resolves with the natural size, which pairs spreads before a page is shown.
 */
const LIMIT = 48;
const cache = new Map<string, Promise<Size | null>>();
const held = new Map<string, HTMLImageElement>();
const warm = new Set<string>();

/** Whether an image has been decoded by a prefetch (shown without the fade-in). */
export function isWarm(src: string): boolean {
  return warm.has(src);
}

export function prefetch(src: string): Promise<Size | null> {
  const hit = cache.get(src);
  if (hit) {
    // Refresh its place in the LRU.
    const img = held.get(src);
    if (img) {
      held.delete(src);
      held.set(src, img);
    }
    return hit;
  }
  const img = new Image();
  img.decoding = 'async';
  img.src = src;
  const p = img
    .decode()
    .then(() => {
      warm.add(src);
      return { w: img.naturalWidth, h: img.naturalHeight };
    })
    .catch(() => {
      cache.delete(src);
      held.delete(src);
      return null;
    });
  cache.set(src, p);
  held.set(src, img);
  while (held.size > LIMIT) {
    const oldest = held.keys().next().value as string;
    held.delete(oldest);
    cache.delete(oldest);
    warm.delete(oldest);
  }
  return p;
}
