/**
 * Recent searches: newest first, at most `HISTORY_MAX`, one per query regardless of case and spacing.
 * Pure helpers; `history.svelte.ts` keeps them in localStorage.
 */
export const HISTORY_MAX = 20;

const norm = (q: string) => q.trim().replace(/\s+/g, ' ');
const same = (a: string, b: string) => norm(a).toLowerCase() === norm(b).toLowerCase();

/** Adds `query` at the front (moving an older copy up). Blank queries and one-letter ones are not kept. */
export function addQuery(list: string[], query: string, max = HISTORY_MAX): string[] {
  const q = norm(query);
  if (q.length < 2) return list;
  return [q, ...list.filter((x) => !same(x, q))].slice(0, max);
}

export function removeQuery(list: string[], query: string): string[] {
  return list.filter((x) => !same(x, query));
}

/** Whatever was stored, as a clean list (drops junk, duplicates and the overflow). */
export function parseHistory(raw: string | null, max = HISTORY_MAX): string[] {
  if (!raw) return [];
  try {
    const v: unknown = JSON.parse(raw);
    if (!Array.isArray(v)) return [];
    const out: string[] = [];
    for (const x of v) {
      if (typeof x !== 'string') continue;
      const q = norm(x);
      if (q.length >= 2 && !out.some((y) => same(y, q))) out.push(q);
    }
    return out.slice(0, max);
  } catch {
    return [];
  }
}
