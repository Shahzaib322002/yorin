import { dayLabel, startOfDay } from './format';

export type DayGroup<T> = { key: number; label: string; items: T[] };

/**
 * Groups items by local calendar day, newest day first, keeping the given order inside each day
 * (History, Updates). Items are expected newest first; the groups follow the first item of each day.
 */
export function groupByDay<T>(items: T[], time: (item: T) => number, now = Date.now()): DayGroup<T>[] {
  const groups: DayGroup<T>[] = [];
  const index = new Map<number, DayGroup<T>>();
  for (const item of items) {
    const key = startOfDay(time(item));
    let g = index.get(key);
    if (!g) {
      g = { key, label: dayLabel(key, now), items: [] };
      index.set(key, g);
      groups.push(g);
    }
    g.items.push(item);
  }
  return groups.sort((a, b) => b.key - a.key);
}
