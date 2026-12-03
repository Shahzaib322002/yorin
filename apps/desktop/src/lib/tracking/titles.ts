import { settings } from '$lib/settings/settings.svelte';
import { titleAliases } from './aliases.svelte';
import { normaliseTitle, type AliasKind } from './normalise';

export { normaliseTitle, type AliasKind };

/** Anything shown by an AniList title that may carry its English one (Discover cards, airing slots, hits). */
export interface Titled {
  title: string;
  englishTitle?: string | null;
}

/**
 * The title to show: AniList's English one when `english` is on and it has a different one, otherwise the main
 * (romaji) title. iOS `MoreLikeThisCovers.title(_:)`.
 */
export function pickTitle(c: Titled, english: boolean): string {
  const en = c.englishTitle?.trim();
  return english && en ? en : c.title;
}

/** `pickTitle` with the "English titles" setting. Reactive when read in a template or `$derived`. */
export function displayTitle(c: Titled): string {
  return pickTitle(c, settings.value.englishTitles);
}

// ── Library series (docs/english-titles.md, "Display") ──────────────────────────────────────────────

/** The alias kind of a stored media kind ('anime' | 'tv' | 'movie'), or of a manga. Movies and TV have none. */
export function aliasKind(kind: string): AliasKind | null {
  return kind === 'manga' ? 'manga' : kind === 'anime' ? 'anime' : null;
}

const usable = (title: string, english: string | null | undefined): string | null => {
  const en = english?.trim();
  return en && normaliseTitle(en) !== normaliseTitle(title) ? en : null;
};

/** The spec's `displayTitle`: the English title when on, the kind has them, and it differs from the title. */
export function pickLibraryTitle(
  title: string,
  kind: AliasKind | null,
  englishOn: boolean,
  english: string | null | undefined,
): string {
  if (!englishOn || !kind) return title;
  return usable(title, english) ?? title;
}

/**
 * The other name for a title page's second line: the original while English is shown, otherwise the English one
 * when known and different.
 */
export function pickOtherTitle(
  title: string,
  kind: AliasKind | null,
  englishOn: boolean,
  english: string | null | undefined,
): string | null {
  if (!kind) return null;
  const en = usable(title, english);
  if (!en) return null;
  return englishOn ? title : en;
}

/** A library series' title as shown, with the setting and the cache. Reactive in templates and `$derived`. */
export function libraryTitle(title: string, kind: AliasKind | string | null): string {
  const k = kind ? aliasKind(kind) : null;
  return pickLibraryTitle(title, k, settings.value.englishTitles, titleAliases.english(title, k));
}

/** The second line of a series page (see `pickOtherTitle`). */
export function libraryOtherTitle(title: string, kind: AliasKind | string | null): string | null {
  const k = kind ? aliasKind(kind) : null;
  return pickOtherTitle(title, k, settings.value.englishTitles, titleAliases.english(title, k));
}

/** Whether a library series matches a search by either name (the cached English one counts with the switch off). */
export function titleMatches(title: string, kind: AliasKind | string | null, query: string): boolean {
  const q = normaliseTitle(query);
  if (!q) return true;
  return normaliseTitle(title).includes(q) || englishMatches(title, kind, query);
}

/** Whether the cached English title of a library series matches a search. */
export function englishMatches(title: string, kind: AliasKind | string | null, query: string): boolean {
  const q = normaliseTitle(query);
  const en = q ? titleAliases.english(title, kind ? aliasKind(kind) : null) : null;
  return !!en && normaliseTitle(en).includes(q);
}
