<script lang="ts">
  import type { Snippet } from 'svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';

  /** A titled horizontal row that scrolls by page with the arrows (or trackpad); arrow keys move focus. */
  let {
    title,
    subtitle,
    href,
    linkLabel = 'See all',
    children,
    gap = 18,
  }: {
    title: string;
    subtitle?: string;
    href?: string;
    linkLabel?: string;
    children: Snippet;
    gap?: number;
  } = $props();

  let track = $state<HTMLDivElement>();
  let atStart = $state(true);
  let atEnd = $state(false);

  function update() {
    if (!track) return;
    atStart = track.scrollLeft < 4;
    atEnd = track.scrollLeft + track.clientWidth >= track.scrollWidth - 4;
  }

  function page(d: number) {
    track?.scrollBy({ left: d * track.clientWidth * 0.85, behavior: 'smooth' });
  }

  function key(e: KeyboardEvent) {
    if (e.key !== 'ArrowRight' && e.key !== 'ArrowLeft') return;
    const items = [...(track?.querySelectorAll<HTMLElement>('[data-grid-item]') ?? [])];
    const i = items.indexOf(document.activeElement as HTMLElement);
    if (i < 0) return;
    e.preventDefault();
    const next = items[i + (e.key === 'ArrowRight' ? 1 : -1)];
    next?.focus();
    next?.scrollIntoView({ block: 'nearest', inline: 'nearest', behavior: 'smooth' });
  }

  $effect(() => {
    update();
  });
</script>

<section class="shelf">
  <header>
    <div class="titles">
      <h2 class="t-title3">{title}</h2>
      {#if subtitle}<span class="t-footnote t-2">{subtitle}</span>{/if}
    </div>
    <div class="nav">
      {#if href}<a class="all" {href}>{linkLabel}</a>{/if}
      <IconButton
        icon="back"
        label="Scroll back"
        size="sm"
        variant="filled"
        disabled={atStart}
        onclick={() => page(-1)}
      />
      <IconButton
        icon="forward"
        label="Scroll forward"
        size="sm"
        variant="filled"
        disabled={atEnd}
        onclick={() => page(1)}
      />
    </div>
  </header>
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div class="track" bind:this={track} onscroll={update} onkeydown={key} style:gap="{gap}px">
    {@render children()}
  </div>
</section>

<style>
  .shelf {
    display: flex;
    flex-direction: column;
    gap: 14px;
    min-width: 0;
  }
  header {
    display: flex;
    align-items: flex-end;
    justify-content: space-between;
    gap: 16px;
  }
  .titles {
    display: flex;
    align-items: baseline;
    gap: 10px;
  }
  .nav {
    display: flex;
    align-items: center;
    gap: 6px;
  }
  .all {
    font-size: 13px;
    font-weight: 600;
    color: var(--color-accent-text);
    margin-right: 6px;
  }
  .all:hover {
    text-decoration: underline;
  }
  .track {
    display: flex;
    overflow-x: auto;
    scroll-snap-type: x proximity;
    scrollbar-width: none;
    /* Room for hover lift and focus rings without clipping. */
    margin: -12px calc(var(--page-x) * -1) -8px;
    padding: 12px var(--page-x) 8px;
    scroll-padding: 0 var(--page-x);
  }
  .track::-webkit-scrollbar {
    display: none;
  }
  .track > :global(*) {
    scroll-snap-align: start;
    flex: none;
  }
</style>
