import type { Action } from 'svelte/action';

/**
 * Arrow-key navigation inside a grid of `[data-grid-item]` children (plan §1.10: roving focus in grids).
 * Works out rows from the rendered positions, so it follows any responsive column count.
 */
export const gridNav: Action<HTMLElement> = (node) => {
  const key = (e: KeyboardEvent) => {
    if (!['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown', 'Home', 'End'].includes(e.key)) return;
    const items = [...node.querySelectorAll<HTMLElement>('[data-grid-item]')];
    const i = items.indexOf(document.activeElement as HTMLElement);
    if (i < 0) return;
    e.preventDefault();
    let next = i;
    if (e.key === 'ArrowLeft') next = i - 1;
    else if (e.key === 'ArrowRight') next = i + 1;
    else if (e.key === 'Home') next = 0;
    else if (e.key === 'End') next = items.length - 1;
    else {
      const here = items[i]!.getBoundingClientRect();
      const dir = e.key === 'ArrowDown' ? 1 : -1;
      let best = -1;
      let bestScore = Infinity;
      items.forEach((el, j) => {
        const r = el.getBoundingClientRect();
        const dy = (r.top - here.top) * dir;
        if (dy <= 4) return;
        const score = dy * 4 + Math.abs(r.left - here.left);
        if (score < bestScore) {
          bestScore = score;
          best = j;
        }
      });
      if (best >= 0) next = best;
    }
    const el = items[Math.max(0, Math.min(items.length - 1, next))];
    el?.focus();
    el?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  };
  node.addEventListener('keydown', key);
  return { destroy: () => node.removeEventListener('keydown', key) };
};
