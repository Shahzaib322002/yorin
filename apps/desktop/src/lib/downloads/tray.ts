import { goto } from '$app/navigation';
import { commands } from '$lib/ipc/bindings';
import { readerHref } from '$lib/manga/stores.svelte';
import { pressHref } from '$lib/media/format';

/**
 * The tray's "Continue": opens the most recent thing in progress across manga, anime and movies & TV (the same
 * order as Home's Continue row), or Home when there is nothing.
 */
export async function continueLatest() {
  try {
    const [history, anime, video] = await Promise.all([
      commands.historyList(1, 0, '').catch(() => []),
      commands.mediaContinue('anime', 1).catch(() => []),
      commands.mediaContinue('movies', 1).catch(() => []),
    ]);
    const options = [
      ...history.map((h) => ({ at: h.lastRead ?? 0, href: readerHref(h.mangaId, h.chapterId) })),
      ...[...anime, ...video].map((c) => ({
        at: c.lastSeenAt ?? 0,
        href: pressHref(c.episodeId, c.mediaId),
      })),
    ].sort((a, b) => b.at - a.at);
    await goto(options[0]?.href ?? '/');
  } catch {
    await goto('/');
  }
}
