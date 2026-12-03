<script lang="ts">
  import Poster from '$lib/ds/components/Poster.svelte';
  import { openDiscover } from './open';
  import { displayTitle } from './titles';
  import type { DiscoverCard } from './types';

  /** A Discover cover with one quiet caption (or why it's there). */
  let { item, width = 150, rank }: { item: DiscoverCard; width?: number; rank?: number } = $props();
</script>

<button
  type="button"
  class="poster"
  style:width="{width}px"
  onclick={() => openDiscover(item)}
  data-grid-item
>
  <span class="cover">
    <Poster src={item.cover} title={displayTitle(item)} kind={item.kind} rounded={false} />
    {#if rank}<span class="rank">{rank}</span>{/if}
  </span>
  <span class="name clamp-2">{displayTitle(item)}</span>
  {#if item.because}
    <span class="sub clamp-1">Because you liked {item.because}</span>
  {:else if item.caption}
    <span class="sub clamp-1">{item.caption}</span>
  {/if}
</button>

<style>
  .poster {
    flex: none;
    display: flex;
    flex-direction: column;
    gap: 6px;
    padding: 0;
    border: none;
    background: none;
    color: inherit;
    text-align: left;
    cursor: pointer;
  }
  .cover {
    position: relative;
    display: block;
    aspect-ratio: 2 / 3;
    border-radius: 12px;
    overflow: hidden;
    background: var(--color-fill);
    box-shadow: var(--shadow-1);
    transition: transform 220ms var(--ease-out, ease);
  }
  .poster:hover .cover,
  .poster:focus-visible .cover {
    transform: translateY(-3px);
  }
  .rank {
    position: absolute;
    left: 8px;
    bottom: 6px;
    font-size: 30px;
    font-weight: 800;
    color: #fff;
    text-shadow: 0 2px 10px rgb(0 0 0 / 0.5);
  }
  .name {
    font-size: 13.5px;
    font-weight: 600;
    line-height: 1.25;
  }
  .sub {
    font-size: 12px;
    color: var(--color-text-2);
  }
</style>
