import type { PageLayout } from './types';

/**
 * Double-page pairing, ported from the iOS `ReaderSpreads` (J2K's `PagerViewerAdapter.setJoinedItems`).
 * `group` is the chapter an item belongs to; transitions have none and always stand alone, as do wide pages
 * (already a two-page spread). `shift` puts each chapter's first page alone (the cover offset).
 */
export interface SpreadUnit {
  id: string;
  group: string | null;
  wide: boolean;
}

/** What the paged viewer shows at once; `ids` are in reading order. */
export interface Spread {
  ids: string[];
}

export function pairSpreads(units: SpreadUnit[], shift: boolean): Spread[] {
  const spreads: Spread[] = [];
  let i = 0;
  while (i < units.length) {
    const unit = units[i]!;
    const next = units[i + 1];
    const firstOfGroup = i === 0 || units[i - 1]!.group !== unit.group;
    const pairable =
      unit.group !== null &&
      !unit.wide &&
      !(shift && firstOfGroup) &&
      next !== undefined &&
      next.group === unit.group &&
      !next.wide;
    if (pairable) {
      spreads.push({ ids: [unit.id, next.id] });
      i += 2;
    } else {
      spreads.push({ ids: [unit.id] });
      i += 1;
    }
  }
  return spreads;
}

export function singleSpreads(units: SpreadUnit[]): Spread[] {
  return units.map((u) => ({ ids: [u.id] }));
}

/** A spread's items left to right on screen: right-to-left reading puts the first page on the right. */
export function screenOrder(spread: Spread, rtl: boolean, inverted = false): string[] {
  return rtl !== inverted ? [...spread.ids].reverse() : spread.ids;
}

export function spreadIndexOf(id: string, spreads: Spread[]): number {
  return spreads.findIndex((s) => s.ids.includes(id));
}

/** The item to move to `step` spreads away from the one holding `id`: that spread's last item, or null. */
export function spreadTarget(id: string, step: number, spreads: Spread[]): string | null {
  const i = spreadIndexOf(id, spreads);
  if (i < 0) return null;
  return spreads[i + step]?.ids.at(-1) ?? null;
}

/** Whether pages show in pairs in a `w`×`h` window. Automatic pairs on windows wider than 1.4× their height. */
export function showsSpreads(layout: PageLayout, w: number, h: number): boolean {
  if (layout === 'single') return false;
  if (layout === 'double') return true;
  return h > 0 && w > h * 1.4;
}
