import { downloads } from '$lib/downloads/store.svelte';
import type { LibraryId } from '$lib/library/layout';
import type { SmartContext } from '$lib/manga/smart';
import { settings } from '$lib/settings/settings.svelte';
import type { MediaSection, VideoLibraryPrefs } from './library-view';
import type { MediaCategory } from './types';

/** The Anime or Movies & TV library's display options, sort and smart categories (`settings.videoLibrary`). */
export const videoPrefs = (section: MediaSection): VideoLibraryPrefs => settings.value.videoLibrary[section];

export function setVideoPrefs(section: MediaSection, patch: Partial<VideoLibraryPrefs>) {
  const all = $state.snapshot(settings.value.videoLibrary);
  settings.set('videoLibrary', { ...all, [section]: { ...all[section], ...patch } });
}

/** Categories switched off with "Show in library" in one library. */
export const hiddenCategories = (library: LibraryId): string[] => settings.value.hiddenCategories[library];

export function setHiddenCategories(library: LibraryId, keys: string[]) {
  settings.set('hiddenCategories', { ...$state.snapshot(settings.value.hiddenCategories), [library]: keys });
}

/** What video smart rules check besides the title: now, finished episode downloads, category names. */
export function videoSmartContext(cats: MediaCategory[]): SmartContext {
  return {
    now: Date.now(),
    // eslint-disable-next-line svelte/prefer-svelte-reactivity -- a fresh snapshot per call, never mutated.
    downloadedIds: new Set(
      downloads.items.filter((d) => d.kind !== 'chapter' && d.state === 'done').map((d) => d.ownerId),
    ),
    // eslint-disable-next-line svelte/prefer-svelte-reactivity -- a fresh snapshot per call, never mutated.
    categoryNames: new Map(cats.map((c) => [c.id, c.name])),
  };
}
