<script lang="ts">
  import { errorText } from '$lib/api';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { mediaApi } from './index';
  import type { MediaCard, SourceMatch } from './types';

  /**
   * "Not right? Choose another" (`docs/anime-match.md` section 4): one source's search results for the title, the
   * best match first, the query editable. The pick is kept for this title on that source and wins next time.
   */
  let {
    open = $bindable(false),
    mediaId,
    match,
    onchosen,
  }: { open?: boolean; mediaId: number; match: SourceMatch | null; onchosen: () => void } = $props();

  let query = $state('');
  let results = $state<MediaCard[] | null>(null);
  let error = $state<string | null>(null);

  $effect(() => {
    if (open) query = '';
  });

  $effect(() => {
    if (!open || !match) return;
    const providerId = match.providerId;
    const q = query.trim();
    results = null;
    error = null;
    let gone = false;
    const t = setTimeout(
      () => {
        mediaApi
          .matchCandidates(mediaId, providerId, q || null)
          .then((r) => !gone && (results = r))
          .catch((e) => !gone && ((error = errorText(e)), (results = [])));
      },
      q ? 400 : 0,
    );
    return () => {
      gone = true;
      clearTimeout(t);
    };
  });

  async function pick(c: MediaCard) {
    if (!match) return;
    await mediaApi.setMatch(mediaId, match.providerId, c.url);
    open = false;
    onchosen();
  }

  const heading = $derived(match ? `Choose on ${match.sourceName}` : 'Choose');
</script>

<Sheet bind:open label={heading} width={560}>
  <div class="match">
    <h2 class="t-title3">{heading}</h2>
    <SearchField bind:value={query} placeholder={`Search ${match?.sourceName ?? ''}`} autofocus />
    {#if error}
      <p class="hint">{error}</p>
    {:else if !results}
      {#each [0, 1, 2] as i (i)}<Skeleton height="64px" radius="12px" />{/each}
    {:else if !results.length}
      <p class="hint">No results.</p>
    {:else}
      <div class="rows">
        {#each results as c, i (c.url)}
          <button type="button" class="row" onclick={() => void pick(c)}>
            {#if c.thumbnailUrl}<img src={c.thumbnailUrl} alt="" />{:else}<span class="ph"></span>{/if}
            <span class="text">
              {#if i === 0}<span class="best">Best match</span>{/if}
              <span class="name">{c.title}</span>
              {#if c.caption || c.year}<span class="t-2">{c.caption ?? c.year}</span>{/if}
            </span>
          </button>
        {/each}
      </div>
    {/if}
  </div>
</Sheet>

<style>
  .match {
    display: grid;
    gap: 12px;
    padding: 20px;
  }
  .rows {
    display: grid;
    gap: 4px;
    max-height: 60vh;
    overflow: auto;
  }
  .row {
    display: flex;
    gap: 12px;
    align-items: center;
    padding: 8px;
    border: 0;
    border-radius: 12px;
    background: transparent;
    color: inherit;
    font: inherit;
    text-align: left;
    cursor: pointer;
  }
  .row:hover {
    background: var(--fill-2, rgb(127 127 127 / 0.12));
  }
  img,
  .ph {
    width: 40px;
    aspect-ratio: 2 / 3;
    border-radius: 6px;
    object-fit: cover;
    flex: none;
    background: rgb(127 127 127 / 0.15);
  }
  .text {
    display: grid;
    gap: 2px;
  }
  .best {
    font-size: 12px;
    font-weight: 700;
    color: var(--accent, currentColor);
  }
  .hint {
    opacity: 0.7;
  }
</style>
