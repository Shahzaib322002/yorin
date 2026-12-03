<script lang="ts">
  import X from '@lucide/svelte/icons/x';
  import type { Snippet } from 'svelte';
  import { fly } from 'svelte/transition';
  import { keys } from '$lib/keys/scopes.svelte';

  /** A right-side glass panel of the player (Episodes, Sources), like Audio & Subtitles. Esc closes it. */
  let {
    open = $bindable(false),
    title,
    width = 360,
    children,
  }: { open?: boolean; title: string; width?: number; children: Snippet } = $props();

  $effect(() => {
    if (!open) return;
    return keys.push('player-panel', [{ combo: 'Escape', run: () => (open = false), inInputs: true }], {
      modal: true,
    });
  });
</script>

{#if open}
  <button class="scrim" aria-label="Close panel" onclick={() => (open = false)}></button>
  <aside class="panel" aria-label={title} style:width="{width}px" transition:fly={{ x: 24, duration: 220 }}>
    <header>
      <h2>{title}</h2>
      <button class="close" aria-label="Close" onclick={() => (open = false)}>
        <X size={16} strokeWidth={2.4} />
      </button>
    </header>
    {@render children()}
  </aside>
{/if}

<style>
  .scrim {
    position: absolute;
    inset: 0;
    background: transparent;
    border: 0;
    z-index: 4;
  }
  .panel {
    position: absolute;
    top: 12px;
    right: 12px;
    bottom: 12px;
    width: 360px;
    z-index: 5;
    padding: 18px 14px;
    overflow-y: auto;
    border-radius: 22px;
    /* Glass without backdrop-filter (see TracksPanel). */
    background: rgb(16 16 20 / 0.86);
    border: 1px solid rgb(255 255 255 / 0.12);
    box-shadow: 0 18px 50px rgb(0 0 0 / 0.5);
    color: #fff;
  }
  header {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 6px 10px;
  }
  h2 {
    margin: 0;
    font: 700 17px/1.2 var(--font-sans);
  }
  .close {
    display: grid;
    place-items: center;
    width: 28px;
    height: 28px;
    border: 0;
    border-radius: 50%;
    background: rgb(255 255 255 / 0.12);
    color: #fff;
    cursor: pointer;
  }
  .panel :global(h3) {
    margin: 14px 8px 6px;
    font: 600 12px/1 var(--font-sans);
    letter-spacing: 0.04em;
    text-transform: uppercase;
    color: rgb(255 255 255 / 0.55);
  }
  .panel :global(.prow) {
    display: flex;
    align-items: center;
    gap: 12px;
    width: 100%;
    padding: 9px 10px;
    border: 0;
    border-radius: 12px;
    background: transparent;
    color: #fff;
    text-align: left;
    cursor: pointer;
    font: 500 14px/1.3 var(--font-sans);
  }
  .panel :global(.prow:hover) {
    background: rgb(255 255 255 / 0.08);
  }
  .panel :global(.prow.on) {
    background: rgb(255 255 255 / 0.14);
  }
</style>
