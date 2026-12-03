/**
 * Fuzzy matching for the command palette, after the iOS `FuzzySearch`: every query character must appear in
 * order; consecutive runs, word starts and an early first match score higher. Returns null when it doesn't match.
 */
export function fuzzyScore(query: string, text: string): number | null {
  const q = query.trim().toLowerCase();
  if (!q) return 0;
  const t = text.toLowerCase();
  if (t === q) return 1000;
  if (t.startsWith(q)) return 800 - t.length;
  const idx = t.indexOf(q);
  if (idx >= 0) return 600 - idx * 2 - t.length * 0.1 + (isWordStart(t, idx) ? 100 : 0);
  let score = 0;
  let ti = 0;
  let run = 0;
  let first = -1;
  for (const ch of q) {
    if (ch === ' ') continue;
    const found = t.indexOf(ch, ti);
    if (found < 0) return null;
    if (first < 0) first = found;
    run = found === ti ? run + 1 : 0;
    score += 10 + run * 8 + (isWordStart(t, found) ? 15 : 0);
    ti = found + 1;
  }
  return score - first - t.length * 0.1;
}

function isWordStart(t: string, i: number): boolean {
  return i === 0 || /[\s\-_/·&]/.test(t[i - 1] ?? '');
}

export function fuzzyFilter<T>(items: T[], query: string, text: (item: T) => string): T[] {
  if (!query.trim()) return items;
  return items
    .map((item) => ({ item, score: fuzzyScore(query, text(item)) }))
    .filter((r): r is { item: T; score: number } => r.score !== null)
    .sort((a, b) => b.score - a.score)
    .map((r) => r.item);
}
