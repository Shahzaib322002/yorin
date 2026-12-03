<script lang="ts">
  import type { Snippet } from 'svelte';
  import Icon from './Icon.svelte';
  /** Every empty state offers a next step (plan §1.9). */
  let { icon, title, message, actions }: { icon: string; title: string; message: string; actions?: Snippet } =
    $props();
</script>

<div class="empty">
  <span class="glyph"><Icon name={icon} size={30} stroke={1.6} /></span>
  <h3 class="t-title3">{title}</h3>
  <p class="t-2">{message}</p>
  {#if actions}<div class="actions">{@render actions()}</div>{/if}
</div>

<style>
  .empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    text-align: center;
    gap: 8px;
    padding: 48px 24px;
    max-width: 420px;
    margin: 0 auto;
  }
  .glyph {
    display: grid;
    place-items: center;
    width: 72px;
    height: 72px;
    margin-bottom: 8px;
    border-radius: 50%;
    background: var(--color-primary-soft);
    color: var(--color-accent-text);
  }
  .actions {
    display: flex;
    gap: 8px;
    margin-top: 12px;
  }
</style>
