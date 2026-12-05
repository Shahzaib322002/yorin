import { errorText } from '$lib/api';
import { ui } from '$lib/stores/ui.svelte';
import { libraryTitle } from '$lib/tracking/titles';
import { mediaApi } from './index';
import type { ContinueItem } from './types';

/**
 * The × on a Continue watching card: the title leaves Continue watching (its history, progress and library entry
 * stay) until it is watched again. The toast offers Undo.
 */
export async function removeFromContinue(item: Pick<ContinueItem, 'mediaId' | 'title' | 'kind'>) {
  try {
    await mediaApi.hideContinue(item.mediaId);
  } catch (e) {
    ui.toast({ title: "Couldn't remove it", detail: errorText(e), tone: 'danger' });
    return;
  }
  ui.toast({
    title: 'Removed from Continue watching',
    detail: libraryTitle(item.title, item.kind),
    action: { label: 'Undo', run: () => void mediaApi.unhideContinue(item.mediaId) },
  });
}
