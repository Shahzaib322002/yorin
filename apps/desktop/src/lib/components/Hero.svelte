<script lang="ts">
  import type { Snippet } from 'svelte';
  import Artwork from '$lib/ds/components/Artwork.svelte';
  import type { Title } from '$lib/types/title';

  /**
   * The big header shared by Home, Discover and the title pages. One skeleton, three treatments:
   * manga shows the cover on a soft paper glow, anime a wide still with a coloured bloom, movies & TV a
   * letterboxed cinematic frame.
   */
  let {
    item,
    mode,
    height = 440,
    children,
  }: { item: Title; mode: 'manga' | 'anime' | 'movies'; height?: number; children: Snippet } = $props();
</script>

<section class="hero {mode}" style:--h="{height}px">
  <div class="bg" aria-hidden="true">
    {#if mode === 'manga'}
      <div class="blur"><Artwork seed={item.id} ratio="16 / 9" rounded={false} /></div>
    {:else}
      <Artwork seed={item.id + '-still'} ratio="21 / 9" rounded={false} />
    {/if}
  </div>
  <div class="scrim" aria-hidden="true"></div>
  {#if mode === 'manga'}
    <div class="cover" aria-hidden="true"><Artwork seed={item.id} ratio="2 / 3" /></div>
  {/if}
  <div class="body">{@render children()}</div>
</section>

<style>
  .hero {
    position: relative;
    height: var(--h);
    min-height: 360px;
    overflow: hidden;
    color: #fff;
    isolation: isolate;
  }
  .bg {
    position: absolute;
    inset: 0;
    z-index: -2;
  }
  .bg :global(.art) {
    height: 100%;
    aspect-ratio: auto !important;
  }
  .blur {
    position: absolute;
    inset: -60px;
    filter: blur(50px) saturate(1.3);
  }
  .blur :global(.art) {
    height: 100%;
  }
  .scrim {
    position: absolute;
    inset: 0;
    z-index: -1;
    background:
      linear-gradient(180deg, rgb(0 0 0 / 0.35) 0%, transparent 25%, transparent 68%, var(--color-bg) 100%),
      linear-gradient(90deg, rgb(0 0 0 / 0.62) 0%, rgb(0 0 0 / 0.25) 45%, transparent 75%);
  }
  /* Anime: a bloom in the mode colour rising from the bottom-left. */
  .anime .scrim {
    background:
      linear-gradient(180deg, rgb(0 0 0 / 0.3) 0%, transparent 25%, transparent 68%, var(--color-bg) 100%),
      radial-gradient(
        60% 80% at 10% 100%,
        color-mix(in srgb, var(--mode-glow) 45%, transparent),
        transparent 70%
      ),
      linear-gradient(90deg, rgb(0 0 0 / 0.6) 0%, rgb(0 0 0 / 0.2) 50%, transparent 80%);
  }
  /* Movies & TV: a warm projector falloff. */
  .movies .scrim {
    background:
      linear-gradient(180deg, transparent 0%, transparent 68%, var(--color-bg) 100%),
      radial-gradient(90% 70% at 70% 30%, transparent 30%, rgb(0 0 0 / 0.55) 100%),
      linear-gradient(90deg, rgb(0 0 0 / 0.66) 0%, rgb(0 0 0 / 0.2) 50%, transparent 80%);
  }
  .movies .bg {
    filter: contrast(1.08) saturate(0.9) sepia(0.12);
  }
  .manga .scrim {
    background:
      linear-gradient(180deg, rgb(0 0 0 / 0.25) 0%, transparent 30%, transparent 68%, var(--color-bg) 100%),
      linear-gradient(90deg, rgb(0 0 0 / 0.5) 0%, rgb(0 0 0 / 0.15) 50%, transparent 80%);
  }
  .cover {
    position: absolute;
    right: max(var(--page-x), calc((100% - var(--layout-contentMax)) / 2 + var(--page-x)));
    top: calc(var(--layout-titlebar) + 18px);
    width: clamp(150px, 15vw, 220px);
    transform: rotate(3deg);
    border-radius: var(--radius-md);
    box-shadow:
      0 30px 60px -20px rgb(0 0 0 / 0.6),
      0 0 0 0.5px rgb(255 255 255 / 0.15);
    animation: cover-in 0.9s var(--ease-spring) both;
  }
  @keyframes cover-in {
    from {
      opacity: 0;
      transform: rotate(8deg) translateY(20px);
    }
  }
  .body {
    position: absolute;
    /* Lines up with the centred content column on ultrawide windows. */
    left: max(var(--page-x), calc((100% - var(--layout-contentMax)) / 2 + var(--page-x)));
    right: var(--page-x);
    bottom: 76px;
    text-shadow: 0 1px 12px rgb(0 0 0 / 0.25);
    max-width: 620px;
    display: flex;
    flex-direction: column;
    gap: 12px;
    animation: yorin-fade-up 0.6s var(--ease-out) both;
  }
  .manga .body {
    max-width: min(620px, calc(100% - 300px));
  }
</style>
