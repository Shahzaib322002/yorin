<script lang="ts">
  import type { Snippet } from 'svelte';

  /** A standard page: room for the toolbar, a large title with an eyebrow and trailing actions, then content. */
  let {
    title,
    eyebrow,
    subtitle,
    actions,
    children,
    width = 'wide',
  }: {
    title: string;
    eyebrow?: string;
    subtitle?: string;
    actions?: Snippet;
    children: Snippet;
    width?: 'wide' | 'narrow';
  } = $props();
</script>

<div class="page" class:narrow={width === 'narrow'}>
  <header>
    <div class="titles">
      {#if eyebrow}<span class="eyebrow">{eyebrow}</span>{/if}
      <h1 class="t-title1">{title}</h1>
      {#if subtitle}<p class="t-2">{subtitle}</p>{/if}
    </div>
    {#if actions}<div class="actions">{@render actions()}</div>{/if}
  </header>
  {@render children()}
</div>

<style>
  .page {
    padding: calc(var(--layout-titlebar) + 18px) var(--page-x) 64px;
    max-width: var(--layout-contentMax);
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    gap: 28px;
  }
  .narrow {
    max-width: 880px;
  }
  header {
    display: flex;
    align-items: flex-end;
    justify-content: space-between;
    gap: 24px;
    flex-wrap: wrap;
  }
  .titles {
    display: flex;
    flex-direction: column;
    gap: 4px;
  }
  .eyebrow {
    display: flex;
    align-items: center;
    gap: 6px;
    font-size: 12px;
    font-weight: 700;
    letter-spacing: 0.08em;
    text-transform: uppercase;
    color: var(--mode-accent, var(--color-accent-text));
  }
  .actions {
    display: flex;
    align-items: center;
    gap: 8px;
  }
</style>
