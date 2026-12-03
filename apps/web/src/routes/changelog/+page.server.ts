import { getReleases } from '$lib/server/github.ts';
import { renderMarkdown } from '$lib/markdown.ts';

/** The newest 40 releases across iOS, Android and desktop. */
export async function load() {
  const { timeline } = await getReleases();
  return {
    entries: timeline.slice(0, 40).map((r) => ({ release: r, html: renderMarkdown(r.notes) })),
  };
}
