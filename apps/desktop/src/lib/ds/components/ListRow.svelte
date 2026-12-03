<script lang="ts">
  import type { Snippet } from 'svelte';
  import Icon from './Icon.svelte';
  import IconSquare from './IconSquare.svelte';

  /** A grouped-list row (Settings and lists), with an optional coloured icon square, detail and trailing control. */
  let {
    title,
    subtitle,
    icon,
    color,
    href,
    onclick,
    chevron = false,
    trailing,
    leading,
  }: {
    title: string;
    subtitle?: string;
    icon?: string;
    color?: string;
    href?: string;
    onclick?: () => void;
    chevron?: boolean;
    trailing?: Snippet;
    leading?: Snippet;
  } = $props();
</script>

{#snippet body()}
  {#if leading}{@render leading()}{:else if icon}<IconSquare {icon} {color} />{/if}
  <span class="text">
    <span class="title">{title}</span>
    {#if subtitle}<span class="sub">{subtitle}</span>{/if}
  </span>
  {#if trailing}<span class="trail">{@render trailing()}</span>{/if}
  {#if chevron}<span class="chev"><Icon name="forward" size={15} stroke={2.2} /></span>{/if}
{/snippet}

{#if href}
  <a class="row link" {href}>{@render body()}</a>
{:else if onclick}
  <button type="button" class="row link" {onclick}>{@render body()}</button>
{:else}
  <div class="row">{@render body()}</div>
{/if}

<style>
  .row {
    display: flex;
    align-items: center;
    gap: 12px;
    width: 100%;
    min-height: 48px;
    padding: 9px 16px;
    border: none;
    background: none;
    text-align: left;
    position: relative;
  }
  .row:not(:last-child)::after {
    content: '';
    position: absolute;
    left: var(--row-inset, 56px);
    right: 0;
    bottom: 0;
    height: 0.5px;
    background: var(--color-separator);
  }
  .link {
    transition: background var(--dur-fast);
  }
  .link:hover {
    background: var(--color-hover);
  }
  .text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
  }
  .title {
    font-size: 14px;
    font-weight: 500;
  }
  .sub {
    font-size: 12px;
    color: var(--color-text-2);
  }
  .trail {
    display: flex;
    align-items: center;
    gap: 8px;
    color: var(--color-text-2);
    font-size: 13px;
  }
  .chev {
    color: var(--color-text-3);
  }
</style>
