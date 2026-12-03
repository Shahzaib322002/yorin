import { getReleases } from '$lib/server/github.ts';
import { renderMarkdown } from '$lib/markdown.ts';

export async function load() {
  const { ios, android, desktopLatest, timeline } = await getReleases();
  const latest = timeline[0];
  return {
    ios: ios[0] ?? null,
    android: android[0] ?? null,
    desktop: desktopLatest,
    whatsNew: latest ? { release: latest, html: renderMarkdown(latest.notes) } : null,
  };
}
