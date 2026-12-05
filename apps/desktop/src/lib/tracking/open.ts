import { goto } from '$app/navigation';
import { openCard } from '$lib/media/open';
import type { MediaCard } from '$lib/media/types';
import { settings } from '$lib/settings/settings.svelte';
import { displayTitle } from './titles';
import type { DiscoverCard } from './types';

/**
 * Opens a Discover card. Movies and shows with an IMDb id open their page (Cinemeta); anime and manga open a search of
 * your sources for the title, in the right mode.
 */
export function openDiscover(c: DiscoverCard) {
  if (c.card) return void openCard(c.card as MediaCard);
  const mode = c.kind === 'manga' ? 'manga' : c.kind === 'anime' ? 'anime' : 'movies';
  if (settings.value.mode !== mode && settings.value.enabledModes[mode]) settings.set('mode', mode);
  // The title you see is the one searched (iOS searches the shown recommendation title too).
  const shown = displayTitle(c);
  const query = shown !== c.title ? shown : c.query;
  // Searched in that section only (anime or manga), as a section's search is.
  void goto(`/search?q=${encodeURIComponent(query)}&scope=${mode}`);
}

/** Local midnight today, in ms. */
export function startOfToday(): number {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  return d.getTime();
}
