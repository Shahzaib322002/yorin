<script lang="ts">
  import Check from '@lucide/svelte/icons/check';
  import ChevronDown from '@lucide/svelte/icons/chevron-down';
  import { tick } from 'svelte';
  import type { Episode } from '$lib/media/types';
  import {
    CHIP_LIMIT,
    episodeProgress,
    episodeRuntime,
    openingSeason,
    panelSeasons,
    seasonEpisodes,
  } from './episode-panel';

  /**
   * The player's Episodes panel body: a season selector (chips, or a menu when there are many), then that season's
   * episodes with a still, runtime, progress or a watched check, and "Playing" on the current one, scrolled into view.
   */
  let {
    episodes,
    playingId,
    onplay,
  }: { episodes: Episode[]; playingId: number; onplay: (id: number) => void } = $props();

  const seasons = $derived(panelSeasons(episodes));
  let picked = $state<number | null>(null);
  const season = $derived(
    picked !== null && seasons.some((s) => s.number === picked)
      ? picked
      : openingSeason(episodes, playingId, seasons),
  );
  const list = $derived(seasonEpisodes(episodes, season));
  let listEl = $state<HTMLDivElement>();
  let broken = $state<Record<number, true>>({});

  const num = (n: number) => (n < 0 ? '?' : Number.isInteger(n) ? String(n) : n.toFixed(1));

  // The playing episode in view when the panel opens or its season is picked again.
  $effect(() => {
    void list;
    const el = listEl;
    if (!el) return;
    void tick().then(() =>
      el.querySelector('[data-playing]')?.scrollIntoView({ block: 'center', behavior: 'instant' }),
    );
  });
</script>

{#if seasons.length > CHIP_LIMIT}
  <label class="pick">
    <span class="sr">Season</span>
    <select value={season} onchange={(e) => (picked = Number(e.currentTarget.value))}>
      {#each seasons as s (s.number)}
        <option value={s.number}>{s.label} · {s.count}</option>
      {/each}
    </select>
    <ChevronDown size={15} strokeWidth={2.4} />
  </label>
{:else if seasons.length}
  <div class="chips" role="tablist" aria-label="Season">
    {#each seasons as s (s.number)}
      <button role="tab" class="chip" aria-selected={s.number === season} onclick={() => (picked = s.number)}>
        {s.label}
      </button>
    {/each}
  </div>
{/if}

<div class="list" bind:this={listEl}>
  {#each list as e (e.id)}
    {@const playing = e.id === playingId}
    {@const progress = episodeProgress(e)}
    {@const runtime = episodeRuntime(e)}
    <button
      class="row"
      class:on={playing}
      data-playing={playing || undefined}
      aria-current={playing ? 'true' : undefined}
      onclick={() => !playing && onplay(e.id)}
    >
      <span class="still">
        {#if e.previewUrl && !broken[e.id]}
          <img src={e.previewUrl} alt="" loading="lazy" onerror={() => (broken[e.id] = true)} />
        {:else}
          <span class="n big">{num(e.number)}</span>
        {/if}
        {#if progress !== null}
          <span class="bar"><span style:width="{progress * 100}%"></span></span>
        {/if}
      </span>
      <span class="text">
        <span class="name"><span class="n">{num(e.number)}</span>{e.name}</span>
        {#if playing || runtime || e.seen}
          <span class="meta">
            {#if playing}<span class="now">Playing</span>{/if}
            {#if runtime}<span>{runtime}</span>{/if}
            {#if e.seen && !playing}<span class="seen">
                <Check size={13} strokeWidth={2.6} /> Watched
              </span>{/if}
          </span>
        {/if}
      </span>
    </button>
  {:else}
    <p class="empty">Loading episodes…</p>
  {/each}
</div>

<style>
  .chips {
    display: flex;
    flex-wrap: wrap;
    gap: 6px;
    padding: 0 6px 10px;
  }
  .chip {
    height: 30px;
    padding: 0 12px;
    border: 0;
    border-radius: 999px;
    background: rgb(255 255 255 / 0.1);
    color: #fff;
    font: 600 13px/1 var(--font-sans);
    cursor: pointer;
  }
  .chip:hover {
    background: rgb(255 255 255 / 0.18);
  }
  .chip[aria-selected='true'] {
    background: #fff;
    color: #111;
  }
  .pick {
    position: relative;
    display: flex;
    align-items: center;
    margin: 0 6px 10px;
    color: #fff;
  }
  .pick select {
    appearance: none;
    width: 100%;
    height: 34px;
    padding: 0 34px 0 12px;
    border: 1px solid rgb(255 255 255 / 0.14);
    border-radius: 10px;
    background: rgb(255 255 255 / 0.1);
    color: #fff;
    color-scheme: dark;
    font: 600 13.5px/1 var(--font-sans);
    cursor: pointer;
  }
  .pick :global(svg) {
    position: absolute;
    right: 12px;
    pointer-events: none;
  }
  .sr {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
  }
  .list {
    display: grid;
    gap: 2px;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 12px;
    width: 100%;
    padding: 7px 8px;
    border: 0;
    border-radius: 12px;
    background: transparent;
    color: #fff;
    text-align: left;
    cursor: pointer;
    font: 500 14px/1.3 var(--font-sans);
  }
  .row:hover {
    background: rgb(255 255 255 / 0.08);
  }
  .row.on {
    background: rgb(255 255 255 / 0.14);
    cursor: default;
  }
  .still {
    position: relative;
    flex: none;
    display: grid;
    place-items: center;
    width: 112px;
    aspect-ratio: 16 / 9;
    border-radius: 8px;
    overflow: hidden;
    background: rgb(255 255 255 / 0.08);
  }
  .still img {
    width: 100%;
    height: 100%;
    object-fit: cover;
  }
  .bar {
    position: absolute;
    left: 6px;
    right: 6px;
    bottom: 5px;
    height: 3px;
    border-radius: 2px;
    background: rgb(255 255 255 / 0.3);
    overflow: hidden;
  }
  .bar span {
    display: block;
    height: 100%;
    background: #fff;
  }
  .text {
    display: grid;
    gap: 5px;
    min-width: 0;
    flex: 1;
  }
  .name {
    display: -webkit-box;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    -webkit-box-orient: vertical;
    overflow: hidden;
  }
  .n {
    margin-right: 7px;
    font-weight: 700;
    color: rgb(255 255 255 / 0.6);
    font-variant-numeric: tabular-nums;
  }
  .n.big {
    margin: 0;
    font-size: 17px;
  }
  .row.on .n {
    color: #fff;
  }
  .meta {
    display: flex;
    align-items: center;
    gap: 8px;
    font-size: 12px;
    color: rgb(255 255 255 / 0.6);
  }
  .seen {
    display: inline-flex;
    align-items: center;
    gap: 3px;
  }
  .now {
    font: 700 11px/1 var(--font-sans);
    padding: 4px 8px;
    border-radius: 8px;
    background: #fff;
    color: #111;
  }
  .empty {
    padding: 8px 10px;
    color: rgb(255 255 255 / 0.55);
    font-size: 13px;
  }
</style>
