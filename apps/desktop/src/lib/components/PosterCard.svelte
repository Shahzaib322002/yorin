<script lang="ts">
  import { goto } from '$app/navigation';
  import Artwork from '$lib/ds/components/Artwork.svelte';
  import Badge from '$lib/ds/components/Badge.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import { contextMenu } from '$lib/ds/components/contextmenu.svelte';
  import { titleMenu } from '$lib/actions';
  import type { Title } from '$lib/types/title';
  import { titleHref } from '$lib/nav';

  /** A cover in a grid or shelf: lifts on hover, opens on Enter, right-click for actions. */
  let {
    item,
    subtitle,
    showProgress = false,
    width,
    rank,
  }: { item: Title; subtitle?: string; showProgress?: boolean; width?: number; rank?: number } = $props();
  const ratio = $derived(item.kind === 'manga' ? '2 / 3' : '2 / 3');
  const progress = $derived(item.total ? item.progress / item.total : 0);
</script>

<a
  class="poster"
  href={titleHref(item.kind, item.id)}
  style:width={width ? `${width}px` : undefined}
  use:contextMenu={() => titleMenu(item, goto)}
  data-grid-item
>
  <div class="cover">
    <Artwork seed={item.id} {ratio} />
    {#if item.fresh}
      <span class="badge"><Badge tone="mode">{item.fresh} new</Badge></span>
    {/if}
    {#if rank}<span class="rank">{rank}</span>{/if}
    {#if showProgress && progress > 0 && progress < 1}
      <span class="prog"><ProgressBar value={progress} height={3} track="rgb(255 255 255 / 0.25)" /></span>
    {/if}
  </div>
  <span class="name clamp-2">{item.title}</span>
  {#if subtitle}<span class="sub">{subtitle}</span>{/if}
</a>

<style>
  .poster {
    display: flex;
    flex-direction: column;
    gap: 3px;
    min-width: 0;
    border-radius: var(--radius-md);
    outline-offset: 4px;
  }
  .cover {
    position: relative;
    border-radius: var(--radius-md);
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-1);
    transition:
      transform var(--dur-slow) var(--ease-spring),
      box-shadow var(--dur-slow) var(--ease-out);
    margin-bottom: 6px;
  }
  .poster:hover .cover,
  .poster:focus-visible .cover {
    transform: translateY(-4px) scale(1.02);
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-poster);
  }
  .poster:active .cover {
    transform: scale(0.98);
  }
  .badge {
    position: absolute;
    top: 8px;
    left: 8px;
  }
  .rank {
    position: absolute;
    left: 8px;
    bottom: 4px;
    font-size: 44px;
    font-weight: 800;
    line-height: 1;
    color: #fff;
    -webkit-text-stroke: 0;
    text-shadow: 0 2px 14px rgb(0 0 0 / 0.45);
    letter-spacing: -0.04em;
  }
  .prog {
    position: absolute;
    left: 8px;
    right: 8px;
    bottom: 8px;
  }
  .name {
    font-size: 13.5px;
    font-weight: 600;
    line-height: 1.3;
  }
  .sub {
    font-size: 12px;
    color: var(--color-text-2);
  }
</style>
