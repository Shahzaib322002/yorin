import { goto } from '$app/navigation';
import { errorText } from '$lib/api';
import { ui } from '$lib/stores/ui.svelte';
import { mediaHref } from './format';
import { mediaApi } from './index';
import type { MediaCard } from './types';

/** Opens a search/browse result: stores the row (not in the library) when needed, then goes to its page. */
export async function openCard(card: MediaCard) {
  try {
    const id = card.mediaId ?? (await mediaApi.open(card));
    await goto(mediaHref(card.kind, id));
  } catch (e) {
    ui.toast({ title: 'Could not open this title', detail: errorText(e), tone: 'danger' });
  }
}

/** `onclickcapture` for a wrapper around a card link whose href is a placeholder. */
export function interceptOpen(card: MediaCard) {
  return (e: MouseEvent) => {
    if (card.mediaId != null) return;
    e.preventDefault();
    e.stopPropagation();
    void openCard(card);
  };
}

export const cardHref = (card: MediaCard) =>
  card.mediaId != null ? mediaHref(card.kind, card.mediaId) : '#';
