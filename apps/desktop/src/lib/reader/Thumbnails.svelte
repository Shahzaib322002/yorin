<script lang="ts">
  import type { ReaderPage } from './types';

  /**
   * The thumbnail strip (T): every page small, the ones on screen outlined, bookmarked ones marked. Images load
   * lazily, so a 200-page chapter costs only what scrolls into view. Right-to-left reading runs it from the right.
   */
  let {
    pages,
    current,
    bookmarks = [],
    rtl = false,
    onseek,
  }: {
    pages: ReaderPage[];
    current: number[];
    bookmarks?: number[];
    rtl?: boolean;
    onseek: (index: number) => void;
  } = $props();

  let list = $state<HTMLDivElement>();

  // Keep the page being read in view.
  $effect(() => {
    const i = current.length ? Math.max(...current) : 0;
    const el = list?.querySelector<HTMLElement>(`[data-index="${i}"]`);
    el?.scrollIntoView({ block: 'nearest', inline: 'center' });
  });
</script>

<div class="thumbs" class:rtl bind:this={list} role="listbox" aria-label="Pages" tabindex="-1">
  {#each pages as p (p.index)}
    <button
      class="thumb"
      class:on={current.includes(p.index)}
      data-index={p.index}
      role="option"
      aria-selected={current.includes(p.index)}
      aria-label="Page {p.index + 1}"
      style:aspect-ratio={p.width && p.height ? `${p.width} / ${p.height}` : '2 / 3'}
      onclick={() => onseek(p.index)}
    >
      <img src={p.src} alt="" loading="lazy" decoding="async" draggable="false" />
      <span class="n">{p.index + 1}</span>
      {#if bookmarks.includes(p.index)}<span class="mark" aria-label="Bookmarked"></span>{/if}
    </button>
  {/each}
</div>

<style>
  .thumbs {
    display: flex;
    gap: 8px;
    height: 112px;
    padding: 8px 10px;
    border-radius: 16px;
    background: rgb(16 16 20 / 0.82);
    border: 1px solid rgb(255 255 255 / 0.1);
    overflow-x: auto;
    overflow-y: hidden;
    scrollbar-width: none;
  }
  .thumbs.rtl {
    flex-direction: row-reverse;
  }
  .thumbs::-webkit-scrollbar {
    display: none;
  }
  .thumb {
    position: relative;
    flex: none;
    height: 100%;
    max-width: 200px;
    padding: 0;
    border: 0;
    border-radius: 8px;
    overflow: hidden;
    background: rgb(255 255 255 / 0.06);
    cursor: pointer;
    opacity: 0.6;
    outline: 2px solid transparent;
    outline-offset: 0;
    transition:
      opacity var(--dur-fast) var(--ease-out),
      outline-color var(--dur-fast) var(--ease-out);
  }
  .thumb:hover {
    opacity: 0.9;
  }
  .thumb.on {
    opacity: 1;
    outline-color: #fff;
  }
  img {
    display: block;
    width: 100%;
    height: 100%;
    object-fit: cover;
  }
  .n {
    position: absolute;
    left: 4px;
    bottom: 4px;
    padding: 2px 5px;
    border-radius: 5px;
    background: rgb(0 0 0 / 0.6);
    color: #fff;
    font: 650 10.5px/1.2 var(--font-sans);
    font-variant-numeric: tabular-nums;
  }
  .mark {
    position: absolute;
    top: 0;
    right: 6px;
    width: 8px;
    height: 12px;
    background: var(--mode-accent, var(--color-primary));
    clip-path: polygon(0 0, 100% 0, 100% 100%, 50% 75%, 0 100%);
  }
</style>
