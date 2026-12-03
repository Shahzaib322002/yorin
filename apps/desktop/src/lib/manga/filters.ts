/**
 * Source filters as the SDK serialises them (`sdk/src/filters.ts`, `Filter.toJSON()`). The app renders this
 * JSON generically and sends the same list back with the user's states; the SDK re-applies them **by
 * position** (`applyFilterStates`), so the list is never reordered or trimmed, and unknown entries pass
 * through untouched.
 */
export type SortState = { index: number; ascending: boolean } | null;

export type FilterJSON =
  | { type: 'header' | 'separator'; name: string }
  | { type: 'select'; name: string; values: string[]; state: number }
  | { type: 'text'; name: string; state: string }
  | { type: 'checkbox'; name: string; state: boolean }
  | { type: 'tristate'; name: string; state: number }
  | { type: 'group'; name: string; state: FilterJSON[] }
  | { type: 'sort'; name: string; values: string[]; state: SortState };

export const TRI_IGNORE = 0;
export const TRI_INCLUDE = 1;
export const TRI_EXCLUDE = 2;

const isObj = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null;

/** True when the entry has a shape we know how to draw (anything else is kept but not shown). */
export function isFilter(v: unknown): v is FilterJSON {
  if (!isObj(v) || typeof v.name !== 'string') return false;
  switch (v.type) {
    case 'header':
    case 'separator':
      return true;
    case 'select':
      return Array.isArray(v.values) && typeof v.state === 'number';
    case 'text':
      return typeof v.state === 'string';
    case 'checkbox':
      return typeof v.state === 'boolean';
    case 'tristate':
      return typeof v.state === 'number';
    case 'group':
      return Array.isArray(v.state);
    case 'sort':
      return Array.isArray(v.values) && (v.state === null || isObj(v.state));
    default:
      return false;
  }
}

/** Ignore → include → exclude → ignore. */
export function cycleTri(state: number): number {
  return state === TRI_IGNORE ? TRI_INCLUDE : state === TRI_INCLUDE ? TRI_EXCLUDE : TRI_IGNORE;
}

/** Choosing the selected sort again flips its direction; another option keeps the current direction. */
export function nextSort(current: SortState, index: number): SortState {
  if (current && current.index === index) return { index, ascending: !current.ascending };
  return { index, ascending: current?.ascending ?? false };
}

/**
 * A copy of `list` with the state at `path` replaced (a path of indexes; groups nest). Everything else is
 * kept by reference-free copy so the result can be sent straight back to the source.
 */
export function withState(list: unknown[], path: number[], state: unknown): unknown[] {
  const [head, ...rest] = path;
  if (head === undefined) return list;
  return list.map((item, i) => {
    if (i !== head || !isObj(item)) return item;
    if (rest.length === 0) return { ...item, state };
    if (item.type === 'group' && Array.isArray(item.state)) {
      return { ...item, state: withState(item.state as unknown[], rest, state) };
    }
    return item;
  });
}

function sameState(a: unknown, b: unknown): boolean {
  return JSON.stringify(a) === JSON.stringify(b);
}

/** How many filters differ from the source's defaults (each child of a group counts on its own). */
export function changedCount(list: unknown[], defaults: unknown[]): number {
  let n = 0;
  list.forEach((item, i) => {
    const def = defaults[i];
    if (!isFilter(item) || !isFilter(def) || item.type !== def.type) return;
    if (item.type === 'header' || item.type === 'separator') return;
    if (item.type === 'group' && def.type === 'group') n += changedCount(item.state, def.state);
    else if (!sameState((item as { state: unknown }).state, (def as { state: unknown }).state)) n += 1;
  });
  return n;
}

/** A fresh copy of the defaults (Reset). */
export function resetFilters(defaults: unknown[]): unknown[] {
  return structuredClone(defaults);
}
