<script lang="ts">
  import { errorText } from '$lib/api';
  import SearchField from '$lib/ds/components/SearchField.svelte';
  import Sheet from '$lib/ds/components/Sheet.svelte';
  import Skeleton from '$lib/ds/components/Skeleton.svelte';
  import { mediaApi } from './index';
  import type { AniListCandidate } from './types';

  /**
   * "Match with AniList" (`docs/anilist-search.md`): AniList's results for a source's title, the confident match
   * first. Picking one links the entry, so tracking, seasons and the Stremio add-ons on for anime work for it.
   */
  let {
    open = $bindable(false),
    mediaId,
    title,
    onlinked,
  }: { open?: boolean; mediaId: number; title: string; onlinked: () => void } = $props();

  let query = $state('');
  let results = $state<AniListCandidate[] | null>(null);
  let error = $state<string | null>(null);

  $effect(() => {
    if (open) query = title;
  });

  $effect(() => {
    if (!open) return;
    const q = query.trim();
    results = null;
    error = null;
    let gone = false;
    const t = setTimeout(() => {
      mediaApi
        .anilistCandidates(mediaId, q || null)
        .then((r) => !gone && (results = r))
        .catch((e) => !gone && ((error = errorText(e)), (results = [])));
    }, 400);
    return () => {
      gone = true;
      clearTimeout(t);
    };
  });

  async function pick(c: AniListCandidate) {
    await mediaApi.linkAniList(mediaId, c.anilistId, c.malId);
    open = false;
    onlinked();
  }
</script>

<Sheet bind:open label="Match with AniList" width={560}>
  <div class="match">
    <h2 class="t-title3">Match with AniList</h2>
    <SearchField bind:value={query} placeholder="Search AniList" autofocus />
    {#if error}
      <p class="hint">{error}</p>
    {:else if !results}
      {#each [0, 1, 2] as i (i)}<Skeleton height="64px" radius="12px" />{/each}
    {:else if !results.length}
      <p class="hint">No results.</p>
    {:else}
      <div class="rows">
        {#each results as c (c.anilistId)}
          <button type="button" class="row" onclick={() => void pick(c)}>
            {#if c.coverUrl}<img src={c.coverUrl} alt="" />{:else}<span class="ph"></span>{/if}
            <span class="text">
              {#if c.best}<span class="best">Best match</span>{/if}
              <span class="name">{c.title}</span>
              <span class="t-2">{c.caption}</span>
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
