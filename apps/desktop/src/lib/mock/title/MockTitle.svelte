<script lang="ts">
  import type { Snippet } from 'svelte';
  import { findTitle, modeOf } from '$lib/mock/data';
  import MangaPage from './MangaPage.svelte';
  import MoviePage from './MoviePage.svelte';
  import ShowPage from './ShowPage.svelte';

  /**
   * The M0 mock catalogue's title pages (string ids), for the browser build only: the title route loads this
   * lazily outside Tauri, so the mock catalogue never reaches the desktop app's title page.
   */
  let { id, missing }: { id: string; missing: Snippet } = $props();
  const item = $derived(findTitle(id));
</script>

{#if !item}
  {@render missing()}
{:else}
  <div
    style:--mode-accent="var(--mode-{modeOf(item.kind)})"
    style:--mode-glow="var(--mode-{modeOf(item.kind)}-glow)"
    style:--mode-on="var(--mode-{modeOf(item.kind)}-on)"
  >
    {#if item.kind === 'manga'}
      <MangaPage {item} />
    {:else if item.kind === 'movie'}
      <MoviePage {item} />
    {:else}
      <ShowPage {item} />
    {/if}
  </div>
{/if}
