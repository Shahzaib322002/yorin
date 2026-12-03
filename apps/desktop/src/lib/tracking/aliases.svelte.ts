import { settings } from '$lib/settings/settings.svelte';
import { normaliseTitle, type AliasKind } from './normalise';
import type { TitleAlias } from './types';

/**
 * The cached English titles (`title_alias`), by kind and normalised title. Loaded from the core and reloaded when a
 * refresh pass saves rows; `startTitleAliases()` (root layout) also asks for passes while "English titles" is on.
 */
class TitleAliasStore {
  map = $state<Record<string, string>>({});

  /** The cached English title of a library series, if any. */
  english(title: string, kind: AliasKind | null): string | null {
    if (!kind) return null;
    return this.map[`${kind}|${normaliseTitle(title)}`] ?? null;
  }

  set(list: TitleAlias[]) {
    const next: Record<string, string> = {};
    for (const a of list) next[`${a.kind}|${a.titleKey}`] = a.english;
    this.map = next;
  }
}

export const titleAliases = new TitleAliasStore();

export interface AliasSource {
  titleAliases(): Promise<TitleAlias[]>;
  refreshTitleAliases(): Promise<void>;
  onTitleAliases(listener: () => void): Promise<() => void>;
}

/**
 * Loads the cache and keeps it current, and asks for a refresh pass (only while the switch is on) at launch, when
 * it's switched on, and when the library or its tracker links change (`changes`; none in the player pop-out, which
 * only reads the cache). Returns the cleanup.
 */
export function startTitleAliases(
  api: AliasSource,
  changes: ((listener: () => void) => Promise<() => void>)[],
): () => void {
  const load = () =>
    void api
      .titleAliases()
      .then((list) => titleAliases.set(list))
      .catch((e) => console.warn('english titles:', e));
  let timer: ReturnType<typeof setTimeout> | undefined;
  const refresh = (delay: number) => {
    clearTimeout(timer);
    timer = setTimeout(() => {
      if (settings.value.englishTitles) void api.refreshTitleAliases().catch(() => {});
    }, delay);
  };
  load();
  const offs = [api.onTitleAliases(load), ...changes.map((on) => on(() => refresh(3000)))];
  const stop = $effect.root(() => {
    $effect(() => {
      if (changes.length && settings.loaded && settings.value.englishTitles) refresh(1500);
    });
  });
  return () => {
    clearTimeout(timer);
    stop();
    for (const off of offs) void off.then((f) => f());
  };
}
