<script lang="ts">
  import type { Snippet } from 'svelte';
  import IconButton from '$lib/ds/components/IconButton.svelte';
  import { pop } from '$lib/ds/components/motion';

  /** The floating bar for a multi-selection: a count, the actions, and a way out (Escape works too). */
  let { count, onclear, children }: { count: number; onclear: () => void; children: Snippet } = $props();
</script>

{#if count > 0}
  <div class="dock">
    <div class="bar" role="toolbar" aria-label="Selection" transition:pop={{ y: 24 }}>
      <span class="n tabular">{count} selected</span>
      <span class="sep"></span>
      {@render children()}
      <span class="sep"></span>
      <IconButton icon="close" label="Clear selection" shortcut="Escape" onclick={onclear} />
    </div>
  </div>
{/if}

<style>
  .dock {
    position: fixed;
    z-index: 120;
    left: 0;
    right: 0;
    bottom: 22px;
    display: flex;
    justify-content: center;
    pointer-events: none;
  }
  .bar {
    pointer-events: auto;
    display: flex;
    align-items: center;
    gap: 4px;
    padding: 6px 6px 6px 16px;
    border-radius: 16px;
    background: var(--color-elevated);
    box-shadow:
      var(--shadow-3),
      0 0 0 0.5px var(--color-separator);
    white-space: nowrap;
  }
  .n {
    font-weight: 600;
    font-size: 13.5px;
    margin-right: 4px;
  }
  .sep {
    width: 1px;
    height: 20px;
    margin: 0 6px;
    background: var(--color-separator);
  }
  .bar :global(.btn) {
    white-space: nowrap;
  }
</style>
