<script lang="ts">
  import type { Snippet } from 'svelte';
  import Icon from './Icon.svelte';
  let {
    selected = false,
    icon,
    onclick,
    children,
  }: { selected?: boolean; icon?: string; onclick?: () => void; children: Snippet } = $props();
</script>

{#if onclick}
  <button type="button" class="chip" class:selected aria-pressed={selected} {onclick}>
    {#if icon}<Icon name={icon} size={14} stroke={2} />{/if}
    {@render children()}
  </button>
{:else}
  <span class="chip static">
    {#if icon}<Icon name={icon} size={14} stroke={2} />{/if}
    {@render children()}
  </span>
{/if}

<style>
  .chip {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    height: 30px;
    padding: 0 12px;
    border-radius: var(--radius-pill);
    border: none;
    background: var(--color-fill);
    color: var(--color-text);
    font-size: 13px;
    font-weight: 500;
    white-space: nowrap;
    transition:
      background var(--dur-fast),
      color var(--dur-fast),
      transform var(--dur-fast) var(--ease-out);
  }
  button.chip:hover:not(.selected) {
    background: var(--color-fill-2);
  }
  button.chip:active {
    transform: scale(0.97);
  }
  .chip.selected {
    background: var(--color-text);
    color: var(--color-bg);
  }
  .static {
    height: 26px;
    padding: 0 10px;
    font-size: 12px;
    color: var(--color-text-2);
  }
</style>
