<script lang="ts">
  import { goto } from '$app/navigation';
  import Artwork from '$lib/ds/components/Artwork.svelte';
  import Icon from '$lib/ds/components/Icon.svelte';
  import ProgressBar from '$lib/ds/components/ProgressBar.svelte';
  import { contextMenu } from '$lib/ds/components/contextmenu.svelte';
  import { titleMenu } from '$lib/actions';
  import { modeOf, progressLabel, progressValue, type Title } from '$lib/types/title';
  import { titleHref } from '$lib/nav';

  /** "Continue" across modes: a 16:9 still (video) or a cover beside its chapter (manga), with progress. */
  let { item, width = 300 }: { item: Title; width?: number } = $props();
  const mode = $derived(modeOf(item.kind));
</script>

<a
  class="cc"
  href={titleHref(item.kind, item.id)}
  style:width="{width}px"
  style:--mode-accent="var(--mode-{mode})"
  style:--mode-on="var(--mode-{mode}-on)"
  use:contextMenu={() => titleMenu(item, goto)}
  data-grid-item
>
  <div class="still">
    {#if item.kind === 'manga'}
      <div class="manga">
        <Artwork seed={item.id + '-page'} ratio="16 / 9" rounded={false} />
        <div class="cover"><Artwork seed={item.id} ratio="2 / 3" /></div>
      </div>
    {:else}
      <Artwork seed={item.id + '-still'} ratio="16 / 9" rounded={false} />
    {/if}
    <span class="play" aria-hidden="true">
      <Icon
        name={item.kind === 'manga' ? 'manga' : 'play'}
        size={18}
        stroke={2}
        fill={item.kind !== 'manga'}
      />
    </span>
    <span class="kind">
      {item.kind === 'manga'
        ? 'Manga'
        : item.kind === 'anime'
          ? 'Anime'
          : item.kind === 'tv'
            ? 'TV'
            : 'Movie'}
    </span>
    <span class="bar">
      <ProgressBar value={progressValue(item)} height={3} track="rgb(255 255 255 / 0.28)" />
    </span>
  </div>
  <div class="meta">
    <span class="name">{item.title}</span>
    <span class="sub">{progressLabel(item)}</span>
  </div>
</a>

<style>
  .cc {
    display: flex;
    flex-direction: column;
    gap: 10px;
    flex: none;
    border-radius: var(--radius-lg);
    outline-offset: 4px;
  }
  .still {
    position: relative;
    border-radius: var(--radius-lg);
    overflow: hidden;
    box-shadow:
      0 0 0 0.5px var(--color-hairline),
      var(--shadow-1);
    transition:
      transform var(--dur-slow) var(--ease-spring),
      box-shadow var(--dur-slow);
  }
  .cc:hover .still,
  .cc:focus-visible .still {
    transform: translateY(-3px);
    box-shadow: var(--shadow-poster);
  }
  .manga {
    position: relative;
  }
  .manga > :global(.art) {
    filter: blur(14px) saturate(1.2) brightness(0.8);
    transform: scale(1.2);
  }
  .manga .cover {
    position: absolute;
    left: 50%;
    top: 12%;
    width: 30%;
    transform: translateX(-50%) rotate(-3deg);
    box-shadow: 0 10px 24px rgb(0 0 0 / 0.4);
    border-radius: 8px;
    --art-radius: 8px;
  }
  .play {
    position: absolute;
    right: 12px;
    bottom: 18px;
    display: grid;
    place-items: center;
    width: 38px;
    height: 38px;
    border-radius: 50%;
    color: #fff;
    background: rgb(255 255 255 / 0.2);
    backdrop-filter: blur(16px) saturate(1.6);
    -webkit-backdrop-filter: blur(16px) saturate(1.6);
    box-shadow: 0 0 0 0.5px rgb(255 255 255 / 0.3) inset;
    opacity: 0;
    transform: scale(0.85);
    transition:
      opacity var(--dur-base),
      transform var(--dur-slow) var(--ease-spring),
      background var(--dur-base);
  }
  .cc:hover .play,
  .cc:focus-visible .play {
    opacity: 1;
    transform: none;
    background: var(--mode-accent);
    color: var(--mode-on);
  }
  .kind {
    position: absolute;
    top: 10px;
    left: 10px;
    height: 20px;
    padding: 0 8px;
    border-radius: 10px;
    background: rgb(0 0 0 / 0.38);
    backdrop-filter: blur(10px);
    -webkit-backdrop-filter: blur(10px);
    color: #fff;
    font-size: 10.5px;
    font-weight: 700;
    letter-spacing: 0.06em;
    text-transform: uppercase;
    line-height: 20px;
  }
  .bar {
    position: absolute;
    left: 12px;
    right: 12px;
    bottom: 8px;
  }
  .meta {
    display: flex;
    flex-direction: column;
    padding: 0 2px;
  }
  .name {
    font-weight: 600;
    font-size: 14px;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .sub {
    font-size: 12.5px;
    color: var(--color-text-2);
  }
</style>
